// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package main

import (
	"encoding/json"
	"sync"

	"tailscale.com/ipn"
)

// keep holds this device's keys in memory only. The app puts them where the system keeps secrets (Keychain, Android's
// key store) each time they change, and gives them back at the next start: they are never in a plain file.
type keep struct {
	mu      sync.Mutex
	changed *sync.Cond
	all     map[ipn.StateKey][]byte
	version int
	closed  bool
}

func newKeep(saved string) *keep {
	k := &keep{all: map[ipn.StateKey][]byte{}}
	k.changed = sync.NewCond(&k.mu)
	if json.Unmarshal([]byte(saved), &k.all) != nil || k.all == nil {
		k.all = map[ipn.StateKey][]byte{}
	}
	return k
}

func (k *keep) ReadState(id ipn.StateKey) ([]byte, error) {
	k.mu.Lock()
	defer k.mu.Unlock()
	b, ok := k.all[id]
	if !ok {
		return nil, ipn.ErrStateNotExist
	}
	return append([]byte(nil), b...), nil
}

func (k *keep) WriteState(id ipn.StateKey, b []byte) error {
	k.mu.Lock()
	defer k.mu.Unlock()
	if b == nil {
		delete(k.all, id)
	} else {
		k.all[id] = append([]byte(nil), b...)
	}
	k.version++
	k.changed.Broadcast()
	return nil
}

// next waits until something changed after seen. ok is false once the node stopped and there is nothing newer.
func (k *keep) next(seen int) (text string, version int, ok bool) {
	k.mu.Lock()
	defer k.mu.Unlock()
	for k.version == seen && !k.closed {
		k.changed.Wait()
	}
	if k.version == seen {
		return "", seen, false
	}
	b, _ := json.Marshal(k.all)
	return string(b), k.version, true
}

func (k *keep) close() {
	k.mu.Lock()
	k.closed = true
	k.changed.Broadcast()
	k.mu.Unlock()
}

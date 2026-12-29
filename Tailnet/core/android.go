// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

//go:build android

package main

import "C"

import (
	"errors"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"sync"

	"tailscale.com/net/netmon"
)

// Android refuses an app the list of its network interfaces, so Java gives it: one a line,
// name|index|mtu|address/bits,address/bits
var (
	cardsMu sync.Mutex
	cards   []netmon.Interface
)

func init() {
	netmon.RegisterInterfaceGetter(func() ([]netmon.Interface, error) {
		cardsMu.Lock()
		defer cardsMu.Unlock()
		if cards == nil {
			return nil, errors.New("not told yet")
		}
		return append([]netmon.Interface(nil), cards...), nil
	})
}

//export TailnetInterfaces
func TailnetInterfaces(text *C.char) {
	found := []netmon.Interface{}
	first := ""
	for line := range strings.Lines(C.GoString(text)) {
		p := strings.Split(strings.TrimSpace(line), "|")
		if len(p) != 4 {
			continue
		}
		index, _ := strconv.Atoi(p[1])
		mtu, _ := strconv.Atoi(p[2])
		card := netmon.Interface{Interface: &net.Interface{Name: p[0], Index: index, MTU: mtu, Flags: net.FlagUp | net.FlagRunning | net.FlagMulticast}, AltAddrs: []net.Addr{}}
		for _, a := range strings.Split(p[3], ",") {
			if prefix, err := netip.ParsePrefix(a); err == nil {
				card.AltAddrs = append(card.AltAddrs, &net.IPNet{IP: prefix.Addr().AsSlice(), Mask: net.CIDRMask(prefix.Bits(), prefix.Addr().BitLen())})
				if prefix.Addr().IsLoopback() {
					card.Flags |= net.FlagLoopback
				} else if first == "" {
					first = p[0]
				}
			}
		}
		found = append(found, card)
	}
	cardsMu.Lock()
	cards = found
	cardsMu.Unlock()
	// Java lists the one that leads to the internet first.
	netmon.UpdateLastKnownDefaultRouteInterface(first)
}

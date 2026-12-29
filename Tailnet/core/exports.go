// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package main

// #include <stdlib.h>
import "C"

import (
	"context"
	"time"
	"unsafe"
)

func main() {}

// TailnetStart takes the keys as TailnetNextKeys last gave them, or nothing the first time.
// Every char* given back is freed with TailnetFree. An empty error means it went well.

//export TailnetStart
func TailnetStart(dir, name, control, saved *C.char) *C.char {
	return said(theNode.start(C.GoString(dir), C.GoString(name), C.GoString(control), C.GoString(saved)))
}

//export TailnetStatus
func TailnetStatus() *C.char {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	return C.CString(theNode.status(ctx).text())
}

// TailnetOpen gives a loopback port, or 0.
//
//export TailnetOpen
func TailnetOpen(host *C.char, port, wanted C.int) C.int {
	p, err := theNode.open(C.GoString(host), int(port), int(wanted))
	if err != nil {
		return 0
	}
	return C.int(p)
}

// TailnetIsHome is 1 while the machine behind this door answers over the home network, without leaving it.
//
//export TailnetIsHome
func TailnetIsHome(port C.int) C.int {
	if theNode.isHome(int(port)) {
		return 1
	}
	return 0
}

// TailnetNextKeys waits for the keys to be other than at version *seen, which it moves on. NULL once the node stopped.
//
//export TailnetNextKeys
func TailnetNextKeys(seen *C.int) *C.char {
	theNode.mu.Lock()
	keys := theNode.keys
	theNode.mu.Unlock()
	if keys == nil {
		return nil
	}
	text, version, ok := keys.next(int(*seen))
	if !ok {
		return nil
	}
	*seen = C.int(version)
	return C.CString(text)
}

//export TailnetWake
func TailnetWake() { theNode.wake() }

//export TailnetStop
func TailnetStop() { theNode.stop() }

//export TailnetSignOut
func TailnetSignOut() *C.char {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return said(theNode.signOut(ctx))
}

//export TailnetFree
func TailnetFree(text *C.char) { C.free(unsafe.Pointer(text)) }

func said(err error) *C.char {
	if err == nil {
		return C.CString("")
	}
	return C.CString(err.Error())
}

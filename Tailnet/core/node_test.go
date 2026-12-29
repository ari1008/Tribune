// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"testing"
	"time"
)

// Needs the lab running: TAILNET_LAB=http://127.0.0.1:8300 go test -v .
func lab(t *testing.T) string {
	url := os.Getenv("TAILNET_LAB")
	if url == "" {
		t.Skip("no lab")
	}
	return url
}

func waitFor(t *testing.T, n *node, want string) Status {
	t.Helper()
	var st Status
	for range 300 {
		if st = n.status(context.Background()); st.State == want && (want != "Running" || len(st.Machines) > 0) {
			return st
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("still %+v", st)
	return st
}

func get(url string) (int64, time.Duration, error) {
	began := time.Now()
	r, err := http.Get(url)
	if err != nil {
		return 0, 0, err
	}
	defer r.Body.Close()
	size, err := io.Copy(io.Discard, r.Body)
	return size, time.Since(began), err
}

func TestDoor(t *testing.T) {
	control := lab(t)
	n := &node{}
	if _, err := n.open("nas", 9000, 0); err == nil {
		t.Fatal("a door before the start")
	}
	began := time.Now()
	n.start(t.TempDir(), "tribune-essai", control, "")
	defer n.stop()
	st := waitFor(t, n, "Running")
	t.Logf("running after %v: %+v", time.Since(began), st)

	port, err := n.open("nas", 9000, 0)
	if err != nil {
		t.Fatal(err)
	}
	if again, _ := n.open("NAS", 9000, 0); again != port {
		t.Fatal("another door for the same place")
	}
	url := fmt.Sprintf("http://127.0.0.1:%d/zeros?mb=", port)
	for _, mb := range []int64{1, 1000} {
		size, took, err := get(url + fmt.Sprint(mb))
		if err != nil || size != mb<<20 {
			t.Fatal(size, err)
		}
		t.Logf("%d MB in %v: %.0f Mbit/s", mb, took, float64(size)*8/1e6/took.Seconds())
	}
	t.Logf("%+v", n.status(context.Background()).Machines)
	for range 50 {
		if n.isHome(port) {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	if !n.isHome(port) || n.isHome(port+1) {
		t.Fatal("the machine is on this very network")
	}

	// A public address must never go through, and nor may one of the home network.
	for _, host := range []string{"1.1.1.1", "192.168.1.1", "example.com", "127.0.0.1"} {
		p, err := n.open(host, 9000, 0)
		if err != nil {
			t.Fatal(err)
		}
		if size, _, err := get(fmt.Sprintf("http://127.0.0.1:%d/zeros?mb=1", p)); err == nil {
			t.Fatalf("%s answered %d bytes", host, size)
		}
	}

	n.wake()
	if n.isHome(port) {
		t.Fatal("nothing is known yet of the network after a change")
	}
	http.DefaultClient.CloseIdleConnections()
	if size, _, err := get(url + "1"); err != nil || size != 1<<20 {
		t.Fatal("after waking", size, err)
	}
	// As iOS does to a frozen app: the port is dead and nobody was told.
	n.doors["nas:9000"].ln.Close()
	if _, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", port), time.Second); err == nil {
		t.Fatal("the port should be dead")
	}
	n.wake()
	if size, _, err := get(url + "1"); err != nil || size != 1<<20 {
		t.Fatal("after the port died", size, err)
	}
}

func TestSignIn(t *testing.T) {
	control, helper := os.Getenv("TAILNET_LAB_SIGNIN"), os.Getenv("TAILNET_LAB_SIGNIN_HELPER")
	if control == "" {
		t.Skip("no lab that asks")
	}
	dir, n := t.TempDir(), &node{}
	n.start(dir, "tribune-essai", control, "")
	var link string
	for range 200 {
		if link = n.status(context.Background()).SignIn; link != "" {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	if link == "" {
		t.Fatalf("no link: %+v", n.status(context.Background()))
	}
	t.Log("link:", link)
	if _, _, err := get(helper + "/approve?url=" + link); err != nil {
		t.Fatal(err)
	}
	first := waitFor(t, n, "Running")
	keys := n.keys
	n.stop()
	saved, _, ok := keys.next(0)
	if !ok || saved == "" {
		t.Fatal("no keys to keep")
	}

	// The next start must not ask again.
	n.start(dir, "tribune-essai", control, saved)
	// Asked before the node is in: it must wait, not fail. And the port is the one it had.
	port, _ := n.open("nas", 9000, 28123)
	if size, _, err := get(fmt.Sprintf("http://127.0.0.1:%d/zeros?mb=1", port)); err != nil || size != 1<<20 || port != 28123 {
		t.Fatal(port, size, err)
	}
	began := time.Now()
	second := waitFor(t, n, "Running")
	if second.Address != first.Address || second.SignIn != "" {
		t.Fatalf("%+v then %+v", first, second)
	}
	files, _ := filepath.Glob(dir + "/*")
	for _, f := range files {
		if b, _ := os.ReadFile(f); bytes.Contains(b, []byte("privkey:")) || bytes.Contains(b, []byte("PrivateNodeKey")) {
			t.Fatal("a key in a file: ", f)
		}
	}
	t.Log("files:", files)
	t.Logf("back after %v", time.Since(began))
	if err := n.signOut(context.Background()); err != nil {
		t.Fatal(err)
	}
	n.start(dir, "tribune-essai", control, "")
	defer n.stop()
	waitFor(t, n, "NeedsLogin")
}

// The internet is down at home: the app that runs goes on. One that starts then does not get through, as the machine has
// never heard of its new session: known and accepted, only logged here. Needs a lab of its own, as it cuts it: TAILNET_LAB_CUT and TAILNET_LAB_CUT_HELPER.
func TestInternetDown(t *testing.T) {
	control, helper := os.Getenv("TAILNET_LAB_CUT"), os.Getenv("TAILNET_LAB_CUT_HELPER")
	if control == "" {
		t.Skip("no lab to cut")
	}
	dir, n := t.TempDir(), &node{}
	n.start(dir, "tribune-essai", control, "")
	waitFor(t, n, "Running")
	port, _ := n.open("nas", 9000, 28124)
	ask := func(when string) error {
		http.DefaultClient.CloseIdleConnections()
		size, took, err := get(fmt.Sprintf("http://127.0.0.1:%d/zeros?mb=50", port))
		t.Logf("%s: %d bytes in %v, %v, %+v", when, size, took, err, n.status(context.Background()))
		return err
	}
	if err := ask("before"); err != nil {
		t.Fatal(err)
	}
	time.Sleep(3 * time.Second)
	if _, _, err := get(helper + "/cut"); err != nil {
		t.Fatal(err)
	}
	if err := ask("just cut"); err != nil {
		t.Error(err)
	}
	time.Sleep(20 * time.Second)
	if err := ask("cut for 20 s"); err != nil {
		t.Error(err)
	}
	n.wake()
	if err := ask("after waking"); err != nil {
		t.Error(err)
	}
	keys := n.keys
	n.stop()
	saved, _, _ := keys.next(0)
	n.start(dir, "tribune-essai", control, saved)
	defer n.stop()
	port, _ = n.open("nas", 9000, 28124)
	ask("started without internet")
	filepath.Walk(dir, func(f string, _ os.FileInfo, _ error) error {
		if b, _ := os.ReadFile(f); bytes.Contains(b, []byte("privkey:")) || bytes.Contains(b, []byte("PrivateNodeKey")) {
			t.Error("a key in a file: ", f)
		}
		return nil
	})
}

func TestNear(t *testing.T) {
	for text, want := range map[string]bool{"192.168.1.20": true, "10.0.0.4": true, "172.20.1.1": true, "fd12::1": true, "fe80::1": true,
		"::ffff:192.168.1.20": true, "82.64.1.1": false, "2a01:e0a::1": false, "100.64.0.1": false} {
		if isNear(netip.MustParseAddr(text)) != want {
			t.Error(text)
		}
	}
}

func TestNamesInPlainLetters(t *testing.T) {
	name := "Salon d'été 📺"
	text := Status{State: "Running", Machines: []Machine{{Name: name}}}.text()
	var back Status
	if err := json.Unmarshal([]byte(text), &back); err != nil || back.Machines[0].Name != name {
		t.Fatal(text, err)
	}
	for _, b := range []byte(text) {
		if b >= 0x80 {
			t.Fatal(text)
		}
	}
}

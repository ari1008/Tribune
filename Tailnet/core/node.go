// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

// Package main is Tribune's own Tailscale node: it runs inside the app, in user space, with no system VPN.
// Nothing goes through it except what the app sends to a "door", a port on this device's loopback that leads to
// one port of one machine of the person's private network.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf16"

	"tailscale.com/client/local"
	"tailscale.com/envknob"
	"tailscale.com/ipn"
	"tailscale.com/net/tsaddr"
	"tailscale.com/tsnet"
)

// Machine is one of the private network's, as the app shows it.
type Machine struct {
	Name    string `json:"name"`
	Address string `json:"address"`
	Online  bool   `json:"online"`
	// Direct is false while the traffic goes through one of Tailscale's relays, which are slow.
	Direct bool `json:"direct"`
}

// Status is what the app polls.
type Status struct {
	State    string    `json:"state"`
	SignIn   string    `json:"signIn,omitempty"`
	Address  string    `json:"address,omitempty"`
	Error    string    `json:"error,omitempty"`
	Machines []Machine `json:"machines"`
}

type door struct {
	target string
	port   int
	ln     net.Listener
	// home is true while the machine answers over the network this device is on, with nothing in between.
	home   bool
	looked time.Time
}

type node struct {
	mu     sync.Mutex
	server *tsnet.Server
	client *local.Client
	keys   *keep
	failed error
	doors  map[string]*door
	conns  map[net.Conn]struct{}
}

var theNode = &node{}

var errStopped = errors.New("not started")

// start returns at once; status says how far it is. A second call while it runs does nothing.
func (n *node) start(dir, name, control, saved string) error {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.server != nil {
		return nil
	}
	// Without this, the library sends its logs to Tailscale.
	envknob.SetNoLogsNoSupport()
	quiet := func(string, ...any) {}
	if control != "" {
		// Only a test network: what happens there may be read.
		if f, err := os.Create(filepath.Join(dir, "test.log")); err == nil {
			quiet = log.New(f, "", log.Ltime|log.Lmicroseconds).Printf
		}
	}
	keys := newKeep(saved)
	s := &tsnet.Server{Dir: dir, Hostname: name, ControlURL: control, Store: keys, UserLogf: quiet, Logf: quiet}
	n.server, n.keys, n.failed, n.client = s, keys, nil, nil
	n.doors, n.conns = map[string]*door{}, map[net.Conn]struct{}{}
	go func() {
		client, err := s.LocalClient()
		n.mu.Lock()
		defer n.mu.Unlock()
		if n.server != s {
			return
		}
		n.client, n.failed = client, err
	}()
	return nil
}

func (n *node) status(ctx context.Context) Status {
	n.mu.Lock()
	server, client, failed := n.server, n.client, n.failed
	n.mu.Unlock()
	out := Status{State: "Stopped", Machines: []Machine{}}
	switch {
	case server == nil:
		return out
	case failed != nil:
		out.State, out.Error = "Failed", failed.Error()
		return out
	case client == nil:
		out.State = "Starting"
		return out
	}
	st, err := client.Status(ctx)
	if err != nil {
		out.State, out.Error = "Failed", err.Error()
		return out
	}
	out.State = st.BackendState
	if st.BackendState != ipn.Running.String() {
		out.SignIn = st.AuthURL
	}
	if len(st.TailscaleIPs) > 0 {
		out.Address = st.TailscaleIPs[0].String()
	}
	for _, p := range st.Peer {
		if len(p.TailscaleIPs) == 0 {
			continue
		}
		name, _, _ := strings.Cut(p.DNSName, ".")
		if name == "" {
			name = p.HostName
		}
		// The app on another device: it serves nothing.
		if strings.HasPrefix(p.HostName, "tribune-") {
			continue
		}
		out.Machines = append(out.Machines, Machine{Name: name, Address: p.TailscaleIPs[0].String(), Online: p.Online, Direct: p.CurAddr != ""})
	}
	return out
}

// running waits for the node to be in the private network, as the app's first requests leave before it is. It gives up
// at once when only the person can help.
func (n *node) running(ctx context.Context) (*local.Client, error) {
	for {
		n.mu.Lock()
		server, client, failed := n.server, n.client, n.failed
		n.mu.Unlock()
		if server == nil {
			return nil, errStopped
		}
		if failed != nil {
			return nil, failed
		}
		if client != nil {
			st, err := client.StatusWithoutPeers(ctx)
			if err != nil {
				return nil, err
			}
			if st.BackendState == ipn.Running.String() {
				return client, nil
			}
			if st.AuthURL != "" || st.BackendState == ipn.NeedsMachineAuth.String() {
				return nil, errors.New("signed out")
			}
		}
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(50 * time.Millisecond):
		}
	}
}

// address is the private one behind a machine's name. Only a machine of the private network has one: a door must
// never lead anywhere else, whatever the app was told.
func (n *node) address(ctx context.Context, host string) (netip.Addr, error) {
	client, err := n.running(ctx)
	if err != nil {
		return netip.Addr{}, err
	}
	if ip, err := netip.ParseAddr(host); err == nil {
		if !tsaddr.IsTailscaleIP(ip) {
			return netip.Addr{}, errors.New("not an address of the private network")
		}
		return ip, nil
	}
	st, err := client.Status(ctx)
	if err != nil {
		return netip.Addr{}, err
	}
	host = strings.ToLower(strings.TrimSuffix(host, "."))
	for _, p := range st.Peer {
		full := strings.ToLower(strings.TrimSuffix(p.DNSName, "."))
		short, _, _ := strings.Cut(full, ".")
		if len(p.TailscaleIPs) > 0 && (host == full || host == short) {
			return p.TailscaleIPs[0], nil
		}
	}
	return netip.Addr{}, errors.New("no such machine")
}

// open gives the loopback port that leads to host:port, always the same one while the node runs. It is wanted if that
// one is free, so that an address the app kept from its last run still holds.
func (n *node) open(host string, port, wanted int) (int, error) {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.server == nil {
		return 0, errStopped
	}
	target := net.JoinHostPort(strings.ToLower(host), strconv.Itoa(port))
	if d := n.doors[target]; d != nil {
		return d.port, nil
	}
	ln, err := net.Listen("tcp4", net.JoinHostPort("127.0.0.1", strconv.Itoa(wanted)))
	if err != nil {
		ln, err = net.Listen("tcp4", "127.0.0.1:0")
	}
	if err != nil {
		return 0, err
	}
	d := &door{target: target, port: ln.Addr().(*net.TCPAddr).Port, ln: ln}
	n.doors[target] = d
	go n.serve(n.server, d, ln)
	return d.port, nil
}

func (n *node) serve(s *tsnet.Server, d *door, ln net.Listener) {
	for {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		go n.carry(s, d, c)
	}
}

func (n *node) keep(c net.Conn) bool {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.conns == nil {
		return false
	}
	n.conns[c] = struct{}{}
	return true
}

func (n *node) drop(c net.Conn) {
	n.mu.Lock()
	delete(n.conns, c)
	n.mu.Unlock()
	c.Close()
}

// look finds out by which way the machine answers. The first packets go through a relay until the direct way is found.
func (n *node) look(s *tsnet.Server, d *door, ip netip.Addr) {
	n.mu.Lock()
	client := n.client
	if n.server != s || client == nil || time.Since(d.looked) < 10*time.Second {
		n.mu.Unlock()
		return
	}
	d.looked = time.Now()
	n.mu.Unlock()
	for range 10 {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		st, err := client.Status(ctx)
		cancel()
		if err != nil {
			return
		}
		for _, p := range st.Peer {
			if p.CurAddr == "" || !slices.Contains(p.TailscaleIPs, ip) {
				continue
			}
			way, err := netip.ParseAddrPort(p.CurAddr)
			n.mu.Lock()
			d.home = err == nil && isNear(way.Addr())
			n.mu.Unlock()
			return
		}
		time.Sleep(500 * time.Millisecond)
	}
	n.mu.Lock()
	d.home = false
	n.mu.Unlock()
}

func isNear(ip netip.Addr) bool {
	ip = ip.Unmap()
	return ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsLoopback()
}

// isHome says whether the machine behind a door was last reached over the home network.
func (n *node) isHome(port int) bool {
	n.mu.Lock()
	defer n.mu.Unlock()
	for _, d := range n.doors {
		if d.port == port {
			return d.home
		}
	}
	return false
}

func (n *node) carry(s *tsnet.Server, d *door, near net.Conn) {
	if !n.keep(near) {
		near.Close()
		return
	}
	defer n.drop(near)
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	host, port, _ := net.SplitHostPort(d.target)
	ip, err := n.address(ctx, host)
	if err != nil {
		return
	}
	far, err := s.Dial(ctx, "tcp", net.JoinHostPort(ip.String(), port))
	if err != nil {
		return
	}
	if !n.keep(far) {
		far.Close()
		return
	}
	defer n.drop(far)
	go n.look(s, d, ip)
	done := make(chan struct{}, 2)
	pipe := func(to, from net.Conn) {
		io.CopyBuffer(struct{ io.Writer }{to}, struct{ io.Reader }{from}, make([]byte, 128<<10))
		// One side has said all it had to: the other may still be answering.
		if half, ok := to.(interface{ CloseWrite() error }); ok {
			half.CloseWrite()
		} else {
			to.Close()
		}
		done <- struct{}{}
	}
	go pipe(far, near)
	go pipe(near, far)
	<-done
	<-done
}

// wake puts things right after the system froze the app or the network changed: iOS takes the listening ports of a
// frozen app away, and the old path to the other machines may be gone.
func (n *node) wake() {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.server == nil {
		return
	}
	for _, d := range n.doors {
		// Maybe on another network by now.
		d.home, d.looked = false, time.Time{}
		d.ln.Close()
		ln, err := net.Listen("tcp4", net.JoinHostPort("127.0.0.1", strconv.Itoa(d.port)))
		if err != nil {
			// The port is taken: the next open gives another one.
			delete(n.doors, d.target)
			continue
		}
		d.ln = ln
		go n.serve(n.server, d, ln)
	}
	if n.client != nil {
		sys := n.server.Sys()
		if m, ok := sys.NetMon.GetOK(); ok {
			m.InjectEvent()
		}
		if c, ok := sys.MagicSock.GetOK(); ok {
			go c.Rebind()
		}
	}
}

func (n *node) stop() {
	n.mu.Lock()
	s, keys, doors, conns := n.server, n.keys, n.doors, n.conns
	n.server, n.client, n.keys, n.doors, n.conns, n.failed = nil, nil, nil, nil, nil, nil
	n.mu.Unlock()
	for _, d := range doors {
		d.ln.Close()
	}
	for c := range conns {
		c.Close()
	}
	if s != nil {
		s.Close()
		keys.close()
	}
}

// signOut makes the private network forget this device.
func (n *node) signOut(ctx context.Context) error {
	n.mu.Lock()
	client := n.client
	n.mu.Unlock()
	if client == nil {
		return errStopped
	}
	err := client.Logout(ctx)
	n.stop()
	return err
}

func (s Status) text() string {
	b, _ := json.Marshal(s)
	// Plain letters only: Java reads other bytes its own way, and a machine may bear any name.
	var out strings.Builder
	for _, r := range string(b) {
		if r < 0x80 {
			out.WriteRune(r)
			continue
		}
		for _, u := range utf16.Encode([]rune{r}) {
			fmt.Fprintf(&out, "\\u%04x", u)
		}
	}
	return out.String()
}

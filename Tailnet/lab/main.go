// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

// A private network for tests, all on this machine and with no account: a control server, a relay and one machine,
// "nas". Whatever reaches nas:<port> over the private network is answered by 127.0.0.1:<port> here, except port 9000,
// which sends as many zeros as asked: /zeros?mb=500.
//
//	go run . -sign-in    a new device waits until its sign-in page is opened, or GET /approve?url= on the helper port
//	GET /cut on the helper port    the internet is down: no control server and no relay any more
package main

import (
	"context"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"tailscale.com/envknob"
	"tailscale.com/tailcfg"
	"tailscale.com/tailcfg/nodecap"
	"tailscale.com/tsnet"
	"tailscale.com/tstest/integration"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/logger"
)

type bench struct{ testing.TB }

// What stops the relay.
var cleanups []func()

// cuttable is a listener whose connections can all be cut, and no other taken, as when the internet is down.
type cuttable struct {
	net.Listener
	mu    sync.Mutex
	conns []net.Conn
	isCut bool
}

func (c *cuttable) Accept() (net.Conn, error) {
	for {
		conn, err := c.Listener.Accept()
		if err != nil {
			return nil, err
		}
		c.mu.Lock()
		if !c.isCut {
			c.conns = append(c.conns, conn)
			c.mu.Unlock()
			return conn, nil
		}
		c.mu.Unlock()
		conn.Close()
	}
}

func (c *cuttable) cut() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.isCut = true
	for _, conn := range c.conns {
		conn.Close()
	}
}

func (bench) Helper()                   {}
func (bench) Logf(string, ...any)       {}
func (bench) Cleanup(f func())          { cleanups = append(cleanups, f) }
func (bench) Fatal(a ...any)            { log.Fatal(a...) }
func (bench) Fatalf(f string, a ...any) { log.Fatalf(f, a...) }

func main() {
	signIn := flag.Bool("sign-in", false, "a new device must be approved")
	ports := flag.String("ports", "32400", "ports of nas, answered by the same ports here")
	base := flag.Int("base", 8300, "control server here, helper on the next port")
	relayOnly := flag.Bool("relay-only", false, "no direct path")
	forget := flag.Bool("forget", false, "devices do not keep the list of machines, as a network may ask")
	flag.Parse()
	envknob.SetNoLogsNoSupport()
	if *relayOnly {
		envknob.Setenv("TS_DEBUG_ALWAYS_USE_DERP", "true")
	}

	control := &testcontrol.Server{
		Logf: logger.Discard, DERPMap: integration.RunDERPAndSTUN(bench{}, logger.Discard, "127.0.0.1"),
		MagicDNSDomain: "essai.ts.net", AllNodesSameUser: true, AllOnline: true,
		DNSConfig: &tailcfg.DNSConfig{Proxied: true},
	}
	if !*forget {
		// As Tailscale's own control server does since October 2026.
		control.DefaultNodeCapabilities = &tailcfg.NodeCapMap{nodecap.CacheNetworkMaps: nil}
	}
	listener, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", *base))
	if err != nil {
		log.Fatal(err)
	}
	front := &cuttable{Listener: listener}
	control.HTTPTestServer = httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// The sign-in page: opening it is enough.
		if strings.HasPrefix(r.URL.Path, "/auth/") {
			fmt.Fprintln(w, "Signed in:", control.CompleteAuth(control.HTTPTestServer.URL+r.URL.Path))
			return
		}
		// The control server gives up on a page it does not know, such as a browser's icon.
		if strings.HasPrefix(r.URL.Path, "/favicon") || strings.HasPrefix(r.URL.Path, "/apple-touch") {
			http.NotFound(w, r)
			return
		}
		control.ServeHTTP(w, r)
	}))
	control.HTTPTestServer.Listener.Close()
	control.HTTPTestServer.Listener = front
	control.HTTPTestServer.Start()

	dir, err := os.MkdirTemp("", "nas")
	if err != nil {
		log.Fatal(err)
	}
	defer os.RemoveAll(dir)
	nas := &tsnet.Server{Dir: dir, Hostname: "nas", ControlURL: control.HTTPTestServer.URL, Logf: logger.Discard, UserLogf: logger.Discard}
	if err := nas.Start(); err != nil {
		log.Fatal(err)
	}
	client, err := nas.LocalClient()
	if err != nil {
		log.Fatal(err)
	}
	for {
		st, err := client.StatusWithoutPeers(context.Background())
		if err == nil && st.BackendState == "Running" {
			fmt.Println("nas is", st.TailscaleIPs[0])
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	// Set after nas came in, so that only the app is asked.
	control.RequireAuth = *signIn

	var mu sync.Mutex
	var last string
	helper := http.NewServeMux()
	helper.HandleFunc("/approve", func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		last = r.FormValue("url")
		fmt.Fprintln(w, control.CompleteAuth(last))
	})
	helper.HandleFunc("/expire", func(w http.ResponseWriter, r *http.Request) {
		control.SetExpireAllNodes(r.FormValue("on") == "1")
	})
	// For good: the control server and the relay are gone, the machines are still on the same network.
	helper.HandleFunc("/cut", func(w http.ResponseWriter, r *http.Request) {
		front.cut()
		for _, f := range cleanups {
			f()
		}
		cleanups = nil
	})
	go func() { log.Fatal(http.ListenAndServe(fmt.Sprintf("127.0.0.1:%d", *base+1), helper)) }()

	zeros, err := nas.Listen("tcp", ":9000")
	if err != nil {
		log.Fatal(err)
	}
	go http.Serve(zeros, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mb, _ := strconv.ParseInt(r.FormValue("mb"), 10, 64)
		w.Header().Set("Content-Length", strconv.FormatInt(mb<<20, 10))
		block := make([]byte, 1<<20)
		for range mb {
			if _, err := w.Write(block); err != nil {
				return
			}
		}
	}))
	for _, port := range strings.Split(*ports, ",") {
		ln, err := nas.Listen("tcp", ":"+port)
		if err != nil {
			log.Fatal(err)
		}
		go func() {
			for {
				in, err := ln.Accept()
				if err != nil {
					return
				}
				go func() {
					defer in.Close()
					out, err := net.Dial("tcp", "127.0.0.1:"+port)
					if err != nil {
						return
					}
					defer out.Close()
					go func() { io.Copy(out, in); out.(*net.TCPConn).CloseWrite() }()
					io.Copy(in, out)
				}()
			}
		}()
	}
	fmt.Println("control", control.HTTPTestServer.URL)
	select {}
}

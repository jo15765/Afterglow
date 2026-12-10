// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package main

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strings"
	"testing"
	"time"

	"golang.org/x/crypto/curve25519"
	"golang.org/x/net/dns/dnsmessage"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/conn/bindtest"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

func keyPair(t *testing.T) (priv, pub []byte) {
	t.Helper()
	priv = make([]byte, 32)
	if _, err := rand.Read(priv); err != nil {
		t.Fatal(err)
	}
	priv[0] &= 248
	priv[31] = (priv[31] & 127) | 64
	pub, err := curve25519.X25519(priv, curve25519.Basepoint)
	if err != nil {
		t.Fatal(err)
	}
	return priv, pub
}

var b64 = base64.StdEncoding.EncodeToString

// bigBody is served by the server peer: the relay must carry it intact.
var bigBody = func() []byte {
	b := make([]byte, 5<<20)
	_, _ = rand.Read(b)
	return b
}()

// serveDNS answers *.wg.test with 10.13.13.1, anything else NXDOMAIN.
func serveDNS(pc net.PacketConn) {
	buf := make([]byte, 1500)
	for {
		n, from, err := pc.ReadFrom(buf)
		if err != nil {
			return
		}
		var p dnsmessage.Parser
		h, err := p.Start(buf[:n])
		if err != nil {
			continue
		}
		q, err := p.Question()
		if err != nil {
			continue
		}
		known := strings.HasSuffix(strings.ToLower(q.Name.String()), ".wg.test.")
		rh := dnsmessage.Header{ID: h.ID, Response: true, Authoritative: true}
		if !known {
			rh.RCode = dnsmessage.RCodeNameError
		}
		b := dnsmessage.NewBuilder(nil, rh)
		b.EnableCompression()
		_ = b.StartQuestions()
		_ = b.Question(q)
		_ = b.StartAnswers()
		if known && q.Type == dnsmessage.TypeA {
			_ = b.AResource(dnsmessage.ResourceHeader{Name: q.Name, Class: dnsmessage.ClassINET, TTL: 60},
				dnsmessage.AResource{A: [4]byte{10, 13, 13, 1}})
		}
		out, err := b.Finish()
		if err == nil {
			_, _ = pc.WriteTo(out, from)
		}
	}
}

// serverPeer is the far end: reachable only through the tunnel, at 10.13.13.1.
func serverPeer(t *testing.T, bind conn.Bind, priv, clientPub []byte) {
	t.Helper()
	tunDev, tnet, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.13.13.1")}, nil, 1420)
	if err != nil {
		t.Fatal(err)
	}
	dev := device.NewDevice(tunDev, bind, device.NewLogger(device.LogLevelSilent, ""))
	if err := dev.IpcSet(fmt.Sprintf("private_key=%s\npublic_key=%s\nallowed_ip=10.13.13.2/32\n",
		hex.EncodeToString(priv), hex.EncodeToString(clientPub))); err != nil {
		t.Fatal(err)
	}
	if err := dev.Up(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(dev.Close)
	ln, err := tnet.ListenTCP(&net.TCPAddr{Port: 80})
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/hello", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "through the tunnel to %s", r.Host)
	})
	mux.HandleFunc("/big", func(w http.ResponseWriter, r *http.Request) {
		http.ServeContent(w, r, "big.ts", time.Time{}, bytes.NewReader(bigBody))
	})
	go http.Serve(ln, mux)
	pc, err := tnet.ListenUDP(&net.UDPAddr{Port: 53})
	if err != nil {
		t.Fatal(err)
	}
	go serveDNS(pc)
}

func pair(t *testing.T, mutate func(*tunnelConfig)) *engine {
	t.Helper()
	binds := bindtest.NewChannelBinds()
	serverPriv, serverPub := keyPair(t)
	clientPriv, clientPub := keyPair(t)
	serverPeer(t, binds[1], serverPriv, clientPub)
	c := tunnelConfig{
		PrivateKey: b64(clientPriv),
		Addresses:  []string{"10.13.13.2/32"},
		DNS:        []string{"10.13.13.1"},
		Peers: []peerConfig{{
			PublicKey:  b64(serverPub),
			Endpoint:   "127.0.0.1:1", // bindtest: the other bind
			AllowedIPs: []string{"10.13.13.0/24"},
		}},
	}
	if mutate != nil {
		mutate(&c)
	}
	e, err := startWith(c, binds[0])
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(e.dev.Close)
	return e
}

func TestUAPI(t *testing.T) {
	priv := b64(bytes.Repeat([]byte{1}, 32))
	pub := b64(bytes.Repeat([]byte{2}, 32))
	c := tunnelConfig{
		PrivateKey: priv,
		Peers: []peerConfig{{
			PublicKey:  pub,
			Endpoint:   "203.0.113.5:51820",
			AllowedIPs: []string{"0.0.0.0/0", "10.1.2.3", " ::/0 "},
		}},
	}
	got, err := c.uapi()
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{
		"private_key=" + strings.Repeat("01", 32),
		"public_key=" + strings.Repeat("02", 32),
		"endpoint=203.0.113.5:51820",
		"persistent_keepalive_interval=25",
		"allowed_ip=0.0.0.0/0",
		"allowed_ip=10.1.2.3/32",
		"allowed_ip=::/0",
	} {
		if !strings.Contains(got, want+"\n") {
			t.Errorf("missing %q in\n%s", want, got)
		}
	}
	if strings.Contains(got, "preshared_key") {
		t.Error("no preshared key was given")
	}

	bad := c
	bad.PrivateKey = "not a key"
	if _, err := bad.uapi(); err == nil {
		t.Error("a bad private key must fail")
	}
	named := c
	named.Peers = []peerConfig{{PublicKey: pub, Endpoint: "vpn.example.com:51820"}}
	if _, err := named.uapi(); err == nil {
		t.Error("the app sends the endpoint as an address")
	}
	none := c
	none.Peers = nil
	if _, err := none.uapi(); err == nil {
		t.Error("no peer must fail")
	}
}

func TestDNSServers(t *testing.T) {
	full := tunnelConfig{Peers: []peerConfig{{AllowedIPs: []string{"0.0.0.0/0"}}}}
	if got := full.dnsServers(); len(got) != 2 || got[0].String() != "1.1.1.1" {
		t.Errorf("full tunnel without DNS: %v", got)
	}
	split := tunnelConfig{Peers: []peerConfig{{AllowedIPs: []string{"192.168.1.0/24"}}}}
	if got := split.dnsServers(); len(got) != 0 {
		t.Errorf("split tunnel without DNS: %v", got)
	}
	own := tunnelConfig{DNS: []string{"10.2.0.1"}, Peers: full.Peers}
	if got := own.dnsServers(); len(got) != 1 || got[0].String() != "10.2.0.1" {
		t.Errorf("the config's DNS: %v", got)
	}
}

func get(t *testing.T, port int, host, path string) *http.Response {
	t.Helper()
	req, _ := http.NewRequest("GET", fmt.Sprintf("http://127.0.0.1:%d%s", port, path), nil)
	req.Host = host
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	return res
}

func TestRelayThroughTheTunnel(t *testing.T) {
	e := pair(t, nil)
	port, err := e.forward("tv.wg.test", 80)
	if err != nil {
		t.Fatal(err)
	}
	again, _ := e.forward("tv.wg.test", 80)
	if again != port {
		t.Error("one relay port per host and port")
	}
	res := get(t, port, "tv.wg.test", "/hello")
	body, _ := io.ReadAll(res.Body)
	res.Body.Close()
	if string(body) != "through the tunnel to tv.wg.test" {
		t.Fatalf("got %q", body)
	}
	// A movie: intact, and a range request too.
	res = get(t, port, "tv.wg.test", "/big")
	h := sha256.New()
	n, _ := io.Copy(h, res.Body)
	res.Body.Close()
	want := sha256.Sum256(bigBody)
	if n != int64(len(bigBody)) || !bytes.Equal(h.Sum(nil), want[:]) {
		t.Fatalf("big body: %d bytes, hash differs %v", n, !bytes.Equal(h.Sum(nil), want[:]))
	}
	req, _ := http.NewRequest("GET", fmt.Sprintf("http://127.0.0.1:%d/big", port), nil)
	req.Host = "tv.wg.test"
	req.Header.Set("Range", "bytes=1000-1999")
	res, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	part, _ := io.ReadAll(res.Body)
	res.Body.Close()
	if res.StatusCode != http.StatusPartialContent || !bytes.Equal(part, bigBody[1000:2000]) {
		t.Fatalf("range: %d, %d bytes", res.StatusCode, len(part))
	}
	if s := e.status(); s.Handshake == 0 || s.RX == 0 || s.Forwards != 1 {
		t.Errorf("status %+v", s)
	}
}

func TestControlAPI(t *testing.T) {
	e := pair(t, nil)
	srv := httptest.NewServer(e.handler())
	defer srv.Close()
	call := func(path, token string) (int, map[string]any) {
		req, _ := http.NewRequest("GET", srv.URL+path, nil)
		if token != "" {
			req.Header.Set("X-VesperTV-Token", token)
		}
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		var out map[string]any
		_ = json.NewDecoder(res.Body).Decode(&out)
		return res.StatusCode, out
	}
	if code, _ := call("/forward?host=tv.wg.test&port=80", ""); code != http.StatusForbidden {
		t.Errorf("no token: %d", code)
	}
	if code, _ := call("/forward?host=tv.wg.test&port=80", "wrong"); code != http.StatusForbidden {
		t.Errorf("wrong token: %d", code)
	}
	code, out := call("/forward?host=TV.wg.test&port=80", e.token)
	if code != 200 || out["port"] == nil {
		t.Fatalf("forward: %d %v", code, out)
	}
	if code, out := call("/check?host=tv.wg.test&port=80", e.token); code != 200 || out["ok"] != true {
		t.Errorf("check: %d %v", code, out)
	}
	if _, out := call("/check?host=nowhere.example&port=80", e.token); out["ok"] != false {
		t.Errorf("a name the tunnel's DNS doesn't know: %v", out)
	}
	if _, out := call("/status", e.token); out["handshake"].(float64) <= 0 {
		t.Errorf("status: %v", out)
	}
	if code, _ := call("/forward?host=&port=80", e.token); code != http.StatusBadRequest {
		t.Errorf("no host: %d", code)
	}
}

func TestNoDNSAsksTheApp(t *testing.T) {
	e := pair(t, func(c *tunnelConfig) { c.DNS = nil })
	if _, err := e.forward("tv.wg.test", 80); err != errNoDNS {
		t.Fatalf("a name without the tunnel's DNS: %v", err)
	}
	port, err := e.forward("10.13.13.1", 80)
	if err != nil {
		t.Fatal(err)
	}
	res := get(t, port, "tv.wg.test", "/hello")
	body, _ := io.ReadAll(res.Body)
	res.Body.Close()
	if !strings.HasPrefix(string(body), "through the tunnel") {
		t.Fatalf("got %q", body)
	}
}

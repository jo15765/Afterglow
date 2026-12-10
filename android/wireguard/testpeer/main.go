// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Command testpeer is a WireGuard server for trying VesperTV's tunnel without a
// VPN account (never shipped). It serves a tiny IPTV setup reachable only
// through the tunnel, so a channel that plays went through it:
//
//	GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -o testpeer ./testpeer
//	adb push testpeer test.ts /data/local/tmp/wgpeer/
//	adb shell /data/local/tmp/wgpeer/testpeer -dir /data/local/tmp/wgpeer
//
// Run on the device itself (an emulator): the app reaches it at 127.0.0.1, and
// no computer firewall is involved. It writes client.conf (and serves it,
// outside the tunnel, at http://127.0.0.1:8099/client.conf: type that link in
// Settings > WireGuard). Inside the tunnel, at 10.13.13.1 (names *.wg.test
// answered by its own DNS):
//
//	http://tv.wg.test/playlist.m3u   two channels (by name, by address)
//	http://tv.wg.test/live/test.ts   -file sent in a loop at its own pace
//	http://tv.wg.test/movie/test.ts  -file with byte ranges
//	http://tv.wg.test/xmltv.xml      a guide for both channels
package main

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"time"

	"golang.org/x/crypto/curve25519"
	"golang.org/x/net/dns/dnsmessage"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

type keys struct {
	Server string `json:"server"`
	Client string `json:"client"`
}

func newKey() []byte {
	k := make([]byte, 32)
	if _, err := rand.Read(k); err != nil {
		log.Fatal(err)
	}
	k[0] &= 248
	k[31] = (k[31] & 127) | 64
	return k
}

func public(priv []byte) []byte {
	pub, err := curve25519.X25519(priv, curve25519.Basepoint)
	if err != nil {
		log.Fatal(err)
	}
	return pub
}

func loadKeys(dir string) (server, client []byte) {
	path := filepath.Join(dir, "keys.json")
	var k keys
	if b, err := os.ReadFile(path); err == nil && json.Unmarshal(b, &k) == nil {
		s, err1 := base64.StdEncoding.DecodeString(k.Server)
		c, err2 := base64.StdEncoding.DecodeString(k.Client)
		if err1 == nil && err2 == nil && len(s) == 32 && len(c) == 32 {
			return s, c
		}
	}
	server, client = newKey(), newKey()
	k = keys{base64.StdEncoding.EncodeToString(server), base64.StdEncoding.EncodeToString(client)}
	b, _ := json.Marshal(k)
	if err := os.WriteFile(path, b, 0o600); err != nil {
		log.Fatal(err)
	}
	return server, client
}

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
		log.Printf("dns %s (%v)", q.Name, known)
	}
}

func main() {
	dir := flag.String("dir", ".", "folder with test.ts; keys.json and client.conf go here")
	port := flag.Int("listen", 51820, "UDP port")
	file := flag.String("file", "test.ts", "the stream (in -dir)")
	seconds := flag.Float64("seconds", 120, "how long -file plays (paces the live channel)")
	flag.Parse()
	log.SetFlags(log.Ltime)

	serverPriv, clientPriv := loadKeys(*dir)
	conf := fmt.Sprintf(`[Interface]
PrivateKey = %s
Address = 10.13.13.2/32
DNS = 10.13.13.1

[Peer]
PublicKey = %s
AllowedIPs = 10.13.13.0/24
Endpoint = 127.0.0.1:%d
PersistentKeepalive = 25
`, base64.StdEncoding.EncodeToString(clientPriv), base64.StdEncoding.EncodeToString(public(serverPriv)), *port)
	if err := os.WriteFile(filepath.Join(*dir, "client.conf"), []byte(conf), 0o600); err != nil {
		log.Fatal(err)
	}
	fmt.Print(conf)

	tunDev, tnet, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.13.13.1")}, nil, 1420)
	if err != nil {
		log.Fatal(err)
	}
	dev := device.NewDevice(tunDev, conn.NewDefaultBind(), device.NewLogger(device.LogLevelError, "wg: "))
	if err := dev.IpcSet(fmt.Sprintf("private_key=%s\nlisten_port=%d\npublic_key=%s\nallowed_ip=10.13.13.2/32\n",
		hex.EncodeToString(serverPriv), *port, hex.EncodeToString(public(clientPriv)))); err != nil {
		log.Fatal(err)
	}
	if err := dev.Up(); err != nil {
		log.Fatal(err)
	}

	stream := filepath.Join(*dir, *file)
	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintln(w, "VesperTV WireGuard test peer: you came through the tunnel.")
	})
	mux.HandleFunc("/playlist.m3u", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "audio/x-mpegurl")
		fmt.Fprint(w, `#EXTM3U url-tvg="http://tv.wg.test/xmltv.xml"
#EXTINF:-1 tvg-id="tunnel.name" tvg-name="Tunnel Test" group-title="WireGuard test",Tunnel Test (by name)
http://tv.wg.test/live/test.ts
#EXTINF:-1 tvg-id="tunnel.ip" tvg-name="Tunnel Test IP" group-title="WireGuard test",Tunnel Test (by address)
http://10.13.13.1/live/test.ts
`)
	})
	mux.HandleFunc("/xmltv.xml", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/xml")
		start := time.Now().Truncate(time.Hour).Add(-time.Hour)
		fmt.Fprint(w, `<?xml version="1.0" encoding="UTF-8"?><tv>`)
		for _, id := range []string{"tunnel.name", "tunnel.ip"} {
			fmt.Fprintf(w, `<channel id="%s"><display-name>%s</display-name></channel>`, id, id)
		}
		for i := 0; i < 8; i++ {
			a := start.Add(time.Duration(i) * time.Hour).UTC().Format("20060102150405 -0700")
			b := start.Add(time.Duration(i+1) * time.Hour).UTC().Format("20060102150405 -0700")
			for _, id := range []string{"tunnel.name", "tunnel.ip"} {
				fmt.Fprintf(w, `<programme start="%s" stop="%s" channel="%s"><title>Through the tunnel, hour %d</title></programme>`, a, b, id, i+1)
			}
		}
		fmt.Fprint(w, `</tv>`)
	})
	mux.HandleFunc("/movie/", func(w http.ResponseWriter, r *http.Request) {
		http.ServeFile(w, r, stream)
	})
	mux.HandleFunc("/live/", func(w http.ResponseWriter, r *http.Request) {
		info, err := os.Stat(stream)
		if err != nil {
			http.Error(w, "no test.ts", http.StatusNotFound)
			return
		}
		rate := float64(info.Size()) / *seconds // bytes per second
		w.Header().Set("Content-Type", "video/mp2t")
		flusher, _ := w.(http.Flusher)
		chunk := make([]byte, 188*70)
		t0 := time.Now()
		var sent float64
		for {
			f, err := os.Open(stream)
			if err != nil {
				return
			}
			for {
				n, err := io.ReadFull(f, chunk)
				if n > 0 {
					if _, werr := w.Write(chunk[:n]); werr != nil {
						f.Close()
						log.Printf("live: viewer left after %.0f s", time.Since(t0).Seconds())
						return
					}
					if flusher != nil {
						flusher.Flush()
					}
					sent += float64(n)
					// A little ahead of real time, like a server's own buffer.
					ahead := time.Duration(sent/rate*float64(time.Second)) - time.Since(t0) - 3*time.Second
					if ahead > 0 {
						time.Sleep(ahead)
					}
				}
				if err != nil {
					break
				}
			}
			f.Close()
		}
	})
	logged := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		log.Printf("http %s %s%s (from %s)", r.Method, r.Host, r.URL.Path, r.RemoteAddr)
		mux.ServeHTTP(w, r)
	})
	ln, err := tnet.ListenTCP(&net.TCPAddr{Port: 80})
	if err != nil {
		log.Fatal(err)
	}
	go http.Serve(ln, logged)
	pc, err := tnet.ListenUDP(&net.UDPAddr{Port: 53})
	if err != nil {
		log.Fatal(err)
	}
	go serveDNS(pc)
	// Outside the tunnel, only the client file (for typing its link in the app).
	go func() {
		err := http.ListenAndServe("127.0.0.1:8099", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Path != "/client.conf" {
				http.NotFound(w, r)
				return
			}
			log.Printf("client.conf fetched")
			w.Write([]byte(conf))
		}))
		log.Fatal(err)
	}()
	log.Printf("test peer on UDP %d; tunnel side 10.13.13.1", *port)
	select {}
}

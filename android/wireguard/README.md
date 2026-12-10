# WireGuard engine (WireGuard per playlist)

VesperTV's own Go program for **Settings > Playlists & sources > WireGuard** (owner, 2026-12-04: "Wired guard. Per
playlist. Your recommended. Import on each device. Leave it out."). One WireGuard tunnel per process, in user space:
[wireguard-go](https://git.zx2c4.com/wireguard-go) (MIT) and its gVisor network stack (Apache-2.0), so Android asks for
no VPN permission and nothing else on the device goes through the tunnel. Only the connections of the playlists the
viewer points at it do.

- `main.go`: the engine. Protocol 1: the tunnel as one JSON line on stdin (`lib/services/playlist_wireguard.dart`
  `WgQuickConfig.engineJson`: keys in base64, endpoints already looked up by the app); `READY <control port> <token> 1`
  or `ERROR <reason>` on stdout; stdin held open = the tunnel stays (EOF, even the app being killed, ends it). Control
  API on 127.0.0.1 with header `X-VesperTV-Token`: `GET /forward?host=&port=` (a local relay port for that host, names
  found by the tunnel's DNS; `{"error":"no_dns"}` when the tunnel has none, the app looks the name up),
  `GET /check?host=&port=` (opens it once), `GET /status` (last handshake, bytes). Logs on stderr, never a host name
  or a key. A keepalive (25 s when the file has none) is set after the device is up, so the handshake starts at once.
- `engine_test.go`: two devices paired in memory (`conn/bindtest`), a server peer with HTTP + DNS only inside the
  tunnel; relays (5 MB intact, ranges), the control API's token, no-DNS tunnels. `go test .`
- `testpeer/`: a WireGuard server for trying the app without a VPN account (never shipped): see its header. Built for
  linux/amd64 and run inside the Android emulator, it serves a playlist, a guide and a stream only through the tunnel,
  and its client file at `http://127.0.0.1:8099/client.conf` (outside the tunnel) to type in Settings > WireGuard.
- `assets/wireguard-licenses/`: the licenses of everything linked into the engine (wireguard-go, gVisor, btree,
  golang.org/x, Go), packaged in the APK under `assets/wireguard-licenses/`. Update them with `go.mod`.

**Build:** the app's `buildWireGuardEngine` Gradle task (android/app/build.gradle.kts) builds `libvesper_wg.so` for
arm64-v8a (pure Go), armeabi-v7a and x86_64 (Go's Android ports for those link with the NDK's clang: the NDK Flutter
uses) into `build/generated/wireguard/jniLibs`. Go comes from `local.properties` `go.dir`, `GOROOT`, `C:/src/go` or
PATH; without Go the APK has no engine and Settings says WireGuard isn't in that build. `-PwireguardAbis=` picks ABIs
(about 10 MB each). The file is an executable named `lib*.so` only so the installer puts it in the executable native
library folder (`useLegacyPackaging`, like the usenet engine); `WireGuardEngine.kt` starts it, it is never loaded.

**The app's side:** `WireGuardEngine.kt` (channel `vespertv/wireguard`), Dart `PlaylistWireGuard` +
`PlaylistDns.connect` (a tunneled playlist's hosts through relay ports; TLS still checked against the host name), the
player's `StreamTunnel.java` (header `X-VesperTV-Tunnel`: OkHttp whose sockets connect to relay ports, names kept as
names). Details: dev-notes/features.md "WireGuard per playlist".

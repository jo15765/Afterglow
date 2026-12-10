# Usenet engine (Media Hub usenet streams)

VesperTV plays Stremio usenet streams (`nzbUrl` + `servers`, e.g. AIOStreams' "Stremio NNTP") with the
**Nuvio usenet engine** by the Nuvio team: https://github.com/NuvioMedia/nuvio-usenet-engine (GPL-3.0, like
VesperTV). It turns an NZB and the viewer's usenet servers into a seekable HTTP stream on 127.0.0.1.

- `manifest.json`: the pinned engine release (copied from NuvioTV's `native/usenet/prebuilt/manifest.json`):
  download URL and the SHA-256 of each Android executable.
- `engine-source.json`: the engine source commit those executables were built from (GPL source offer: that
  commit of the repository above).
- `assets/usenet-licenses/`: the engine's license and NOTICE files and its dependencies' licenses, packaged in
  the APK under `assets/usenet-licenses/`.
- `prebuilt/<abi>/libnuvio_usenet.so`: downloaded by the `fetchUsenetEngine` Gradle task on the first build and
  checked against `manifest.json` (git-ignored). Only `arm64-v8a` and `armeabi-v7a` are packaged (boxes and
  phones); x86 devices have no engine and the app says "Usenet only".

The file is a Go PIE executable named `lib*.so` only so Android's installer puts it in the executable native
library folder (`useLegacyPackaging`, `extractNativeLibs`); `UsenetEngine.kt` starts it, it is never loaded as a
library. To update: copy a newer `prebuilt/manifest.json` + `engine-source.json` + the license folder from
NuvioTV's `native/usenet`, delete `prebuilt/`, build. Details: `dev-notes/usenet.md`.

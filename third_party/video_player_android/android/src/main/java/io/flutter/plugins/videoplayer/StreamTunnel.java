// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).

package io.flutter.plugins.videoplayer;

import android.util.Log;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.OptIn;
import androidx.annotation.VisibleForTesting;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.okhttp.OkHttpDataSource;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Proxy;
import java.net.Socket;
import java.net.SocketAddress;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import javax.net.SocketFactory;
import okhttp3.Dns;
import okhttp3.OkHttpClient;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * VesperTV patch: WireGuard per playlist (owner, 2026-12-04: "Wired guard. Per playlist."). A
 * playlist's streams go through its tunnel: VesperTV's engine (android/wireguard, started by the
 * app's WireGuardEngine.kt) relays each connection to its host from a port on 127.0.0.1. Dart puts
 * the reserved header {@link #HEADER} ({@code <control port> <token>}) on the stream; it is taken out
 * before any request.
 *
 * <p>The stream then plays on OkHttp whose sockets ask the engine for their host's relay port and
 * connect there, so redirects, segments on other hosts, read-ahead connections and DRM licences go
 * the same way. Host names stay names: the engine finds them with the tunnel's DNS. Never a direct
 * connection: a tunnel that doesn't answer fails the stream ({@code 0} = Dart knows it is down).
 */
@OptIn(markerClass = UnstableApi.class)
final class StreamTunnel {
  static final String HEADER = "X-VesperTV-Tunnel";
  private static final String TAG = "StreamTunnel";

  final int control;
  final String token;

  private StreamTunnel(int control, String token) {
    this.control = control;
    this.token = token;
  }

  /** Removes {@link #HEADER} from {@code headers} (any case) and reads it; null without one. */
  @Nullable
  static StreamTunnel take(@NonNull Map<String, String> headers) {
    String raw = null;
    for (String name : new ArrayList<>(headers.keySet())) {
      if (name.equalsIgnoreCase(HEADER)) raw = headers.remove(name);
    }
    if (raw == null) return null;
    String[] parts = raw.trim().split("\\s+");
    int control = 0;
    try {
      control = Integer.parseInt(parts[0]);
    } catch (NumberFormatException e) {
      // Not a port: the tunnel is down, every connection fails (never direct).
    }
    return new StreamTunnel(control, parts.length > 1 ? parts[1] : "");
  }

  /** The stream's data source: OkHttp through the tunnel, the same agent, headers and timeouts. */
  @NonNull
  OkHttpDataSource.Factory dataSourceFactory(
      @Nullable String userAgent, @NonNull Map<String, String> headers) {
    OkHttpDataSource.Factory factory = new OkHttpDataSource.Factory(client(control, token));
    if (userAgent != null) factory.setUserAgent(userAgent);
    if (!headers.isEmpty()) factory.setDefaultRequestProperties(headers);
    return factory;
  }

  /** One client per engine: its connections are shared by the tunnel's streams. */
  private static final Map<String, OkHttpClient> clients = new HashMap<>();

  @NonNull
  static synchronized OkHttpClient client(int control, @NonNull String token) {
    String key = control + " " + token;
    OkHttpClient client = clients.get(key);
    if (client != null) return client;
    client =
        new OkHttpClient.Builder()
            .proxy(Proxy.NO_PROXY)
            .dns(TAGGED)
            .socketFactory(new Sockets(control, token))
            // The tunnel's handshake and its DNS come first.
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(HttpVideoAsset.LIVE_READ_TIMEOUT_MS, TimeUnit.MILLISECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .build();
    clients.put(key, client);
    return client;
  }

  /** Every name "resolves" to 127.0.0.1 carrying the name: the engine finds the real address. */
  static final Dns TAGGED =
      host -> Collections.singletonList(InetAddress.getByAddress(host, new byte[] {127, 0, 0, 1}));

  /** The host a socket is for: the name [TAGGED] put on it, or the address itself (IP hosts). */
  @VisibleForTesting
  @NonNull
  static String hostOf(@NonNull InetAddress address) {
    // "name/127.0.0.1" or "/10.0.0.1": no reverse lookup.
    String text = address.toString();
    int slash = text.indexOf('/');
    if (slash > 0) return text.substring(0, slash);
    return address.getHostAddress();
  }

  @VisibleForTesting
  static boolean isLoopback(@NonNull String host) {
    if (host.equalsIgnoreCase("localhost")) return true;
    return host.startsWith("127.") || host.equals("::1") || host.equals("0:0:0:0:0:0:0:1");
  }

  static final class Sockets extends SocketFactory {
    private final int control;
    private final String token;

    Sockets(int control, String token) {
      this.control = control;
      this.token = token;
    }

    @Override
    public Socket createSocket() {
      return new TunnelSocket(control, token);
    }

    @Override
    public Socket createSocket(String host, int port) throws IOException {
      Socket s = createSocket();
      s.connect(InetSocketAddress.createUnresolved(host, port));
      return s;
    }

    @Override
    public Socket createSocket(String host, int port, InetAddress localHost, int localPort)
        throws IOException {
      return createSocket(host, port);
    }

    @Override
    public Socket createSocket(InetAddress host, int port) throws IOException {
      Socket s = createSocket();
      s.connect(new InetSocketAddress(host, port));
      return s;
    }

    @Override
    public Socket createSocket(InetAddress address, int port, InetAddress localAddress, int localPort)
        throws IOException {
      return createSocket(address, port);
    }
  }

  /** Connects to its host's relay port instead of the host. */
  static final class TunnelSocket extends Socket {
    private final int control;
    private final String token;

    TunnelSocket(int control, String token) {
      this.control = control;
      this.token = token;
    }

    @Override
    public void connect(SocketAddress endpoint) throws IOException {
      connect(endpoint, 0);
    }

    @Override
    public void connect(SocketAddress endpoint, int timeout) throws IOException {
      if (!(endpoint instanceof InetSocketAddress)) throw new IOException("not an address");
      InetSocketAddress target = (InetSocketAddress) endpoint;
      String host = target.isUnresolved() ? target.getHostString() : hostOf(target.getAddress());
      if (isLoopback(host)) {
        // This device (a recording's local copy): never through the tunnel.
        super.connect(new InetSocketAddress(InetAddress.getByName(host), target.getPort()), timeout);
        return;
      }
      int relay = Relays.port(control, token, host, target.getPort());
      super.connect(
          new InetSocketAddress(InetAddress.getByAddress(new byte[] {127, 0, 0, 1}), relay), timeout);
    }
  }

  /** The engine's relay ports (its control API), kept per engine (port + token), host and port. */
  static final class Relays {
    private static final Map<String, Integer> ports = new ConcurrentHashMap<>();

    static int port(int control, String token, String host, int port) throws IOException {
      if (control <= 0) throw new IOException("WireGuard: the tunnel isn't running");
      // The token too: a control port reused by another engine (the first stopped) must not hand
      // out the old engine's relay.
      String key = control + "|" + token + "|" + host + "|" + port;
      Integer known = ports.get(key);
      if (known != null) return known;
      JSONObject answer = ask(control, token, host, port);
      if ("no_dns".equals(answer.optString("error"))) {
        // The tunnel has no DNS: this device finds the address, the tunnel carries the connection.
        answer = ask(control, token, address(host), port);
      }
      int relay = answer.optInt("port", 0);
      if (relay <= 0) throw new IOException("WireGuard: " + answer.optString("error", "no relay"));
      ports.put(key, relay);
      return relay;
    }

    private static String address(String host) throws IOException {
      InetAddress[] found = InetAddress.getAllByName(host);
      for (InetAddress a : found) {
        if (a instanceof Inet4Address) return a.getHostAddress();
      }
      return found[0].getHostAddress();
    }

    private static JSONObject ask(int control, String token, String host, int port)
        throws IOException {
      URL url =
          new URL(
              "http://127.0.0.1:"
                  + control
                  + "/forward?host="
                  + URLEncoder.encode(host, "UTF-8")
                  + "&port="
                  + port);
      HttpURLConnection c = (HttpURLConnection) url.openConnection(Proxy.NO_PROXY);
      try {
        c.setConnectTimeout(3000);
        c.setReadTimeout(10000);
        c.setRequestProperty("X-VesperTV-Token", token);
        int code = c.getResponseCode();
        if (code != 200) throw new IOException("WireGuard: the engine answered HTTP " + code);
        try (InputStream in = c.getInputStream()) {
          ByteArrayOutputStream out = new ByteArrayOutputStream();
          byte[] buf = new byte[1024];
          int n;
          while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
          return new JSONObject(new String(out.toByteArray(), StandardCharsets.UTF_8));
        } catch (JSONException e) {
          throw new IOException("WireGuard: unreadable answer");
        }
      } catch (IOException e) {
        Log.w(TAG, "relay port: " + e.getMessage());
        throw e;
      } finally {
        c.disconnect();
      }
    }

    @VisibleForTesting
    static void clear() {
      ports.clear();
    }
  }
}

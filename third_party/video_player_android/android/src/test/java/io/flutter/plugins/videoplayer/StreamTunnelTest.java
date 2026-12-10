// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).

package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.function.Function;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

/** VesperTV patch: a WireGuard playlist's streams reach their hosts only through the engine's relays. */
@RunWith(RobolectricTestRunner.class)
public final class StreamTunnelTest {
  /** One-shot HTTP/1.1 answers on 127.0.0.1, each connection closed after its answer. */
  private static final class TinyServer implements AutoCloseable {
    final ServerSocket socket;
    final List<String> requests = new CopyOnWriteArrayList<>();
    private final Thread thread;

    TinyServer(Function<String, String> answer) throws IOException {
      socket = new ServerSocket(0, 50, InetAddress.getByAddress(new byte[] {127, 0, 0, 1}));
      thread =
          new Thread(
              () -> {
                while (!socket.isClosed()) {
                  try (Socket c = socket.accept()) {
                    BufferedReader in =
                        new BufferedReader(
                            new InputStreamReader(c.getInputStream(), StandardCharsets.UTF_8));
                    StringBuilder head = new StringBuilder();
                    String line;
                    while ((line = in.readLine()) != null && !line.isEmpty()) {
                      head.append(line).append('\n');
                    }
                    String request = head.toString();
                    requests.add(request);
                    String body = answer.apply(request);
                    byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
                    OutputStream out = c.getOutputStream();
                    out.write(
                        ("HTTP/1.1 200 OK\r\nContent-Length: "
                                + bytes.length
                                + "\r\nConnection: close\r\n\r\n")
                            .getBytes(StandardCharsets.UTF_8));
                    out.write(bytes);
                    out.flush();
                  } catch (IOException e) {
                    // closed
                  }
                }
              });
      thread.setDaemon(true);
      thread.start();
    }

    int port() {
      return socket.getLocalPort();
    }

    @Override
    public void close() throws IOException {
      socket.close();
    }
  }

  private TinyServer provider;
  private TinyServer engine;

  /**
   * A name this machine finds that isn't loopback (loopback hosts never go through the tunnel):
   * its own name, lower case as OkHttp sends it.
   */
  private String noDnsName;

  @Before
  public void setUp() throws IOException {
    StreamTunnel.Relays.clear();
    noDnsName = InetAddress.getLocalHost().getHostName().toLowerCase(java.util.Locale.ROOT);
    provider = new TinyServer(request -> "from the provider: " + request.split("\n")[0]);
    engine =
        new TinyServer(
            request -> {
              if (!request.contains("X-VesperTV-Token: secret")) return "{\"error\":\"token\"}";
              // A name the tunnel has no DNS for: the device looks it up and asks again.
              if (request.contains("host=" + noDnsName + "&")) return "{\"error\":\"no_dns\"}";
              return "{\"port\":" + provider.port() + "}";
            });
  }

  @After
  public void tearDown() throws IOException {
    provider.close();
    engine.close();
  }

  private String get(OkHttpClient client, String url) throws IOException {
    try (Response response = client.newCall(new Request.Builder().url(url).build()).execute()) {
      return response.body().string();
    }
  }

  @Test
  public void headerIsTakenOut() {
    Map<String, String> headers = new HashMap<>();
    headers.put("x-vespertv-tunnel", "41234 abcd");
    headers.put("User-Agent", "VesperTV");
    StreamTunnel tunnel = StreamTunnel.take(headers);
    assertNotNull(tunnel);
    assertEquals(41234, tunnel.control);
    assertEquals("abcd", tunnel.token);
    assertEquals(1, headers.size());
    assertNull(StreamTunnel.take(headers));
  }

  @Test
  public void aTunnelThatIsDownNeverGoesDirect() {
    Map<String, String> headers = new HashMap<>();
    headers.put(StreamTunnel.HEADER, "0 down");
    StreamTunnel tunnel = StreamTunnel.take(headers);
    assertEquals(0, tunnel.control);
    OkHttpClient client = StreamTunnel.client(tunnel.control, tunnel.token);
    // A provider's name (a loopback address would go straight: this device is never tunneled).
    assertThrows(
        IOException.class, () -> get(client, "http://tv.wg.test:" + provider.port() + "/live.ts"));
    assertTrue(provider.requests.isEmpty());
  }

  @Test
  public void namesStayNamesForTheEngine() throws Exception {
    assertEquals(
        "tv.wg.test",
        StreamTunnel.hostOf(InetAddress.getByAddress("tv.wg.test", new byte[] {127, 0, 0, 1})));
    assertEquals("10.13.13.1", StreamTunnel.hostOf(InetAddress.getByAddress(new byte[] {10, 13, 13, 1})));
  }

  @Test
  public void streamsGoThroughTheRelay() throws IOException {
    OkHttpClient client = StreamTunnel.client(engine.port(), "secret");
    assertEquals("from the provider: GET /live/1.ts HTTP/1.1", get(client, "http://tv.wg.test:8080/live/1.ts"));
    assertTrue(engine.requests.get(0).startsWith("GET /forward?host=tv.wg.test&port=8080 "));
    // An address host: the address itself.
    get(client, "http://10.13.13.1:8000/movie.mkv");
    assertTrue(engine.requests.get(1).startsWith("GET /forward?host=10.13.13.1&port=8000 "));
    // The relay port is kept: no second question for the same host.
    get(client, "http://tv.wg.test:8080/live/2.ts");
    assertEquals(2, engine.requests.size());
  }

  @Test
  public void noDnsInTheTunnelLooksTheNameUpHere() throws IOException {
    OkHttpClient client = StreamTunnel.client(engine.port(), "secret");
    get(client, "http://" + noDnsName + ":9000/x.ts");
    assertTrue(engine.requests.get(0).startsWith("GET /forward?host=" + noDnsName + "&port=9000 "));
    String address = null;
    for (InetAddress a : InetAddress.getAllByName(noDnsName)) {
      if (a instanceof java.net.Inet4Address) {
        address = a.getHostAddress();
        break;
      }
    }
    if (address == null) address = InetAddress.getAllByName(noDnsName)[0].getHostAddress();
    assertTrue(engine.requests.get(1).startsWith("GET /forward?host=" + address + "&port=9000 "));
  }

  @Test
  public void thisDeviceIsNeverTunneled() throws IOException {
    // A recording's local copy plays from 127.0.0.1: straight there, the engine isn't asked.
    OkHttpClient client = StreamTunnel.client(engine.port(), "secret");
    assertEquals(
        "from the provider: GET /tap.ts HTTP/1.1",
        get(client, "http://127.0.0.1:" + provider.port() + "/tap.ts"));
    assertTrue(engine.requests.isEmpty());
    assertTrue(StreamTunnel.isLoopback("localhost"));
    assertTrue(StreamTunnel.isLoopback("127.0.0.1"));
    assertTrue(!StreamTunnel.isLoopback("10.13.13.1"));
  }

  @Test
  public void aWrongTokenFailsTheStream() {
    OkHttpClient client = StreamTunnel.client(engine.port(), "nope");
    assertThrows(IOException.class, () -> get(client, "http://tv.wg.test:8080/live/1.ts"));
    assertTrue(provider.requests.isEmpty());
  }
}

// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
// VesperTV's own file: GNU GPL v3 with the App Store exception, not BSD (see
// LICENSE-VESPERTV.md in the video_player_android folder).

package io.flutter.plugins.videoplayer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyBoolean;
import static org.mockito.ArgumentMatchers.anyMap;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import androidx.media3.datasource.DefaultHttpDataSource;
import androidx.test.core.app.ApplicationProvider;
import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import okhttp3.Dns;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;

/** VesperTV patch: the playlist's DNS header picks OkHttp + DNS over HTTPS, never a request header. */
@RunWith(RobolectricTestRunner.class)
public final class StreamDnsTest {
  private static final String TS = "http://blocked-provider.example/live/u/p/1.ts";

  private static DefaultHttpDataSource.Factory mockHttpFactory() {
    DefaultHttpDataSource.Factory httpFactory = mock(DefaultHttpDataSource.Factory.class);
    when(httpFactory.setUserAgent(any())).thenReturn(httpFactory);
    when(httpFactory.setAllowCrossProtocolRedirects(anyBoolean())).thenReturn(httpFactory);
    when(httpFactory.setDefaultRequestProperties(anyMap())).thenReturn(httpFactory);
    return httpFactory;
  }

  @Test
  public void headerIsTakenOutAnyCase() {
    Map<String, String> headers = new HashMap<>();
    headers.put("x-vespertv-dns", "Cloudflare");
    headers.put("Referer", "https://provider.example/");
    StreamDns dns = StreamDns.take(headers);
    assertNotNull(dns);
    assertEquals(StreamDns.Kind.CLOUDFLARE, dns.kind);
    assertEquals(Collections.singletonMap("Referer", "https://provider.example/"), headers);

    Map<String, String> google = new HashMap<>();
    google.put(StreamDns.HEADER, "google");
    assertEquals(StreamDns.Kind.GOOGLE, StreamDns.take(google).kind);
    Map<String, String> auto = new HashMap<>();
    auto.put(StreamDns.HEADER, "auto");
    assertEquals(StreamDns.Kind.AUTO, StreamDns.take(auto).kind);

    Map<String, String> none = new HashMap<>();
    none.put("Referer", "x");
    assertNull(StreamDns.take(none));
    Map<String, String> odd = new HashMap<>();
    odd.put(StreamDns.HEADER, "quad9");
    assertNull(StreamDns.take(odd));
    assertTrue("an unknown value is still never sent", odd.isEmpty());
  }

  @Test
  public void withTheHeaderTheStreamLeavesTheDefaultSource() {
    Map<String, String> headers = new HashMap<>();
    headers.put(StreamDns.HEADER, "cloudflare");
    headers.put("Referer", "https://provider.example/");
    VideoAsset asset =
        VideoAsset.fromRemoteUrl(TS, VideoAsset.StreamingFormat.UNKNOWN, headers, null);
    DefaultHttpDataSource.Factory mockFactory = mockHttpFactory();
    ((HttpVideoAsset) asset)
        .getMediaSourceFactory(ApplicationProvider.getApplicationContext(), mockFactory);
    // The default source is configured (its settings are the reference) but never listened to:
    // OkHttp carries the stream.
    verify(mockFactory, never()).setTransferListener(any());
    Map<String, String> sent = new HashMap<>();
    sent.put("Referer", "https://provider.example/");
    verify(mockFactory).setDefaultRequestProperties(sent);
  }

  @Test
  public void withoutTheHeaderNothingChanges() {
    Map<String, String> headers = new HashMap<>();
    headers.put("Referer", "https://provider.example/");
    VideoAsset asset =
        VideoAsset.fromRemoteUrl(TS, VideoAsset.StreamingFormat.UNKNOWN, headers, null);
    DefaultHttpDataSource.Factory mockFactory = mockHttpFactory();
    ((HttpVideoAsset) asset)
        .getMediaSourceFactory(ApplicationProvider.getApplicationContext(), mockFactory);
    verify(mockFactory).setTransferListener(any());
  }

  @Test
  public void oneClientPerChoice() {
    assertSame(
        StreamDns.client(StreamDns.Kind.GOOGLE), StreamDns.client(StreamDns.Kind.GOOGLE));
    assertFalse(
        StreamDns.client(StreamDns.Kind.GOOGLE) == StreamDns.client(StreamDns.Kind.CLOUDFLARE));
    assertTrue(StreamDns.client(StreamDns.Kind.AUTO).followSslRedirects());
    assertEquals(
        HttpVideoAsset.LIVE_READ_TIMEOUT_MS,
        StreamDns.client(StreamDns.Kind.AUTO).readTimeoutMillis());
  }

  @Test
  public void chainTakesTheFirstAnswer() throws Exception {
    List<String> asked = new ArrayList<>();
    InetAddress found = InetAddress.getByAddress(new byte[] {(byte) 203, 0, 113, 7});
    Dns system =
        host -> {
          asked.add("system");
          throw new UnknownHostException(host);
        };
    Dns broken =
        host -> {
          asked.add("cloudflare");
          throw new IllegalStateException("not trusted");
        };
    Dns google =
        host -> {
          asked.add("google");
          return Collections.singletonList(found);
        };
    assertEquals(
        Collections.singletonList(found),
        StreamDns.chain("auto", system, broken, google).lookup("provider.example"));
    assertEquals(List.of("system", "cloudflare", "google"), asked);

    Dns none = host -> Collections.emptyList();
    assertThrows(
        UnknownHostException.class,
        () -> StreamDns.chain("x", none, system).lookup("provider.example"));
  }
}

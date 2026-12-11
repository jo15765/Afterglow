import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/youtube_streams.dart';
import 'package:nox_iptv/widgets/card_trailer.dart';

void main() {
  final hls = Uri.parse(
      'https://manifest.googlevideo.com/api/manifest/hls_variant/id/x/file/index.m3u8');
  final mp4 = Uri.parse('https://rr1.googlevideo.com/videoplayback?itag=18');

  setUp(() => CardTrailer.debugStream = (id) async =>
      YouTubeTrailerStream(hls: hls, muxed: mp4, muxedHeight: 360));
  tearDown(() => CardTrailer.debugStream = null);

  test('the slideshow gets the HD playlist, cards the small file', () async {
    expect(await CardTrailer.fileFor('abc', large: true), hls);
    expect(await CardTrailer.fileFor('abc'), mp4);
  });

  test('no HD playlist: the slideshow still gets the small file', () async {
    CardTrailer.debugStream =
        (id) async => YouTubeTrailerStream(muxed: mp4, muxedHeight: 360);
    expect(await CardTrailer.fileFor('abc', large: true), mp4);
  });
}

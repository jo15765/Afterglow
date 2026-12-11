import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/archive_stream_size.dart';

void main() {
  ArchiveStreamOption option(String name, {int? size, String title = ''}) =>
      ArchiveStreamOption(
        source: const ArchiveSource(
            manifestUrl: 'https://a.example/manifest.json', name: 'A'),
        stream: ArchiveStream(
            url: 'https://a.example/x',
            name: name,
            title: title,
            sizeBytes: size),
      );
  const clip = 419051;
  const url = 'https://comet.example/eyJ/playback/abc';

  test('cached remux answered with a tiny clip = failed', () {
    expect(
        archiveProviderFailed(
            option('[TB⚡] 2160p', size: 90373327794), url, clip),
        isTrue);
    expect(
        archiveProviderFailed(
            option('[RD+] Torrentio 4k', title: '💾 58.2 GB'), url, clip),
        isTrue);
  });

  test('never a false positive', () {

    expect(
        archiveProviderFailed(
            option('[TB⚡] 2160p', size: 90373327794), url, 90373327794),
        isFalse);

    expect(
        archiveProviderFailed(
            option('[TB⚡] 2160p', size: 90373327794), url, null),
        isFalse);

    expect(
        archiveProviderFailed(
            option('[TB download] 2160p', size: 9e10.toInt()), url, clip),
        isFalse);
    expect(
        archiveProviderFailed(
            option('[TB⏳] 2160p', size: 9e10.toInt()), url, clip),
        isFalse);
    expect(
        archiveProviderFailed(option('[TB⚡] 2160p', size: 9e10.toInt()),
            'https://torrentio.example/videos/downloading_v3.mp4', clip),
        isFalse);

    expect(
        archiveProviderFailed(
            option('Direct 1080p', size: 9e10.toInt()), url, clip),
        isFalse);
    expect(
        archiveProviderFailed(
            option('[TB⚡] trailer', size: 3000000), url, clip),
        isFalse);
    expect(archiveProviderFailed(option('[TB⚡] 2160p'), url, clip), isFalse);
  });
}

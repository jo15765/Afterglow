import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/video_quality.dart';

void main() {
  test('16:9 broadcast sizes', () {
    expect(qualityLabelForTrack(height: 2160, width: 3840), '4K');
    expect(qualityLabelForTrack(height: 1080, width: 1920), 'FHD');
    expect(qualityLabelForTrack(height: 720, width: 1280), 'HD');
    expect(qualityLabelForTrack(height: 576, width: 720), isNull);
    expect(qualityLabelForTrack(height: 480, width: 854), isNull);
  });

  test('cinema-wide films keep their badge', () {
    expect(qualityLabelForTrack(height: 1600, width: 3840), '4K');
    expect(qualityLabelForTrack(height: 1608, width: 3836), '4K');
    expect(qualityLabelForTrack(height: 800, width: 1920), 'FHD');
    expect(qualityLabelForTrack(height: 536, width: 1280), 'HD');
    expect(qualityLabelForTrack(height: 360, width: 864), isNull);
  });

  test('crops a few lines short of the nominal size keep their badge', () {

    expect(qualityLabelForTrack(height: 2156, width: 3236), '4K');
    expect(qualityLabelForTrack(height: 2076, width: 3840), '4K');
    expect(qualityLabelForTrack(height: 1076, width: 1616), 'FHD');
    expect(qualityLabelForTrack(height: 716, width: 1076), 'HD');

    expect(qualityLabelForTrack(height: 1440, width: 2560), 'FHD');
    expect(qualityLabelForTrack(height: 1080, width: 1920), 'FHD');
  });

  test('no width reported: height alone, as before', () {
    expect(qualityLabelForTrack(height: 2160), '4K');
    expect(qualityLabelForTrack(height: 1600), 'FHD');
    expect(qualityLabelForTrack(height: 720), 'HD');
    expect(qualityLabelForTrack(height: 576), isNull);
  });
}

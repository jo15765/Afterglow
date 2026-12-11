import 'package:flutter/foundation.dart';

import '../utils/video_quality.dart';
import 'storage_service.dart';

class Real4kChannels {
  Real4kChannels._();

  static final ValueNotifier<Set<String>> ids = ValueNotifier(const {});

  static StorageService? _storage;

  static void init(StorageService storage) {
    _storage = storage;
    ids.value = storage.getReal4kChannels();
  }

  static bool contains(String channelId) => ids.value.contains(channelId);

  static void record(String channelId, int width, int height) {
    if (height < 360 && width < 640) return;

    final real4k = qualityLabelForTrack(height: height, width: width) == '4K';
    final current = ids.value;
    if (real4k == current.contains(channelId)) return;
    final next = {...current};
    real4k ? next.add(channelId) : next.remove(channelId);
    ids.value = next;
    _storage?.setReal4kChannels(next);
  }
}

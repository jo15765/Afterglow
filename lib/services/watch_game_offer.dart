import 'package:flutter/foundation.dart';

import '../models/channel.dart';

class WatchGameOffer {
  WatchGameOffer(
      {required this.title, required this.channel, required this.until});

  final String title;
  final Channel channel;

  final DateTime until;

  bool get expired => DateTime.now().isAfter(until);

  bool announced = false;

  static final current = ValueNotifier<WatchGameOffer?>(null);

  static const lifetime = Duration(minutes: 10);
}

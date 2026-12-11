import 'channel.dart';

class M3uGroup {
  M3uGroup({
    required this.title,
    required this.playlistId,
    required this.channels,
    this.isHidden = false,
  });

  final String title;

  final String playlistId;
  final List<Channel> channels;
  final bool isHidden;
}

import '../services/archive_service.dart' show ArchiveStreamOption;

class MediaFileInfo {
  const MediaFileInfo({required this.source, this.sizeBytes, this.option});
  final String source;
  final int? sizeBytes;

  final ArchiveStreamOption? option;

  String? get formattedSize => formatSize(sizeBytes);

  static String? formatSize(int? bytes) {
    if (bytes == null || bytes <= 0) return null;
    var value = bytes.toDouble();
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var unit = 0;
    while (value >= 1000 && unit < units.length - 1) {
      value /= 1000;
      unit++;
    }
    return '${value.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
  }
}

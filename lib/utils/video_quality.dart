String? qualityLabelForTrack({required int height, int? width}) {
  final w = width ?? 0;
  if (height >= 2000 || w >= 3600) return '4K';
  if (height >= 1040 || w >= 1800) return 'FHD';
  if (height >= 700 || w >= 1200) return 'HD';
  return null;
}

class LiveStreamFormat {

  static Iterable<String> Function() hlsAccounts = () => const [];

  static String urlFor(String url) {
    if (!url.endsWith('.ts')) return url;
    for (final account in hlsAccounts()) {
      if (url.contains(account)) {
        return '${url.substring(0, url.length - 3)}.m3u8';
      }
    }
    return url;
  }
}

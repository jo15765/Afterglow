const adultGroupWords = ['XXX', 'ADULT', 'PORN', '18+', '+18'];

bool isAdultGroupName(String name) {
  final upper = name.toUpperCase();
  for (final word in adultGroupWords) {
    if (upper.contains(word)) return true;
  }
  return false;
}

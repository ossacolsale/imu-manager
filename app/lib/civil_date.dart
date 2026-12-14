String? parseDate(String raw) {
  final text = raw.trim();
  final iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text);
  final local = RegExp(
    r'^(\d{1,2})([/.-])(\d{1,2})\2(\d{4})$',
  ).firstMatch(text);
  if (iso == null && local == null) return null;
  final y = int.parse(iso?[1] ?? local![4]!);
  final m = int.parse(iso?[2] ?? local![3]!);
  final d = int.parse(iso?[3] ?? local![1]!);
  if (y < 1) return null;
  final date = DateTime.utc(y, m, d);
  if (date.year != y || date.month != m || date.day != d) return null;
  return date.toIso8601String().substring(0, 10);
}

bool documentReference(String source) {
  if (source.length < 8 || source.length > 1500) return false;
  final link = Uri.tryParse(source);
  return link?.hasScheme != true ||
      (link?.scheme == 'https' && link!.host.isNotEmpty);
}

bool currentRavvedimentoDate(Object? date, {DateTime? now}) =>
    date is String &&
    parseDate(date) == date &&
    date.compareTo(
          (now ?? DateTime.now()).toIso8601String().substring(0, 10),
        ) >=
        0;

void requireCurrentRavvedimentoDate(Object? date) {
  if (!currentRavvedimentoDate(date)) {
    throw StateError(
      'Aggiorna la data prevista di versamento del ravvedimento.',
    );
  }
}

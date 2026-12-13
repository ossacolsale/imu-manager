import '../native/engine.dart';

String exportName(
  String kind,
  Object? label,
  int year,
  String? phase,
  String extension,
) {
  final safe = (label?.toString() ?? '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}-]+', unicode: true), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  // Keep the entire name below 255 bytes even with four-byte Unicode letters.
  final shortened = String.fromCharCodes(
    safe.runes.take(45),
  ).replaceFirst(RegExp(r'_+$'), '');
  final installment = switch (phase) {
    'acconto' => 'Acconto',
    'saldo' => 'Saldo',
    'ravvedimento' => 'Ravvedimento',
    _ => 'Annuale',
  };
  return '${kind}_${shortened.isEmpty ? 'IMU' : shortened}_${year}_$installment.$extension';
}

String personFileLabel(Json person) =>
    '${person['last'] ?? ''} ${person['first'] ?? ''}';

String uniqueExportName(String suggested, Set<String> used) {
  final extension = suggested.lastIndexOf('.');
  var candidate = suggested;
  for (var n = 2; !used.add(candidate.toLowerCase()); n++) {
    candidate =
        '${suggested.substring(0, extension)}_$n${suggested.substring(extension)}';
  }
  return candidate;
}

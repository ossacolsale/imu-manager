class IdentityIssue extends StateError {
  IdentityIssue(this.field, super.message);
  final String field;
}

const _letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
const _omocodia = 'LMNPQRSTUV';
const _months = 'ABCDEHLMPRST';
const _oddLetters = [
  1,
  0,
  5,
  7,
  9,
  13,
  15,
  17,
  19,
  21,
  2,
  4,
  18,
  20,
  11,
  3,
  6,
  8,
  12,
  14,
  16,
  10,
  22,
  25,
  24,
  23,
];

IdentityIssue? fiscalCodeProblem(String raw, Map<String, dynamic> data) {
  final cf = raw.trim().toUpperCase();
  if (cf.isEmpty) return null;
  final digits = '[0-9$_omocodia]';
  if (!RegExp(
    '^[A-Z]{6}${digits}{2}[$_months]${digits}{2}[A-Z]${digits}{3}[A-Z]\$',
  ).hasMatch(cf)) {
    return IdentityIssue(
      'cf',
      'Il codice fiscale deve avere 16 caratteri in un formato valido.',
    );
  }
  var sum = 0;
  for (var i = 0; i < 15; i++) {
    final digit = int.tryParse(cf[i]);
    final value = digit ?? _letters.indexOf(cf[i]);
    sum += i.isEven ? _oddLetters[value] : value;
  }
  if (_letters[sum % 26] != cf[15])
    return IdentityIssue(
      'cf',
      'Controlla il carattere finale del codice fiscale.',
    );

  String plain(int index) => _omocodia.contains(cf[index])
      ? _omocodia.indexOf(cf[index]).toString()
      : cf[index];
  final year = int.parse('${plain(6)}${plain(7)}');
  final month = _months.indexOf(cf[8]) + 1;
  final encoded = int.parse('${plain(9)}${plain(10)}');
  final female = encoded >= 41;
  final day = female ? encoded - 40 : encoded;
  final possible = DateTime.utc(2000 + year, month, day);
  if (possible.day != day || possible.month != month)
    return IdentityIssue('cf', 'La data nel codice fiscale è invalida.');
  final born = DateTime.tryParse(data['born'] as String? ?? '');
  if (born != null &&
      (born.year % 100 != year || born.month != month || born.day != day)) {
    return IdentityIssue(
      'born',
      'La data di nascita non coincide con il codice fiscale.',
    );
  }
  if (data['sex'] case final String sex when sex.isNotEmpty) {
    if (sex != (female ? 'F' : 'M'))
      return IdentityIssue(
        'sex',
        'Il sesso anagrafico non coincide con il codice fiscale.',
      );
  }
  final territory = '${cf[11]}${plain(12)}${plain(13)}${plain(14)}';
  if (data['birth_code'] case final String code when code.isNotEmpty) {
    if (code != territory)
      return IdentityIssue(
        'birth_place',
        'Il luogo di nascita non coincide con il codice fiscale.',
      );
  }
  String? namePart(Object? raw, {bool first = false}) {
    if (raw is! String || raw.isEmpty) return null;
    final value = raw
        .toUpperCase()
        .replaceAllMapped(
          RegExp('[ÀÁÂÄÈÉÊËÌÍÎÏÒÓÔÖÙÚÛÜ]'),
          (m) => 'AAAAEEEEIIIIOOOOUUUU'['ÀÁÂÄÈÉÊËÌÍÎÏÒÓÔÖÙÚÛÜ'.indexOf(m[0]!)],
        )
        .replaceAll(RegExp(r"[ '\-’]"), '');
    if (!RegExp(r'^[A-Z]+$').hasMatch(value)) return null;
    final consonants = value.replaceAll(RegExp('[AEIOU]'), '');
    if (first && consonants.length >= 4)
      return '${consonants[0]}${consonants[2]}${consonants[3]}';
    return (consonants + value.replaceAll(RegExp('[^AEIOU]'), '') + 'XXX')
        .substring(0, 3);
  }

  final last = namePart(data['last']);
  final first = namePart(data['first'], first: true);
  if (last != null && cf.substring(0, 3) != last) {
    return IdentityIssue(
      'last',
      'Il cognome non coincide con il codice fiscale.',
    );
  }
  if (first != null && cf.substring(3, 6) != first) {
    return IdentityIssue(
      'first',
      'Il nome non coincide con il codice fiscale.',
    );
  }
  return null;
}

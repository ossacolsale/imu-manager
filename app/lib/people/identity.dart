import '../civil_date.dart';
import '../native/engine.dart';
import 'fiscal_code.dart';
export 'fiscal_code.dart' show IdentityIssue;

enum IdentityUse { archive, preview, pdf, telematic }

const identityLabels = {
  'first': 'Nome',
  'last': 'Cognome',
  'cf': 'Codice fiscale',
  'born': 'Data di nascita',
  'birth_place': 'Comune o Stato estero di nascita',
  'birth_province': 'Provincia di nascita',
  'sex': 'Sesso anagrafico',
};

const f24NameWidths = {'first': 145.0, 'last': 291.0, 'birth_place': 254.0};

String? legacyBirthDate(String raw) {
  final value = raw.trim();
  final standard = parseDate(value);
  if (standard != null) return standard;
  final iso = RegExp(
    r'^(\d{4})([-/])(\d{1,2})\2(\d{1,2})(?:[T ]00:00:00(?:[.,]0+)?(?:Z|[+-]\d{2}:?\d{2})?)?$',
    caseSensitive: false,
  ).firstMatch(value);
  if (iso != null) {
    return parseDate(
      '${iso[1]}-${iso[3]!.padLeft(2, '0')}-${iso[4]!.padLeft(2, '0')}',
    );
  }
  if (!RegExp(r'^\d{8}$').hasMatch(value)) return null;
  final candidates = {
    parseDate(
      '${value.substring(0, 4)}-${value.substring(4, 6)}-${value.substring(6, 8)}',
    ),
    parseDate(
      '${value.substring(0, 2)}/${value.substring(2, 4)}/${value.substring(4, 8)}',
    ),
  }.whereType<String>().where((date) => date.compareTo('1900-01-01') >= 0);
  return candidates.length == 1 ? candidates.single : null;
}

Json normalizeIdentity(Json person) {
  final data = {...person};
  for (final field in [...identityLabels.keys, 'birth_code']) {
    if (data[field] is! String) continue;
    final value = (data[field] as String).trim();
    data[field] = value.isEmpty
        ? null
        : switch (field) {
            'cf' => value.replaceAll(RegExp(r'\s+'), '').toUpperCase(),
            'birth_province' || 'birth_code' => value.toUpperCase(),
            'born' => legacyBirthDate(value) ?? value,
            'sex' => switch (value.toUpperCase()) {
              'FEMMINA' || 'FEMMINILE' => 'F',
              'MASCHIO' || 'MASCHILE' => 'M',
              final sex => sex,
            },
            _ => value,
          };
  }
  return data;
}

Json validatedIdentity(Json person, {IdentityUse use = IdentityUse.archive}) {
  final data = normalizeIdentity(person);
  final payable = use == IdentityUse.pdf || use == IdentityUse.telematic;
  for (final (key, label) in identityLabels.entries.map(
    (entry) => (entry.key, entry.value),
  )) {
    final value = data[key];
    final required =
        payable ||
        use == IdentityUse.archive && (key == 'first' || key == 'last');
    if (value == null && required)
      throw IdentityIssue(key, 'Compila il campo «$label».');
    if (value != null && value is! String)
      throw IdentityIssue(key, 'Correggi il campo «$label».');
    if (value is String &&
        value.runes.any((rune) => rune < 32 || rune >= 127 && rune <= 159)) {
      throw IdentityIssue(
        key,
        'Il campo «$label» contiene caratteri di controllo.',
      );
    }
  }

  final born = data['born'] as String?;
  if (born != null) {
    final parsed = parseDate(born);
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (parsed == null || parsed.compareTo(today) > 0) {
      if (use == IdentityUse.preview) {
        data['born'] = null;
      } else {
        throw IdentityIssue(
          'born',
          'Inserisci una data di nascita valida, nel formato GG/MM/AAAA.',
        );
      }
    }
  }
  final province = data['birth_province'] as String?;
  if (province != null && !RegExp(r'^[A-Z]{2}$').hasMatch(province)) {
    if (use == IdentityUse.preview) {
      data['birth_province'] = null;
    } else {
      throw IdentityIssue(
        'birth_province',
        'Inserisci una sigla provinciale di due lettere. Usa EE per la nascita all’estero.',
      );
    }
  }
  if (data['sex'] != null && !['F', 'M'].contains(data['sex'])) {
    if (use == IdentityUse.preview) {
      data['sex'] = null;
    } else {
      throw IdentityIssue('sex', 'Seleziona F o M per il sesso anagrafico.');
    }
  }
  if (use != IdentityUse.preview) {
    if (data['birth_code'] case final String code
        when !RegExp(r'^[A-Z][0-9]{3}$').hasMatch(code)) {
      throw IdentityIssue(
        'birth_place',
        'Seleziona nuovamente il Comune o lo Stato di nascita. Il codice registrato è invalido.',
      );
    }
    if (data['cf'] case final String cf) {
      final issue = fiscalCodeProblem(cf, data);
      if (issue != null) throw issue;
    }
  }

  if (use == IdentityUse.archive) return data;
  final rendered = <String, dynamic>{
    for (final field in identityLabels.keys)
      field: ((data[field] ?? '') as String).toUpperCase().replaceAll('’', "'"),
  };
  final maximum = use == IdentityUse.telematic
      ? const {'first': 20, 'last': 24, 'birth_place': 25}
      : f24NameWidths.map((key, width) => MapEntry(key, width ~/ 3));
  for (final entry in rendered.entries) {
    final value = entry.value as String;
    final label = identityLabels[entry.key]!;
    if (value.runes.any(
      (rune) => rune > (use == IdentityUse.telematic ? 126 : 255),
    )) {
      throw IdentityIssue(
        entry.key,
        'Il campo «$label» contiene caratteri non rappresentabili nel ${use == IdentityUse.telematic ? 'file F24A0' : 'PDF F24'}.',
      );
    }
    if (maximum[entry.key] case final int limit when value.length > limit) {
      throw IdentityIssue(
        entry.key,
        'Il campo «$label» supera i $limit caratteri ammessi dal ${use == IdentityUse.telematic ? 'file F24A0' : 'PDF F24'}.',
      );
    }
  }
  return rendered;
}

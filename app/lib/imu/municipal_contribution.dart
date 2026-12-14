import 'dart:convert';

import '../native/engine.dart';

const municipalSchemaUrl =
    'https://github.com/ossacolsale/imu-manager/blob/fiscal-rules/SCHEMA.md';
const municipalContributionEmail = 'regole-imu@giancarlomangiagli.it';

bool _https(Object? value) {
  final uri = value is String ? Uri.tryParse(value) : null;
  return uri?.scheme == 'https' && uri!.host.isNotEmpty && uri.userInfo.isEmpty;
}

const _sections = ['rates', 'farmland_zones', 'month_rules'];

class MunicipalContribution {
  const MunicipalContribution._(this.document, this.passed);

  final Json document;
  final int passed;
  String get code => document['comune'] as String;
  int get year => document['year'] as int;
  String get text => const JsonEncoder.withIndent('  ').convert(document);

  Json apply(Json bundle) {
    final updated = {...bundle};
    for (final section in _sections) {
      final proposed = (document[section] as List? ?? []).cast<Json>();
      if (proposed.isEmpty) continue;
      updated[section] = [
        for (final row in (bundle[section] as List? ?? []).cast<Json>())
          if (row['comune'] != code ||
              row['year'] != year ||
              section == 'rates' &&
                  !proposed.any((rate) => rate['scenario'] == row['scenario']))
            row,
        ...proposed,
      ];
    }
    if (document['local_boundaries'] case final List boundaries
        when boundaries.isNotEmpty) {
      final schedule = bundle['ravvedimento'] as Json;
      updated['ravvedimento'] = {
        ...schedule,
        'local_boundaries': [
          for (final row
              in (schedule['local_boundaries'] as List? ?? []).cast<Json>())
            if (row['comune'] != code) row,
          ...boundaries,
        ],
      };
    }
    return updated;
  }

  static Future<MunicipalContribution> validate(
    String text,
    Json bundle, {
    String? expectedCode,
    int? expectedYear,
  }) async {
    Never invalid(String reason) => throw StateError(reason);
    if (utf8.encode(text).length > 512 * 1024)
      invalid('Contributo troppo grande.');
    final decoded = jsonDecode(text);
    const keys = {
      'format',
      'comune',
      'year',
      'license',
      'sources',
      'coverage',
      'rates',
      'farmland_zones',
      'month_rules',
      'local_boundaries',
      'tests',
    };
    if (decoded is! Json ||
        decoded.keys.any((key) => !keys.contains(key)) ||
        decoded['format'] != 1 ||
        decoded['comune'] is! String ||
        !RegExp(r'^[A-Z][0-9]{3}$').hasMatch(decoded['comune'] as String) ||
        decoded['year'] is! int ||
        !(bundle['years'] as List).any(
          (year) =>
              year == decoded['year'] || year == (decoded['year'] as int) + 1,
        ) ||
        (expectedCode != null && decoded['comune'] != expectedCode) ||
        (expectedYear != null && decoded['year'] != expectedYear)) {
      invalid('Formato, Comune o annualità del contributo incompatibili.');
    }
    if (!['CC0-1.0', 'CC-BY-4.0', 'IODL-2.0'].contains(decoded['license'])) {
      invalid(
        'Indica la licenza aperta che autorizza il riutilizzo del contributo.',
      );
    }
    final sources = decoded['sources'];
    if (sources is! List ||
        sources.isEmpty ||
        sources.any(
          (source) =>
              source is! Json ||
              source.length != 3 ||
              !_https(source['url']) ||
              source['reference'] is! String ||
              (source['reference'] as String).trim().isEmpty ||
              !['official', 'open_dataset'].contains(source['kind']),
        )) {
      invalid('Indica le fonti pubbliche, gli estremi e la provenienza.');
    }
    final links = sources.cast<Json>().map((source) => source['url']).toSet();
    final coverage = decoded['coverage'];
    if (coverage is! Json ||
        coverage.isEmpty ||
        coverage.entries.any(
          (item) =>
              ![..._sections, 'local_boundaries', 'other'].contains(item.key) ||
              item.value is! String ||
              (item.value as String).trim().isEmpty,
        )) {
      invalid('Indica l’ambito verificato e le lacune di copertura.');
    }
    var rules = 0;
    for (final section in [..._sections, 'local_boundaries']) {
      final rows = decoded[section] ?? const [];
      if (rows is! List ||
          rows.any(
            (row) =>
                row is! Json ||
                row['comune'] != decoded['comune'] ||
                (section != 'local_boundaries' &&
                    row['year'] != decoded['year']) ||
                (section == 'rates' && row['scenario'] is! String) ||
                !links.contains(row['source']),
          )) {
        invalid(
          'Controlla ambito, data e riferimento delle regole in $section.',
        );
      }
      if (rows.isNotEmpty && !coverage.containsKey(section)) {
        invalid('Documenta la copertura di $section.');
      }
      rules += rows.length;
    }
    if (rules == 0) invalid('Il contributo deve contenere almeno una regola.');
    final contribution = MunicipalContribution._(decoded, 0);
    final candidate = contribution.apply(bundle);
    if ((await engine('validate_bundle', candidate))['status'] != 'ok') {
      invalid('Il motore ha rifiutato i selettori o le regole del contributo.');
    }
    final cases = decoded['tests'];
    if (cases is! List || cases.isEmpty || cases.length > 50) {
      invalid('Aggiungi da uno a cinquanta casi sintetici con esito atteso.');
    }
    const assetKeys = {
      'kind',
      'usage',
      'category',
      'income_cents',
      'numerator',
      'denominator',
      'from',
      'until',
      'facts',
      'conditions',
      'farmland_exemption',
      'inside_farmland_zone',
      'right',
    };
    var passed = 0;
    for (final entry in cases) {
      if (entry is! Json ||
          entry.keys.any(
            (key) => !['asset', 'annual_cents', 'blocked'].contains(key),
          ) ||
          (entry['annual_cents'] is int) == (entry['blocked'] is String) ||
          entry['asset'] is! Json)
        invalid('Caso sintetico incompleto.');
      final asset = entry['asset'] as Json;
      if (asset.keys.any((key) => !assetKeys.contains(key))) {
        invalid('Usa solo dati fiscali sintetici nei test.');
      }
      final year = contribution.year;
      final supported = (bundle['years'] as List).contains(year);
      final calculationYear = supported ? year : year + 1;
      final result = await engine('calculate', {
        'bundle': candidate,
        'year': calculationYear,
        'operation': supported ? 'annual' : 'acconto',
        'as_of': '$calculationYear-12-15',
        'subject': 'sintetico',
        'complete': true,
        'assets': [
          {
            'kind': 'fabbricato',
            'usage': 'available',
            'category': 'A/2',
            'income_cents': 50000,
            'numerator': 1,
            'denominator': 1,
            'from': '$calculationYear-01-01',
            'until': null,
            'right': 'ownership',
            ...asset,
            'id': 'sintetico',
            'comune': contribution.code,
            'regime': 'imu',
            'changed': false,
            'circumstances_confirmed': true,
          },
        ],
        'manual_rates': [],
        'payments': [],
        'revised_assessment': true,
        'simulation_only': true,
      });
      final expectedBlock = entry['blocked'] as String?;
      final diagnostic = result['diagnostic'] as Json?;
      final valid = expectedBlock != null
          ? (diagnostic != null && diagnostic['code'] == expectedBlock)
          : result['status'] == 'ok' &&
                result['remaining_cents'] == entry['annual_cents'];
      if (!valid) {
        invalid(
          'Il test sintetico ${passed + 1} non produce l’esito dichiarato.',
        );
      }
      passed++;
    }
    return MunicipalContribution._(decoded, passed);
  }
}

String municipalReport({
  required String name,
  required String code,
  required int year,
  required String version,
  required List<String> gaps,
  required List<String> sources,
}) => [
  'Regole IMU · $name ($code) · $year',
  'IMU Manager $version',
  'Branch fiscal-rules del repository ossacolsale/imu-manager',
  'Dati da verificare',
  ...gaps.map((gap) => '- $gap'),
  'Fonti pubbliche',
  ...sources.map((source) => '- $source'),
].join('\n');

String municipalPrompt(String report, List<Json> available, String example) =>
    '''
Verifica la disciplina IMU descritta qui sotto usando gli atti ufficiali.
Controlla delibera, pubblicazione, vigenza, eventuali esenzioni e regolamento.
Indica ogni incertezza nella copertura. Non inventare dati, fonti o aliquote.
Usa solo esempi sintetici. Restituisci un unico oggetto JSON senza Markdown.
Leggi la specifica $municipalSchemaUrl.

$report

Regole già disponibili per Comune e anno
${const JsonEncoder.withIndent('  ').convert(available)}

Esempio del formato accettato. Usa dati verificati per il Comune richiesto.
$example
''';

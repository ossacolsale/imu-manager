import 'dart:convert';

import '../native/engine.dart';
import 'civil_input.dart';
import 'presentation.dart';

typedef ReportSection = ({String title, String summary, List<String> details});

class CalculationReport {
  CalculationReport(Json result, Json snapshot)
    : complete = result['detail_version'] == 1,
      phase = phaseLabel(result['operation'] as String?),
      year = result['year'] as int,
      date = displayDate(result['as_of'] as String?),
      total = result['payment_candidate'] == true
          ? 'Totale F24 ${euro(result['payment_total_cents'] as int)}'
          : result['operation'] == 'saldo'
          ? _money('Saldo ordinario', result['ordinary_balance_total_cents']) ??
                'Saldo ordinario da verificare'
          : _money('Residuo', result['remaining_cents']) ?? '',
      properties = _properties(result, snapshot),
      settlements = _settlements(result, snapshot);

  final bool complete;
  final String phase, date, total;
  final int year;
  final List<ReportSection> properties, settlements;

  static const legacyNotice =
      'Il calcolo salvato conserva i periodi e le fonti disponibili al momento. '
      'La ripartizione per tributo e gli aggiustamenti esatti possono mancare.';
}

List<Json> _rows(Object? raw) => (raw as List? ?? const []).cast<Json>();

String? _money(String label, Object? cents) =>
    cents is int ? '$label ${euro(cents)}' : null;

String _town(Json snapshot, Object? code) =>
    (snapshot['municipalities'] as Json?)?[code] as String? ??
    code?.toString() ??
    'Comune non disponibile';

const _kinds = {
  'terreno': 'Terreno agricolo',
  'area': 'Area edificabile',
  'fabbricato': 'Fabbricato',
};
const _months = [
  'Gen',
  'Feb',
  'Mar',
  'Apr',
  'Mag',
  'Giu',
  'Lug',
  'Ago',
  'Set',
  'Ott',
  'Nov',
  'Dic',
];

List<ReportSection> _properties(Json result, Json snapshot) {
  final assets = <Object?, List<Json>>{};
  for (final step in _rows(result['trace'])) {
    (assets[step['asset']] ??= []).add(step);
  }
  final labels = {
    for (final a in _rows(snapshot['assets'])) a['id']: a['label'],
  };
  final input = snapshot['input'] as Json?;
  return [
    for (final entry in assets.entries)
      _property(
        labels[entry.key] as String? ?? 'Immobile senza denominazione',
        entry.value,
        snapshot,
        _rows(input?['assets']).where((a) => a['id'] == entry.key).toList(),
      ),
  ];
}

ReportSection _property(
  String title,
  List<Json> steps,
  Json snapshot,
  List<Json> input,
) {
  final types = <String>{};
  final taxes = <(String, String, String), _Exact>{};
  final grouped = <String, (List<Json>, Json?)>{};
  for (final step in steps) {
    final property =
        step['property'] as Json? ?? (input.length == 1 ? input.single : null);
    final code = property?['comune'];
    final category = property?['category'] as String? ?? '';
    if (property != null) {
      types.add(
        '${_town(snapshot, code)} · ${category.isNotEmpty ? category : _kinds[property['kind']] ?? 'Immobile'}',
      );
    }
    final phases = step['phase_amounts'] as Json? ?? const {};
    for (final phase in phases.entries) {
      for (final part in _rows(phase.value['parts'])) {
        final key = (
          phase.key,
          _town(snapshot, code),
          part['tributo'] as String,
        );
        final amount = _Exact.from(part['gross_cents'] as Json);
        taxes.update(key, (old) => old + amount, ifAbsent: () => amount);
      }
    }
    final grouping = jsonEncode(
      {...step}
        ..remove('month')
        ..remove('first_semester'),
    );
    (grouped[grouping] ??= (<Json>[], property)).$1.add(step);
  }
  final monthCount = steps.fold(
    0,
    (int sum, step) => sum + (step['months'] as int? ?? 0),
  );
  return (
    title: title,
    summary: [
      ...types,
      '$monthCount mesi',
      if (steps.every((step) => step['exempt'] == true)) 'Esente',
      for (final item in taxes.entries)
        '${item.key.$1 == 'annual' ? 'Annuo' : 'Acconto teorico'} lordo ${item.value.money} · ${item.key.$2} · ${item.key.$3}',
    ].join(' · '),
    details: [
      for (final (period, property) in grouped.values)
        _period(period, property, snapshot),
    ],
  );
}

String _period(List<Json> period, Json? property, Json snapshot) {
  final step = period.first;
  final phases = step['phase_amounts'] as Json?;
  final share = step['share'] as Json?;
  final factor = property?['tax_factor'] as Json?;
  final taxReduction = factor != null && factor['n'] != factor['d']
      ? " × ${factor['n']}/${factor['d']} (riduzione d’imposta)"
      : '';
  String phaseLine(String phase, Json calculation) {
    final amounts = _rows(calculation['parts']).map(
      (part) =>
          "${part['tributo']} ${(_Exact.from(part['gross_cents'] as Json) * period.length).money}",
    );
    return [
      '$phase ${percent(calculation['rate_per_100000'] as int)}%',
      if (amounts.isEmpty) '€ 0,00' else amounts.join(' · '),
      if (calculation['source'] case final String source) source,
    ].join(' · ');
  }

  return [
    [
      if (period.any((m) => m['month'] is int))
        period.map((m) => _months[(m['month'] as int) - 1]).join(', ')
      else
        '${step['months']} mesi',
      if (property != null) _town(snapshot, property['comune']),
      if (usages[property?['usage']] case final String use) use,
      if (share != null) 'Quota ${share['n']}/${share['d']}',
      if (step['exempt'] == true) 'Esente',
    ].join(' · '),
    if (step['base_cents'] case final Json base)
      'Base imponibile ${_Exact.from(base).money}',
    if (property?['basis_percent'] case final int basis)
      'Base imponibile = ${euro(property!['income_cents'] as int)} × (1 + ${property['uplift_percent']}%) × ${property['multiplier']}'
          '${basis == 100 ? '' : ' × $basis% (riduzione della base)'}',
    if (phases != null && phases.isNotEmpty)
      'Imposta lorda = base imponibile × quota × mesi / 12 × aliquota$taxReduction',
    if (phases?['annual'] case final Json annual) phaseLine('Annuo', annual),
    if (phases?['advance'] case final Json advance)
      phaseLine('Acconto teorico', advance),
    if (step['tax_cents'] case final Json tax when phases == null)
      'Imposta lorda disponibile ${_Exact.from(tax).money} per mese'
          '${step['rate_per_100000'] is int ? ' · ${percent(step['rate_per_100000'] as int)}%' : ''}',
    if (step['rate_source'] case final String source when phases == null)
      source,
    if (step['advance_rate_source'] case final String source
        when phases == null)
      'Fonte per l’acconto · $source',
    if (step['source'] case final String source when source.isNotEmpty) source,
  ].join('\n');
}

List<ReportSection> _settlements(Json result, Json snapshot) {
  final saldo = result['operation'] == 'saldo';
  String? adjustment(String label, Json? phase) {
    if (phase == null) return null;
    final gross = _Exact.from(phase['gross_cents'] as Json);
    final deduction = _Exact.from(phase['deduction_cents'] as Json);
    final threshold = _Exact.from(phase['threshold_cents'] as Json);
    final rounding = _Exact.from(phase['rounding_cents'] as Json);
    final minimum = phase['minimum'] as Json?;
    return [
      '$label · Lordo immobili ${gross.money}',
      if (!deduction.isZero) 'Detrazione −${deduction.money}',
      if (!threshold.isZero) 'Soglia −${threshold.money}',
      if (minimum != null)
        'Limite annuale ${minimum['inclusive'] == true ? '≤' : '<'} ${euro(minimum['cents'] as int)}',
      if (!rounding.isZero) 'Arrotondamento ${rounding.money}',
      'Dovuto ${euro(phase['rounded_cents'] as int)}',
    ].join(' · ');
  }

  return [
    for (final row in _rows(result['rows']))
      (
        title:
            "${_town(snapshot, row['comune'])} · tributo ${row['tributo']}"
            "${row['beneficiary'] == 'stato' ? ' · Stato' : ''}",
        summary: [
          _money('Imposta annuale', row['annual_cents']),
          _money('Acconto teorico', row['advance_cents']),
          if (saldo)
            _money('Conguaglio residuo', row['ordinary_balance_cents']),
          if (result['payment_candidate'] == true &&
              row['payment_line'] == true)
            _money('Rigo F24', row['payment_cents']),
        ].whereType<String>().join(' · '),
        details: [
          adjustment('Annuo', (row['settlement'] as Json?)?['annual'] as Json?),
          adjustment(
            'Acconto',
            (row['settlement'] as Json?)?['advance'] as Json?,
          ),
          if (saldo) ...[
            _money(
              'Acconto assunto come versato',
              row['assumed_advance_cents'],
            ),
            _money('Acconto dichiarato', row['declared_advance_cents']),
            _money('Acconto con quietanza', row['documented_advance_cents']),
            _money(
              'Acconto sottratto nel conguaglio',
              (row['settlement'] as Json?)?['advance_subtracted_cents'],
            ),
            _money(
              'Altri versamenti sul rigo',
              (row['settlement'] as Json?)?['other_paid_cents'],
            ),
            _money(
              'Acconto residuo da regolarizzare',
              row['advance_outstanding_cents'],
            ),
            if (row['threshold_review'] == true)
              'Verifica della soglia dell’acconto necessaria',
            if (row['ordinary_balance_cents'] == null)
              'Conguaglio da verificare',
          ] else
            _money('Versato sul rigo', row['paid_cents']),
          _money('Residuo contabile', row['remaining_cents']),
        ].whereType<String>().toList(),
      ),
  ];
}

class _Exact {
  _Exact(this.n, this.d);
  _Exact.from(Json value)
    : n = BigInt.parse(value['n'] as String),
      d = BigInt.parse(value['d'] as String);

  final BigInt n, d;
  bool get isZero => n == BigInt.zero;
  _Exact operator +(_Exact other) {
    final numerator = n * other.d + other.n * d;
    final denominator = d * other.d;
    final common = numerator.gcd(denominator);
    return _Exact(numerator ~/ common, denominator ~/ common);
  }

  _Exact operator *(int count) => _Exact(n * BigInt.from(count), d);

  String get money {
    if (n.remainder(d) == BigInt.zero) return euro((n ~/ d).toInt());
    final euros = d * BigInt.from(100);
    final millionths = n.abs() * BigInt.from(1000000);
    if (millionths.remainder(euros) == BigInt.zero) {
      final digits = (millionths ~/ euros).toString().padLeft(7, '0');
      final at = digits.length - 6;
      final whole = euro(
        int.parse(digits.substring(0, at)) * 100,
      ).split(',').first;
      final decimals = digits.substring(at).replaceFirst(RegExp(r'0+$'), '');
      return '${n.isNegative ? '−' : ''}$whole,$decimals';
    }
    final common = n.gcd(euros);
    return '${n ~/ common}/${euros ~/ common} €';
  }
}

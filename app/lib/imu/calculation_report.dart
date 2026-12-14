import 'dart:convert';

import '../native/engine.dart';
import 'civil_input.dart';
import 'presentation.dart';

typedef ReportAmounts = ({int? advance, int? balance, int? annual});
typedef ReportRow = ({
  String name,
  String? municipality,
  String? tribute,
  String? note,
  ReportAmounts amounts,
});
typedef ReportFact = ({String label, String value});
typedef ReportPeriod = ({String title, List<ReportFact> facts});
typedef ReportSource = ({String label, Uri? link, String? reference});
typedef _Tribute = (String, String);

const reportColumns = [
  'Immobile',
  'Tributo',
  'Acconto',
  'Saldo',
  'Imposta annuale',
];

class ReportProperty {
  ReportProperty(this.name, this.rows, this.periods);
  final String name;
  final List<ReportRow> rows;
  final List<ReportPeriod> periods;
}

class CalculationReport {
  factory CalculationReport(Json result, Json snapshot) =>
      _ReportBuilder(result, snapshot).build();

  CalculationReport._({
    required this.complete,
    required this.phase,
    required this.year,
    required this.date,
    required this.properties,
    required this.adjustments,
    required this.totals,
    required this.settlements,
    required this.f24Rows,
    required this.sources,
    required this.accontoNote,
  });

  final bool complete;
  final String phase, date;
  final int year;
  final List<ReportProperty> properties;
  final List<ReportRow> adjustments;
  final ReportAmounts totals;
  final List<(ReportRow, List<ReportFact>)> settlements;
  final List<Json> f24Rows;
  final List<ReportSource> sources;
  final String? accontoNote;

  static const legacyNotice =
      'Lo storico conserva gli importi originali. Alcuni importi per immobile potrebbero essere incompleti.';
  static const missingNote =
      'Il trattino indica un importo non calcolato o non ricostruibile.';
  static const adjustmentNote =
      'Le rettifiche collegano gli importi per immobile ai totali per Comune e tributo.';
}

List<Json> _rows(Object? raw) => (raw as List? ?? const []).cast<Json>();

String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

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

const _reliefs = {
  'it.740.principale': 'Abitazione principale esente',
  'it.759.categorie-e': 'Esenzione per categoria catastale',
  'it.758.terreno-esente': 'Terreno agricolo esente',
  'it.758.delimitazione': 'Terreno agricolo esente',
  'it.759.occupazione-abusiva': 'Esenzione per occupazione abusiva',
  'it.747.storico': 'Interesse storico o artistico',
  'it.747.inagibile': 'Fabbricato inagibile e inutilizzato',
  'it.747.comodato': 'Comodato agevolato',
  'it.760.concordato': 'Canone concordato',
  'it.178.48-pensione-estera':
      'Riduzione per pensione in convenzione internazionale',
};

class _ReportBuilder {
  _ReportBuilder(this.result, this.snapshot);
  final Json result, snapshot;
  late final year = result['year'] as int;
  late final operation = result['operation'] as String?;
  late final hasAdvance = operation != 'annual';
  late final hasAnnual = operation != 'acconto';
  late final hasBalance = operation == 'saldo';
  late final complete = [1, 2].contains(result['detail_version']);
  late final rows = _rows(result['rows']);
  late final settlements = {
    for (final row in rows)
      (row['comune'] as String, row['tributo'] as String): row,
  };
  final _sources = <ReportSource>{};
  final _missingAdvance = <String>{};

  String _town(String? code) =>
      (snapshot['municipalities'] as Json?)?[code] as String? ??
      code ??
      'Comune non disponibile';

  CalculationReport build() {
    final steps = <Object?, List<Json>>{};
    final inputs = <Object?, List<Json>>{};
    final labels = {
      for (final a in _rows(snapshot['assets'])) a['id']: a['label'] as String?,
    };
    for (final asset in _rows((snapshot['input'] as Json?)?['assets'])) {
      (inputs[asset['id']] ??= []).add(asset);
    }
    for (final step in _rows(result['trace'])) {
      (steps[step['asset']] ??= []).add(step);
      final phases = step['phase_amounts'] as Json?;
      if (hasBalance &&
          step['exempt'] != true &&
          step['first_semester'] == 1 &&
          phases != null &&
          phases['advance'] == null) {
        if ((step['property'] as Json?)?['comune'] case final String city)
          _missingAdvance.add(city);
      }
    }

    final ids = {...inputs.keys, ...steps.keys};
    final contributions = <Object?, Map<_Tribute, _Contribution>>{};
    final contributors = <_Tribute, Set<Object?>>{};
    final positiveContributions = <(_Tribute, String), int>{};
    for (final id in ids) {
      final entries = <_Tribute, _Contribution>{};
      contributions[id] = entries;
      for (final step in steps[id] ?? <Json>[]) {
        final property = step['property'] as Json?;
        if (property?['comune'] case final String code) {
          final phases = step['phase_amounts'] as Json?;
          for (final isAdvance in [true, false]) {
            final phase = phases?[isAdvance ? 'advance' : 'annual'] as Json?;
            for (final part in _rows(phase?['parts'])) {
              final trib = (code, part['tributo'] as String);
              (entries[trib] ??= _Contribution()).add(
                isAdvance,
                _Exact.from(part['gross_cents'] as Json),
                (part['deduction_cents'] as Json?) == null
                    ? null
                    : _Exact.from(part['deduction_cents'] as Json),
              );
              (contributors[trib] ??= {}).add(id);
            }
          }
        }
      }
      for (final entry in entries.entries) {
        for (final (phase, amount) in [
          ('advance', entry.value.advance),
          ('annual', entry.value.annual),
        ]) {
          if (amount.n != BigInt.zero)
            positiveContributions.update(
              (entry.key, phase),
              (count) => count + 1,
              ifAbsent: () => 1,
            );
        }
      }
    }

    final properties = <ReportProperty>[];
    final displayed = <_Tribute, List<ReportAmounts>>{};
    for (final id in ids) {
      final title = labels[id] ?? 'Immobile senza denominazione';
      final periods = steps[id] ?? const <Json>[];
      final historical = inputs[id] ?? const <Json>[];
      final propertyRows = <ReportRow>[];
      for (final entry in contributions[id]!.entries) {
        final trib = entry.key;
        final row = settlements[trib];
        final money = entry.value;
        final individual = contributors[trib]?.length == 1;
        final account = row?['settlement'] as Json?;
        _Exact afterDeduction(String phase, _Exact gross) {
          final attributed = phase == 'annual'
              ? money.annualDeduction
              : money.advanceDeduction;
          if (attributed != null) return gross - attributed;
          if (result['detail_version'] == 2) return gross;
          final calculation = account?[phase] as Json?;
          final deduction = calculation?['deduction_cents'] as Json?;
          return positiveContributions[(trib, phase)] == 1 &&
                  gross.n != BigInt.zero &&
                  deduction != null
              ? gross - _Exact.from(deduction)
              : gross;
        }

        final annual = afterDeduction('annual', money.annual);
        final advance = afterDeduction('advance', money.advance);
        final canAdvance =
            hasAdvance &&
            !_missingAdvance.contains(trib.$1) &&
            (row == null || row['advance_cents'] is int);
        final settledBalance = row?['ordinary_balance_cents'] as int?;
        final allocated =
            individual &&
            settledBalance != null &&
            row?['unallocated_payment'] != true &&
            row?['advance_late_unallocated'] != true;
        final amounts = (
          advance: canAdvance ? advance.cents : null,
          balance: hasBalance && canAdvance
              ? (allocated ? settledBalance : (annual - advance).cents)
              : null,
          annual: hasAnnual ? annual.cents : null,
        );
        final sharedDeduction =
            result['detail_version'] != 2 &&
            ['advance', 'annual'].any((phase) {
              final deduction =
                  (account?[phase] as Json?)?['deduction_cents'] as Json?;
              return (positiveContributions[(trib, phase)] ?? 0) > 1 &&
                  deduction != null &&
                  deduction['n'] != '0';
            });
        final notes = [
          if (hasBalance && amounts.balance != null && !allocated)
            'Saldo teorico',
          if (sharedDeduction) 'Detrazione sul rigo',
        ];
        propertyRows.add((
          name: title,
          municipality: _town(trib.$1),
          tribute: trib.$2,
          note: notes.isEmpty ? null : notes.join('. '),
          amounts: amounts,
        ));
        (displayed[trib] ??= []).add(amounts);
      }
      if (propertyRows.isEmpty)
        propertyRows.add(_withoutTribute(title, periods, historical));
      properties.add(
        ReportProperty(title, propertyRows, _periods(periods, historical)),
      );
    }

    final adjustments = <ReportRow>[];
    final explained = <(ReportRow, List<ReportFact>)>[];
    for (final entry in settlements.entries) {
      final row = entry.value;
      final trib = entry.key;
      final accounted = (
        advance:
            row['advance_cents'] as int? ??
            (!complete && !hasAnnual ? row['due_cents'] as int? : null),
        balance: row['ordinary_balance_cents'] as int?,
        annual:
            row['annual_cents'] as int? ??
            (hasAnnual ? row['due_cents'] as int? : null),
      );
      final contributions = displayed[trib] ?? const <ReportAmounts>[];
      final facts = _settlementFacts(row);
      final totalRow = (
        name: _town(trib.$1),
        municipality: null,
        tribute: trib.$2,
        note: null,
        amounts: accounted,
      );
      explained.add((totalRow, facts));
      if (!complete) continue;
      int? difference(int? target, int? Function(ReportAmounts) select) {
        if (target == null ||
            contributions.any((value) => select(value) == null))
          return null;
        return target -
            contributions.fold<int>(
              0,
              (total, value) => total + select(value)!,
            );
      }

      final diff = (
        advance: difference(accounted.advance, (a) => a.advance),
        balance: difference(accounted.balance, (a) => a.balance),
        annual: difference(accounted.annual, (a) => a.annual),
      );
      final paid = operation == 'acconto' ? row['paid_cents'] as int? ?? 0 : 0;
      final hasDifference = [
        diff.annual,
        diff.advance,
        diff.balance,
      ].any((amount) => amount != null && amount != 0);
      if (hasDifference || paid > 0) {
        final account = row['settlement'] as Json?;
        bool includes(String code) => ['advance', 'annual'].any((phase) {
          final amount = (account?[phase] as Json?)?[code] as Json?;
          return amount != null && amount['n'] != '0';
        });
        final note = [
          if (hasDifference &&
              includes('deduction_cents') &&
              [
                'advance',
                'annual',
              ].any((phase) => (positiveContributions[(trib, phase)] ?? 0) > 1))
            'Detrazione',
          if (hasDifference && includes('threshold_cents')) 'Soglia',
          if (hasDifference && includes('rounding_cents')) 'Arrotondamento',
          if (paid > 0) 'Acconto già versato ${euro(paid)}',
          if (diff.balance != null &&
              diff.balance != 0 &&
              (account?['other_paid_cents'] as int? ?? 0) > 0)
            'Versamenti del saldo',
        ];
        adjustments.add((
          name: 'Rettifica di liquidazione',
          municipality: _town(trib.$1),
          tribute: trib.$2,
          note: note.isEmpty ? null : note.join(', '),
          amounts: diff,
        ));
      }
    }

    int? sum(int? Function(ReportAmounts) select) {
      if (explained.any((entry) => select(entry.$1.amounts) == null))
        return null;
      return explained.fold<int>(
        0,
        (amount, entry) => amount + select(entry.$1.amounts)!,
      );
    }

    final totals = (
      annual: hasAnnual ? sum((a) => a.annual) : null,
      advance: hasAdvance && _missingAdvance.isEmpty
          ? sum((a) => a.advance)
          : null,
      balance: hasBalance && _missingAdvance.isEmpty
          ? sum((a) => a.balance)
          : null,
    );
    _addSources('Arrotondamento', result['rounding_source']);
    _addSources('Scadenze e rate', result['installments_source']);
    return CalculationReport._(
      complete: complete,
      phase: phaseLabel(operation),
      year: year,
      date: displayDate(result['as_of'] as String?),
      properties: properties,
      adjustments: adjustments,
      totals: totals,
      settlements: explained,
      f24Rows: result['payment_candidate'] == true
          ? rows.where((row) => row['payment_line'] == true).toList()
          : [],
      sources: _sources.toList(),
      accontoNote: hasAdvance && totals.advance != null
          ? (rows.any((row) => (row['assumed_advance_cents'] as int? ?? 0) > 0)
                ? 'L’acconto calcolato è assunto come versato dove indicato nella liquidazione.'
                : 'La colonna Acconto mostra l’importo calcolato prima dei versamenti.')
          : null,
    );
  }

  ReportRow _withoutTribute(
    String title,
    List<Json> steps,
    List<Json> historical,
  ) {
    final source =
        (steps.firstOrNull?['property'] as Json?) ?? historical.firstOrNull;
    final code = source?['comune'] as String?;
    final excluded =
        steps.isEmpty || steps.every((step) => step['exempt'] == true);
    final noTax = excluded || complete;
    int? zero(bool phase) => noTax && phase ? 0 : null;
    final legacyAmount =
        !complete &&
            !excluded &&
            steps.isNotEmpty &&
            steps.every((step) => step['tax_cents'] is Json)
        ? steps
              .fold(
                _Exact.zero,
                (total, step) => total + _Exact.from(step['tax_cents'] as Json),
              )
              .cents
        : null;
    final note = steps.isEmpty
        ? (historical.isNotEmpty &&
                  historical.every((p) => p['right'] == 'bare')
              ? 'Non imponibile per nuda proprietà'
              : 'Nessun mese imponibile')
        : excluded
        ? steps.map((step) => _relief(step, source)).toSet().join('. ')
        : legacyAmount != null
        ? 'Importo lordo conservato nello storico'
        : 'Nessun rigo a debito';
    return (
      name: title,
      municipality: _town(code),
      tribute: null,
      note: note,
      amounts: (
        advance:
            zero(hasAdvance && !_missingAdvance.contains(code)) ??
            (!hasAnnual ? legacyAmount : null),
        balance: zero(hasBalance && !_missingAdvance.contains(code)),
        annual: zero(hasAnnual) ?? (hasAnnual ? legacyAmount : null),
      ),
    );
  }

  String _relief(Json step, Json? property) {
    if (step['rate_per_100000'] == 0) return 'Aliquota comunale zero';
    final mapped = (step['rule'] as String? ?? '')
        .split(', ')
        .map((id) => _reliefs[id])
        .whereType<String>()
        .toList();
    if (mapped.isNotEmpty) return mapped.join('. ');
    return switch (property?['usage']) {
      'appurtenance' => 'Pertinenza di abitazione principale esente',
      'main_home' => 'Abitazione principale esente',
      _ => 'Esenzione riconosciuta nel calcolo',
    };
  }

  List<ReportPeriod> _periods(List<Json> steps, List<Json> historical) {
    final groups = <String, (List<Json>, Json?)>{};
    for (final step in steps) {
      final property =
          step['property'] as Json? ??
          (historical.length == 1 ? historical.single : null);
      final key = jsonEncode(
        {...step}
          ..remove('month')
          ..remove('first_semester')
          ..remove('property')
          ..['property'] = property == null
              ? null
              : ({...property}
                  ..remove('from')
                  ..remove('until')),
      );
      (groups[key] ??= (<Json>[], property)).$1.add(step);
    }
    return [
      for (final (group, property) in groups.values) _period(group, property),
    ];
  }

  ReportPeriod _period(List<Json> group, Json? property) {
    final step = group.first;
    final facts = <ReportFact>[];
    void add(String label, String text) =>
        facts.add((label: label, value: text));
    final months = group.map((step) => step['month']).whereType<int>().toList()
      ..sort();
    final count = group.fold<int>(
      0,
      (n, item) => n + (item['months'] as int? ?? 0),
    );
    final contiguous =
        months.isNotEmpty && months.last - months.first + 1 == months.length;
    final title = months.isEmpty
        ? 'Periodo'
        : contiguous && months.length > 1
        ? '${_months[months.first - 1]} – ${_months[months.last - 1]}'
        : months.map((m) => _months[m - 1]).join(', ');
    if (property != null) {
      final category =
          _text(property['category']) ?? _kinds[property['kind']] ?? 'Immobile';
      add(
        'Comune e categoria',
        '${_town(property['comune'] as String?)} ($category)',
      );
      if (property['income_cents'] case final int income) {
        add(switch (property['kind']) {
          'terreno' => 'Reddito dominicale',
          'area' => 'Valore fiscale',
          _ => 'Rendita catastale',
        }, euro(income));
      }
      if (property['uplift_percent'] case final int uplift)
        add('Rivalutazione', '+$uplift%');
      if (property['multiplier'] case final int multiplier)
        add('Moltiplicatore', '× $multiplier');
    }
    if (step['base_cents'] case final Json base)
      add('Base imponibile', euro(_Exact.from(base).cents));
    if (step['share'] case final Json share)
      add('Quota imponibile', _Exact.from(share).percent);
    if (count > 0) add('Mesi di possesso', '$count');
    if (property?['basis_percent'] case final int value when value != 100) {
      add('Riduzione della base', '${100 - value}%');
    }
    if (property?['tax_factor'] case final Json reduction) {
      final factor = _Exact.from(reduction);
      if (factor.n != factor.d)
        add('Riduzione dell’imposta', (_Exact.one - factor).percent);
    }
    if (step['exempt'] == true) add('Agevolazione', _relief(step, property));

    final phases = step['phase_amounts'] as Json?;
    for (final (name, label, rateYear) in [
      ('annual', 'Anno', year),
      ('advance', 'Acconto', year - 1),
    ]) {
      if (phases?[name] case final Json phase) {
        final rate = '${percent(phase['rate_per_100000'] as int)}%';
        add('Aliquota $label ($rateYear)', rate);
        final amounts = [
          for (final part in _rows(phase['parts']))
            '${euro((_Exact.from(part['gross_cents'] as Json) * group.length).cents)} (${part['tributo']})',
        ];
        add(
          'Imposta lorda $label',
          amounts.isEmpty ? euro(0) : amounts.join(', '),
        );
        if (step['base_cents'] case final Json base) {
          final baseValue = euro(_Exact.from(base).cents);
          final share = (step['share'] as Json?) == null
              ? '100%'
              : _Exact.from(step['share'] as Json).percent;
          final factor = (property?['tax_factor'] as Json?) == null
              ? _Exact.one
              : _Exact.from(property!['tax_factor'] as Json);
          add(
            'Formula $label',
            '$baseValue × $share × $count mesi su 12 × $rate${factor.n == factor.d ? '' : ' × ${factor.percent}'}',
          );
        }
        _addSources('Aliquota $rateYear', phase['source']);
      }
    }
    if (phases == null) {
      if (step['rate_per_100000'] case final int rate)
        add('Aliquota $year', '${percent(rate)}%');
      _addSources('Aliquota $year', step['rate_source']);
      _addSources('Aliquota per l’acconto', step['advance_rate_source']);
    }
    _addSources('Norme e agevolazioni', step['source']);
    return (title: title, facts: facts);
  }

  List<ReportFact> _settlementFacts(Json row) {
    final account = row['settlement'] as Json?;
    final facts = <ReportFact>[];
    void add(String label, Object? amount) {
      if (amount is int && amount != 0)
        facts.add((label: label, value: euro(amount)));
    }

    for (final (key, label) in [('advance', 'acconto'), ('annual', 'annuo')]) {
      final settled = account?[key] as Json?;
      for (final (code, name, sign) in [
        ('deduction_cents', 'Detrazione', -1),
        ('threshold_cents', 'Soglia di versamento', -1),
        ('rounding_cents', 'Arrotondamento', 1),
      ]) {
        if (settled?[code] case final Json exact)
          add('$name $label', _Exact.from(exact).cents * sign);
      }
    }
    add('Acconto assunto come versato', row['assumed_advance_cents']);
    add('Acconto dichiarato', row['declared_advance_cents']);
    add('Acconto con quietanza', row['documented_advance_cents']);
    if (hasBalance) {
      add(
        'Acconto sottratto per il saldo',
        account?['advance_subtracted_cents'],
      );
      add('Altri versamenti sul rigo', account?['other_paid_cents']);
      add('Acconto da regolarizzare', row['advance_outstanding_cents']);
    } else {
      add('Già versato sul rigo', row['paid_cents']);
    }
    add('Residuo dopo i versamenti', row['remaining_cents']);
    if (row['threshold_review'] == true)
      facts.add((label: 'Soglia dell’acconto', value: 'Da verificare'));
    if (row['unallocated_payment'] == true ||
        row['advance_late_unallocated'] == true) {
      facts.add((
        label: 'Versamenti',
        value: 'Verifica a quale rata si riferiscono',
      ));
    }
    return facts;
  }

  void _addSources(String label, Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return;
    for (final part in raw.split(' · ')) {
      final match = RegExp(r'https?://[^\s]+').firstMatch(part);
      final url = match == null ? null : Uri.tryParse(match[0]!);
      final note = match == null
          ? part.trim()
          : part.replaceRange(match.start, match.end, '').trim();
      final host = url?.host ?? '';
      final name = host.contains('finanze.gov.it')
          ? 'MEF'
          : host.contains('normattiva.it')
          ? 'Normattiva'
          : host.contains('cortecostituzionale.it')
          ? 'Corte costituzionale'
          : host.replaceFirst('www.', '');
      _sources.add((
        label: name.isEmpty ? label : '$label ($name)',
        link: url,
        reference: note.isEmpty ? null : note,
      ));
    }
  }
}

class _Contribution {
  _Exact advance = _Exact.zero;
  _Exact annual = _Exact.zero;
  _Exact? advanceDeduction, annualDeduction;

  void add(bool first, _Exact value, _Exact? deduction) {
    if (first) {
      advance += value;
      if (deduction != null)
        advanceDeduction = (advanceDeduction ?? _Exact.zero) + deduction;
    } else {
      annual += value;
      if (deduction != null)
        annualDeduction = (annualDeduction ?? _Exact.zero) + deduction;
    }
  }
}

class _Exact {
  _Exact(this.n, this.d);
  _Exact.from(Json value)
    : n = BigInt.parse(value['n'] as String),
      d = BigInt.parse(value['d'] as String);

  final BigInt n, d;
  static final zero = _Exact(BigInt.zero, BigInt.one);
  static final one = _Exact(BigInt.one, BigInt.one);

  _Exact operator +(_Exact other) {
    final numerator = n * other.d + other.n * d;
    final denominator = d * other.d;
    final common = numerator.gcd(denominator);
    return _Exact(numerator ~/ common, denominator ~/ common);
  }

  _Exact operator -(_Exact other) => this + _Exact(-other.n, other.d);
  _Exact operator *(int count) => _Exact(n * BigInt.from(count), d);
  int get cents =>
      ((n.abs() * BigInt.two + d) ~/ (d * BigInt.two)).toInt() * n.sign;
  String get percent {
    final value = (this * 10000).cents;
    final decimals = (value.abs() % 100)
        .toString()
        .padLeft(2, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '${value ~/ 100}${decimals.isEmpty ? '' : ',$decimals'}%';
  }
}

bool isImuSimulation(Json result) =>
    result['unverified_publications'] != null ||
    result['fiscal_recovery_pending'] == true ||
    result['simulation_only'] == true;

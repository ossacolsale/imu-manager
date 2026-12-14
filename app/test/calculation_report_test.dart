import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/imu/calculation_report.dart';
import 'package:imu_manager/native/engine.dart';

void main() {
  const garage = <String, dynamic>{
    'id': 'garage',
    'comune': 'H501',
    'kind': 'fabbricato',
    'category': 'C/6',
    'usage': 'available',
    'circumstances_confirmed': true,
    'regime': 'imu',
    'right': 'ownership',
    'from': '2025-01-01',
    'income_cents': 6383,
    'numerator': 1,
    'denominator': 1,
    'changed': false,
  };
  final bundle =
      jsonDecode(File('assets/rules.json').readAsStringSync()) as Json;
  bundle['rates'] = (bundle['rates'] as List)
      .cast<Json>()
      .where((rate) => rate['comune'] != 'H501')
      .toList();

  final rates = [
    for (final year in [2025, 2026])
      {
        'year': year,
        'comune': 'H501',
        'scenario': 'ordinary',
        'category': 'C/6',
        'per_100000': 1060,
        'minimum': {'cents': 1200, 'inclusive': true},
        'source': 'Vettore sintetico C/6',
      },
  ];
  final snapshot = {
    'assets': [
      {'id': 'garage', 'label': 'Autorimessa'},
      {'id': 'garage2', 'label': 'Seconda autorimessa'},
    ],
    'municipalities': {'H501': 'Roma'},
  };
  Future<Json> calculate(
    String phase,
    List<Json> assets, {
    List<Json> payments = const [],
  }) => engine('calculate', {
    'bundle': bundle,
    'year': 2026,
    'operation': phase,
    'as_of': phase == 'acconto' ? '2026-06-11' : '2026-12-13',
    'subject': 'sintetico',
    'complete': true,
    'revised_assessment': true,
    'payments_confirmed': true,
    if (phase == 'saldo')
      'advance_mode': payments.isEmpty ? 'regular' : 'actual',
    'assets': assets,
    'payments': payments,
    'manual_rates': rates
        .where(
          (r) =>
              phase == 'saldo' ||
              r['year'] == (phase == 'acconto' ? 2025 : 2026),
        )
        .toList(),
  });

  test(
    'La detrazione ripartita tra abitazione e pertinenza riconcilia il rigo F24',
    () async {
      final home = {
        ...garage,
        'id': 'home',
        'comune': 'F205',
        'category': 'A/1',
        'usage': 'main_home',
        'income_cents': 50000,
      };
      final annex = {
        ...garage,
        'comune': 'F205',
        'usage': 'appurtenance',
        'main_home_id': 'home',
        'income_cents': 10000,
      };
      final result = await calculate('saldo', [home, annex]);
      final report = CalculationReport(result, snapshot);
      final property = report.properties
          .map((p) => p.rows.single.amounts.annual)
          .toList();
      // Lordo 571,20 + 114,24. Detrazione 200 ripartita in rapporto 5:1.
      expect(property, unorderedEquals([40453, 8091]));
      // Il rigo arrotonda a 485 euro. L'acconto arrotondato è 243 euro.
      expect(report.adjustments.single.amounts.annual, -44);
      expect(report.f24Rows.single['payment_cents'], 24200);
    },
  );

  test(
    'C/6 con rendita 63,83 al 100%, aliquota 1,06% e riconciliazione esatta',
    () async {
      final result = await calculate('saldo', [garage]);
      expect(result['status'], 'ok', reason: jsonEncode(result));
      final row = (result['rows'] as List).single as Json;
      for (final (phase, numerator, denominator) in [
        ('annual', 113668464, 1000000),
        ('advance', 56834232, 1000000),
      ]) {
        final amount = row['settlement'][phase]['gross_cents'] as Json;
        expect(
          BigInt.parse(amount['n'] as String) * BigInt.from(denominator),
          BigInt.parse(amount['d'] as String) *
              BigInt.from(numerator) *
              BigInt.from(100),
        );
      }
      final report = CalculationReport(result, snapshot);
      expect(report.properties.single.rows.single.amounts, (
        advance: 5683,
        balance: 5700,
        annual: 11367,
      ));
      expect(report.adjustments.single.amounts, (
        advance: 17,
        balance: 0,
        annual: 33,
      ));
      expect(report.totals, (advance: 5700, balance: 5700, annual: 11400));
      expect(report.f24Rows.single['payment_cents'], 5700);
      expect(report.properties.single.periods, hasLength(2));
    },
  );

  test(
    'Le rate mancanti e i versamenti cumulativi sono visibili senza ripartizioni',
    () async {
      final onlyAdvance = CalculationReport(
        await calculate('acconto', [garage]),
        snapshot,
      );
      expect(onlyAdvance.properties.single.rows.single.amounts, (
        advance: 5683,
        balance: null,
        annual: null,
      ));
      final onlyAnnual = CalculationReport(
        await calculate('annual', [garage]),
        snapshot,
      );
      expect(onlyAnnual.properties.single.rows.single.amounts, (
        advance: null,
        balance: null,
        annual: 11367,
      ));

      final shared = await calculate(
        'saldo',
        [
          garage,
          {...garage, 'id': 'garage2'},
        ],
        payments: [
          {
            'comune': 'H501',
            'tributo': '3918',
            'phase': 'acconto',
            'date': '2026-06-15',
            'cents': 11300,
          },
          {
            'comune': 'H501',
            'tributo': '3918',
            'phase': 'saldo',
            'date': '2026-12-12',
            'cents': 2000,
          },
        ],
      );
      expect(shared['status'], 'ok', reason: jsonEncode(shared));
      final report = CalculationReport(shared, snapshot);
      for (final asset in report.properties) {
        expect(asset.rows.single.amounts.balance, 5683);
        expect(asset.rows.single.note, contains('Saldo teorico'));
      }
      expect(report.adjustments.single.amounts.balance, -2066);
      expect(report.totals.balance, 9300);
      expect(report.f24Rows.single['payment_cents'], 9300);
    },
  );

  test(
    'Nello storico precedente le componenti conservate restano consultabili',
    () async {
      final result = await calculate('annual', [garage]);
      final saved = {
        ...result,
        'trace': [
          for (final raw in (result['trace'] as List).cast<Json>())
            {...raw}
              ..remove('phase_amounts')
              ..remove('property'),
        ],
      }..remove('detail_version');
      final report = CalculationReport(saved, {
        ...snapshot,
        'input': {
          'assets': [garage],
        },
      });
      expect(report.complete, isFalse);
      expect(report.properties.single.rows.single.tribute, isNull);
      expect(report.properties.single.rows.single.amounts.annual, 11367);
      expect(report.totals.annual, 11400);
    },
  );
}

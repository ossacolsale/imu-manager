import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/native/engine.dart';
import 'package:imu_manager/people/iban.dart';
import 'package:imu_manager/people/identity.dart';
import 'package:imu_manager/reports/documents.dart';
import 'package:imu_manager/reports/f24.dart';
import 'package:imu_manager/reports/f24a0.dart';
import 'package:imu_manager/reports/f24q.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const person = <String, dynamic>{
    'cf': 'SNTSMP80A42H501J',
    'first': 'Esempio',
    'last': 'Sintetico',
    'sex': 'F',
    'born': '1980-01-02',
    'birth_place': 'Roma',
    'birth_province': 'RM',
  };
  final assets =
      <Json>[
            {
              'id': 'abitazione',
              'comune': 'F205',
              'category': 'A/1',
              'usage': 'main_home',
              'income_cents': 50000,
            },
            {
              'id': 'capannone',
              'comune': 'L219',
              'category': 'D/1',
              'usage': 'available',
              'income_cents': 100000,
            },
            {
              'id': 'garage',
              'comune': 'F205',
              'category': 'C/2',
              'usage': 'available',
              'income_cents': 50000,
            },
            {
              'id': 'terreno',
              'comune': 'L219',
              'kind': 'terreno',
              'category': '',
              'usage': 'available',
              'income_cents': 4000,
              'inside_farmland_zone': false,
              'farmland_exemption': false,
            },
          ]
          .map(
            (asset) => {
              'regime': 'imu',
              'kind': 'fabbricato',
              'circumstances_confirmed': true,
              'right': 'ownership',
              'numerator': 1,
              'denominator': 1,
              'from': '2025-01-01',
              'changed': false,
              ...asset,
            },
          )
          .toList();
  final bundle =
      jsonDecode(File('assets/rules.json').readAsStringSync()) as Json;

  Future<Json> saldo(List<Json> selected) => engine('calculate', {
    'bundle': bundle,
    'year': 2026,
    'operation': 'saldo',
    'as_of': '2026-12-13',
    'subject': 'sintetico',
    'complete': true,
    'revised_assessment': true,
    'payments_confirmed': false,
    'advance_mode': 'regular',
    'assets': selected,
    'payments': [],
    'manual_rates': [],
  });

  Future<void> save(String name, List<int> bytes) async {
    if (Platform.environment['IMU_TEST_OUTPUT'] case final String root) {
      await File('$root/$name').writeAsBytes(bytes);
    }
  }

  test('IMU analitica e deleghe F24 generate da un calcolo sintetico', () async {
    final ordinary = await saldo([assets[2]]);
    expect(
      ordinary['payment_total_cents'],
      47900,
      reason: jsonEncode(ordinary),
    );
    final complex = await saldo(assets);
    expect(complex['status'], 'ok', reason: jsonEncode(complex));
    // €185 + €260 Stato + €103 Comune + €479 garage + €36 terreno.
    expect(complex['payment_total_cents'], 106300);
    expect(complex['detail_version'], 2);
    final rows = (complex['rows'] as List).cast<Json>();
    for (final (tributo, amount) in [
      ('3912', 18500),
      ('3925', 26000),
      ('3930', 10300),
      ('3918', 47900),
      ('3914', 3600),
    ]) {
      final row = rows.singleWhere((r) => r['tributo'] == tributo);
      expect(row['settlement']['f24_cents'], amount);
      expect(row['ordinary_balance_cents'], amount);
    }
    expect(
      rows.singleWhere((r) => r['tributo'] == '3912')['deduction_cents'],
      10000,
    );
    final d = (complex['trace'] as List).cast<Json>().firstWhere(
      (t) => t['asset'] == 'capannone',
    );
    final annual = d['phase_amounts']['annual'] as Json;
    expect(annual['parts'].map((p) => p['tributo']).toSet(), {'3925', '3930'});
    final date = DateTime(2026, 12, 16);
    final ordinaryFile = await telematicF24(ordinary, person, date);
    final historical = {...ordinary, 'detail_version': 1};
    final provisional = {...ordinary, 'payment_candidate': false};
    for (final blocked in [historical, provisional]) {
      await expectLater(
        officialF24([(blocked, person)], qr: true),
        throwsStateError,
      );
      await expectLater(
        Future.sync(() => telematicF24(blocked, person, date)),
        throwsStateError,
      );
    }
    expect(ordinaryFile.length, 7600);
    await save('ordinario.f24', ordinaryFile);
    final complexFile = await telematicF24(complex, person, date);
    expect(complexFile.length, 9500);
    expect(
      List.generate(5, (i) => String.fromCharCode(complexFile[i * 1900])),
      ['A', 'M', 'V', 'V', 'Z'],
    );
    await save('misto.f24', complexFile);
    const iban = 'IT55P0325800000000000000000';
    expect(validIban(iban), isTrue);
    expect(validIban('IT56P0325800000000000000000'), isFalse);
    await save(
      'iban.f24',
      await telematicF24(ordinary, person, date, iban: iban),
    );

    final legacy = {
      ...person,
      'born': (person['born'] as String).split('-').reversed.join('/'),
      'sex': ' ${(person['sex'] as String).toLowerCase()} ',
      'birth_province':
          ' ${(person['birth_province'] as String).toLowerCase()} ',
    };
    final legacyPdf = f24Data(complex, legacy);
    final canonicalPdf = f24Data(complex, person);
    expect(legacyPdf.person, canonicalPdf.person);
    expect(legacyPdf.rows, canonicalPdf.rows);
    expect(await telematicF24(complex, legacy, date), complexFile);
    final badProvince = {...legacy, 'birth_province': 'MILANO'};
    for (final use in [
      IdentityUse.archive,
      IdentityUse.pdf,
      IdentityUse.telematic,
    ]) {
      expect(
        () => validatedIdentity(badProvince, use: use),
        throwsA(
          isA<IdentityIssue>().having(
            (e) => e.field,
            'campo',
            'birth_province',
          ),
        ),
      );
    }
    expect(
      validatedIdentity({'first': 'Anna', 'last': 'Esempio'})['born'],
      isNull,
    );
    expect(legacyBirthDate('19800102'), '1980-01-02');
    expect(legacyBirthDate('02011980'), '1980-01-02');
    expect(legacyBirthDate('01/02/23'), isNull);
    expect(legacyBirthDate('1980-01-02 00:00:00.000'), '1980-01-02');

    final model = f24Data(complex, person);
    final qr = f24qText(model.person, model.rows);
    expect(qr, startsWith('F24Q2:'));
    await save('qr-riferimento.txt', ascii.encode(qr));
    await save(
      'delega-qr.pdf',
      await officialF24([(complex, person)], qr: true),
    );
    await save('anteprima.pdf', await f24Preview(complex, person));
    await save(
      'dettaglio.pdf',
      await analytical(complex, {
        'identity': person,
        'input': {'assets': assets},
        'assets': [
          for (final a in assets) {'id': a['id'], 'label': a['id']},
        ],
        'municipalities': {'L219': 'Torino', 'F205': 'Milano'},
      }),
    );

    // Exercise two PDF pages and a wide amount without changing a fiscal test vector.
    final stressRows = [
      for (var i = 0; i < 11; i++)
        {
          ...(ordinary['rows'] as List).single as Json,
          'payment_cents': 999999999,
        },
    ];
    await save(
      'piu-pagine.pdf',
      await officialF24([
        (
          {...ordinary, 'rows': stressRows, 'payment_total_cents': 10999999989},
          person,
        ),
      ], qr: true),
    );
  });

  test('Ravvedimento generato dal motore e tracciato contribuente', () async {
    final result = await engine('ravvedimento', {
      'bundle': bundle,
      'input': {
        'year': 2025,
        'phase': 'saldo',
        'date': '2026-01-15',
        'comune': 'F205',
        'tributo': '3918',
        'count': 1,
        'changed': false,
        'deduction_cents': 0,
        'due_cents': 100000,
        'scope_confirmed': true,
        'assessment_notified': false,
        'control_known': false,
        'payments': [
          {'date': '2025-12-12', 'principal_cents': 20000, 'settled': false},
        ],
      },
    });
    expect(result['payment_total_cents'], 81100);
    expect(() => f24Data(result, person), throwsStateError);
    final verified = {...result, 'payment_candidate': true};
    final sameDay = DateTime(2026, 1, 15, 23, 59, 59);
    final file = await telematicF24(
      verified,
      person,
      DateTime(2026, 1, 15),
      now: sameDay,
    );
    expect(file[3800 + 1056], 49); // flag ravvedimento del primo rigo EL
    await save('ravvedimento.f24', file);
    final midnight = DateTime(2026, 1, 16);
    expect(() => f24Data(verified, person, now: midnight), throwsStateError);
    expect(
      f24Data(verified, person, preview: true, now: midnight).rows,
      hasLength(1),
    );
    await expectLater(
      Future.sync(
        () => telematicF24(
          verified,
          person,
          DateTime(2026, 1, 15),
          now: midnight,
        ),
      ),
      throwsStateError,
    );
    await expectLater(
      officialF24([
        ({...verified, 'date': '2000-01-01'}, person),
      ], qr: true),
      throwsStateError,
    );
    await expectLater(
      Future.sync(
        () =>
            telematicF24(verified, person, DateTime(2026, 1, 16), now: sameDay),
      ),
      throwsStateError,
    );
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/assets/shares.dart';
import 'package:imu_manager/assets/variations.dart';
import 'package:imu_manager/imu/municipal_contribution.dart';
import 'package:imu_manager/imu/mef.dart';
import 'package:imu_manager/native/engine.dart';
import 'package:imu_manager/reports/f24.dart';
import 'package:imu_manager/storage/db.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Archive db;
  late String seller, buyer;

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('imu-variazioni-');
    db = await Archive.open(directory);
    addTearDown(() async {
      await db.close();
      await directory.delete(recursive: true);
    });
    await db.savePerson({'first': 'Mario', 'last': 'Rossi'});
    await db.savePerson({'first': 'Bruno', 'last': 'Esempio'});
    final people = await db.people();
    seller = people.singleWhere((p) => p['first'] == 'Mario')['id'] as String;
    buyer = people.singleWhere((p) => p['first'] == 'Bruno')['id'] as String;
  });

  Future<Json> property(
    String label, {
    String kind = 'fabbricato',
    String category = 'C/2',
    String usage = 'available',
    Json facts = const {},
    String code = 'A028',
    int income = 50000,
  }) async {
    final id = await db.saveHolding(
      {
        'label': label,
        'kind': kind,
        'comune': code,
        'category': category,
        'income_cents': income,
        'valid_from': '2025-01-01',
      },
      {
        'persona': seller,
        'right_type': 'ownership',
        'numerator': 1,
        'denominator': 1,
        'valid_from': '2025-01-01',
        'usage': usage,
        'changed': 0,
        'confirmed': 1,
        ...facts,
      },
    );
    return (await db.properties()).singleWhere((p) => p['id'] == id);
  }

  test(
    'Trasferimento su due immobili e visura atomici fino al PDF F24',
    () async {
      final a = await property('Deposito');
      final b = await property('Magazzino');
      final id = a['id'] as String;
      final bId = b['id'] as String;
      final one = (await db.titles(id)).single;
      final two = (await db.titles(bId)).single;
      final movement =
          planTransfers(
                [
                  (
                    asset: a,
                    seller: one,
                    buyer: buyer,
                    share: Share(BigInt.one, BigInt.two),
                  ),
                  (asset: b, seller: two, buyer: null, share: Share.one),
                ],
                {
                  id: [one],
                  bId: [two],
                },
                '2026-07-01',
              )
              .map(
                (item) => item.after?['persona'] == buyer
                    ? (
                        asset: item.asset,
                        before: item.before,
                        after: <String, dynamic>{
                          ...item.after!,
                          'usage': 'available',
                        },
                        effective: item.effective,
                        transferOut: item.transferOut,
                      )
                    : item,
              )
              .toList();
      final previous = (await db.cadastralHistory(id)).single;
      final valuation = (
        before: previous,
        after: <String, dynamic>{...previous, 'income_cents': 100000},
        event: 'correction',
        effective: '2026-07-01',
      );
      await expectLater(
        db.registerVariations(
          event: 'sale',
          eventDate: '2026-07-01',
          titles: movement,
          cadastral: [valuation, valuation],
        ),
        throwsStateError,
      );
      expect((await db.titles(id)).single['id'], one['id']);
      expect((await db.cadastralHistory(id)).single['income_cents'], 50000);

      await db.registerVariations(
        event: 'sale',
        eventDate: '2026-07-01',
        titles: movement,
        cadastral: [valuation],
      );
      expect(
        (await db.cadastralHistory(id)).map((row) => row['income_cents']),
        [100000, 50000],
      );
      expect(
        (await db.titles(id))
            .where((row) => row['valid_from'] == '2026-07-01')
            .map((row) => Share.of(row).label),
        ['50%', '50%'],
      );
      final request = await db.assemble(
        buyer,
        2026,
        'saldo',
        true,
        DateTime(2026, 12, 14),
        paymentsConfirmed: true,
        advanceMode: 'actual',
      );
      // 1.000 × 1,05 × 160 × 1,06% × 1/2 di quota × 6/12 = 445,20.
      final result = await engine('calculate', request);
      expect(
        result['payment_total_cents'],
        44500,
        reason: jsonEncode(result['diagnostic']),
      );
      expect(result['payment_candidate'], isTrue);
      final pdf = await officialF24([
        (
          result,
          {
            'first': 'Mario',
            'last': 'Rossi',
            'cf': 'RSSMRA80A01H501U',
            'born': '1980-01-01',
            'sex': 'M',
            'birth_place': 'ROMA',
            'birth_province': 'RM',
          },
        ),
      ]);
      expect(ascii.decode(pdf.take(4).toList()), '%PDF');
    },
  );

  test('Cambio casa con pertinenze e verifica della categoria', () async {
    final old = await property(
      'Casa precedente',
      category: 'A/2',
      usage: 'main_home',
    );
    final oldAnnex = await property(
      'Garage precedente',
      category: 'C/6',
      usage: 'appurtenance',
      facts: {'main_home': old['id']},
    );
    final home = await property(
      'Casa nuova',
      category: 'A/2',
      facts: {'retired_care': false},
    );
    final annex = await property('Garage nuovo', category: 'C/6');
    final dates = {seller: (residence: '2026-07-01', dwelling: '2026-07-01')};
    final destinations = {
      for (final p in [old, oldAnnex])
        (await db.titles(p['id'] as String)).single['id'] as String:
            'available',
    };
    await expectLater(
      db.planMainHome(
        home: home,
        appurtenances: [annex],
        dates: dates,
        previousUses: destinations,
        included: ['C/6'],
      ),
      throwsStateError,
    );
    final plan = await db.planMainHome(
      home: home,
      appurtenances: [annex],
      dates: dates,
      previousUses: destinations,
    );
    await db.registerVariations(
      event: 'home',
      eventDate: '2026-06-30',
      titles: plan,
    );
    final registered = (await db.titles(home['id'] as String)).last;
    expect(registered['legal_date'], '2026-06-30');
    expect(registered['valid_from'], '2026-07-01');
    expect(registered['residence_date'], '2026-07-01');
    expect(
      (await db.titles(oldAnnex['id'] as String)).last['main_home'],
      isNull,
    );
    final corrected = (await db.titles(old['id'] as String)).last;
    await db.saveHolding(old, {
      ...corrected,
      'retired_care': false,
    }, replace: corrected['id'] as String);
    final result = await engine(
      'calculate',
      await db.assemble(seller, 2026, 'annual', true, DateTime(2026, 12, 14)),
    );
    // Quattro semestri imponibili su basi da €84.000 all’1,06%.
    expect(
      result['rows'][0]['annual_cents'],
      178100,
      reason: jsonEncode(result['diagnostic']),
    );
  });

  test(
    'Ravvedimento legato al debito e bloccato dopo rettifica del titolo',
    () async {
      final garage = await property('Deposito da rettificare');
      final request = await db.assemble(
        seller,
        2026,
        'acconto',
        true,
        DateTime(2026, 6, 20),
      );
      final result = await engine('calculate', request);
      final row = (result['rows'] as List).single as Json;
      expect(row['debt_verified'], isTrue);
      expect(result['payment_candidate'], isFalse);
      final archived = await db.saveCalculation(request, result);
      final input = <String, dynamic>{
        'calculation_id': archived['id'],
        'year': 2026,
        'phase': 'acconto',
        'date': '2026-07-14',
        'comune': 'A028',
        'tributo': '3918',
        'count': 1,
        'changed': false,
        'deduction_cents': 0,
        'due_cents': 44500,
        'scope_confirmed': true,
        'assessment_notified': false,
        'control_known': false,
      };
      final first = await db.previewRavvedimento(
        seller,
        input,
        requireOrigin: true,
        now: DateTime(2026, 7, 14, 23, 59, 59),
      );
      expect(
        first['payment_candidate'],
        isTrue,
        reason: jsonEncode(first['diagnostic']),
      );
      final expired = await db.previewRavvedimento(
        seller,
        input,
        requireOrigin: true,
        now: DateTime(2026, 7, 15),
      );
      expect(expired['payment_total_cents'], 45100);
      expect(expired['payment_candidate'], isFalse);
      expect(expired['payment_date_elapsed'], isTrue);
      final current = (await db.titles(garage['id'] as String)).single;
      await db.saveHolding(garage, {
        ...current,
        'right_type': 'bare',
      }, replace: current['id'] as String);
      final stale = await db.previewRavvedimento(
        seller,
        input,
        requireOrigin: true,
      );
      expect(stale['diagnostic']['code'], 'stale_ravvedimento_debt');
      expect((await db.history()).first['id'], archived['id']);
      // La scadenza del prospetto non impedisce di registrare una quietanza.
      await db.registerRavvedimento(
        seller,
        {...input}..remove('calculation_id'),
        first,
        'SINTETICA-07',
      );
      expect(
        (await db.paymentsFor(seller, 2026)).single['principal_cents'],
        44500,
      );
    },
  );

  test(
    'Un contributo passa i test sintetici e resta separato dalle regole attive',
    () async {
      final data = await File('assets/municipal-example.json').readAsString();
      final contribution = await MunicipalContribution.validate(
        data,
        db.bundle,
        expectedCode: 'F205',
        expectedYear: 2026,
      );
      expect(contribution.passed, 1);
      expect(
        db.bundle['rates'],
        isNot(equals(contribution.apply(db.bundle)['rates'])),
      );
      await expectLater(
        MunicipalContribution.validate(
          data.replaceFirst('95800', '95700'),
          db.bundle,
        ),
        throwsStateError,
      );
    },
  );

  test(
    'Il digest del prospetto non convalida la soglia salvata a giugno',
    () async {
      final garage = await property(
        'Deposito sotto soglia',
        code: 'F205',
        income: 1150,
      );
      final prior = (await db.titles(garage['id'] as String)).single;
      await db.saveHolding(garage, {
        ...prior,
        'valid_from': '2026-07-01',
      }, replace: prior['id'] as String);
      final reviewed = db.rules.mef[2026]!.reviewed('F205')!;
      final req = await db.assemble(
        seller,
        2026,
        'saldo',
        true,
        DateTime(2026, 12, 14),
        advanceMode: 'actual',
        paymentsConfirmed: true,
        acquiredRates: {
          (2026, 'F205'): {
            'status': 'effective',
            'parser_version': mefParserVersion,
            'sha256': reviewed['sha256'],
            'regulation': {
              'status': 'usable',
              'checked_on': '2026-06-11',
              'verified_for_year': 2026,
              'minimum_cents': 1000,
              'inclusive': 1,
            },
          },
        },
      );
      // €11,50 × 1,05 × 160 × 1,14% × 6/12 = €11,0124. Soglia ufficiale inclusiva €12.
      final result = await engine('calculate', req);
      expect(result['remaining_cents'], 0);
      expect(result['payment_candidate'], isFalse);
    },
  );

  test(
    'Studenti a Torino e delimitazione di Scandicci applicata all’acconto',
    () async {
      final apartment = await property(
        'Contratto studenti',
        code: 'L219',
        category: 'A/2',
        usage: 'agreed_rent',
        facts: {
          'agreed_contract': 'student',
          'agreed_documented': true,
          'contract_registered': true,
          'reception_provider': false,
        },
      );
      final rent = (await db.titles(apartment['id'] as String)).single;
      await db.saveHolding(apartment, {
        ...rent,
        'valid_from': '2026-07-01',
      }, replace: rent['id'] as String);
      final settled = await engine(
        'calculate',
        await db.assemble(
          seller,
          2026,
          'saldo',
          true,
          DateTime(2026, 12, 14),
          advanceMode: 'irregular',
          paymentsConfirmed: true,
        ),
      );
      // €84.000 × 0,575% × 75% × 6/12 = €181,125.
      expect(
        settled['payment_total_cents'],
        18100,
        reason: jsonEncode(settled['diagnostic']),
      );
      await property(
        'Terreno in zona esente',
        code: 'B962',
        kind: 'terreno',
        category: '',
        income: 10000,
        facts: {'inside_farmland_zone': true, 'farmland_exemption': false},
      );
      final advance = await engine(
        'calculate',
        await db.assemble(seller, 2026, 'acconto', true, DateTime(2026, 6, 16)),
      );
      expect(advance['status'], 'ok');
      expect(advance['remaining_cents'], 0);
    },
  );
  test(
    'Un nuovo contratto azzera le conferme dipendenti, lo stesso le conserva',
    () async {
      final unit = await property(
        'Locazione a Milano',
        code: 'F205',
        category: 'A/2',
        usage: 'agreed_rent',
        facts: {
          'agreed_contract': 'art2',
          'agreed_documented': true,
          'contract_registered': true,
          'tenant_main_confirmed': true,
          'reception_provider': false,
          'commercial_works_zone': false,
        },
      );
      final id = unit['id'] as String;
      final original = (await db.titles(id)).single;
      await db.registerVariations(
        event: 'rent_existing',
        eventDate: '2026-04-01',
        titles: [reviseTitle(unit, original, {}, '2026-04-01')],
      );
      final existing = (await db.titles(id)).last;
      expect(existing['agreed_documented'], isTrue);
      expect(existing['tenant_main_confirmed'], isTrue);
      await db.registerVariations(
        event: 'rent',
        eventDate: '2026-07-01',
        titles: [reviseTitle(unit, existing, {}, '2026-07-01')],
      );
      final periods = await db.titles(id);
      expect(periods[1]['agreed_documented'], isTrue);
      final renewed = periods.last;
      for (final field in [
        'agreed_contract',
        'agreed_documented',
        'contract_registered',
        'tenant_main_confirmed',
        'reception_provider',
      ]) {
        expect(renewed[field], isNull, reason: field);
      }
      expect(renewed['commercial_works_zone'], isFalse);
      final result = await engine(
        'calculate',
        await db.assemble(
          seller,
          2026,
          'saldo',
          true,
          DateTime(2026, 12, 14),
          paymentsConfirmed: true,
          advanceMode: 'irregular',
        ),
      );
      expect(result['diagnostic']['code'], 'unverified_rental_contract');
    },
  );

  test(
    'Ravvedimento del saldo richiede la riconciliazione dell’acconto eccedente',
    () async {
      await property('Deposito a Milano', code: 'F205');
      final paid = DateTime(2025, 11, 1);
      Future<void> record({Json? settlement}) => db.saveActualPayment(
        persona: seller,
        year: 2025,
        comune: 'F205',
        tributo: '3918',
        cents: 60000,
        date: paid,
        phase: 'acconto',
        receipt: 'SINTETICA',
        settlement: settlement,
      );
      Future<(Json, Json)> liquidation() async {
        final request = await db.assemble(
          seller,
          2025,
          'saldo',
          true,
          DateTime(2025, 12, 14),
          advanceMode: 'irregular',
          paymentsConfirmed: true,
        );
        final result = await engine('calculate', request);
        expect(
          result['status'],
          'ok',
          reason: jsonEncode(result['diagnostic']),
        );
        return (await db.saveCalculation(request, result), result);
      }

      Future<Json> preview(Json saved, Json row) => db.previewRavvedimento(
        seller,
        {
          'calculation_id': saved['id'],
          'year': 2025,
          'phase': 'saldo',
          'date': '2026-12-14',
          'comune': 'F205',
          'tributo': '3918',
          'count': 1,
          'changed': false,
          'deduction_cents': 0,
          'due_cents': row['saldo_due_cents'],
          'scope_confirmed': true,
          'assessment_notified': false,
          'control_known': false,
          'boundary_evidence': {
            'criterion': 'national',
            'source': 'Disciplina locale sintetica per la prova',
          },
        },
        requireOrigin: true,
        now: DateTime(2026, 12, 14),
      );
      await record();
      final (saved, uncertain) = await liquidation();
      final uncertainRow = uncertain['rows'][0] as Json;
      expect(uncertainRow['assessment_verified'], isTrue);
      expect(uncertainRow['balance_reconciled'], isFalse);
      expect(uncertainRow['debt_verified'], isFalse);
      expect(uncertain['payment_candidate'], isFalse);
      expect(
        (await preview(saved, uncertainRow))['diagnostic']['code'],
        'unallocated_late',
      );

      // Ripartizione sintetica della stessa quietanza, acquisita dall'ufficio.
      await record(
        settlement: {
          'date': '2025-11-01',
          'payment_total_cents': 60000,
          'principal_cents': 58000,
          'penalty_cents': 1700,
          'interest_cents': 300,
        },
      );
      final (updated, reconciled) = await liquidation();
      final row = reconciled['rows'][0] as Json;
      expect(row['advance_cents'], 47900);
      expect(row['balance_reconciled'], isTrue);
      expect(row['saldo_due_cents'], 37800);
      final late = await preview(updated, row);
      expect(late['principal_cents'], 37800);
      expect(late['payment_candidate'], isTrue);
    },
  );

  test(
    'Backup ripristinabile con evidenza di corruzione e sospensione fiscale',
    () async {
      await property('Deposito nel backup');
      final request = await db.assemble(
        seller,
        2026,
        'saldo',
        true,
        DateTime(2026, 12, 14),
        advanceMode: 'regular',
      );
      final calculation = await db.saveCalculation(
        request,
        await engine('calculate', request),
      );
      final store = db.fiscalStore.directory;
      await store.create(recursive: true);
      await File('${store.path}/4.json').writeAsString('corrotto');
      final backup = await db.backup();
      final files = (jsonDecode(utf8.decode(backup)) as Json)['files'] as Json;
      expect(files.keys, contains('fiscal-recovery/4.json'));
      expect(files.keys, isNot(contains('fiscal-rules/4.json')));

      final path = await Directory.systemTemp.createTemp(
        'imu-restore-recovery-',
      );
      addTearDown(() => path.delete(recursive: true));
      final target = await Archive.open(path);
      final restored = await target.restore(backup);
      addTearDown(restored.close);
      expect(restored.fiscalRecoveryPending, isTrue);
      expect(restored.rules.version, 3);
      expect(
        (await restored.properties()).single['label'],
        'Deposito nel backup',
      );
      expect((await restored.history()).single['id'], calculation['id']);
      final simulation = await engine(
        'calculate',
        await restored.assemble(
          seller,
          2026,
          'saldo',
          true,
          DateTime(2026, 12, 14),
          advanceMode: 'regular',
        ),
      );
      expect(simulation['status'], 'ok');
      expect(simulation['payment_candidate'], isFalse);
      expect(simulation['fiscal_recovery_pending'], isTrue);
    },
  );
}

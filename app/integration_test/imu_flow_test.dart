import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/main.dart';
import 'package:imu_manager/imu/calculations.dart';
import 'package:imu_manager/imu/mef.dart';
import 'package:imu_manager/imu/mef_parser.dart';
import 'package:imu_manager/native/engine.dart';
import 'package:imu_manager/reports/documents.dart';
import 'package:imu_manager/reports/f24.dart';
import 'package:imu_manager/people/picker.dart';
import 'package:imu_manager/imu/civil_input.dart';
import 'package:imu_manager/imu/presentation.dart';
import 'package:imu_manager/storage/location.dart';
import 'package:imu_manager/storage/db.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Saldo 2026 con acconto autonomo, F24 e ripristino', (
    tester,
  ) async {
    final path = Platform.environment['IMU_TEST_OUTPUT'];
    final root = await Directory.systemTemp.createTemp('imu-integrazione-');
    final opened = Archive.open(root);
    await tester.pumpWidget(ImuManager(opened));
    final db = await opened;
    addTearDown(() async {
      await root.delete(recursive: true);
    });
    Future<Finder> visible(String label) async {
      final finder = find.text(label);
      for (
        var attempt = 0;
        attempt < 60 && finder.evaluate().isEmpty;
        attempt++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        finder,
        findsWidgets,
        reason:
            'Elemento assente: $label. '
            'Testi visibili: ${tester.widgetList<Text>(find.byType(Text)).map((w) => w.data).whereType<String>().join(' | ')}',
      );
      return finder.last;
    }

    Future<void> tap(String label) async {
      final target = await visible(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> putDate(String label, String date) async {
      await tap(label);
      await tester.enterText(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            )
            .last,
        date,
      );
      await tap('Usa data');
    }

    await tester.pumpAndSettle();
    await tap('Aggiungi un immobile');
    await tap('Cerca Comune');
    await tester.enterText(find.byType(TextField).last, 'F205');
    await tester.pumpAndSettle();
    await tap('MILANO (MI)');
    await tap('Continua');
    final inputs = find.byType(TextFormField);
    await tester.enterText(inputs.at(0), 'Casa sintetica');
    await tester.enterText(inputs.at(1), 'A/2');
    await tester.enterText(inputs.at(2), '500,00');
    await tap('Continua');
    await tap('Scegli una persona');
    await tap('Aggiungi una persona');
    await tester.enterText(inputs.at(0), 'Ada');
    await tester.enterText(inputs.at(1), 'Esempio');
    await tap('Salva persona');
    await tap('Ada Esempio');
    await tap('Continua');
    await tester.enterText(inputs.first, '100%');
    await putDate('Primo giorno di possesso', '01/01/2026');
    await tap('Continua');
    await tap('Uso per questo periodo');
    await tap('A disposizione');
    await tap('È l’unica abitazione non locata di un ricoverato permanente?');
    await tap('No');
    await tap('Continua');
    await tap('Salva immobile e titolari');
    await tap('Calcolo');
    await tap('Scegli una persona o un gruppo');
    await tap('Ada Esempio');
    await tap('Continua');
    await tap('Confermo di aver incluso tutti gli immobili della persona.');
    await tap('Registra acconto già versato');
    await tap('Scegli il Comune');
    await tester.enterText(find.byType(TextField).last, 'F205');
    await tester.pumpAndSettle();
    await tap('MILANO (MI)');
    await tap('Codice tributo');
    await tap('3918 · Altri fabbricati');
    await putDate('Data effettiva', '16/06/2026');
    final amount = find.widgetWithText(
      TextFormField,
      'Importo effettivo in euro',
    );
    await tester.ensureVisible(amount);
    await tester.enterText(amount, '479,00');
    await tap('Registra');
    await visible(
      'Abbiamo trovato acconti registrati. Il calcolo propone di usarli.',
    );
    final selected = (await db.people()).single['id'] as String;
    final proposed = await db.assemble(
      selected,
      2026,
      'saldo',
      true,
      DateTime(2026, 12, 11),
      paymentsConfirmed: true,
    );
    final computed = await engine('calculate', proposed);
    expect(computed['status'], 'ok', reason: jsonEncode(computed));
    expect(computed['payment_candidate'], true);
    expect(computed['remaining_cents'], 47900);
    await tap('Calcola IMU');
    await visible('Calcolo salvato');
    expect(find.textContaining('€ 479,00'), findsWidgets);
    final now = DateTime.now();
    if (now.year == 2026 &&
        (now.month == 11 || now.month == 12 && now.day <= 16)) {
      await visible('Righi F24 da riportare');
      await tap('Copia righi F24');
      await visible('Righi F24 copiati.');
      final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
      expect(clipboard?.text, contains('F205 · Tributo 3918 · Anno 2026'));
      expect(clipboard?.text, contains('Totale a debito € 479,00'));
    }

    final calc = (await db.history()).single;
    final result = jsonDecode(calc['result'] as String) as Json;
    final snapshot = jsonDecode(calc['request'] as String) as Json;
    final preview = await f24Preview(result, snapshot['identity'] as Json);
    final report = await analytical(result, snapshot);
    expect(ascii.decode(preview.take(4).toList()), '%PDF');
    expect(ascii.decode(report.take(4).toList()), '%PDF');
    await db.saveDocument(
      calc['id'] as String,
      'f24_preview',
      f24Version,
      preview,
    );
    if (path != null) {
      await File('$path/f24.pdf').writeAsBytes(preview);
      await File('$path/prospetto.pdf').writeAsBytes(report);
      final identity = <String, dynamic>{
        'first': 'Mario',
        'last': 'Rossi',
        'cf': 'RSSMRA80A01H501U',
        'born': '1980-01-01',
        'sex': 'M',
        'birth_place': 'Roma',
        'birth_province': 'RM',
        'birth_code': 'H501',
      };
      final example = {
        ...computed,
        'rows': [
          {
            ...(computed['rows'] as List).single as Json,
            'changed': true,
            'tributo': '3912',
            'deduction_cents': 1250,
          },
        ],
      };
      final official = await officialF24([
        (example, identity),
        (example, identity),
      ]);
      await File('$path/f24-ufficiale.pdf').writeAsBytes(official);
      expect(ascii.decode(official.take(4).toList()), '%PDF');
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final backup = await db.backup();
    await db.close();
    final reopened = await Archive.open(root);
    final person = (await reopened.people()).single;
    expect((await reopened.properties()).single['label'], 'Casa sintetica');
    expect((await reopened.history()).single['id'], calc['id']);
    expect(
      (await reopened.documents(calc['id'] as String)).single['pdf'],
      preview,
    );
    final request = await reopened.assemble(
      person['id'] as String,
      2026,
      'saldo',
      true,
      DateTime(2026, 12, 11),
    );
    expect((request['payments'] as List).single['cents'], 47900);
    final restored = await reopened.restore(backup);
    expect((await restored.history()).single['id'], calc['id']);
    expect(
      (await restored.documents(calc['id'] as String)).single['digest'],
      checksum(preview),
    );
    final asset = (await restored.properties()).single['id'] as String;
    final prior = (await restored.cadastralHistory(asset)).single;
    await restored.changeCadastral(prior, 'A/2', 53000, '2026-07-01');
    expect((await restored.cadastralHistory(asset)).length, 2);
    final varied = await restored.assemble(
      person['id'] as String,
      2026,
      'annual',
      true,
      DateTime(2026, 12, 11),
    );
    expect(
      (await engine('calculate', varied))['diagnostic']['code'],
      'unknown_basis',
    );
    final second = (await restored.cadastralHistory(asset)).first;
    await restored.changeCadastral(
      second,
      'A/2',
      53000,
      '2026-07-01',
      event: 'works',
    );
    final updated = await restored.assemble(
      person['id'] as String,
      2026,
      'annual',
      true,
      DateTime(2026, 12, 11),
    );
    final calculated = await engine('calculate', updated);
    expect(calculated['rows'][0]['annual_cents'], 98600);
    expect(calculated['rows'][0]['count'], 1);
    await restored.saveManual(
      year: 2026,
      comune: 'F205',
      scenario: 'ordinary',
      category: 'A/2',
      conditions: ['historic', 'local_special'],
      localCase: 'vincolo sintetico',
      rate: 750,
      minimum: 1200,
      inclusive: true,
      source: 'Parametro documentale sintetico',
    );
    final manual = await restored.assemble(
      person['id'] as String,
      2026,
      'annual',
      true,
      DateTime(2026, 12, 11),
    );
    for (final section in (manual['assets'] as List).cast<Json>()) {
      section['facts'] = ['historic', 'local_special'];
      section['local_case'] = 'vincolo sintetico';
    }
    final manualResult = await engine('calculate', manual);
    expect(manualResult['rows'][0]['annual_cents'], 32400);
    expect(manualResult['rows'][0]['excess_cents'], 15500);
    final personId = person['id'] as String;
    await restored.saveActualPayment(
      persona: personId,
      year: 2025,
      comune: 'F205',
      tributo: '3918',
      cents: 20000,
      date: DateTime(2025, 12, 12),
      phase: 'saldo',
      receipt: 'quietanza sintetica',
    );
    final late = <String, dynamic>{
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
    };
    final settlement = await restored.previewRavvedimento(personId, late);
    expect(settlement['payment_total_cents'], 81100);
    await restored.registerRavvedimento(
      personId,
      late,
      settlement,
      'ravvedimento sintetico',
    );
    expect(
      (await restored.paymentsFor(personId, 2025)).last['principal_cents'],
      80000,
    );
    expect(
      (await restored.previewRavvedimento(personId, late))['rows'],
      isEmpty,
    );

    await restored.savePerson({'first': 'Bruno', 'last': 'Esempio'});
    final buyer =
        (await restored.people()).singleWhere(
              (p) => p['first'] == 'Bruno',
            )['id']
            as String;
    final property = (await restored.properties()).single;
    final sellerPeriod = (await restored.titles(asset)).single;
    await restored.transferHolding(
      property,
      sellerPeriod,
      '2026-04-16',
      buyer,
      1,
      2,
      'sale',
    );
    final buyerPeriod = (await restored.titles(
      asset,
    )).singleWhere((p) => p['persona'] == buyer);
    await restored.saveHolding(property, {
      ...buyerPeriod,
      'usage': 'available',
      'confirmed': 1,
      'retired_care': false,
    }, replace: buyerPeriod['id'] as String);
    for (final (id, value) in [(personId, 61300), (buyer, 37300)]) {
      final order = await restored.assemble(
        id,
        2026,
        'annual',
        true,
        DateTime(2026, 12, 11),
      );
      final checked = await engine('calculate', order);
      expect(checked['rows'][0]['annual_cents'], value);
      expect(checked['rows'][0]['count'], 1);
    }

    if (Platform.environment['IMU_TEST_MEF_CACHE'] case final String official) {
      final destination = await Directory(
        '${restored.root.path}/mef-v1',
      ).create();
      for (final year in [2025, 2026]) {
        await File(
          '$official/$year-G273.json',
        ).copy('${destination.path}/$year-G273.json');
        await restored.saveManual(
          year: year,
          comune: 'G273',
          scenario: 'ordinary',
          category: 'A/2',
          conditions: [],
          localCase: '',
          rate: 1060,
          minimum: 1200,
          inclusive: true,
          source:
              'Palermo, delibera 144/2020, https://docs.comune.palermo.it/tributo-locale-dettaglio.php?cat=155',
        );
      }
      await restored.savePerson({'first': 'Carla', 'last': 'Esempio'});
      final customer =
          (await restored.people()).singleWhere(
                (p) => p['first'] == 'Carla',
              )['id']
              as String;
      await restored.saveHolding(
        {
          'label': 'Immobile sintetico per verifica Palermo',
          'kind': 'fabbricato',
          'comune': 'G273',
          'category': 'A/2',
          'income_cents': 50000,
          'valid_from': '2026-01-01',
        },
        {
          'persona': customer,
          'right_type': 'ownership',
          'numerator': 1,
          'denominator': 1,
          'valid_from': '2026-01-01',
          'usage': 'available',
          'confirmed': 1,
          'changed': 0,
        },
      );
      final order = await restored.assemble(
        customer,
        2026,
        'saldo',
        true,
        DateTime(2026, 12, 11),
        paymentsConfirmed: true,
      );
      final checked = await engine('calculate', order);
      expect(checked['rows'][0]['annual_cents'], 89000);
      expect(checked['rows'][0]['advance_cents'], 44500);
      expect(checked['payment_total_cents'], 44500);
      expect(checked['trace'][0]['rate_source'], contains('SHA-256'));
      expect(checked['rows'][0]['manual'], false);
    }

    final legacyArchive = Platform.environment['IMU_TEST_V1_BACKUP'];
    if (legacyArchive != null) {
      final upgraded = await restored.restore(
        await File(legacyArchive).readAsBytes(),
      );
      expect((await upgraded.people()).single['id'], 'migrazione');
      expect((await upgraded.properties()).single['income_cents'], 50000);
      expect((await upgraded.history()).single['id'], 'storico-v1');
      final request = await upgraded.assemble(
        'migrazione',
        2026,
        'annual',
        true,
        DateTime(2026, 12, 11),
      );
      expect((await engine('calculate', request))['remaining_cents'], 95800);
      await upgraded.close();
    } else {
      await restored.close();
    }
  });
  testWidgets(
    'Quote complementari, agrumeto, recupero v3 e archivio completo',
    (tester) async {
      expect(parseDate('29/02/2024'), '2024-02-29');
      expect(parseDate('29/02/2025'), isNull);
      expect(parseDate('2026-04-31'), isNull);
      expect(parseDate('9.5.2026'), '2026-05-09');
      expect(percentageUnits('33,333333%'), percentageUnits('33.333333'));
      expect(percentageUnits('50%'), 50000000);
      expect(decimal('1.234,56'), 123456);
      expect(decimal('1234.56'), 123456);
      final root = await Directory.systemTemp.createTemp('imu-v4-');
      addTearDown(() async => root.delete(recursive: true));
      final pref = ArchiveLocation(Directory('${root.path}/config'));
      final db = await pref.open();
      final a = <String, dynamic>{
        'label': 'Agrumeto',
        'comune': 'F205',
        'kind': 'terreno',
        'category': '',
        'income_cents': 5000,
        'quality': 'AGRUMETO',
        'valid_from': '1900-01-01',
      };
      for (final name in ['Ada', 'Bruno', 'Carla', 'Dina']) {
        await db.savePerson({'first': name, 'last': 'Esempio'});
      }
      await db.changeGroup(null, 'Mia famiglia');
      final group = (await db.groups()).single['id'] as String;
      final people = {
        for (final p in await db.people()) p['first'] as String: p,
      };
      await db.savePerson({
        ...people['Ada']!,
        'group_ids': [group, group],
      }, previous: people['Ada']);
      expect(
        (await db.people())
            .where((p) => matchesPerson(p, 'famiglia esempio Ada'))
            .length,
        1,
      );
      Json title(String first, String right, int denominator, [String? link]) =>
          {
            'persona': people[first]!['id'],
            'right_type': right,
            'numerator': 1,
            'denominator': denominator,
            'valid_from': '1900-01-01',
            'start_unspecified': true,
            'known_from': '2026-01-01',
            'usage': null,
            'confirmed': 0,
            'changed': 0,
            if (link != null) 'complement_group': link,
          };
      await db.saveHoldings(a, [
        title('Ada', 'ownership', 2),
        title('Ada', 'bare', 2, 'agrumeto'),
        title('Bruno', 'usufruct', 2, 'agrumeto'),
      ]);
      await db.saveHoldings(
        {...a, 'label': 'Uno a molti'},
        [
          title('Ada', 'bare', 2, 'molti'),
          title('Bruno', 'usufruct', 4, 'molti'),
          title('Carla', 'usufruct', 4, 'molti'),
        ],
      );
      await db.saveHoldings(
        {...a, 'label': 'Molti a uno'},
        [
          title('Ada', 'bare', 4, 'molti'),
          title('Dina', 'bare', 4, 'molti'),
          title('Bruno', 'usufruct', 2, 'molti'),
        ],
      );
      final properties = await db.properties();
      final agrumeto = properties.singleWhere((p) => p['label'] == 'Agrumeto');
      final assetId = agrumeto['id'] as String;
      final before = (await db.cadastralHistory(assetId)).single;
      await db.changeCadastral(
        before,
        '',
        5100,
        '1900-01-01',
        event: 'edit',
        values: {
          'quality': 'AGRUMETO',
          'class': '2',
          'sheet': '11',
          'parcel': '20',
          'agrarian_cents': 1400,
          'surface_m2': 2400,
        },
      );
      final after = (await db.cadastralHistory(assetId)).single;
      expect(after['sheet'], '11');
      expect(after['category'], '');
      expect(jsonDecode(after['extra'] as String)['quality'], 'AGRUMETO');
      expect(properties.length, 3);
      for (final p in properties) {
        expect((await db.titles(p['id'] as String)).length, 3);
      }
      final ada = people['Ada']!['id'] as String;
      final current = await db.assemble(
        ada,
        2026,
        'annual',
        true,
        DateTime(2026, 12, 12),
      );
      expect(
        (await engine('calculate', current))['diagnostic']['code'],
        'unknown_farmland_exemption',
      );
      final ownership = (await db.titles(
        assetId,
      )).singleWhere((t) => t['right_type'] == 'ownership');
      await db.saveHolding(agrumeto, {
        ...ownership,
        'farmland_exemption': false,
      }, replace: ownership['id'] as String);
      final outcome = await engine(
        'calculate',
        await db.assemble(ada, 2026, 'annual', true, DateTime(2026, 12, 12)),
      );
      expect(outcome['remaining_cents'], 4600, reason: jsonEncode(outcome));
      final uncertain = await db.assemble(
        ada,
        2025,
        'annual',
        true,
        DateTime(2026, 12, 12),
      );
      expect(
        (await engine('calculate', uncertain))['diagnostic']['code'],
        'unknown_possession_start',
      );

      await db.consolidateUsufruct(agrumeto, 'agrumeto', '2026-07-01');
      final resultingTitles = await db.titles(assetId);
      expect(
        resultingTitles.where((t) => t['right_type'] == 'ownership').length,
        2,
      );
      expect(
        resultingTitles.where((t) => t['valid_to'] == '2026-07-01').length,
        2,
      );

      if (Platform.environment['IMU_TEST_MEF_CACHE']
          case final String official) {
        await db.mef.directory.create();
        await File(
          '$official/2025-G273.json',
        ).copy('${db.mef.directory.path}/2025-G273.json');
      }
      final backup = await db.backup();
      final destination = await Directory('${root.path}/destinazione').create();
      final switched = await pref.switchTo(
        destination,
        current: db,
        existing: false,
        backup: backup,
      );
      expect((await switched.titles(assetId)).length, 4);
      if (Platform.environment['IMU_TEST_MEF_CACHE'] != null) {
        expect(
          (await switched.mef.cached(2025, 'G273'))?['status'],
          'effective',
        );
      }
      await switched.close();
      await pref.close();
      final next = await pref.open();
      expect(next.root.absolute.path, destination.absolute.path);
      await next.close();
      await pref.close();

      if (Platform.environment['IMU_TEST_V3_ARCHIVE'] case final String v3) {
        final migrated = await Archive.open(Directory(v3), existingOnly: true);
        expect(
          (await migrated.properties()).single['label'],
          'Casa sintetica v3',
        );
        final request = await migrated.assemble(
          'sintetico-v3',
          2026,
          'saldo',
          true,
          DateTime(2026, 12, 12),
          paymentsConfirmed: true,
        );
        final calibrated = await engine('calculate', request);
        expect(calibrated['payment_total_cents'], 47900);
        expect((await migrated.history()).single['id'], 'calcolo-v3');
        await migrated.close();
      }
    },
  );
  testWidgets(
    'Acireale offline, recupero cache, saldo ordinario e azioni esplicite',
    (tester) async {
      final path = Platform.environment['IMU_TEST_ACIREALE'];
      final root = await Directory.systemTemp.createTemp('imu-v041-synthetic-');
      final db = await Archive.open(root);
      addTearDown(() async {
        await db.close();
        await root.delete(recursive: true);
      });
      await db.savePerson({
        'first': 'Mario',
        'last': 'Rossi',
        'cf': 'RSSMRA80A01H501U',
        'born': '1980-01-01',
        'sex': 'M',
        'birth_place': 'Roma',
        'birth_province': 'RM',
        'birth_code': 'H501',
      });
      final person = (await db.people()).single;
      final id = person['id'] as String;
      final asset = <String, dynamic>{
        'label': 'Garage sintetico',
        'comune': path == null ? 'F205' : 'A028',
        'kind': 'fabbricato',
        'category': 'C/2',
        'income_cents': 50000,
        'valid_from': '2026-01-01',
      };
      final title = <String, dynamic>{
        'persona': id,
        'right_type': 'ownership',
        'numerator': 1,
        'denominator': 1,
        'valid_from': '2026-01-01',
        'usage': 'available',
        'confirmed': 0,
        'changed': 0,
      };
      await db.saveHolding(asset, title);
      if (path != null) {
        await db.mef.directory.create();
        for (final year in [2026, 2025]) {
          final payload =
              jsonDecode(await File('$path/$year-A028.json').readAsString())
                  as Json;
          final local = File('${db.mef.directory.path}/$year-A028.json');
          final previous = {...payload, 'status': 'interpretation'}
            ..remove('parser_version')
            ..remove('rates')
            ..remove('variants')
            ..remove('restrictions')
            ..remove('regulation');
          await local.writeAsString(jsonEncode(previous));
          final updated = (await db.mef.cached(year, 'A028'))!;
          expect(updated['parser_version'], mefParserVersion);
          expect(mefRate(updated, 'ordinary', 'C/2'), 1060);
          expect(mefRate(updated, 'productive_d', 'D/3'), 760);
          expect(mefRate(updated, 'ordinary', 'C/1'), isNull);
          expect(
            unresolvedMef(updated, 'ordinary', 'A/2'),
            contains('Assimilazione'),
          );
          final minimum = payload['regulation'] as Json;
          expect(minimum['minimum_cents'], 1200);
          expect(minimum['inclusive'], 1);
          expect(minimum['publication_year'], 2020);
          expect(minimum['article'], '12');
          await local.writeAsString(
            jsonEncode({
              ...updated,
              'regulation': {...minimum, 'verified_for_year': year},
            }),
          );
        }
      }
      final (request, result) = await calculateWithMef(
        db,
        id,
        2026,
        'saldo',
        true,
        DateTime(2026, 12, 12),
        false,
        {},
        advanceMode: 'regular',
      );
      expect(
        result['payment_total_cents'],
        path != null ? 44500 : 47900,
        reason: jsonEncode(result),
      );
      expect(
        (result['rows'] as List).single['assumed_advance_cents'],
        path != null ? 44500 : 47900,
      );
      expect((await db.paymentsFor(id, 2026)), isEmpty);
      await db.saveCalculation(request, result);
      expect(
        jsonDecode(
          (await db.history()).single['request'] as String,
        )['input']['advance_mode'],
        'regular',
      );
      final official = await officialF24([(result, person)]);
      expect(ascii.decode(official.take(4).toList()), '%PDF');
      if (Platform.environment['IMU_TEST_OUTPUT'] case final String output) {
        await File('$output/saldo-ordinario.pdf').writeAsBytes(official);
      }
      if (path != null) {
        await db.saveHolding({
          ...asset,
          'label': 'Negozio sintetico',
          'category': 'C/1',
        }, title);
        final blocked = await engine(
          'calculate',
          await db.assemble(
            id,
            2026,
            'saldo',
            true,
            DateTime(2026, 12, 12),
            advanceMode: 'regular',
          ),
        );
        expect(blocked['diagnostic']['rate']['category'], 'C/1');
      }

      await tester.pumpWidget(ImuManager(Future.value(db)));
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Opzioni'));
      await tap(find.text('Aliquota manuale'));
      await tap(find.text('Salva aliquota'));
      expect(find.text('Scegli il Comune dell’immobile.'), findsOneWidget);
      expect(
        find.textContaining('Inserisci una percentuale tra'),
        findsOneWidget,
      );
      await tap(find.text('Scegli il Comune'));
      await tester.enterText(find.byType(TextField).last, 'F205');
      await tester.pumpAndSettle();
      await tap(find.text('MILANO (MI)'));
      final rate = find.widgetWithText(
        TextFormField,
        'Qual è l’aliquota in percentuale?',
      );
      await tester.ensureVisible(rate);
      await tester.enterText(rate, '1,14');
      await tester.pumpAndSettle();
      final source = find.widgetWithText(
        TextFormField,
        'Riferimento al prospetto',
      );
      await tester.ensureVisible(source);
      await tester.enterText(source, 'Art. 7');
      await tester.pumpAndSettle();
      await tap(
        find.text('Ho verificato sulla fonte il dato che sto inserendo'),
      );
      await tap(find.text('Salva aliquota'));
      await tap(find.text('Immobili'));
      await tap(find.text('Garage sintetico'));
      await tap(find.byTooltip('Modifica nome dell’immobile'));
      await tester.enterText(
        find.byType(TextFormField).last,
        'Garage rinominato',
      );
      await tap(find.text('Salva nome'));
      expect(find.text('Garage rinominato'), findsOneWidget);
      expect(
        (await db.properties()).any(
          (row) => row['label'] == 'Garage rinominato',
        ),
        true,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}

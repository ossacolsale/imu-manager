import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/main.dart';
import 'package:imu_manager/native/engine.dart';
import 'package:imu_manager/reports/documents.dart';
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
      await tester.tap(find.byIcon(Icons.edit_outlined).last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find
            .descendant(
              of: find.byType(DatePickerDialog),
              matching: find.byType(TextField),
            )
            .last,
        date,
      );
      await tap('OK');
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
    await tap('Aggiungi una persona');
    await tester.enterText(inputs.at(0), 'Ada');
    await tester.enterText(inputs.at(1), 'Esempio');
    await tap('Salva persona');
    await tap('Persona');
    await tap('Ada Esempio');
    await tap('Continua');
    await tap('Inserisci la quota in percentuale');
    await tester.enterText(inputs.first, '100');
    await putDate('Primo giorno di possesso', '01/01/2026');
    await tap('Continua');
    await tap('Uso per questo periodo');
    await tap('A disposizione');
    await tap('È a disposizione, senza locazione o comodato.');
    await tap('Continua');
    await tap('Salva immobile e periodo');
    await tap('Calcolo');
    await tap('Persona');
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
    await tap('Confermo che i versamenti elencati sono completi.');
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
    expect(find.text('€ 479,00'), findsWidgets);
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
    final report = await analytical(
      result,
      snapshot['identity'] as Json,
      (snapshot['assets'] as List).cast<Json>(),
    );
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
}

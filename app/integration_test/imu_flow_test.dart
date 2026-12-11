import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/main.dart';
import 'package:imu_manager/native/engine.dart';
import 'package:imu_manager/reports/documents.dart';
import 'package:imu_manager/storage/db.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Archivio → Rust → storico, versamento e PDF', (tester) async {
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
    final selected = (await db.people()).single['id'] as String;
    final proposed = await db.assemble(
      selected,
      2026,
      'annual',
      true,
      DateTime(2026, 12, 11),
    );
    final computed = await engine('calculate', proposed);
    expect(computed['status'], 'ok', reason: jsonEncode(computed));
    await tap('Calcola IMU');
    await visible('Calcolo salvato');
    expect(find.text('€ 958,00'), findsWidgets);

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

    await tap('Registra versamento');
    await tester.enterText(find.byType(TextFormField).first, '479,00');
    await tap('Registra');
    await visible(
      'Versamento registrato. Esegui un nuovo calcolo per vedere il residuo aggiornato.',
    );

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
    expect((await engine('calculate', varied))['status'], 'blocked');
    await restored.close();
  });
}

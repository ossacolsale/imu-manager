import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/imu/calculations.dart';
import 'package:imu_manager/imu/mef.dart';
import 'package:imu_manager/main.dart';
import 'package:imu_manager/native/engine.dart';
import 'package:imu_manager/reports/documents.dart';
import 'package:imu_manager/storage/db.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Riepiloghi di acconto, saldo e annuale nello storico', (
    tester,
  ) async {
    final folder = await Directory.systemTemp.createTemp('imu051-sintetico-');
    final db = await Archive.open(folder);
    addTearDown(() async {
      await db.close();
      await folder.delete(recursive: true);
    });
    await db.savePerson({
      'first': 'Esempio',
      'last': 'Sintetico',
      'cf': 'SNTSMP80A42H501J',
      'sex': 'F',
      'born': '1980-01-02',
      'birth_place': 'Roma',
      'birth_province': 'RM',
      'birth_code': 'H501',
    });
    final who = (await db.people()).single['id'] as String;
    for (final (label, category, use) in [
      ('Autorimessa', 'C/6', 'available'),
      ('Abitazione principale', 'A/2', 'main_home'),
    ]) {
      await db.saveHolding(
        {
          'label': label,
          'kind': 'fabbricato',
          'comune': 'H501',
          'category': category,
          'income_cents': 6383,
          'valid_from': '2025-01-01',
        },
        {
          'persona': who,
          'right_type': 'ownership',
          'numerator': 1,
          'denominator': 1,
          'valid_from': '2025-01-01',
          'usage': use,
          'confirmed': 1,
          'changed': 0,
        },
      );
    }
    await db.mef.directory.create();
    for (final y in [2025, 2026]) {
      final index = utf8.encode('Indice MEF sintetico per la prova $y');
      await File('${db.mef.directory.path}/$y-H501.json').writeAsString(
        jsonEncode({
          'year': y,
          'comune': 'H501',
          'status': 'effective',
          'parser_version': mefParserVersion,
          'policy_digest': y == 2025
              ? db.rules.mef[y]!.digest
              : '${db.rules.mef[y]!.digest}:${db.rules.mef[2025]!.digest}',
          'source': 'Aliquota per collaudo sintetico del riepilogo',
          'index_body': base64Encode(index),
          'index_sha256': checksum(index),
          'index_checked_on': '$y-10-29',
          'publish_by': '$y-10-28',
          'publication_verified': true,
          'rates': {'ordinary': 1060},
          'regulation': {
            'status': 'usable',
            'checked_on': '$y-10-29',
            'verified_for_year': y,
            'minimum_cents': 1200,
            'inclusive': 1,
          },
        }),
      );
    }
    Json? savedBalance;
    final now = DateTime.now();
    final liveBalance =
        now.year == 2026 &&
        (now.month == 11 || now.month == 12 && now.day <= 16);
    for (final phase in ['annual', 'acconto', 'saldo']) {
      final asOf = switch (phase) {
        'acconto' => DateTime(2026, 6, 11),
        'saldo' when liveBalance => now,
        _ => DateTime(2026, 12, 13),
      };
      final request = await db.assemble(
        who,
        2026,
        phase,
        true,
        asOf,
        paymentsConfirmed: true,
        advanceMode: phase == 'saldo' ? 'regular' : null,
      );
      final result = await engine('calculate', request);
      expect(result['status'], 'ok', reason: jsonEncode(result));
      final saved = await db.saveCalculation(request, result);
      if (phase == 'saldo') savedBalance = saved;
    }

    final root = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(key: root, child: ImuManager(Future.value(db))),
    );
    Future<void> capture(String name) async {
      final target = Platform.environment['IMU_TEST_OUTPUT'];
      if (target == null) return;
      await tester.pumpAndSettle();
      final boundary =
          root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '$target/$name.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }

    await tester.pumpAndSettle();
    await capture('inizio');
    await tester.tap(find.text('Storico'));
    await tester.pumpAndSettle();
    await capture('storico');

    for (final (phase, expected) in [
      ('Acconto', '56,83'),
      ('Saldo', '57,00'),
      ('Imposta annuale', '113,67'),
    ]) {
      final target = find.byWidgetPredicate(
        (w) =>
            w is ListTile &&
            w.subtitle is Text &&
            (w.subtitle as Text).data?.startsWith('$phase ·') == true,
      );
      expect(target, findsOneWidget);
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(find.text('Importi per immobile'), findsOneWidget);
      expect(find.text('Autorimessa'), findsOneWidget);
      expect(find.text('Abitazione principale esente'), findsOneWidget);
      expect(find.text(expected), findsWidgets);
      expect(find.text('Base imponibile'), findsNothing);
      if (phase == 'Saldo' && liveBalance) {
        expect(find.widgetWithText(FilledButton, 'Genera F24'), findsOneWidget);
      }
      await capture(phase.toLowerCase().replaceAll(' ', '-'));
      if (phase == 'Saldo') {
        await tester.tap(find.text('Autorimessa'));
        await tester.pumpAndSettle();
        expect(find.text('Rendita catastale'), findsWidgets);
        expect(find.text('€ 63,83'), findsWidgets);
        expect(find.text('Aliquota Acconto (2025)'), findsOneWidget);
        expect(find.text('Aliquota Anno (2026)'), findsWidgets);
        expect(find.text('Gen – Giu'), findsOneWidget);
        expect(find.text('Lug – Dic'), findsOneWidget);
        expect(find.text('Norme e agevolazioni (Normattiva)'), findsNothing);
        await capture('saldo-dettaglio');
      }
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    }

    final saved = savedBalance!;
    final result = jsonDecode(saved['result'] as String) as Json;
    final snapshot = jsonDecode(saved['request'] as String) as Json;
    final historical = <String, dynamic>{
      ...result,
      'trace': [
        for (final row in (result['trace'] as List).cast<Json>())
          {...row}
            ..remove('phase_amounts')
            ..remove('property'),
      ],
    }..remove('detail_version');
    final route = Navigator.of(tester.element(find.byType(History))).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            CalculationDetail(db, {...saved, 'result': jsonEncode(historical)}),
      ),
    );
    await tester.pumpAndSettle();
    final recover = find.text('Rigenera dettaglio dagli input originali');
    await tester.ensureVisible(recover);
    await tester.tap(recover);
    await tester.pumpAndSettle();
    expect(recover, findsNothing);
    expect(find.text('113,67'), findsWidgets);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await route;

    if (Platform.environment['IMU_TEST_OUTPUT'] case final String target) {
      await File(
        '$target/riepilogo-c6.pdf',
      ).writeAsBytes(await analytical(result, snapshot));
      await File(
        '$target/formule-c6.pdf',
      ).writeAsBytes(await analytical(result, snapshot, includeDetails: true));
    }
  });
}

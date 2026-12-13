import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/native/engine.dart';
import 'package:imu_manager/storage/db.dart';
import 'package:imu_manager/storage/fiscal_rules.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Il cambio di anno mantiene disponibili le annualità verificate', () {
    final bundle =
        jsonDecode(File('assets/rules.json').readAsStringSync()) as Json;
    final rules = FiscalRules(bundle: bundle, mef: {});
    final december = DateTime(2026, 12, 31);
    final january = DateTime(2027, 1, 1);
    expect(rules.supportsYear(december.year), isTrue);
    expect(rules.defaultYear(december), 2026);
    expect(rules.defaultPhase(december), 'saldo');
    expect(rules.supportsYear(january.year), isFalse);
    expect(rules.defaultYear(january), 2026);
    expect(rules.defaultPhase(january), 'saldo');
    expect(rules.years, [2026, 2025]);
    expect(rules.rateYears, [2026, 2025, 2024]);

    // Simula soltanto la selezione, senza invocare il motore con regole future.
    final updated = FiscalRules(
      bundle: {
        ...bundle,
        'years': [2026, 2027, 2025],
      },
      mef: {},
    );
    expect(updated.defaultYear(january), 2027);
    expect(updated.defaultPhase(january), 'acconto');
  });

  test(
    'Controlli automatici distanziati, cambio anno e archivio offline',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'imu-rules-auto-',
      );
      final archive = await Archive.open(directory);
      addTearDown(() async {
        await archive.close();
        await directory.delete(recursive: true);
      });
      final december = DateTime(2026, 12, 31, 20);
      var attempts = 0;
      Future<Uint8List?> offline() async {
        attempts++;
        throw const SocketException('Prova offline');
      }

      await expectLater(
        archive.checkFiscalUpdates(now: december, download: offline),
        throwsA(isA<SocketException>()),
      );
      expect(
        await archive.checkFiscalUpdates(
          now: DateTime(2026, 12, 31, 23),
          download: offline,
        ),
        isNull,
      );
      await expectLater(
        archive.checkFiscalUpdates(
          now: DateTime(2027, 1, 1),
          download: offline,
        ),
        throwsA(isA<SocketException>()),
      );
      expect(
        await archive.checkFiscalUpdates(
          now: DateTime(2027, 1, 1, 5),
          download: offline,
        ),
        isNull,
      );
      await archive.setAutomaticFiscalUpdates(false);
      expect(
        await archive.checkFiscalUpdates(
          now: DateTime(2027, 1, 3),
          download: offline,
        ),
        isNull,
      );
      expect(attempts, 2);
      expect(await archive.lastFiscalCheck(), isNull);
      expect(archive.rules.supportsYear(2026), isTrue);
      expect(archive.rules.supportsYear(2027), isFalse);
    },
  );

  final signedPath = Platform.environment['IMU_TEST_FISCAL_PACK'];
  final newerPath = Platform.environment['IMU_TEST_FISCAL_PACK_NEWER'];
  final incompatiblePath =
      Platform.environment['IMU_TEST_FISCAL_PACK_INCOMPATIBLE'];
  test('Firma, aggiornamento, rifiuto del downgrade e ripristino', () async {
    final directory = await Directory.systemTemp.createTemp('imu-rules-test-');
    final other = await Directory.systemTemp.createTemp('imu-rules-restore-');
    addTearDown(() async {
      await directory.delete(recursive: true);
      await other.delete(recursive: true);
    });
    final invalid = Uint8List.fromList(
      utf8.encode('{"payload":"","sha256":"0","signature":""}'),
    );
    final store = FiscalRuleStore(directory);
    await expectLater(store.verify(invalid), throwsStateError);

    if (signedPath == null || newerPath == null) return;
    final official = await File(signedPath).readAsBytes();
    final newer = await File(newerPath).readAsBytes();
    expect((await store.verify(official)).version, bundledFiscalVersion);
    var archive = await Archive.open(directory);
    expect(archive.rules.version, bundledFiscalVersion);
    final altered = jsonDecode(utf8.decode(newer)) as Json;
    altered['signature'] = base64Encode(List.filled(64, 0));
    await expectLater(
      archive.installFiscalRules(
        Uint8List.fromList(utf8.encode(jsonEncode(altered))),
      ),
      throwsStateError,
    );
    expect(archive.rules.version, bundledFiscalVersion);
    if (incompatiblePath != null) {
      await expectLater(
        archive.installFiscalRules(await File(incompatiblePath).readAsBytes()),
        throwsStateError,
      );
    }
    final activeBefore = archive.rules;
    final installed = await archive.checkFiscalUpdates(
      now: DateTime(2026, 12, 20),
      download: () async => newer,
    );
    expect(installed?.version, bundledFiscalVersion + 1);
    expect(activeBefore.version, bundledFiscalVersion);
    expect(activeBefore.supportsYear(2027), isFalse);
    expect(installed?.supportsYear(2027), isTrue);
    expect(await archive.lastFiscalCheck(), startsWith('2026-12-'));
    await expectLater(archive.installFiscalRules(official), throwsStateError);
    await expectLater(archive.installFiscalRules(newer), throwsStateError);
    await archive.close();
    archive = await Archive.open(directory);
    expect(archive.rules.years, [2027, 2026, 2025]);
    expect(archive.rules.version, bundledFiscalVersion + 1);
    final backup = await archive.backup();
    await archive.close();

    final target = await Archive.open(other);
    final restored = await target.restore(backup);
    expect(restored.rules.version, bundledFiscalVersion + 1);
    expect(await restored.fiscalStore.files(), hasLength(1));
    expect(restored.rules.supportsYear(2027), isTrue);
    await restored.close();
  });
}

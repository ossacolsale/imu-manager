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

  final signedPath = Platform.environment['IMU_TEST_FISCAL_PACK'];
  test(
    'Attivazione firmata, rifiuto alterazioni, riapertura e ripristino',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'imu-rules-test-',
      );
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

      if (signedPath == null) return;
      final source = await File(signedPath).readAsBytes();
      var archive = await Archive.open(directory);
      await archive.installFiscalRules(source);
      expect(archive.rules.version, 1);
      await expectLater(archive.installFiscalRules(source), throwsStateError);
      final altered = jsonDecode(utf8.decode(source)) as Json;
      altered['signature'] = base64Encode(List.filled(64, 0));
      await expectLater(
        archive.installFiscalRules(
          Uint8List.fromList(utf8.encode(jsonEncode(altered))),
        ),
        throwsStateError,
      );
      expect(archive.rules.version, 1);
      final newerPath = Platform.environment['IMU_TEST_FISCAL_PACK_NEWER'];
      final expectedVersion = newerPath == null ? 1 : 2;
      if (newerPath != null) {
        await archive.installFiscalRules(await File(newerPath).readAsBytes());
        await expectLater(archive.installFiscalRules(source), throwsStateError);
      }
      await archive.close();
      archive = await Archive.open(directory);
      expect(archive.rules.years, [2026, 2025]);
      expect(archive.rules.version, expectedVersion);
      final backup = await archive.backup();
      await archive.close();

      final target = await Archive.open(other);
      final restored = await target.restore(backup);
      expect(restored.rules.version, expectedVersion);
      expect(await restored.fiscalStore.files(), hasLength(expectedVersion));
      expect(restored.rules.supportsYear(2027), isFalse);
      await restored.close();
    },
  );
}

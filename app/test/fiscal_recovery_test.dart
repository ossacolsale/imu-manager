import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/imu/mef_policy.dart';
import 'package:imu_manager/native/engine.dart';
import 'package:imu_manager/storage/fiscal_rules.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Firma di prova, conflitto, riparazione e aggiornamento concorrente',
    () async {
      final path = await Directory.systemTemp.createTemp(
        'imu-fiscal-recovery-',
      );
      addTearDown(() => path.delete(recursive: true));
      final signer = Ed25519();
      final key = await signer.newKeyPairFromSeed(
        List.generate(32, (index) => index),
      );
      final public = await key.extractPublicKey();
      final first = FiscalRuleStore(path, verificationKey: public);
      final second = FiscalRuleStore(path, verificationKey: public);
      final rules =
          jsonDecode(await File('assets/rules.json').readAsString()) as Json;
      final policies =
          jsonDecode(await File('assets/mef_policy.json').readAsString())
              as Json;

      Future<Uint8List> signed(
        int version, {
        Json? mef,
        String? id,
        bool obsolete = false,
        String? revision,
      }) async {
        final payload = utf8.encode(
          jsonEncode({
            'project': 'ossacolsale/imu-manager',
            'format': version >= 3 ? 2 : 1,
            'protocol': 1,
            'version': version,
            'rules': {
              ...rules,
              'schema_version': version >= 3 ? 3 : 2,
              if (id != null) 'id': id,
              if (obsolete) 'month_rules': [],
            },

            'mef': mef ?? policies,
            if (revision != null) 'revision_source': revision,
          }),
        );
        final signature = await signer.sign(payload, keyPair: key);
        return Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'payload': base64Encode(payload),
              'sha256': sha256.convert(payload).toString(),
              'signature': base64Encode(signature.bytes),
            }),
          ),
        );
      }

      final active = FiscalRules(
        bundle: rules,
        mef: MefPolicy.parse(policies, [2025, 2026]),
        version: bundledFiscalVersion,
      );
      final third = await signed(3);
      final fourth = await signed(4);
      final fifth = await signed(5);
      await expectLater(
        first.verify(await signed(3, mef: {'2026': policies['2026']})),
        throwsStateError,
      );
      await expectLater(FiscalRuleStore(path).verify(third), throwsStateError);
      final pinned = FiscalRules(
        bundle: rules,
        mef: active.mef,
        version: bundledFiscalVersion,
        integrity: (await first.verify(third)).integrity,
      );
      await expectLater(
        first.install(await signed(2), pinned),
        throwsStateError,
      );
      await expectLater(
        first.verify(await signed(4, obsolete: true)),
        throwsStateError,
      );
      final installed = await first.install(third, pinned);
      await File("${first.directory.path}/3.json").writeAsBytes(third);

      await Future.wait([
        first.install(fourth, installed),
        second.install(fourth, installed),
      ]);
      expect((await first.scan()).pack?.version, 4);
      await File('${first.directory.path}/4.json').writeAsString('corrotto');
      final fallback = await first.scan();
      expect(fallback.pack?.version, 3);
      expect(fallback.recoveryPending, isTrue);
      await expectLater(first.install(third, installed), throwsStateError);
      await first.install(fourth, installed);
      expect((await first.scan()).recoveryPending, isFalse);
      await expectLater(
        first.install(await signed(4, id: 'test.conflict'), installed),
        throwsStateError,
      );
      expect((await first.scan()).pack?.version, 3);
      expect((await first.scan()).recoveryPending, isTrue);
      await expectLater(first.install(fourth, installed), throwsStateError);
      await first.install(fifth, installed);
      expect((await second.scan()).pack?.version, 5);
      expect((await second.scan()).recoveryPending, isFalse);
      const revision = 'https://comune.example/revisione';
      final sixth = await first.install(
        await signed(6, obsolete: true, revision: revision),
        installed,
      );
      expect(sixth.bundle['month_rules'], isEmpty);
      final implicitReversion = await signed(7);
      expect((await second.verify(implicitReversion)).version, 7);
      await expectLater(
        second.install(implicitReversion, installed),
        throwsStateError,
      );
      expect((await second.scan()).pack?.version, 6);
      expect(
        (await second.install(
          await signed(7, revision: revision),
          sixth,
        )).version,
        7,
      );
    },
  );
}

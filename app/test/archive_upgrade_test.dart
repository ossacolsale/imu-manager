import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/storage/db.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Migrazione da schema 4, cointestazione e ripristino', () async {
    final root = await Directory.systemTemp.createTemp(
      'imu-schema4-sintetico-',
    );
    addTearDown(() => root.delete(recursive: true));
    final initial = await Archive.open(root);
    await initial.changeGroup(null, 'Famiglia di prova');
    // Build the version-4 fixture from the real version-4 DDL and data.
    await initial.savePerson({'first': 'Anna', 'last': 'Sintetica'});
    await initial.savePerson({'first': 'Mario', 'last': 'Sintetico'});
    final ids = (await initial.people()).map((p) => p['id'] as String).toList();
    await initial.saveHolding(
      {
        'label': 'Garage di prova',
        'comune': 'F205',
        'kind': 'fabbricato',
        'category': 'C/2',
        'income_cents': 50000,
        'valid_from': '2026-01-01',
      },
      {
        'persona': ids[0],
        'right_type': 'ownership',
        'numerator': 1,
        'denominator': 1,
        'valid_from': '2026-01-01',
        'usage': 'available',
        'confirmed': 0,
        'changed': 0,
      },
    );
    final sqlitePath = '${initial.location.path}/private.sqlite';
    await initial.close();
    final fixture = sqlite3.open(sqlitePath);
    try {
      fixture.execute('PRAGMA foreign_keys=ON');
      for (final table in [
        'conto_preferito',
        'conto_titolare',
        'conto',
        'ravvedimento_da_pagare',
        'f24_da_pagare',
        'preferenza_locale',
        'controllo_fiscale',
      ]) {
        fixture.execute('DROP TABLE $table');
      }
      fixture.execute('PRAGMA user_version=4');
    } finally {
      fixture.close();
    }

    final archive = await Archive.open(root);
    expect((await archive.people()).length, 2);
    expect((await archive.groups()).single['label'], 'Famiglia di prova');
    expect((await archive.properties()).single['label'], 'Garage di prova');
    expect((await archive.titlesForPerson(ids[0])).single['numerator'], 1);
    expect(await archive.f24QrEnabled(), isFalse);
    expect(await archive.automaticFiscalUpdates(), isTrue);
    expect(await archive.lastFiscalCheck(), isNull);

    const iban = 'IT55P0325800000000000000000';
    await archive.saveBankAccount(null, 'Conto di prova', iban, ids.toSet());
    final account = (await archive.bankAccounts(ids[0])).single;
    await archive.preferBankAccount(ids[0], account['id'] as String);
    await archive.preferBankAccount(ids[1], account['id'] as String);
    await archive.saveBankAccount(account, 'Conto di prova', iban, {ids[0]});
    expect(await archive.bankAccounts(ids[1]), isEmpty);
    expect((await archive.bankAccounts(ids[0])).single['preferred'], 1);
    BankAccountExists? duplicate;
    try {
      await archive.saveBankAccount(null, 'Altro nome', iban.toLowerCase(), {
        ids[1],
      });
    } on BankAccountExists catch (found) {
      duplicate = found;
    }
    expect(duplicate, isNotNull);
    final beforeLink = (await archive.bankAccounts(ids[0])).single;
    await archive.linkBankAccount(duplicate!, {ids[1]});
    await archive.linkBankAccount(duplicate, {ids[1]});
    final afterLink = (await archive.bankAccounts(ids[1])).single;
    expect(afterLink['id'], account['id']);
    expect(afterLink['label'], 'Conto di prova');
    expect(afterLink['holders'], unorderedEquals(ids));
    expect(afterLink['revision'], (beforeLink['revision'] as int) + 1);
    expect((await archive.bankAccounts(ids[0])).single['preferred'], 1);
    await expectLater(
      archive.saveBankAccount(beforeLink, 'Conto di prova', iban, {ids[0]}),
      throwsStateError,
    );
    await expectLater(
      archive.saveBankAccount(afterLink, 'Conto di prova', iban, {}),
      throwsStateError,
    );
    await archive.setF24QrEnabled(true);
    final image = await archive.backup();
    final restored = await archive.restore(image);
    expect((await restored.bankAccounts(ids[0])).single['iban'], iban);
    expect(await restored.f24QrEnabled(), isTrue);
    expect((await restored.titlesForPerson(ids[0])).length, 1);
    await restored.close();
  });
}

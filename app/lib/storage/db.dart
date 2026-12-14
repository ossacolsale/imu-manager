import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:uuid/uuid.dart';

import '../native/engine.dart';
import '../imu/mef.dart';
import '../imu/mef_policy.dart';
import 'fiscal_rules.dart';
import '../assets/shares.dart';
import '../assets/variations.dart';
import '../civil_date.dart'
    show parseDate, documentReference, currentRavvedimentoDate;
import '../people/identity.dart';
import '../people/iban.dart';

String newId() => const Uuid().v4();
String stamp() => DateTime.now().toUtc().toIso8601String();
String civil(DateTime date) => date.toIso8601String().substring(0, 10);
String offsetCivil(String date, int days) {
  final parsed = DateTime.parse(date);
  return civil(DateTime.utc(parsed.year, parsed.month, parsed.day + days));
}

const imuTributes = {
  '3912': 'Abitazione principale imponibile',
  '3913': 'Fabbricati rurali strumentali',
  '3914': 'Terreni',
  '3916': 'Aree edificabili',
  '3918': 'Altri fabbricati',
  '3925': 'Gruppo D · Stato',
  '3930': 'Gruppo D · Comune',
};

String checksum(List<int> bytes) => sha256.convert(bytes).toString();

class _Db extends GeneratedDatabase {
  _Db(super.executor, this.schema, {this.upgrades = const []});
  final List<String> schema;
  final List<List<String>> upgrades;
  @override
  int get schemaVersion => 1 + upgrades.length;
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      for (final sql in schema) {
        await customStatement(sql);
      }
    },
    onUpgrade: (_, from, to) => transaction(() async {
      if (from < 1 || from >= to || to != schemaVersion)
        throw StateError('Versione archivio non supportata.');
      for (final version in upgrades.skip(from - 1)) {
        for (final sql in version) {
          await customStatement(sql);
        }
      }
    }),
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );

  Future<List<Json>> rows(String sql, [List<Object> args = const []]) async =>
      (await customSelect(
        sql,
        variables: args.map(Variable.new).toList(),
      ).get()).map((r) => Map<String, dynamic>.of(r.data)).toList();
}

class _PrivateDb extends _Db {
  _PrivateDb(QueryExecutor executor)
    : super(
        executor,
        [
          ..._privateSchema,
          ..._privateUpgrade,
          ..._privateV3,
          ..._privateV4,
          ..._privateV5,
          ..._privateV6,
        ],
        upgrades: [
          _privateUpgrade,
          _privateV3,
          _privateV4,
          _privateV5,
          _privateV6,
        ],
      );
}

class _PublicDb extends _Db {
  _PublicDb(QueryExecutor executor) : super(executor, _publicSchema);
}

const _audit =
    'revision INTEGER NOT NULL DEFAULT 1, created TEXT NOT NULL, '
    'updated TEXT NOT NULL, tombstone INTEGER NOT NULL DEFAULT 0';
const _privateSchema = [
  'CREATE TABLE persona (id TEXT PRIMARY KEY, first TEXT NOT NULL, last TEXT NOT NULL, '
      'cf TEXT UNIQUE, born TEXT, birth_place TEXT, birth_province TEXT, sex TEXT, '
      'home TEXT, home_province TEXT, address TEXT, $_audit)',
  'CREATE TABLE bene (id TEXT PRIMARY KEY, label TEXT NOT NULL, kind TEXT NOT NULL, $_audit)',
  'CREATE TABLE stato_catastale (id TEXT PRIMARY KEY, bene TEXT NOT NULL REFERENCES bene, '
      'comune TEXT NOT NULL, category TEXT NOT NULL, income_cents INTEGER NOT NULL, '
      'sheet TEXT, parcel TEXT, unit TEXT, valid_from TEXT NOT NULL, valid_to TEXT, '
      'superseded TEXT, $_audit)',
  'CREATE INDEX stato_bene ON stato_catastale(bene, valid_from)',
  'CREATE TABLE titolo (id TEXT PRIMARY KEY, bene TEXT NOT NULL REFERENCES bene, '
      'persona TEXT NOT NULL REFERENCES persona, right_type TEXT NOT NULL, '
      'numerator INTEGER NOT NULL CHECK(numerator > 0), '
      'denominator INTEGER NOT NULL CHECK(denominator >= numerator), '
      'valid_from TEXT NOT NULL, valid_to TEXT CHECK(valid_to > valid_from), '
      'superseded TEXT, $_audit)',
  'CREATE INDEX titolo_bene ON titolo(bene, valid_from)',
  'CREATE INDEX titolo_persona ON titolo(persona, valid_from)',
  'CREATE TABLE fatto_imu (titolo TEXT PRIMARY KEY REFERENCES titolo, usage TEXT, '
      'confirmed INTEGER NOT NULL, changed INTEGER NOT NULL, $_audit)',
  'CREATE TABLE integrazione_locale (id TEXT PRIMARY KEY, year INTEGER NOT NULL, '
      'comune TEXT NOT NULL, usage TEXT NOT NULL, rate INTEGER NOT NULL, minimum INTEGER NOT NULL, '
      'source TEXT NOT NULL, $_audit, UNIQUE(year, comune, usage))',
  'CREATE TABLE bozza (id TEXT PRIMARY KEY, payload TEXT NOT NULL, $_audit)',
  'CREATE TABLE calcolo (id TEXT PRIMARY KEY, persona TEXT NOT NULL REFERENCES persona, '
      'year INTEGER NOT NULL, phase TEXT NOT NULL, created TEXT NOT NULL, '
      'request TEXT NOT NULL, result TEXT NOT NULL, previous TEXT REFERENCES calcolo)',
  'CREATE TABLE documento (id TEXT PRIMARY KEY, calcolo TEXT NOT NULL REFERENCES calcolo, '
      'kind TEXT NOT NULL, model TEXT NOT NULL, digest TEXT NOT NULL, pdf BLOB NOT NULL, created TEXT NOT NULL)',
  'CREATE TABLE versamento (id TEXT PRIMARY KEY, persona TEXT NOT NULL REFERENCES persona, '
      'date TEXT NOT NULL, receipt TEXT, cents INTEGER NOT NULL CHECK(cents > 0), '
      'created TEXT NOT NULL, reversal_of TEXT UNIQUE REFERENCES versamento)',
  'CREATE TABLE riga_versamento (id TEXT PRIMARY KEY, versamento TEXT NOT NULL REFERENCES versamento, '
      'comune TEXT NOT NULL, tributo TEXT NOT NULL, year INTEGER NOT NULL, phase TEXT NOT NULL, '
      'cents INTEGER NOT NULL CHECK(cents > 0), calcolo TEXT REFERENCES calcolo, row_key TEXT)',
];
const _privateUpgrade = [
  "ALTER TABLE fatto_imu ADD COLUMN details TEXT NOT NULL DEFAULT '{}'",
  'ALTER TABLE fatto_imu ADD COLUMN main_home TEXT REFERENCES bene',
  "ALTER TABLE stato_catastale ADD COLUMN valuation_event TEXT NOT NULL DEFAULT 'unknown'",
  'ALTER TABLE stato_catastale ADD COLUMN annotation_date TEXT',
  'CREATE TABLE aliquota_locale (id TEXT PRIMARY KEY, year INTEGER NOT NULL, comune TEXT NOT NULL, '
      'scenario TEXT NOT NULL, category TEXT NOT NULL, facts TEXT NOT NULL, local_case TEXT NOT NULL, rate INTEGER NOT NULL, '
      'minimum_cents INTEGER NOT NULL, inclusive INTEGER NOT NULL, source TEXT NOT NULL, '
      '$_audit, UNIQUE(year,comune,scenario,category,facts,local_case))',
];

const _privateV3 = [
  'ALTER TABLE aliquota_locale ADD COLUMN defer_advance INTEGER',
  'CREATE TABLE ravvedimento_versato (versamento TEXT PRIMARY KEY REFERENCES versamento, '
      'principal_cents INTEGER NOT NULL CHECK(principal_cents > 0), '
      'penalty_cents INTEGER NOT NULL CHECK(penalty_cents >= 0), '
      'interest_cents INTEGER NOT NULL CHECK(interest_cents >= 0))',
];

const _privateV4 = [
  "ALTER TABLE stato_catastale ADD COLUMN extra TEXT NOT NULL DEFAULT '{}'",
  'ALTER TABLE bene ADD COLUMN archived INTEGER NOT NULL DEFAULT 0',
  "ALTER TABLE persona ADD COLUMN details TEXT NOT NULL DEFAULT '{}'",
  'CREATE TABLE gruppo (id TEXT PRIMARY KEY, label TEXT NOT NULL COLLATE NOCASE UNIQUE)',
  'CREATE TABLE persona_gruppo (persona TEXT NOT NULL REFERENCES persona, '
      'gruppo TEXT NOT NULL REFERENCES gruppo ON DELETE CASCADE, PRIMARY KEY(persona,gruppo))',
];

const _privateV5 = [
  'CREATE TABLE f24_da_pagare (calcolo TEXT PRIMARY KEY REFERENCES calcolo, confermato TEXT NOT NULL)',
  'CREATE TABLE conto (id TEXT PRIMARY KEY, label TEXT, iban TEXT NOT NULL UNIQUE, '
      'revision INTEGER NOT NULL DEFAULT 1)',
  'CREATE TABLE conto_titolare (conto TEXT NOT NULL REFERENCES conto ON DELETE CASCADE, '
      'persona TEXT NOT NULL REFERENCES persona, PRIMARY KEY(conto,persona))',
  'CREATE TABLE conto_preferito (persona TEXT PRIMARY KEY, conto TEXT NOT NULL, '
      'FOREIGN KEY(conto,persona) REFERENCES conto_titolare(conto,persona) ON DELETE CASCADE)',
  'CREATE TABLE preferenza_locale (id TEXT PRIMARY KEY, enabled INTEGER NOT NULL CHECK(enabled IN (0,1)))',
  'CREATE TABLE ravvedimento_da_pagare (persona TEXT NOT NULL REFERENCES persona, '
      'year INTEGER NOT NULL, comune TEXT NOT NULL, tributo TEXT NOT NULL, phase TEXT NOT NULL, '
      'request TEXT NOT NULL, result TEXT NOT NULL, '
      'PRIMARY KEY(persona,year,comune,tributo,phase))',
];

const cadastralExtras = ['quality', 'class', 'agrarian_cents', 'surface_m2'];

const _publicSchema = [
  'CREATE TABLE release (id TEXT PRIMARY KEY, bundle TEXT NOT NULL)',
  'CREATE TABLE territorio (code TEXT NOT NULL, name TEXT NOT NULL, '
      'province TEXT NOT NULL, regime TEXT NOT NULL, istat TEXT NOT NULL, '
      'valid_from TEXT NOT NULL, valid_to TEXT NOT NULL, PRIMARY KEY(code,valid_from,province,name))',
  'CREATE INDEX comune_nome ON territorio(name)',
];

class BankAccountExists extends StateError {
  BankAccountExists(this.id, this.iban) : super('L’IBAN è già registrato.');
  final String id;
  final String iban;
}

const _privateV6 = [
  'CREATE TABLE controllo_fiscale (id INTEGER PRIMARY KEY CHECK(id=1), '
      'attempted TEXT, succeeded TEXT, year INTEGER)',
];

class Archive {
  Archive._(
    this.root,
    this.location,
    this._private,
    this._public,
    this._rules,
    this.bundledMef,
    this.fiscalRecoveryPending,
  );

  final Directory root;
  late final fiscalStore = FiscalRuleStore(location);
  late MefRates _mef = _openMef();
  MefRates get mef => _mef;
  MefRates _openMef() => mefFor(_rules, reuse: false);
  MefRates mefFor(FiscalRules rules, {bool reuse = true}) =>
      reuse && identical(rules, _rules)
      ? _mef
      : MefRates(
          location,
          legacy: root,
          policy: rules.mef,
          bundledPolicy: bundledMef,
        );
  final Map<int, MefPolicy> bundledMef;
  FiscalRules _rules;
  FiscalRules get rules => _rules;
  Json get bundle => _rules.bundle;
  bool fiscalRecoveryPending;

  Future<void> installFiscalRules(Uint8List bytes) async {
    try {
      final updated = await fiscalStore.install(bytes, _rules);
      if (updated.version < _rules.version) return;
      if (updated.version != bundledFiscalVersion) _rules = updated;
      fiscalRecoveryPending = false;
      _mef = _openMef();
    } on StateError {
      if ((await fiscalStore.scan()).recoveryPending) {
        fiscalRecoveryPending = true;
      }
      rethrow;
    }
  }

  Future<bool> automaticFiscalUpdates() async =>
      (await _private.rows(
        "SELECT enabled FROM preferenza_locale WHERE id='fiscal_auto'",
      )).firstOrNull?['enabled'] !=
      0;

  Future<void> setAutomaticFiscalUpdates(
    bool enabled,
  ) => _private.customStatement(
    "INSERT INTO preferenza_locale VALUES ('fiscal_auto',?) ON CONFLICT(id) DO UPDATE SET enabled=excluded.enabled",
    [enabled ? 1 : 0],
  );

  Future<String?> lastFiscalCheck() async =>
      (await _private.rows(
            'SELECT succeeded FROM controllo_fiscale WHERE id=1',
          )).firstOrNull?['succeeded']
          as String?;

  Future<FiscalRules?>? _fiscalCheck;
  bool _closed = false;

  Future<FiscalRules?> checkFiscalUpdates({
    bool automatic = true,
    DateTime? now,
    Future<Uint8List?> Function()? download,
  }) async {
    final running = _fiscalCheck;
    if (running != null) return running;
    final checkedAt = now ?? DateTime.now();
    final check = _checkFiscalUpdates(
      automatic,
      checkedAt,
      download ?? fiscalStore.download,
    );
    _fiscalCheck = check;
    try {
      return await check;
    } finally {
      _fiscalCheck = null;
    }
  }

  Future<FiscalRules?> _checkFiscalUpdates(
    bool automatic,
    DateTime now,
    Future<Uint8List?> Function() download,
  ) async {
    final due = await _private.transaction(() async {
      if (automatic && !await automaticFiscalUpdates()) return false;
      final previous = (await _private.rows(
        'SELECT attempted,year FROM controllo_fiscale WHERE id=1',
      )).firstOrNull;
      final attempted = DateTime.tryParse('${previous?['attempted']}');
      final unsupportedNewYear =
          previous?['year'] != now.year && !rules.supportsYear(now.year);
      if (automatic &&
          attempted != null &&
          !unsupportedNewYear &&
          now.difference(attempted) < const Duration(hours: 24))
        return false;
      await _private.customStatement(
        'INSERT INTO controllo_fiscale (id,attempted,year) VALUES (1,?,?) '
        'ON CONFLICT(id) DO UPDATE SET attempted=excluded.attempted,year=excluded.year',
        [now.toUtc().toIso8601String(), now.year],
      );
      return true;
    });
    if (!due) return null;
    final bytes = await download();
    if (bytes == null || _closed) return null;
    final remote = await fiscalStore.verify(bytes);
    final previousVersion = rules.version;
    final wasRecovering = fiscalRecoveryPending;
    if (remote.version >= previousVersion &&
        (!automatic || await automaticFiscalUpdates())) {
      await installFiscalRules(bytes);
    }
    if (!_closed) {
      await _private.customStatement(
        'UPDATE controllo_fiscale SET succeeded=? WHERE id=1',
        [now.toUtc().toIso8601String()],
      );
    }
    return rules.version > previousVersion ||
            (wasRecovering && !fiscalRecoveryPending)
        ? rules
        : null;
  }

  final Directory location;
  final _Db _private;
  final _Db _public;

  static Future<Archive> open(
    Directory root, {
    bool existingOnly = false,
  }) async {
    if (existingOnly && !await root.exists()) {
      throw StateError(
        'La cartella dell’archivio configurato non è disponibile.',
      );
    }
    await root.create(recursive: true);
    final pointer = File(p.join(root.path, 'active'));
    final generation = await pointer.exists()
        ? await pointer.readAsString()
        : 'initial';
    if (!RegExp(r'^(initial|[0-9a-f-]{36})$').hasMatch(generation)) {
      throw StateError('Archivio locale non riconosciuto.');
    }
    final private = File(p.join(root.path, generation, 'private.sqlite'));
    if (existingOnly || await private.exists()) {
      if (!await private.exists())
        throw StateError(
          'Nella cartella selezionata non c’è un archivio IMU Manager.',
        );
      _validateDb(private, privateDb: true);
    } else if (await pointer.exists()) {
      throw StateError('Il database privato dell’archivio non è disponibile.');
    }
    return _openGeneration(root, generation);
  }

  static Future<Archive> _openGeneration(
    Directory root,
    String generation,
  ) async {
    final location = await Directory(p.join(root.path, generation)).create();
    final publicFile = File(p.join(location.path, 'public.sqlite'));
    final bundleText = await rootBundle.loadString('assets/rules.json');
    final comuniText = await rootBundle.loadString('assets/comuni.json');
    final bundledHash = checksum(
      utf8.encode(jsonEncode([bundleText, comuniText])),
    );
    String? existingHash;
    if (await publicFile.exists()) {
      final current = sqlite.sqlite3.open(
        publicFile.path,
        mode: sqlite.OpenMode.readOnly,
      );
      try {
        current.execute('PRAGMA trusted_schema = OFF');
        existingHash =
            current.select('SELECT id FROM release').single['id'] as String;
      } on sqlite.SqliteException {
        // Il catalogo è ricostruibile dagli asset distribuiti.
      } finally {
        current.close();
      }
    }
    if (existingHash != bundledHash) {
      final staging = File('${publicFile.path}.${newId()}.stage');
      try {
        await _buildCatalog(staging, bundleText, comuniText, bundledHash);
        await staging.rename(publicFile.path);
      } finally {
        if (await staging.exists()) await staging.delete();
      }
    }
    final public = _PublicDb(
      NativeDatabase(
        publicFile,
        setup: (db) {
          db.execute('PRAGMA query_only = ON');
        },
      ),
    );
    final private = _PrivateDb(
      NativeDatabase(File(p.join(location.path, 'private.sqlite'))),
    );
    try {
      final release = (await public.rows(
        'SELECT id,bundle FROM release',
      )).single;
      if (release['id'] != bundledHash || release['bundle'] != bundleText) {
        throw StateError('Catalogo incompatibile con questa versione.');
      }
      await private.rows('SELECT id FROM persona LIMIT 1');
      final bundled = jsonDecode(bundleText) as Json;
      final bundledMef = MefPolicy.parse(
        jsonDecode(await rootBundle.loadString('assets/mef_policy.json'))
            as Json,
        (bundled['years'] as List).cast<int>(),
      );
      FiscalRules? updated;
      var recoveryPending = false;
      try {
        final selection = await FiscalRuleStore(location).scan();
        updated = selection.pack;
        recoveryPending = selection.recoveryPending;
        if (updated != null &&
            !updated.years.toSet().containsAll(
              (bundled['years'] as List).cast<int>(),
            )) {
          updated = null;
          recoveryPending = true;
        }
      } on FileSystemException {
        recoveryPending = true;
      }
      return Archive._(
        root,
        location,
        private,
        public,
        updated != null && updated.version > bundledFiscalVersion
            ? updated
            : FiscalRules(
                bundle: bundled,
                mef: bundledMef,
                version: bundledFiscalVersion,
                integrity: bundledFiscalIntegrity,
              ),
        bundledMef,
        recoveryPending,
      );
    } catch (_) {
      await public.close();
      await private.close();
      rethrow;
    }
  }

  static Future<void> _buildCatalog(
    File file,
    String bundleText,
    String comuniText,
    String digest,
  ) async {
    final analysis = await engine(
      'validate_bundle',
      jsonDecode(bundleText) as Json,
    );
    if (analysis['status'] != 'ok')
      throw StateError('Pacchetto fiscale non valido.');
    final db = _PublicDb(NativeDatabase(file));
    try {
      final values = jsonDecode(comuniText) as List;
      await db.transaction(() async {
        await db.customStatement('INSERT INTO release VALUES (?,?)', [
          digest,
          bundleText,
        ]);
        await db.batch((b) {
          for (final row in values) {
            b.customStatement(
              'INSERT INTO territorio VALUES (?,?,?,?,?,?,?)',
              (row as List).cast<Object>(),
            );
          }
        });
      });
    } finally {
      await db.close();
    }
  }

  Future<void> close() async {
    _closed = true;
    await _private.close();
    await _public.close();
  }

  Future<List<Json>> people() async {
    final rows = await _private.rows(
      'SELECT * FROM persona WHERE tombstone=0 ORDER BY last,first,id',
    );
    final memberships = await _private.rows(
      'SELECT pg.persona,g.id,g.label FROM persona_gruppo pg JOIN gruppo g ON g.id=pg.gruppo ORDER BY g.label',
    );
    final groups = <String, List<Json>>{};
    for (final m in memberships) {
      (groups[m['persona'] as String] ??= []).add({
        'id': m['id'],
        'label': m['label'],
      });
    }
    for (final row in rows) {
      row.addAll(jsonDecode(row.remove('details') as String) as Json);
      row.addAll(normalizeIdentity(row));
      row['groups'] = groups[row['id']] ?? <Json>[];
    }
    return rows;
  }

  Future<List<Json>> groups() =>
      _private.rows('SELECT * FROM gruppo ORDER BY label');

  Future<List<Json>> bankAccounts(String persona) async {
    final accounts = await _private.rows(
      '''
      SELECT c.*,cp.conto IS NOT NULL AS preferred FROM conto c
      JOIN conto_titolare t ON t.conto=c.id AND t.persona=?
      LEFT JOIN conto_preferito cp ON cp.conto=c.id AND cp.persona=t.persona
      ORDER BY preferred DESC,c.label,c.iban
    ''',
      [persona],
    );
    for (final account in accounts) {
      account['holders'] = [
        for (final row in await _private.rows(
          'SELECT persona FROM conto_titolare WHERE conto=?',
          [account['id'] as String],
        ))
          row['persona'] as String,
      ];
    }
    return accounts;
  }

  Future<void> saveBankAccount(
    Json? account,
    String? label,
    String raw,
    Set<String> holders,
  ) => _private.transaction(() async {
    final iban = normalizedIban(raw);
    if (!validIban(iban))
      throw StateError(
        'Controlla la struttura e il codice di controllo dell’IBAN.',
      );
    if (holders.isEmpty) throw StateError('Seleziona almeno un titolare.');
    final id = account?['id'] as String? ?? newId();
    final existing = (await _private.rows(
      'SELECT id FROM conto WHERE iban=? AND id<>?',
      [iban, id],
    )).firstOrNull;
    if (existing != null) {
      throw BankAccountExists(existing['id'] as String, iban);
    }
    if (account == null) {
      await _private.customStatement(
        'INSERT INTO conto(id,label,iban) VALUES (?,?,?)',
        [id, label, iban],
      );
    } else {
      final changed = await _private.customUpdate(
        'UPDATE conto SET label=?,iban=?,revision=revision+1 WHERE id=? AND revision=?',
        variables: [
          Variable(label),
          Variable(iban),
          Variable(id),
          Variable(account['revision'] as int),
        ],
      );
      if (changed != 1)
        throw StateError('Il conto è cambiato. Riapri la scheda.');
    }
    for (final row in await _private.rows(
      'SELECT persona FROM conto_titolare WHERE conto=?',
      [id],
    )) {
      if (!holders.contains(row['persona'])) {
        await _private.customStatement(
          'DELETE FROM conto_titolare WHERE conto=? AND persona=?',
          [id, row['persona']],
        );
      }
    }
    for (final holder in holders) {
      await _private.customStatement(
        'INSERT INTO conto_titolare VALUES (?,?) ON CONFLICT DO NOTHING',
        [id, holder],
      );
    }
  });

  Future<void> linkBankAccount(
    BankAccountExists existing,
    Set<String> holders,
  ) => _private.transaction(() async {
    final accounts = await _private.rows(
      'SELECT id FROM conto WHERE id=? AND iban=?',
      [existing.id, existing.iban],
    );
    if (accounts.isEmpty) throw StateError('Il conto è cambiato. Riprova.');
    var changed = false;
    for (final holder in holders) {
      final inserted = await _private.customUpdate(
        'INSERT INTO conto_titolare VALUES (?,?) ON CONFLICT DO NOTHING',
        variables: [Variable(existing.id), Variable(holder)],
      );
      changed = changed || inserted > 0;
    }
    if (changed) {
      await _private.customStatement(
        'UPDATE conto SET revision=revision+1 WHERE id=?',
        [existing.id],
      );
    }
  });

  Future<void> preferBankAccount(
    String persona,
    String account,
  ) => _private.customStatement(
    'INSERT INTO conto_preferito VALUES (?,?) ON CONFLICT(persona) DO UPDATE SET conto=excluded.conto',
    [persona, account],
  );

  Future<bool> f24QrEnabled() async =>
      (await _private.rows(
        "SELECT enabled FROM preferenza_locale WHERE id='f24_qr'",
      )).firstOrNull?['enabled'] ==
      1;

  Future<void> setF24QrEnabled(bool enabled) => _private.customStatement(
    "INSERT INTO preferenza_locale VALUES ('f24_qr',?) ON CONFLICT(id) DO UPDATE SET enabled=excluded.enabled",
    [enabled ? 1 : 0],
  );

  Future<void> changeGroup(String? id, String? label) async {
    if (label == null && id != null) {
      await _private.customStatement('DELETE FROM gruppo WHERE id=?', [id]);
    } else if (label != null && label.trim().isNotEmpty) {
      await _private.customStatement(
        'INSERT INTO gruppo VALUES (?,?) ON CONFLICT(id) DO UPDATE SET label=excluded.label',
        [id ?? newId(), label.trim()],
      );
    }
  }

  Future<void> savePerson(
    Json values, {
    Json? previous,
  }) => _private.transaction(() async {
    final now = stamp();
    final id = previous?['id'] ?? newId();
    final data = validatedIdentity(values);
    final fields = [
      'first',
      'last',
      'cf',
      'born',
      'birth_place',
      'birth_province',
      'sex',
      'home',
      'home_province',
      'address',
    ];
    final params = fields.map((f) => data[f]).toList();
    if (previous == null) {
      await _private.customStatement(
        'INSERT INTO persona (id,${fields.join(',')},created,updated) '
        'VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)',
        [id, ...params, now, now],
      );
    } else {
      final changed = await _private.customUpdate(
        'UPDATE persona SET ${fields.map((f) => '$f=?').join(',')},updated=?,revision=revision+1 '
        'WHERE id=? AND revision=?',
        variables: [
          ...params,
          now,
          id,
          previous['revision'],
        ].map(Variable.new).toList(),
      );
      if (changed != 1) throw StateError('Anagrafica modificata. Riaprila.');
    }
    await _private.customStatement('UPDATE persona SET details=? WHERE id=?', [
      jsonEncode({
        for (final key in [
          'birth_code',
          'residence',
          'residence_province',
          'residence_address',
          'post_code',
          'same_domicile',
        ])
          if (data[key] != null) key: data[key],
      }),
      id,
    ]);
    if (data['group_ids'] case final List selection) {
      await _private.customStatement(
        'DELETE FROM persona_gruppo WHERE persona=?',
        [id],
      );
      for (final group in selection.toSet()) {
        await _private.customStatement(
          'INSERT INTO persona_gruppo VALUES (?,?)',
          [id, group],
        );
      }
    }
  });

  Future<List<Json>> comuni(String query, {String? at}) => _public.rows(
    '''SELECT * FROM territorio WHERE (instr(name,?)>0 OR code=?) AND
       ((?='' AND valid_to='9999-12-31') OR (valid_from<=? AND valid_to>=?))
       ORDER BY CASE WHEN code=upper(?) THEN 0 WHEN name=upper(?) THEN 1 ELSE 2 END,name LIMIT 30''',
    [
      query.toUpperCase(),
      query.toUpperCase(),
      at ?? '',
      at ?? '',
      at ?? '',
      query,
      query,
    ],
  );

  Future<List<Json>> properties() => _private.rows('''
    SELECT b.*,s.id AS state_id,s.comune,s.category,s.income_cents,s.valid_from,s.valid_to,
      s.sheet,s.parcel,s.unit,s.extra
    FROM bene b JOIN stato_catastale s ON s.bene=b.id
    WHERE b.tombstone=0 AND s.tombstone=0 AND s.superseded IS NULL
      AND s.valid_from=(SELECT max(x.valid_from) FROM stato_catastale x
        WHERE x.bene=b.id AND x.superseded IS NULL AND x.tombstone=0)
    ORDER BY b.label,s.valid_from
  ''');

  Future<List<Json>> propertyIndex() async {
    final items = await properties();
    final identities = {for (final p in await people()) p['id'] as String: p};
    final rights = await _private.rows(
      'SELECT t.bene,t.persona,t.right_type,t.numerator,t.denominator,t.valid_from,t.valid_to,f.details '
      'FROM titolo t JOIN fatto_imu f ON t.id=f.titolo WHERE t.superseded IS NULL AND t.tombstone=0',
    );
    final index = <String, List<Json>>{};
    for (final row in rights) {
      row.addAll(jsonDecode(row.remove('details') as String) as Json);
      (index[row['bene'] as String] ??= []).add(row);
    }
    final cities = {
      for (final t in await _public.rows(
        "SELECT code,name FROM territorio WHERE valid_to='9999-12-31'",
      ))
        t['code']: t['name'],
    };
    final year = rules.defaultYear(DateTime.now());
    final start = '$year-01-01';
    final finish = '${year + 1}-01-01';
    final status = <String, String>{};
    final candidates = (await history()).where(
      (h) => h['year'] == year && h['phase'] != 'acconto',
    );
    final inspected = <String>{};
    for (final saved in candidates) {
      final person = saved['persona'] as String;
      if (!inspected.add(person)) continue;
      try {
        final recorded = jsonDecode(saved['result'] as String) as Json;
        final snapshot = jsonDecode(saved['request'] as String) as Json;
        final input = snapshot['input'] as Json;
        final date = DateTime.parse(recorded['as_of'] as String);
        final request = await assemble(
          person,
          year,
          saved['phase'] as String,
          true,
          date,
          paymentsConfirmed: input['payments_confirmed'] == true,
          advanceMode: input['advance_mode'] as String?,
        );
        final current = await engine('calculate', request);
        if (current['status'] != 'ok' ||
            current['core'] != recorded['core'] ||
            current['input_digest'] != recorded['input_digest'])
          continue;
        final trace = (current['trace'] as List).cast<Json>();
        final assets = trace.map((item) => item['asset']).toSet();
        final rows = (current['rows'] as List).cast<Json>();
        if (assets.length == 1 &&
            rows.any((r) => ((r['annual_cents'] as int?) ?? 0) > 0)) {
          status['${assets.single}:$person'] = 'due';
        }
        for (final asset in assets) {
          if (trace
              .where((t) => t['asset'] == asset)
              .every((t) => t['exempt'] == true)) {
            status['$asset:$person'] = 'exempt';
          }
        }
      } catch (_) {
        // Le vecchie istantanee rimangono consultabili nello storico.
      }
    }
    String? taxStatus(String id) {
      final rows = (index[id] ?? <Json>[])
          .where(
            (t) =>
                t['right_type'] != 'bare' &&
                (t['valid_from'] as String).compareTo(finish) < 0 &&
                ((t['valid_to'] as String? ?? finish).compareTo(start) > 0),
          )
          .toList();
      final people = rows.map((r) => r['persona']).toSet();
      if (people.any((p) => status['$id:$p'] == 'due')) return 'due';
      if (people.isEmpty || people.any((p) => status['$id:$p'] != 'exempt'))
        return null;
      final dates = {
        start,
        for (final row in rows) ...[
          row['valid_from'] as String,
          if (row['valid_to'] != null) row['valid_to'] as String,
        ],
      };
      final complete = dates
          .where((d) => d.compareTo(start) >= 0 && d.compareTo(finish) < 0)
          .every(
            (d) =>
                rows
                    .where(
                      (row) =>
                          activeOn(row, d) &&
                          (row['start_unspecified'] != true ||
                              (row['known_from'] as String? ?? finish)
                                      .compareTo(d) <=
                                  0),
                    )
                    .fold(Share.zero, (total, row) => total + Share.of(row))
                    .compareTo(Share.one) ==
                0,
          );
      return complete ? 'exempt' : null;
    }

    return [
      for (final row in items)
        {
          ...row,
          'comune_name': cities[row['comune']],
          'imu_status': taxStatus(row['id'] as String),
          'rights': index[row['id']] ?? <Json>[],
          'owners': [
            for (final id
                in (index[row['id']] ?? <Json>[])
                    .map((t) => t['persona'])
                    .toSet())
              if (identities[id] case final Json person) person,
          ],
        },
    ];
  }

  Future<List<Json>> cadastralHistory(String asset) => _private.rows(
    'SELECT * FROM stato_catastale WHERE bene=? AND superseded IS NULL AND tombstone=0 ORDER BY valid_from DESC',
    [asset],
  );

  Future<void> changeCadastral(
    Json prior,
    String category,
    int income,
    String annotation, {
    String event = 'unknown',
    Json? values,
    String? effective,
  }) async {
    final from = event == 'edit'
        ? prior['valid_from'] as String
        : event == 'annual'
        ? '${int.parse(annotation.substring(0, 4)) + 1}-01-01'
        : effective ?? annotation;
    final start = prior['valid_from'] as String;
    final end = prior['valid_to'] as String?;
    if (from.compareTo(start) < 0 ||
        (end != null && from.compareTo(end) >= 0)) {
      throw StateError('La data deve ricadere nel periodo della visura.');
    }
    final now = stamp();
    await _private.transaction(() async {
      final changed = await _private.customUpdate(
        'UPDATE stato_catastale SET superseded=?, updated=?, revision=revision+1 WHERE id=? AND superseded IS NULL',
        variables: [now, now, prior['id']].map(Variable.new).toList(),
      );
      if (changed != 1)
        throw StateError('Visura già modificata. Riapri la scheda.');
      Future<void> add(
        String begin,
        String? finish,
        String cat,
        int cents,
        String kind,
        String? evidence,
        Json? details,
      ) => _private.customStatement(
        'INSERT INTO stato_catastale (id,bene,comune,category,income_cents,sheet,parcel,unit,valid_from,valid_to,created,updated,valuation_event,annotation_date,extra) '
        'VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
        [
          newId(),
          prior['bene'],
          prior['comune'],
          cat,
          cents,
          details == null ? prior['sheet'] : details['sheet'],
          details == null ? prior['parcel'] : details['parcel'],
          details == null ? prior['unit'] : details['unit'],
          begin,
          finish,
          now,
          now,
          kind,
          evidence,
          details == null
              ? prior['extra'] ?? '{}'
              : jsonEncode({
                  for (final field in cadastralExtras)
                    if (details[field] != null) field: details[field],
                }),
        ],
      );
      if (from != start)
        await add(
          start,
          from,
          prior['category'] as String,
          prior['income_cents'] as int,
          prior['valuation_event'] as String,
          prior['annotation_date'] as String?,
          null,
        );
      await add(
        from,
        end,
        category,
        income,
        event == 'edit' ? prior['valuation_event'] as String : event,
        event == 'edit' ? prior['annotation_date'] as String? : annotation,
        values,
      );
    });
  }

  Future<List<Json>> titles(String asset) => _titles('t.bene', asset);

  Future<List<Json>> titlesForPerson(String persona) =>
      _titles('t.persona', persona);

  Future<List<TitleVariation>> planMainHome({
    required Json home,
    required List<Json> appurtenances,
    required Map<String, ({String residence, String dwelling})> dates,
    required Map<String, String> previousUses,
    int? occupants,
    List<String> included = const [],
  }) async {
    final propertiesById = {for (final p in await properties()) p['id']: p};
    final homeId = home['id'];
    const categories = {'C/2', 'C/6', 'C/7'};
    if (dates.isEmpty ||
        home['kind'] != 'fabbricato' ||
        included.toSet().length != included.length ||
        !categories.containsAll(included)) {
      throw StateError('Scegli una nuova abitazione e i soggetti interessati.');
    }
    final plan = <TitleVariation>[];
    for (final entry in dates.entries) {
      final (residence: residence, dwelling: dwelling) = entry.value;
      final first = residence.compareTo(dwelling) < 0 ? residence : dwelling;
      final last = residence.compareTo(dwelling) > 0 ? residence : dwelling;
      final positions = await titlesForPerson(entry.key);
      Future<Json?> state(Json asset) async => (await cadastralHistory(
        asset['id'] as String,
      )).where((row) => activeOn(row, last)).firstOrNull;
      Json position(Json asset) {
        final matching = positions.where(
          (row) =>
              row['bene'] == asset['id'] &&
              activeOn(row, last) &&
              [
                'ownership',
                'usufruct',
                'habitation',
                'use',
                'surface',
                'emphyteusis',
              ].contains(row['right_type']),
        );
        if (matching.length != 1) {
          throw StateError(
            'Verifica il diritto di ${entry.key == positions.firstOrNull?['persona'] ? "${positions.first['first']} ${positions.first['last']}" : "ciascun soggetto"} su ${asset['label']}.',
          );
        }
        return matching.single;
      }

      final category = (await state(home))?['category'];
      if (![
        'A/1',
        'A/2',
        'A/3',
        'A/4',
        'A/5',
        'A/6',
        'A/7',
        'A/8',
        'A/9',
        'A/11',
      ].contains(category)) {
        throw StateError(
          'Alla decorrenza serve una categoria catastale abitativa.',
        );
      }
      if (['A/1', 'A/8', 'A/9'].contains(category) &&
          (occupants == null || occupants < dates.length || occupants > 100)) {
        throw StateError(
          'Indica quanti soggetti passivi vi risiedono e dimorano.',
        );
      }
      final usedCategories = included.toSet();
      for (final property in appurtenances) {
        final info = await state(property);
        final type = info?['category'];
        if (!categories.contains(type) ||
            !usedCategories.add(type as String) ||
            info?['comune'] != (await state(home))?['comune']) {
          throw StateError(
            'Verifica Comune e limite di una pertinenza per C/2, C/6 e C/7.',
          );
        }
        plan.add(
          reviseTitle(property, position(property), {
            'usage': 'appurtenance',
            'main_home': homeId,
            'usage_declared': true,
          }, last),
        );
      }
      final newPosition = position(home);
      plan.add(
        reviseTitle(home, newPosition, {
          'usage': 'main_home',
          'main_home': null,
          'included_appurtenances': included,
          'occupants': occupants,
          'residence_date': residence,
          'dwelling_date': dwelling,
          'confirmed': 1,
          'usage_declared': true,
        }, last),
      );
      final formerHomes = positions
          .where(
            (row) =>
                row['usage'] == 'main_home' &&
                row['bene'] != homeId &&
                activeOn(row, first),
          )
          .map((row) => row['bene'])
          .toSet();
      final selected = {
        homeId,
        for (final property in appurtenances) property['id'],
      };
      for (final row in positions.where(
        (row) =>
            activeOn(row, first) &&
            (formerHomes.contains(row['bene']) && row['usage'] == 'main_home' ||
                formerHomes.contains(row['main_home']) &&
                    row['usage'] == 'appurtenance'),
      )) {
        final property = propertiesById[row['bene']]!;
        if (selected.contains(row['bene'])) {
          if (first != last) {
            throw StateError(
              'Una pertinenza compare nella vecchia e nella nuova abitazione con date diverse. Registra prima la cessazione.',
            );
          }
          continue;
        }
        final nextUse = previousUses[row['id']];
        if (![
          'available',
          'free_rent',
          'agreed_rent',
          'loan',
          'other',
        ].contains(nextUse)) {
          throw StateError(
            'Indica la destinazione successiva di ${property['label']}.',
          );
        }
        plan.add(
          reviseTitle(property, row, {
            'usage': nextUse,
            'main_home': null,
            'included_appurtenances': <String>[],
            'occupants': null,
            'confirmed': nextUse == 'available' ? 1 : 0,
            'usage_declared': nextUse == 'available',
            if (first == last && nextUse == 'available') 'retired_care': false,
          }, first),
        );
      }
    }
    return plan;
  }

  Future<void> registerVariations({
    required String event,
    required String eventDate,
    List<TitleVariation> titles = const [],
    List<CadastralVariation> cadastral = const [],
  }) => _private.transaction(() async {
    if (parseDate(eventDate) != eventDate ||
        (titles.isEmpty && cadastral.isEmpty)) {
      throw StateError('Indica la data dell’evento e almeno una variazione.');
    }
    final titleIds = <String>{};
    final stateIds = <String>{};
    final transfer = ['sale', 'donation', 'inheritance'].contains(event);
    final now = stamp();
    for (final item in titles) {
      final asset = item.asset['id'];
      final before = item.before;
      final date = item.effective;
      if (asset is! String ||
          parseDate(date) != date ||
          (transfer && date != eventDate) ||
          (before == null && item.after == null)) {
        throw StateError('Controlla l’immobile e le date della variazione.');
      }
      if (before == null) continue;
      if (before['bene'] != asset ||
          !activeOn(before, date) ||
          !titleIds.add(before['id'] as String)) {
        throw StateError(
          'Una posizione compare più volte o non è valida alla decorrenza.',
        );
      }
      if (before['valid_from'] == date) {
        final count = await _private.customUpdate(
          'UPDATE titolo SET superseded=?,updated=?,revision=revision+1 '
          'WHERE id=? AND bene=? AND superseded IS NULL AND tombstone=0',
          variables: [now, now, before['id'], asset].map(Variable.new).toList(),
        );
        if (count != 1) throw StateError('Il periodo è già cambiato.');
      } else {
        await saveHolding(item.asset, {
          ...before,
          'valid_to': date,
          'transfer_out': item.transferOut,
          if (item.transferOut) ...{
            'legal_event': event,
            'legal_date': eventDate,
            if (before['changed'] == 1 || item.after?['changed'] == 1)
              'changed': 1,
          },
        }, replace: before['id'] as String);
      }
    }
    for (final item in titles) {
      final after = item.after;
      if (after == null) continue;
      final next = event == 'rent' && after['contract_facts_reentered'] != true
          ? withoutContractConfirmation(after)
          : after;
      if (event == 'rent_existing' &&
          (!rentalUses.contains(item.before?['usage']) ||
              (rentalUses.contains(next['usage']) &&
                  item.before?['usage'] != next['usage'] &&
                  next['contract_registered'] == true))) {
        throw StateError(
          'Registra il nuovo contratto o il cambio di conduttore.',
        );
      }
      if (next['complement_group'] != null &&
          complementOf(next['right_type'] as String?) == null) {
        throw StateError(
          'Il diritto è collegato. Registra anche la variazione del diritto complementare.',
        );
      }
      await saveHolding(item.asset, {
        ...next,
        'legal_event': event,
        'legal_date': eventDate,
        'valid_from': item.effective,
        'transfer_in':
            transfer && !item.transferOut && next['transfer_in'] == true,
        if (item.before?['valid_from'] != item.effective) ...{
          'start_unspecified': false,
          'known_from': null,
        },
      });
    }
    for (final item in cadastral) {
      final prior = item.before;
      final next = item.after;
      if (!stateIds.add(prior['id'] as String) ||
          (item.effective != null &&
              parseDate(item.effective!) != item.effective)) {
        throw StateError('Controlla visure e decorrenze.');
      }
      await changeCadastral(
        prior,
        next['category'] as String,
        next['income_cents'] as int,
        eventDate,
        event: item.event,
        values: next,
        effective: item.effective,
      );
    }
  });

  Future<List<Json>> _titles(String field, String id) async {
    final rows = await _private.rows(
      '''
    SELECT t.*, p.first,p.last,f.usage,f.confirmed,f.changed,f.details,f.main_home
    FROM titolo t JOIN persona p ON p.id=t.persona
      JOIN fatto_imu f ON t.id=f.titolo
    WHERE $field=? AND t.tombstone=0 AND t.superseded IS NULL ORDER BY t.valid_from,p.last
  ''',
      [id],
    );
    for (final row in rows) {
      final facts = jsonDecode(row.remove('details') as String) as Json;
      row.addAll(_scopedTitleFacts(facts, row['usage']));
    }
    return rows;
  }

  static Json _scopedTitleFacts(Json facts, Object? usage) {
    // The pre-audit draft used 'rent' for both replacements and continuations.
    // These records give no assurance that their contract answers were reviewed.
    return facts['legal_event'] == 'rent' && rentalUses.contains(usage)
        ? withoutContractConfirmation(facts)
        : facts;
  }

  Future<void> transferHolding(
    Json asset,
    Json prior,
    String date,
    String? buyer,
    int n,
    int d,
    String event, {
    bool changed = false,
  }) async {
    if (d < 1) throw StateError('Il denominatore deve essere positivo.');
    final assetId = asset['id'] as String;
    final plan = planTransfers(
      [
        (
          asset: asset,
          seller: prior,
          buyer: buyer,
          share: Share(BigInt.from(n), BigInt.from(d)),
        ),
      ],
      {assetId: await titles(assetId)},
      date,
      changed: changed,
    );
    await registerVariations(event: event, eventDate: date, titles: plan);
  }

  Future<List<TitleVariation>> planUsufructEnd(
    Json asset,
    String group,
    String date,
  ) async {
    final periods = (await titles(asset['id'] as String))
        .where((t) => t['complement_group'] == group && activeOn(t, date))
        .toList();
    final bare = periods.where((t) => t['right_type'] == 'bare').toList();
    final use = periods.where((t) => t['right_type'] == 'usufruct').toList();
    if (bare.length != 1 ||
        use.length != 1 ||
        Share.of(bare.single).compareTo(Share.of(use.single)) != 0 ||
        periods.any(
          (t) =>
              t['valid_to'] != null ||
              (t['valid_from'] as String).compareTo(date) >= 0 ||
              (t['start_unspecified'] == true &&
                  ((t['known_from'] as String?)?.compareTo(date) ?? 1) > 0),
        )) {
      throw StateError(
        'Verifica che i due diritti siano in corso sulla stessa quota alla data scelta.',
      );
    }
    final owner = bare.single;
    return [
      (
        asset: asset,
        before: use.single,
        after: null,
        effective: date,
        transferOut: false,
      ),
      reviseTitle(asset, owner, {
        'right_type': 'ownership',
        'complement_group': null,
        'confirmed': 0,
        'share_track': newId(),
      }, date),
    ];
  }

  Future<void> consolidateUsufruct(
    Json asset,
    String group,
    String date,
  ) async => registerVariations(
    event: 'usufruct_expiry',
    eventDate: date,
    titles: await planUsufructEnd(asset, group, date),
  );

  Future<void> saveHoldings(
    Json asset,
    List<Json> entries, {
    String? replace,
    Map<String, String> reuse = const {},
  }) => _private.transaction(() async {
    if (entries.isEmpty) throw StateError('Aggiungi almeno un titolare.');
    var item = asset;
    for (final (index, incoming) in entries.indexed) {
      final title = {...incoming};
      final existing = item['id'] == null
          ? <Json>[]
          : await titles(item['id'] as String);
      if (title['share_track'] == null &&
          existing.any(
            (other) =>
                other['id'] != replace &&
                other['persona'] == title['persona'] &&
                other['share_track'] == null &&
                overlaps(other, title) &&
                (other['right_type'] != title['right_type'] ||
                    (title['complement_group'] != null &&
                        other['complement_group'] != null &&
                        other['complement_group'] !=
                            title['complement_group'])),
          )) {
        title['share_track'] = newId();
      }
      final id = await saveHolding(
        item,
        title,
        replace: index == 0 ? replace : null,
      );
      item = {...item, 'id': id};
    }
    for (final (id, group) in reuse.entries.map((e) => (e.key, e.value))) {
      final existing = (await titles(
        item['id'] as String,
      )).where((t) => t['id'] == id).firstOrNull;
      if (existing == null ||
          (existing['complement_group'] != null &&
              existing['complement_group'] != group)) {
        throw StateError('Un diritto collegato è cambiato. Riapri la scheda.');
      }
      await _private.customStatement(
        "UPDATE fatto_imu SET details=json_set(details,'\$.complement_group',?), "
        "updated=?,revision=revision+1 WHERE titolo=?",
        [group, stamp(), id],
      );
    }
    if ((await titles(item['id'] as String)).any(
      (t) =>
          t['complement_group'] != null &&
          complementOf(t['right_type'] as String?) == null,
    )) {
      throw StateError('Il collegamento ammette nuda proprietà e usufrutto.');
    }
  });

  Future<void> labelProperty(
    String id,
    String label,
  ) => _private.customStatement(
    'UPDATE bene SET label=?,updated=?,revision=revision+1 WHERE id=? AND tombstone=0',
    [label, stamp(), id],
  );

  Future<void> archiveProperty(
    String id,
    bool archived,
  ) => _private.customStatement(
    'UPDATE bene SET archived=?,updated=?,revision=revision+1 WHERE id=? AND tombstone=0',
    [archived ? 1 : 0, stamp(), id],
  );

  Future<void> removeAccidentalProperty(
    String id,
  ) => _private.transaction(() async {
    final history = await _private.rows(
      "SELECT id FROM calcolo WHERE EXISTS (SELECT 1 FROM json_each(calcolo.request,'\$.assets') "
      "WHERE json_extract(value,'\$.id')=?) OR EXISTS "
      "(SELECT 1 FROM json_each(calcolo.request,'\$.input.assets') WHERE json_extract(value,'\$.id')=?) "
      "UNION ALL SELECT titolo FROM fatto_imu WHERE main_home=? LIMIT 1",
      [id, id, id],
    );
    final cadastral = await _private.rows(
      'SELECT id FROM stato_catastale WHERE bene=? AND superseded IS NOT NULL',
      [id],
    );
    final pastTitles = await _private.rows(
      'SELECT id FROM titolo WHERE bene=? AND superseded IS NOT NULL',
      [id],
    );
    final payments = await _private.rows(
      'SELECT r.id FROM riga_versamento r JOIN versamento v ON v.id=r.versamento '
      'JOIN titolo t ON t.persona=v.persona JOIN stato_catastale s ON s.bene=t.bene '
      'WHERE t.bene=? AND r.comune=s.comune LIMIT 1',
      [id],
    );
    if ([
      history,
      cadastral,
      pastTitles,
      payments,
    ].any((rows) => rows.isNotEmpty)) {
      throw StateError(
        'L’immobile ha riferimenti storici. Puoi archiviarlo dalla scheda.',
      );
    }
    await _private.customStatement(
      'UPDATE bene SET tombstone=1,updated=?,revision=revision+1 WHERE id=?',
      [stamp(), id],
    );
  });

  Future<String> saveHolding(Json asset, Json title, {String? replace}) async {
    final now = stamp();
    final id = asset['id'] as String? ?? newId();
    final from = title['valid_from'] as String;
    final until = title['valid_to'] as String?;
    if (until != null && until.compareTo(from) <= 0)
      throw StateError('Le date del possesso non sono in ordine.');
    await _private.transaction(() async {
      if (asset['id'] == null) {
        await _private.customStatement(
          "INSERT INTO bene (id,label,kind,created,updated) VALUES (?,?,?,?,?)",
          [id, asset['label'], asset['kind'] ?? 'fabbricato', now, now],
        );
        await _private.customStatement(
          '''
          INSERT INTO stato_catastale
            (id,bene,comune,category,income_cents,sheet,parcel,unit,valid_from,created,updated,valuation_event,extra)
          VALUES (?,?,?,?,?,?,?,?,?,?,?,'initial',?)
        ''',
          [
            newId(),
            id,
            asset['comune'],
            asset['category'],
            asset['income_cents'],
            asset['sheet'],
            asset['parcel'],
            asset['unit'],
            asset['valid_from'],
            now,
            now,
            jsonEncode({
              for (final field in cadastralExtras)
                if (asset[field] != null) field: asset[field],
            }),
          ],
        );
      }
      if (replace != null) {
        final updated = await _private.customUpdate(
          'UPDATE titolo SET superseded=?, updated=?, revision=revision+1 WHERE id=? AND bene=? AND superseded IS NULL',
          variables: [now, now, replace, id].map(Variable.new).toList(),
        );
        if (updated != 1) throw StateError('Periodo già modificato.');
      }
      final existing = await titles(id);
      final right = title['right_type'];
      final concurrent = [
        ...existing.where(
          (t) => (t['right_type'] == 'bare') == (right == 'bare'),
        ),
        title,
      ];
      final boundaries = concurrent
          .expand((t) => [t['valid_from'], t['valid_to']])
          .whereType<String>()
          .toSet();
      for (final at in boundaries) {
        var n = BigInt.zero;
        var d = BigInt.one;
        final tracks = <(Object, String?)>{};
        for (final t in concurrent) {
          final end = t['valid_to'] as String?;
          if ((t['valid_from'] as String).compareTo(at) > 0 ||
              (end != null && end.compareTo(at) <= 0))
            continue;
          if (!tracks.add((
            t['persona'] as Object,
            t['share_track'] as String?,
          )))
            throw StateError('Periodi sovrapposti per la stessa quota.');
          final td = BigInt.from(t['denominator'] as int);
          n = n * td + d * BigInt.from(t['numerator'] as int);
          d *= td;
          final gcd = n.gcd(d);
          n ~/= gcd;
          d ~/= gcd;
        }
        if (n > d) throw StateError('Le quote contemporanee superano il 100%.');
      }
      final key = newId();
      await _private.customStatement(
        '''
        INSERT INTO titolo (id,bene,persona,right_type,numerator,denominator,valid_from,valid_to,created,updated)
        VALUES (?,?,?,?,?,?,?,?,?,?)
      ''',
        [
          key,
          id,
          title['persona'],
          right,
          title['numerator'],
          title['denominator'],
          from,
          until,
          now,
          now,
        ],
      );
      await _private.customStatement(
        'INSERT INTO fatto_imu (titolo,usage,confirmed,changed,created,updated,details,main_home) VALUES (?,?,?,?,?,?,?,?)',
        [
          key,
          title['usage'],
          title['confirmed'],
          title['changed'],
          now,
          now,
          jsonEncode({
            for (final field in [
              'facts',
              'occupants',
              'transfer_in',
              'transfer_out',
              'included_appurtenances',
              'local_case',
              'legal_event',
              'legal_date',
              'residence_date',
              'dwelling_date',
              'share_track',
              'complement_group',
              'start_unspecified',
              'known_from',
              'usage_declared',
              'agreed_contract',
              'agreed_documented',
              'contract_registered',
              'tenant_main_confirmed',
              'retired_care',
              'reception_provider',
              'public_housing',
              'commercial_works_zone',
              'force_majeure',
              'former_main_home',
              'natural_disaster',
              'farmland_exemption',
              'inside_farmland_zone',
            ])
              if (title[field] != null)
                field: field == 'legal_event' && title[field] == 'rent'
                    ? 'rent_new'
                    : title[field],
          }),
          title['main_home'],
        ],
      );
    });
    return id;
  }

  Future<void> saveManual({
    required int year,
    required String comune,
    required String scenario,
    required String category,
    required List<String> conditions,
    required String localCase,
    required int rate,
    required int minimum,
    required bool inclusive,
    bool? deferAdvance,
    required String source,
  }) => _private.transaction(() async {
    if (!rules.rateYears.contains(year)) {
      throw StateError('L’anno dell’aliquota è fuori copertura.');
    }
    await _private.customStatement(
      '''
      INSERT INTO aliquota_locale
        (id,year,comune,scenario,category,facts,local_case,rate,minimum_cents,inclusive,source,created,updated,defer_advance)
      VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(year,comune,scenario,category,facts,local_case)
      DO UPDATE SET rate=excluded.rate,minimum_cents=excluded.minimum_cents,inclusive=excluded.inclusive,
        source=excluded.source,updated=excluded.updated,revision=revision+1,
        defer_advance=COALESCE(excluded.defer_advance,aliquota_locale.defer_advance)
    ''',
      [
        newId(),
        year,
        comune,
        scenario,
        category,
        jsonEncode([...conditions]..sort()),
        localCase,
        rate,
        minimum,
        inclusive ? 1 : 0,
        source,
        stamp(),
        stamp(),
        deferAdvance == null
            ? null
            : deferAdvance
            ? 1
            : 0,
      ],
    );
    if (deferAdvance != null) {
      await _private.customStatement(
        'UPDATE aliquota_locale SET defer_advance=?, updated=?, revision=revision+1 '
        'WHERE year=? AND comune=? AND minimum_cents=? AND inclusive=? AND tombstone=0 AND defer_advance IS NULL',
        [
          deferAdvance ? 1 : 0,
          stamp(),
          year,
          comune,
          minimum,
          inclusive ? 1 : 0,
        ],
      );
    }
  });

  Future<Json?> municipalityMinimum(int year, String comune) async {
    final catalog = bundle;
    final acquired = await mef.cached(year, comune);
    return _municipalityMinimum(year, comune, catalog, acquired);
  }

  Future<Json?> _municipalityMinimum(
    int year,
    String comune,
    Json catalog,
    Json? acquired, {
    bool allowCatalog = true,
  }) async {
    if (acquired?['regulation'] case final Json regulation
        when regulation['minimum_cents'] is int &&
            regulation['verified_for_year'] == year)
      return regulation;
    final entries = await _private.rows(
      'SELECT DISTINCT minimum_cents,inclusive,defer_advance FROM aliquota_locale WHERE year=? AND comune=? AND tombstone=0',
      [year, comune],
    );
    if (entries.length == 1) return entries.single;
    if (!allowCatalog) return null;
    final official = (catalog['rates'] as List)
        .cast<Json>()
        .where((r) => r['year'] == year && r['comune'] == comune)
        .toList();
    if (official.isEmpty) return null;
    final first = official.first;
    return {
      'minimum_cents':
          first['minimum']?['cents'] ?? (first['minimum_euros'] as int) * 100,
      'inclusive': first['minimum']?['inclusive'] == false ? 0 : 1,
      'defer_advance': first['minimum']?['defer_advance'] == null
          ? null
          : first['minimum']['defer_advance'] == true
          ? 1
          : 0,
    };
  }

  Future<void> saveDraft(Json draft, {String key = 'holding'}) =>
      _private.customStatement(
        '''
    INSERT INTO bozza (id,payload,created,updated) VALUES (?,?,?,?)
    ON CONFLICT(id) DO UPDATE SET payload=excluded.payload,updated=excluded.updated,revision=revision+1
  ''',
        [key, jsonEncode(draft), stamp(), stamp()],
      );

  Future<Json?> draft({String key = 'holding'}) async {
    final rows = await _private.rows('SELECT payload FROM bozza WHERE id=?', [
      key,
    ]);
    return rows.isEmpty
        ? null
        : jsonDecode(rows.single['payload'] as String) as Json;
  }

  Future<void> saveMonthlyEvidence(
    String persona,
    int year,
    String fingerprint,
    bool useAfter,
    String source,
  ) => _private.transaction(() async {
    if (!documentReference(source) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(fingerprint)) {
      throw StateError(
        'Indica gli estremi o il collegamento al criterio applicabile.',
      );
    }
    final key = 'imu_month:$persona:$year';
    await saveDraft({
      ...?await draft(key: key),
      fingerprint: {'use_after': useAfter, 'source': source},
    }, key: key);
  });

  Future<void> clearDraft({String key = 'holding'}) =>
      _private.customStatement('DELETE FROM bozza WHERE id=?', [key]);

  Future<Json> assemble(
    String persona,
    int year,
    String operation,
    bool complete,
    DateTime date, {
    bool paymentsConfirmed = false,
    String? advanceMode,
    FiscalRules? fiscalRules,
    Map<(int, String), Json> acquiredRates = const {},
  }) => _private.transaction(() async {
    final active = fiscalRules ?? rules;
    final catalog = active.bundle;
    final ratesSource = mefFor(active);
    final start = '$year-01-01';
    final end = operation == 'acconto' ? '$year-07-01' : '${year + 1}-01-01';
    final titles = await _private.rows(
      '''
      SELECT b.id AS id,b.kind,t.id AS period_id,t.right_type AS right,t.numerator,t.denominator,
             t.valid_from AS begin,t.valid_to AS finish,f.usage,f.confirmed,f.changed,f.details,f.main_home
      FROM titolo t JOIN bene b ON b.id=t.bene JOIN fatto_imu f ON f.titolo=t.id
      WHERE t.persona=? AND t.superseded IS NULL AND t.tombstone=0 AND b.tombstone=0
        AND t.valid_from < ? AND (t.valid_to IS NULL OR t.valid_to > ?)
      ORDER BY b.id,t.valid_from
    ''',
      [persona, end, start],
    );
    final assets = <Json>[];
    final states = <String, List<Json>>{};
    final regimes = <String, String>{};
    String later(String a, String b) => a.compareTo(b) > 0 ? a : b;
    String earlier(String a, String b) => a.compareTo(b) < 0 ? a : b;
    for (final t in titles) {
      final id = t['id'] as String;
      final titleFrom = t['begin'] as String;
      final titleTo = t['finish'] as String?;
      final from = later(titleFrom, start);
      final until = earlier(titleTo ?? end, end);
      final rows = states[id] ??= await cadastralHistory(id);
      final active = rows
          .where(
            (s) =>
                (s['valid_from'] as String).compareTo(until) < 0 &&
                ((s['valid_to'] as String?) ?? end).compareTo(from) > 0,
          )
          .toList()
          .reversed;
      final facts = _scopedTitleFacts(
        jsonDecode(t['details'] as String) as Json,
        t['usage'],
      );
      final confirmed = (facts['confirmed'] ?? t['confirmed']) == 1;
      // La conferma del wizard v1 esigeva già questo requisito di locazione.
      final declaredFacts =
          facts['facts'] ??
          (facts.isEmpty && t['usage'] == 'agreed_rent' && confirmed
              ? ['tenant_main']
              : <String>[]);

      var cursor = from;
      Future<void> segment(Json? state, String begin, String finish) async {
        final code =
            state?['comune'] as String? ??
            (rows.isEmpty ? '' : rows.first['comune'] as String);
        final key = '$code:$begin:$finish';
        final regime = regimes[key] ??= await _regime(code, begin, finish);
        assets.add({
          for (final k in [
            'id',
            'kind',
            'period_id',
            'right',
            'numerator',
            'denominator',
          ])
            k: t[k],
          'from': begin,
          'until': finish,
          'comune': code,
          'regime': regime,
          'category': state?['category'] ?? '',
          'income_cents': state?['income_cents'] ?? 0,
          'unknown_basis':
              state == null ||
              (state['valuation_event'] == 'unknown' &&
                  rows.length > 1 &&
                  (state['valid_from'] as String).compareTo(start) > 0),
          'usage': t['kind'] == 'fabbricato' ? t['usage'] : 'available',
          'circumstances_confirmed':
              t['kind'] == 'area' ||
              (t['kind'] == 'terreno' &&
                  (confirmed ||
                      facts['farmland_exemption'] is bool ||
                      facts['inside_farmland_zone'] is bool ||
                      (declaredFacts as List).contains(
                        'agricultural_exemption',
                      ))) ||
              t['right'] == 'bare' ||
              (t['kind'] == 'fabbricato' && t['usage'] == 'available') ||
              confirmed ||
              facts['usage_declared'] == true,
          if (t['kind'] == 'terreno')
            for (final name in ['farmland_exemption', 'inside_farmland_zone'])
              if (facts[name] is bool) name: facts[name],
          'conditions': {
            // Persona records identify natural persons in the local archive.
            'entity_owner': false,
            if (t['kind'] == 'fabbricato') ...{
              if (facts['agreed_contract'] case final String contract) ...{
                'agreed_art2': contract == 'art2',
                'student_contract': contract == 'student',
              },
              if (facts['tenant_main_confirmed'] case final bool tenant)
                'tenant_main': tenant
              else if ((declaredFacts as List).contains('tenant_main'))
                'tenant_main': true,
              for (final name in [
                'former_main_home',
                'natural_disaster',
                'force_majeure',
                'agreed_documented',
                'contract_registered',
                'retired_care',
                'reception_provider',
                'public_housing',
                'commercial_works_zone',
              ])
                if (facts[name] is bool) name: facts[name],
            },
          },
          if (t['right'] != 'bare' &&
              facts['start_unspecified'] == true &&
              ((facts['known_from'] as String?)?.compareTo(from) ?? 1) > 0)
            'possession_start_uncertain': true,
          if (facts['share_track'] != null) 'share_track': facts['share_track'],
          'changed': t['changed'] == 1,
          'facts': declaredFacts,
          'local_case': facts['local_case'],
          'occupants': facts['occupants'],
          'main_home_id': t['main_home'],
          'included_appurtenances':
              facts['included_appurtenances'] ?? <String>[],
          'transfer_in': begin == titleFrom && facts['transfer_in'] == true,
          'transfer_out': finish == titleTo && facts['transfer_out'] == true,
        });
      }

      for (final state in active) {
        final begin = later(from, state['valid_from'] as String);
        final finish = earlier(until, state['valid_to'] as String? ?? until);
        if (cursor.compareTo(begin) < 0) await segment(null, cursor, begin);
        await segment(state, begin, finish);
        cursor = finish;
      }
      if (cursor.compareTo(until) < 0) await segment(null, cursor, until);
    }
    final communes = assets.map((a) => a['comune']).toSet();
    final known = await _private.rows(
      '''
      SELECT year,comune,scenario,category,facts,local_case,rate AS per_100000,minimum_cents,inclusive,defer_advance,source
      FROM aliquota_locale WHERE (year=? OR year=?) AND tombstone=0
    ''',
      [year, year - 1],
    );
    final manual = <Json>[
      for (final r in known.where((r) => communes.contains(r['comune'])))
        {
          'year': r['year'],
          'comune': r['comune'],
          'scenario': r['scenario'],
          if (r['category'] != '') 'category': r['category'],
          'requires': jsonDecode(r['facts'] as String),
          if (r['local_case'] != '') 'local_case': r['local_case'],
          'per_100000': r['per_100000'],
          'minimum': {
            'cents': r['minimum_cents'],
            'inclusive': r['inclusive'] == 1,
            if (r['defer_advance'] != null)
              'defer_advance': r['defer_advance'] == 1,
          },
          'source': r['source'],
        },
    ];
    final legacy = await _private.rows(
      '''
      SELECT year,comune,usage,rate AS per_100000,minimum AS minimum_euros,source
      FROM integrazione_locale WHERE (year=? OR year=?) AND tombstone=0
    ''',
      [year, year - 1],
    );
    for (final row in legacy.where((r) => communes.contains(r['comune']))) {
      for (final a in assets.where(
        (a) =>
            a['comune'] == row['comune'] &&
            a['usage'] == row['usage'] &&
            RegExp(r'^A/(?:[1-9]|11)$').hasMatch(a['category'] as String),
      )) {
        final scenario = row['usage'] == 'available'
            ? 'ordinary'
            : row['usage'];
        if (!manual.any(
          (r) =>
              r['year'] == row['year'] &&
              r['comune'] == row['comune'] &&
              (r['scenario'] == scenario || r['usage'] == row['usage']) &&
              (r['category'] == a['category'] || r['category'] == null),
        )) {
          manual.add({...row, 'category': a['category']});
        }
      }
    }
    final payments = await paymentsFor(persona, year);
    final official = <Json>[];
    final reviews = <Json>[];
    final pendingPublication = <List<Object>>[];
    final farmlandZones = (catalog['farmland_zones'] as List? ?? [])
        .cast<Json>()
        .toList();
    for (final code in communes.cast<String>()) {
      for (final y in [year, year - 1]) {
        if (operation == 'annual' && y != year) continue;
        final data =
            acquiredRates[(y, code)] ?? await ratesSource.cached(y, code);
        final reviewed = ratesSource.reviewed(y, code, data);
        if (ratesSource.policy.containsKey(y) &&
            !ratesSource.verifiedPublication(data, y, code, date)) {
          pendingPublication.add([y, code]);
        }
        final evidence =
            data?['source'] ?? reviewed?['source'] ?? '${mefIndex(y, code)}';
        if (data case {
          'status': 'effective',
          'parser_version': mefParserVersion,
          'farmland_territory': final String territory,
        } when active.supportsYear(y)) {
          farmlandZones.removeWhere(
            (z) => z['comune'] == code && z['year'] == y,
          );
          farmlandZones.add({
            'year': y,
            'comune': code,
            'territory': territory,
            'source': evidence,
          });
        }
        final restrictions =
            (reviewed?['restrictions'] ?? data?['restrictions']) as List? ?? [];
        for (final r in restrictions.cast<Json>()) {
          reviews.add({
            'year': y,
            'comune': code,
            'scenario': r['scenario'] == '*' ? null : r['scenario'],
            'categories': r['categories'],
            'reason': r['reason'],
            'source': evidence,
            if (r['condition'] != null) 'condition': r['condition'],
            if (r['assimilates_home'] == true) 'assimilates_home': true,
          });
        }
        if (operation == 'acconto' && y == year) continue;
        final current = data?['parser_version'] == mefParserVersion;
        final acquiredCatalog = current ? (data?['rates'] as Json?) : null;
        if (reviewed != null ||
            data == null ||
            data['status'] == 'publication_open' ||
            data['status'] == 'network' ||
            data['status'] == 'unavailable') {
          final regulation = data?['regulation'] as Json?;
          for (final row in (catalog['rates'] as List).cast<Json>().where(
            (r) => r['year'] == y && r['comune'] == code,
          )) {
            if (ratesSource.definitiveRegulation(regulation, y, date) &&
                regulation?['minimum_cents'] is int) {
              final minimum = <String, dynamic>{
                'cents': regulation!['minimum_cents'],
                'inclusive': regulation['inclusive'] == 1,
                if (regulation['defer_advance'] != null)
                  'defer_advance': regulation['defer_advance'] == 1,
                if (regulation['defer_advance'] == null &&
                    row['minimum']?['cents'] == regulation['minimum_cents'] &&
                    row['minimum']?['defer_advance'] != null)
                  'defer_advance': row['minimum']['defer_advance'],
              };
              official.add(
                {
                  ...row,
                  'minimum': minimum,
                  'source': "${row['source']} · Soglia ${regulation['source']}",
                }..remove('minimum_euros'),
              );
            } else {
              official.add(row);
            }
          }
        } else if (acquiredCatalog == null) {
          reviews.add({
            'year': y,
            'comune': code,
            'reason':
                'Occorre verificare il prospetto MEF e il titolo della delibera.',
            'source': evidence,
          });
        } else {
          final minimum = await _municipalityMinimum(
            y,
            code,
            catalog,
            data,
            allowCatalog: false,
          );
          if (minimum == null) {
            if (manual.any((r) => r['comune'] == code && r['year'] == y)) {
              reviews.add({
                'year': y,
                'comune': code,
                'reason':
                    'Verifica la soglia annuale prima di usare le aliquote comunali.',
                'source': evidence,
              });
            }
            continue;
          }
          if (minimum['verified_for_year'] != null &&
              !ratesSource.definitiveRegulation(minimum, y, date) &&
              (ratesSource.policy[y] == null ||
                  date.isAfter(ratesSource.policy[y]!.publishBy))) {
            pendingPublication.add([y, code]);
          }
          for (final row in [
            for (final rate in acquiredCatalog.entries)
              {'scenario': rate.key, 'per_100000': rate.value},
            ...(data['variants'] as List? ?? []).cast<Json>(),
          ]) {
            official.add({
              'year': y,
              'comune': code,
              ...row,
              'minimum': {
                'cents': minimum['minimum_cents'],
                'inclusive': minimum['inclusive'] == 1,
                if (minimum['defer_advance'] != null)
                  'defer_advance': minimum['defer_advance'] == 1,
              },
              'source': [
                evidence,
                if (data['effective_source'] != null) data['effective_source'],
                if (data['effective_publication'] ?? data['published']
                    case final String date)
                  'pubblicato il $date',
                if (data['effective_sha256'] ?? data['sha256']
                    case final String digest)
                  'SHA-256 $digest',
                if (minimum['source'] case final String reference)
                  'Soglia $reference${minimum['article'] == null ? '' : ' · art. ${minimum['article']}'}',
              ].join(' · '),
            });
          }
        }
      }
    }
    final monthlyEvidence = await draft(key: 'imu_month:$persona:$year');
    return {
      if (monthlyEvidence != null) 'monthly_evidence': monthlyEvidence,
      'bundle': {
        ...catalog,
        'rates': official,
        if (farmlandZones.isNotEmpty) 'farmland_zones': farmlandZones,
      },
      'year': year,
      'operation': operation,
      'as_of': civil(date),
      'subject': persona,
      'complete': complete,
      'revised_assessment': true,
      if (fiscalRecoveryPending) 'fiscal_recovery_pending': true,
      'unverified_publications': pendingPublication,
      'rate_reviews': reviews,
      'payments_confirmed': paymentsConfirmed,
      if (operation == 'saldo' && advanceMode != null)
        'advance_mode': advanceMode,
      'assets': assets,
      'manual_rates': manual,
      'payments': payments
          .map(
            (r) => {
              for (final k in ['comune', 'tributo', 'phase', 'date']) k: r[k],
              'cents': r['principal_cents'] ?? r['cents'],
              if (r['principal_cents'] != null) 'principal_confirmed': true,
              if ((r['receipt'] as String?)?.trim().isNotEmpty == true)
                'documented': true,
            },
          )
          .toList(),
    };
  });

  Future<String> _regime(String code, String begin, String finish) async {
    final territories = await _public.rows(
      'SELECT regime FROM territorio WHERE code=? AND valid_from<=? AND valid_to>=?',
      [code, begin, finish],
    );
    return territories.length == 1
        ? territories.single['regime'] as String
        : 'unknown';
  }

  Future<List<Json>> paymentsFor(String persona, int year) => _private.rows(
    '''
    SELECT r.comune,r.tributo,r.phase,v.date,r.cents,v.receipt,v.id,
           rv.principal_cents,rv.penalty_cents,rv.interest_cents FROM riga_versamento r
      JOIN versamento v ON v.id=r.versamento
      LEFT JOIN ravvedimento_versato rv ON rv.versamento=v.id
    WHERE v.persona=? AND r.year=? AND v.reversal_of IS NULL
      AND NOT EXISTS (SELECT 1 FROM versamento s WHERE s.reversal_of=v.id)
    ORDER BY v.date,r.comune,r.tributo
  ''',
    [persona, year],
  );

  Future<Json> saveCalculation(Json request, Json result) async {
    final id = newId();
    final created = stamp();
    final who = request['subject'] as String;
    final year = request['year'] as int;
    final operation = request['operation'] as String;
    late String snapshot;
    await _private.transaction(() async {
      final identity = (await _private.rows(
        "SELECT first,last,cf,born,sex,birth_place,birth_province,json_extract(details,'\$.birth_code') AS birth_code FROM persona WHERE id=?",
        [who],
      )).single;
      final assets = await _private.rows('SELECT id,label FROM bene');
      final ids = (request['assets'] as List).map((a) => a['id']).toSet();
      final municipalities = <String, String>{};
      for (final code
          in (request['assets'] as List)
              .map((a) => a['comune'] as String)
              .toSet()) {
        final names = await comuni(code, at: '$year-12-31');
        municipalities[code] =
            (names.where((r) => r['code'] == code).firstOrNull?['name']
                as String?) ??
            code;
      }
      snapshot = jsonEncode({
        'input': request,
        'identity': identity,
        'assets': assets.where((a) => ids.contains(a['id'])).toList(),
        'municipalities': municipalities,
      });
      final matches = await _private.rows(
        'SELECT id FROM calcolo WHERE persona=? AND year=? AND phase=? ORDER BY created DESC LIMIT 1',
        [who, year, operation],
      );
      await _private
          .customStatement('INSERT INTO calcolo VALUES (?,?,?,?,?,?,?,?)', [
            id,
            who,
            year,
            operation,
            created,
            snapshot,
            jsonEncode(result),
            matches.isEmpty ? null : matches.single['id'],
          ]);
    });
    return {
      'id': id,
      'persona': who,
      'year': year,
      'phase': operation,
      'created': created,
      'result': jsonEncode(result),
      'request': snapshot,
    };
  }

  Future<List<Json>> history() => _private.rows('''
    SELECT c.*,p.first,p.last,f.confermato AS unpaid_confirmed FROM calcolo c
    JOIN persona p ON p.id=c.persona LEFT JOIN f24_da_pagare f ON f.calcolo=c.id
    ORDER BY c.created DESC,c.id
  ''');

  Future<Json?> currentCalculation(
    Json calculation, {
    DateTime? asOf,
    FiscalRules? fiscalRules,
    bool forPayment = true,
  }) async {
    final snapshot = jsonDecode(calculation['request'] as String) as Json;
    final previous = snapshot['input'] as Json;
    final saved = jsonDecode(calculation['result'] as String) as Json;
    if (previous['revised_assessment'] != true) return null;
    final fresh = await engine(
      'calculate',
      await assemble(
        calculation['persona'] as String,
        calculation['year'] as int,
        calculation['phase'] as String,
        true,
        asOf ?? DateTime.parse(previous['as_of'] as String),
        fiscalRules: fiscalRules,
        paymentsConfirmed: previous['payments_confirmed'] == true,
        advanceMode: previous['advance_mode'] as String?,
      ),
    );
    return fresh['core'] == saved['core'] &&
            fresh['input_digest'] == saved['input_digest'] &&
            (!forPayment || fresh['payment_ready'] == true)
        ? fresh
        : null;
  }

  Future<void> setF24Unpaid(String calculation, bool confirmed) => confirmed
      ? _private.customStatement(
          'INSERT INTO f24_da_pagare VALUES (?,?) ON CONFLICT(calcolo) DO UPDATE SET confermato=excluded.confermato',
          [calculation, stamp()],
        )
      : _private.customStatement('DELETE FROM f24_da_pagare WHERE calcolo=?', [
          calculation,
        ]);

  Future<void> saveDocument(
    String calc,
    String kind,
    String model,
    Uint8List bytes,
  ) => _private.customStatement(
    'INSERT INTO documento VALUES (?,?,?,?,?,?,?)',
    [newId(), calc, kind, model, checksum(bytes), bytes, stamp()],
  );

  Future<List<Json>> documents(String calc) => _private.rows(
    'SELECT * FROM documento WHERE calcolo=? ORDER BY created DESC',
    [calc],
  );

  Future<void> savePayment(
    Json calc,
    Json row,
    int cents,
    DateTime date,
    String phase,
    String receipt,
  ) async {
    final result = jsonDecode(calc['result'] as String) as Json;
    if (cents <= 0 ||
        date.isAfter(DateTime.now()) ||
        !(result['rows'] as List).any(
          (r) =>
              r['key'] == row['key'] &&
              r['comune'] == row['comune'] &&
              r['tributo'] == row['tributo'],
        )) {
      throw StateError('Controlla importo, data e riga del versamento.');
    }
    await saveActualPayment(
      persona: calc['persona'] as String,
      year: calc['year'] as int,
      comune: row['comune'] as String,
      tributo: row['tributo'] as String,
      cents: cents,
      date: date,
      phase: phase,
      receipt: receipt,
      calc: calc['id'] as String,
    );
  }

  Future<void> saveActualPayment({
    required String persona,
    required int year,
    required String comune,
    required String tributo,
    required int cents,
    required DateTime date,
    required String phase,
    required String receipt,
    String? calc,
    Json? settlement,
  }) async {
    if (settlement != null) {
      final principal = settlement['principal_cents'] as int;
      final penalty = settlement['penalty_cents'] as int;
      final interest = settlement['interest_cents'] as int;
      final due = rules.deadline(year, phase);
      final total = principal + penalty + interest;
      if (settlement['date'] != civil(date) ||
          settlement['payment_total_cents'] != cents ||
          receipt.trim().isEmpty ||
          !['acconto', 'saldo'].contains(phase) ||
          civil(date).compareTo(due) <= 0 ||
          principal <= 0 ||
          penalty < 0 ||
          interest < 0 ||
          cents % 100 != 0 ||
          (total - cents).abs() > 51) {
        throw StateError(
          'Verifica i tre importi, la data tardiva e il riferimento alla quietanza.',
        );
      }
    }
    if (cents <= 0 ||
        date.isAfter(DateTime.now()) ||
        !rules.years.contains(year) ||
        !['annual', 'acconto', 'saldo'].contains(phase) ||
        !imuTributes.containsKey(tributo) ||
        await _regime(comune, '$year-01-01', '${year + 1}-01-01') != 'imu') {
      throw StateError(
        'Controlla anno, Comune, tributo, data e importo del versamento.',
      );
    }
    await _private.transaction(() async {
      final matching = (await paymentsFor(persona, year)).where(
        (r) =>
            r['date'] == civil(date) &&
            r['comune'] == comune &&
            r['tributo'] == tributo &&
            r['cents'] == cents,
      );
      Future<void> recordSettlement(String id) => _private.customStatement(
        'INSERT INTO ravvedimento_versato VALUES (?,?,?,?)',
        [
          id,
          settlement!['principal_cents'],
          settlement['penalty_cents'],
          settlement['interest_cents'],
        ],
      );
      if (settlement != null) {
        final duplicates = matching.toList();
        if (duplicates.isNotEmpty) {
          if (duplicates.length != 1 ||
              duplicates.single['phase'] != phase ||
              duplicates.single['receipt'] != receipt ||
              duplicates.single['principal_cents'] != null) {
            throw StateError(
              'Esiste già un versamento corrispondente. Controlla rata e quietanza nello storico.',
            );
          }
          await recordSettlement(duplicates.single['id'] as String);
          return;
        }
      } else if (receipt.isNotEmpty &&
          matching.any((r) => r['receipt'] == receipt)) {
        throw StateError('Questa riga della quietanza è già registrata.');
      }
      final key = newId();
      await _private.customStatement(
        'INSERT INTO versamento VALUES (?,?,?,?,?,?,NULL)',
        [key, persona, civil(date), receipt, cents, stamp()],
      );
      if (settlement != null) await recordSettlement(key);
      await _private.customStatement(
        'INSERT INTO riga_versamento VALUES (?,?,?,?,?,?,?,?,?)',
        [
          newId(),
          key,
          comune,
          tributo,
          year,
          phase,
          cents,
          calc,
          calc == null ? null : '$comune:$tributo',
        ],
      );
    });
  }

  Future<Json> previewRavvedimento(
    String persona,
    Json input, {
    FiscalRules? fiscalRules,
    bool requireOrigin = false,
    DateTime? now,
  }) async {
    final active = fiscalRules ?? rules;
    Json blocked(String code) => {
      'status': 'blocked',
      'diagnostic': {'code': code},
    };
    final request = {...input};
    final origin = request.remove('calculation_id');
    if (fiscalRecoveryPending) return blocked('fiscal_recovery_pending');
    if (origin != null || requireOrigin) {
      if (origin is! String) return blocked('stale_ravvedimento_debt');
      final issue = await _ravvedimentoDebtIssue(
        persona,
        origin,
        input,
        active,
      );
      if (issue != null) return blocked(issue);
    }
    final year = input['year'] as int;
    final code = input['comune'] as String;
    if (await _regime(code, '$year-01-01', '${year + 1}-01-01') != 'imu') {
      return {
        'status': 'blocked',
        'diagnostic': {'code': 'unsupported_regime'},
      };
    }
    final rows = (await paymentsFor(
      persona,
      year,
    )).where((r) => r['comune'] == code && r['tributo'] == input['tributo']);
    final payments = <Json>[];
    for (final row in rows) {
      final date = row['date'] as String;
      if (date.compareTo(input['date'] as String) > 0) continue;
      if (row['phase'] == 'annual' &&
          date.compareTo(active.deadline(year, 'acconto')) > 0) {
        return {
          'status': 'blocked',
          'diagnostic': {'code': 'unallocated_late'},
        };
      }
      final phase = row['phase'] == 'annual' ? 'acconto' : row['phase'];
      if (phase != input['phase']) continue;
      payments.add({
        'date': date,
        'principal_cents': row['principal_cents'] ?? row['cents'],
        'settled': row['principal_cents'] != null,
      });
    }
    final result = await engine('ravvedimento', {
      'bundle': {...active.bundle, 'rates': <Json>[]},
      'input': {...request, 'payments': payments},
    });
    if (result['status'] == 'ok') {
      final dateCurrent = currentRavvedimentoDate(input['date'], now: now);
      if (!dateCurrent) result['payment_date_elapsed'] = true;
      result['payment_candidate'] =
          dateCurrent &&
          origin != null &&
          result['boundary_review_required'] != true &&
          (result['rows'] as List).isNotEmpty;
    }
    return result;
  }

  Future<String?> _ravvedimentoDebtIssue(
    String persona,
    String origin,
    Json input,
    FiscalRules active,
  ) async {
    final saved = (await _private.rows(
      'SELECT * FROM calcolo WHERE id=? AND persona=? AND year=?',
      [origin, persona, input['year'] as int],
    )).firstOrNull;
    if (saved == null ||
        (input['phase'] == 'saldo' && saved['phase'] != 'saldo') ||
        saved['phase'] == 'annual')
      return 'stale_ravvedimento_debt';
    final fresh = await currentCalculation(
      saved,
      fiscalRules: active,
      forPayment: false,
    );
    if (fresh == null) return 'stale_ravvedimento_debt';
    final row = (fresh['rows'] as List)
        .cast<Json>()
        .where(
          (row) =>
              row['comune'] == input['comune'] &&
              row['tributo'] == input['tributo'],
        )
        .firstOrNull;
    if (row == null || row['assessment_verified'] != true) {
      return 'stale_ravvedimento_debt';
    }
    final advance = input['phase'] == 'acconto';
    if (row[advance ? 'advance_reconciled' : 'balance_reconciled'] != true) {
      return 'unallocated_late';
    }
    final matches =
        input['due_cents'] ==
            row[advance ? 'advance_cents' : 'saldo_due_cents'] &&
        input['count'] ==
            (advance ? row['advance_count'] ?? row['count'] : row['count']) &&
        input['changed'] == row['changed'] &&
        input['deduction_cents'] ==
            (advance
                ? row['advance_deduction_cents'] ?? 0
                : row['deduction_cents']);
    return matches ? null : 'stale_ravvedimento_debt';
  }

  Future<void> flagRavvedimento(String persona, Json input, Json result) =>
      _private.transaction(() async {
        final fresh = await previewRavvedimento(
          persona,
          input,
          requireOrigin: true,
        );
        if (fresh['payment_candidate'] != true ||
            ((fresh['rows'] as List?)?.isEmpty ?? true) ||
            jsonEncode(fresh) != jsonEncode(result)) {
          throw StateError('Aggiorna il ravvedimento e la data di versamento.');
        }
        await _private.customStatement(
          '''INSERT INTO ravvedimento_da_pagare VALUES (?,?,?,?,?,?,?)
      ON CONFLICT(persona,year,comune,tributo,phase) DO UPDATE SET request=excluded.request,result=excluded.result''',
          [
            persona,
            input['year'],
            input['comune'],
            input['tributo'],
            input['phase'],
            jsonEncode(input),
            jsonEncode(result),
          ],
        );
      });

  Future<List<Json>> pendingRavvedimenti(
    String persona,
    int year,
  ) => _private.rows(
    'SELECT * FROM ravvedimento_da_pagare WHERE persona=? AND year=? ORDER BY comune,tributo,phase',
    [persona, year],
  );

  Future<void> registerRavvedimento(
    String persona,
    Json input,
    Json preview,
    String receipt,
  ) => _private.transaction(() async {
    final fresh = await previewRavvedimento(persona, input);
    Json receiptAmounts(Json result) => {...result}
      ..remove('payment_candidate')
      ..remove('payment_date_elapsed');
    if (fresh['status'] != 'ok' ||
        fresh['boundary_review_required'] == true ||
        fresh['payment_total_cents'] == null ||
        jsonEncode(receiptAmounts(fresh)) !=
            jsonEncode(receiptAmounts(preview))) {
      throw StateError(
        'Il prospetto è cambiato. Calcola di nuovo il ravvedimento.',
      );
    }
    await saveActualPayment(
      persona: persona,
      year: input['year'] as int,
      comune: input['comune'] as String,
      tributo: input['tributo'] as String,
      phase: input['phase'] as String,
      cents: fresh['payment_total_cents'] as int,
      date: DateTime.parse(input['date'] as String),
      receipt: receipt,
      settlement: fresh,
    );
  });

  static void _validateDb(File target, {required bool privateDb}) {
    final db = sqlite.sqlite3.open(target.path, mode: sqlite.OpenMode.readOnly);
    try {
      db.execute('PRAGMA trusted_schema = OFF');
      final version = db.select('PRAGMA user_version').single.values.single;
      if (db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
          db.select('PRAGMA foreign_key_check').isNotEmpty ||
          (privateDb ? ![1, 2, 3, 4, 5, 6].contains(version) : version != 1)) {
        throw StateError('Archivio SQLite non compatibile o danneggiato.');
      }
      if (privateDb) {
        const query =
            "SELECT name,sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY name";
        final reference = sqlite.sqlite3.openInMemory();
        try {
          for (final ddl in [
            ..._privateSchema,
            if (version is int && version >= 2) ..._privateUpgrade,
            if (version is int && version >= 3) ..._privateV3,
            if (version is int && version >= 4) ..._privateV4,
            if (version is int && version >= 5) ..._privateV5,
            if (version == 6) ..._privateV6,
          ])
            reference.execute(ddl);
          String structure(sqlite.Database connection) => jsonEncode(
            connection.select(query).map((r) => [r['name'], r['sql']]).toList(),
          );
          if (structure(db) != structure(reference)) {
            throw StateError('Struttura dell’archivio non riconosciuta.');
          }
        } finally {
          reference.close();
        }
      }
    } finally {
      db.close();
    }
  }

  static const _backupMaxBytes = 100 * 1024 * 1024;

  static void _validateMefBackup(String name, Uint8List data) {
    final document = jsonDecode(utf8.decode(data)) as Json;
    if ('${document['year']}-${document['comune']}.json' != name) {
      throw StateError(
        'La cache MEF non corrisponde al Comune e all’anno dichiarati.',
      );
    }
  }

  Future<Uint8List> backup() async {
    final temp = File(p.join(location.path, 'backup-${newId()}.stage'));
    try {
      await _private.customStatement('VACUUM INTO ?', [temp.path]);
      _validateDb(temp, privateDb: true);
      final public = File(p.join(location.path, 'public.sqlite'));
      _validateDb(public, privateDb: false);
      final sources = {
        'private.sqlite': await temp.readAsBytes(),
        'public.sqlite': await public.readAsBytes(),
        ...await fiscalStore.backupEntries(),
      };
      await for (final entry in mef.files()) {
        final name = p.basename(entry.path);
        final data = await entry.readAsBytes();
        _validateMefBackup(name, data);
        sources['mef-v1/$name'] = data;
      }
      final bytes = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'format': 4,
            'files': sources.map(
              (key, bytes) => MapEntry(key, {
                'sha256': checksum(bytes),
                'base64': base64Encode(bytes),
              }),
            ),
          }),
        ),
      );
      if (bytes.length > _backupMaxBytes) {
        throw StateError('Il backup supera la dimensione ripristinabile.');
      }
      return bytes;
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<Archive> restore(Uint8List bytes) async {
    if (bytes.length > _backupMaxBytes)
      throw StateError('Backup troppo grande.');
    final backup = jsonDecode(utf8.decode(bytes)) as Json;
    if (![1, 2, 3, 4].contains(backup['format']))
      throw StateError('Versione del backup non supportata.');
    final name = newId();
    final staging = await Directory(p.join(root.path, name)).create();
    var installed = false;
    try {
      for (final file in ['public.sqlite', 'private.sqlite']) {
        final item = (backup['files'] as Json)[file] as Json;
        final data = base64Decode(item['base64'] as String);
        if (checksum(data) != item['sha256'])
          throw StateError('Backup danneggiato.');
        final target = await File(
          p.join(staging.path, file),
        ).writeAsBytes(data, flush: true);
        _validateDb(target, privateDb: file == 'private.sqlite');
      }
      final restoredStore = FiscalRuleStore(staging);
      Future<void> mergeFiscalEntry(
        String name,
        Uint8List data, {
        bool recovery = false,
      }) async {
        if (data.length > FiscalRuleStore.maxBytes) {
          throw StateError(
            'Il backup contiene un pacchetto fiscale troppo grande.',
          );
        }
        final pack = await restoredStore.verifyStored(name, data);
        final conflict = FiscalRuleStore.conflictName(name);
        if (backup['format'] == 4 && recovery != (conflict || pack == null)) {
          throw StateError(
            'Lo stato del pacchetto fiscale nel backup è incoerente.',
          );
        }
        await restoredStore.directory.create();
        final target = File(p.join(restoredStore.directory.path, name));
        if (await target.exists()) {
          final original = await restoredStore.verifyStored(
            name,
            await target.readAsBytes(),
          );
          if (original != null &&
              pack != null &&
              original.integrity != pack.integrity) {
            throw StateError(
              'Due pacchetti fiscali dichiarano la stessa versione.',
            );
          }
          if (original != null || pack == null) return;
        }
        await target.writeAsBytes(data, flush: true);
      }

      for (final entry in (await fiscalStore.backupEntries()).entries) {
        await mergeFiscalEntry(
          p.basename(entry.key),
          entry.value,
          recovery: entry.key.startsWith('fiscal-recovery/'),
        );
      }
      if (backup['format'] != 1) {
        final cache = Directory(p.join(staging.path, 'mef-v1'));
        final files = backup['files'] as Json;
        for (final entry in files.entries) {
          if (['public.sqlite', 'private.sqlite'].contains(entry.key)) continue;
          final path = entry.key.split('/');
          final isMef =
              path.length == 2 &&
              path.first == 'mef-v1' &&
              MefRates.cacheName(path.last);
          final recovery = path.length == 2 && path.first == 'fiscal-recovery';
          final isRules =
              path.length == 2 &&
              (path.first == 'fiscal-rules' &&
                      [3, 4].contains(backup['format']) ||
                  recovery && backup['format'] == 4) &&
              (FiscalRuleStore.fileName(path.last) ||
                  FiscalRuleStore.conflictName(path.last));
          if (!isMef && !isRules) {
            throw StateError(
              'Il backup contiene un percorso non riconosciuto.',
            );
          }
          final item = entry.value as Json;
          final data = base64Decode(item['base64'] as String);
          if (checksum(data) != item['sha256']) {
            throw StateError('Il backup contiene dati danneggiati.');
          }
          if (isRules) {
            await mergeFiscalEntry(path.last, data, recovery: recovery);
          } else {
            _validateMefBackup(path.last, data);
            await cache.create();
            await File(
              p.join(cache.path, path.last),
            ).writeAsBytes(data, flush: true);
          }
        }
      }
      final latest = await restoredStore.latest();
      if (latest != null && latest.version >= rules.version) {
        FiscalRuleStore.checkUpgrade(latest, rules);
      }
      // Il catalogo è ricostruibile dagli asset distribuiti.
      await File(
        p.join(location.path, 'public.sqlite'),
      ).copy(p.join(staging.path, 'public.sqlite'));
      final restored = await _openGeneration(root, name);
      final tempPointer = File(p.join(root.path, 'active.$name'));
      try {
        await tempPointer.writeAsString(name, flush: true);
        await tempPointer.rename(p.join(root.path, 'active'));
        installed = true;
      } catch (_) {
        await restored.close();
        if (await tempPointer.exists()) await tempPointer.delete();
        rethrow;
      }
      await close();
      return restored;
    } finally {
      if (!installed) await staging.delete(recursive: true);
    }
  }
}

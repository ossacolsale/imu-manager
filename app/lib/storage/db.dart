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

String newId() => const Uuid().v4();
String stamp() => DateTime.now().toUtc().toIso8601String();
String civil(DateTime date) => date.toIso8601String().substring(0, 10);
String offsetCivil(String date, int days) {
  final parsed = DateTime.parse(date);
  return civil(DateTime.utc(parsed.year, parsed.month, parsed.day + days));
}

String checksum(List<int> bytes) => sha256.convert(bytes).toString();

class _Db extends GeneratedDatabase {
  _Db(super.executor, this.schema);
  final List<String> schema;
  @override
  int get schemaVersion => 1;
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      for (final sql in schema) {
        await customStatement(sql);
      }
    },
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );

  Future<List<Json>> rows(String sql, [List<Object> args = const []]) async =>
      (await customSelect(
        sql,
        variables: args.map(Variable.new).toList(),
      ).get()).map((r) => Map<String, dynamic>.of(r.data)).toList();
}

class _PrivateDb extends _Db {
  _PrivateDb(QueryExecutor executor) : super(executor, _privateSchema);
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
const _publicSchema = [
  'CREATE TABLE release (id TEXT PRIMARY KEY, bundle TEXT NOT NULL)',
  'CREATE TABLE territorio (code TEXT NOT NULL, name TEXT NOT NULL, '
      'province TEXT NOT NULL, regime TEXT NOT NULL, istat TEXT NOT NULL, '
      'valid_from TEXT NOT NULL, valid_to TEXT NOT NULL, PRIMARY KEY(code,valid_from,province,name))',
  'CREATE INDEX comune_nome ON territorio(name)',
];

class Archive {
  Archive._(this.root, this.location, this._private, this._public, this.bundle);
  final Directory root;
  final Directory location;
  final _Db _private;
  final _Db _public;
  final Json bundle;

  static Future<Archive> open(Directory root) async {
    await root.create(recursive: true);
    final pointer = File(p.join(root.path, 'active'));
    final generation = await pointer.exists()
        ? await pointer.readAsString()
        : 'initial';
    if (!RegExp(r'^(initial|[0-9a-f-]{36})$').hasMatch(generation)) {
      throw StateError('Archivio locale non riconosciuto.');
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
      return Archive._(
        root,
        location,
        private,
        public,
        jsonDecode(bundleText) as Json,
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
    await _private.close();
    await _public.close();
  }

  Future<List<Json>> people() => _private.rows(
    'SELECT * FROM persona WHERE tombstone=0 ORDER BY last,first,id',
  );
  Future<void> savePerson(Json values, {Json? previous}) async {
    final now = stamp();
    final id = previous?['id'] ?? newId();
    final data = {
      ...values,
      'cf': (values['cf'] as String?)?.trim().toUpperCase(),
    };
    if (data['cf'] == '') data['cf'] = null;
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
  }

  Future<List<Json>> comuni(String query) => _public.rows(
    '''SELECT * FROM territorio WHERE (instr(name,?)>0 OR code=?) AND valid_to='9999-12-31'
       ORDER BY CASE WHEN code=upper(?) THEN 0 WHEN name=upper(?) THEN 1 ELSE 2 END,name LIMIT 30''',
    List.filled(4, query.toUpperCase()),
  );

  Future<List<Json>> properties() => _private.rows('''
    SELECT b.*,s.id AS state_id,s.comune,s.category,s.income_cents,s.valid_from,s.valid_to,
      s.sheet,s.parcel,s.unit
    FROM bene b JOIN stato_catastale s ON s.bene=b.id
    WHERE b.tombstone=0 AND s.tombstone=0 AND s.superseded IS NULL
      AND s.valid_from=(SELECT max(x.valid_from) FROM stato_catastale x
        WHERE x.bene=b.id AND x.superseded IS NULL AND x.tombstone=0)
    ORDER BY b.label,s.valid_from
  ''');

  Future<List<Json>> cadastralHistory(String asset) => _private.rows(
    'SELECT * FROM stato_catastale WHERE bene=? AND superseded IS NULL AND tombstone=0 ORDER BY valid_from DESC',
    [asset],
  );

  Future<void> changeCadastral(
    Json prior,
    String category,
    int income,
    String from,
  ) async {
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
      ) => _private.customStatement(
        'INSERT INTO stato_catastale (id,bene,comune,category,income_cents,sheet,parcel,unit,valid_from,valid_to,created,updated) '
        'VALUES (?,?,?,?,?,?,?,?,?,?,?,?)',
        [
          newId(),
          prior['bene'],
          prior['comune'],
          cat,
          cents,
          prior['sheet'],
          prior['parcel'],
          prior['unit'],
          begin,
          finish,
          now,
          now,
        ],
      );
      if (from != start)
        await add(
          start,
          from,
          prior['category'] as String,
          prior['income_cents'] as int,
        );
      await add(from, end, category, income);
    });
  }

  Future<List<Json>> titles(String asset) => _private.rows(
    '''
    SELECT t.*, p.first,p.last,f.usage,f.confirmed,f.changed
    FROM titolo t JOIN persona p ON p.id=t.persona
      JOIN fatto_imu f ON t.id=f.titolo
    WHERE t.bene=? AND t.tombstone=0 AND t.superseded IS NULL ORDER BY t.valid_from,p.last
  ''',
    [asset],
  );

  Future<void> saveHolding(Json asset, Json title, {String? replace}) async {
    final now = stamp();
    final id = asset['id'] as String? ?? newId();
    final from = title['valid_from'] as String;
    final until = title['valid_to'] as String?;
    if (until != null && until.compareTo(from) <= 0)
      throw StateError('Le date del possesso non sono in ordine.');
    await _private.transaction(() async {
      if (asset['id'] == null) {
        await _private.customStatement(
          "INSERT INTO bene (id,label,kind,created,updated) VALUES (?,?,'fabbricato',?,?)",
          [id, asset['label'], now, now],
        );
        await _private.customStatement(
          '''
          INSERT INTO stato_catastale
            (id,bene,comune,category,income_cents,sheet,parcel,unit,valid_from,created,updated)
          VALUES (?,?,?,?,?,?,?,?,?,?,?)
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
        final persons = <Object>{};
        for (final t in concurrent) {
          final end = t['valid_to'] as String?;
          if ((t['valid_from'] as String).compareTo(at) > 0 ||
              (end != null && end.compareTo(at) <= 0))
            continue;
          if (!persons.add(t['persona'] as Object))
            throw StateError('Periodi sovrapposti per la stessa persona.');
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
        'INSERT INTO fatto_imu (titolo,usage,confirmed,changed,created,updated) VALUES (?,?,?,?,?,?)',
        [key, title['usage'], title['confirmed'], title['changed'], now, now],
      );
    });
  }

  Future<void> saveManual(
    int year,
    String comune,
    String usage,
    int rate,
    int minimum,
    String source,
  ) => _private.customStatement(
    '''
        INSERT INTO integrazione_locale (id,year,comune,usage,rate,minimum,source,created,updated)
        VALUES (?,?,?,?,?,?,?,?,?) ON CONFLICT(year,comune,usage)
        DO UPDATE SET rate=excluded.rate,minimum=excluded.minimum,source=excluded.source,
          updated=excluded.updated,revision=revision+1
      ''',
    [newId(), year, comune, usage, rate, minimum, source, stamp(), stamp()],
  );

  Future<void> saveDraft(Json draft) => _private.customStatement(
    '''
    INSERT INTO bozza (id,payload,created,updated) VALUES ('holding',?,?,?)
    ON CONFLICT(id) DO UPDATE SET payload=excluded.payload,updated=excluded.updated,revision=revision+1
  ''',
    [jsonEncode(draft), stamp(), stamp()],
  );

  Future<Json?> draft() async {
    final rows = await _private.rows(
      "SELECT payload FROM bozza WHERE id='holding'",
    );
    return rows.isEmpty
        ? null
        : jsonDecode(rows.single['payload'] as String) as Json;
  }

  Future<void> clearDraft() =>
      _private.customStatement("DELETE FROM bozza WHERE id='holding'");

  Future<Json> assemble(
    String persona,
    int year,
    String operation,
    bool complete,
    DateTime date,
  ) => _private.transaction(() async {
    final start = '$year-01-01';
    final end = '${year + 1}-01-01';
    final assets = await _private.rows(
      '''
      SELECT b.id AS id,s.comune,s.category,s.income_cents,
             t.right_type AS right,t.numerator,t.denominator,t.valid_from AS "from",t.valid_to AS until,
             s.valid_from AS state_from,s.valid_to AS state_to,f.usage,f.confirmed,f.changed
      FROM titolo t JOIN bene b ON b.id=t.bene
      LEFT JOIN stato_catastale s ON s.bene=b.id AND s.superseded IS NULL
        AND s.tombstone=0 AND s.valid_from < ? AND (s.valid_to IS NULL OR s.valid_to > ?)
      JOIN fatto_imu f ON f.titolo=t.id
      WHERE t.persona=? AND t.superseded IS NULL AND t.tombstone=0 AND b.tombstone=0
        AND t.valid_from < ? AND (t.valid_to IS NULL OR t.valid_to > ?)
      ORDER BY b.id,t.valid_from,s.valid_from
    ''',
      [end, start, persona, end, start],
    );
    for (final a in assets) {
      final code = a['comune'] as String?;
      final stateFrom = a.remove('state_from') as String?;
      final stateTo = a.remove('state_to') as String?;
      final titleFrom = a['from'] as String;
      final titleTo = a['until'] as String?;
      final relevantFrom = titleFrom.compareTo(start) > 0 ? titleFrom : start;
      final relevantTo = titleTo != null && titleTo.compareTo(end) < 0
          ? titleTo
          : end;
      final territory = code == null
          ? <Json>[]
          : await _public.rows(
              'SELECT regime FROM territorio WHERE code=? AND valid_from<=? AND valid_to>=?',
              [code, relevantFrom, relevantTo],
            );
      final covers =
          stateFrom != null &&
          stateFrom.compareTo(relevantFrom) <= 0 &&
          (stateTo == null || stateTo.compareTo(relevantTo) >= 0);
      a['regime'] = covers && territory.length == 1
          ? territory.single['regime']
          : 'unknown';
      a['comune'] ??= '';
      a['category'] ??= '';
      a['income_cents'] ??= 0;
      a['circumstances_confirmed'] = a.remove('confirmed') == 1;
      a['changed'] = a['changed'] == 1;
    }
    final manual = await _private.rows(
      '''
      SELECT year,comune,usage,rate AS per_100000,minimum AS minimum_euros,source
      FROM integrazione_locale WHERE (year=? OR year=?) AND tombstone=0
    ''',
      [year, year - 1],
    );
    final payments = await _private.rows(
      '''
      SELECT r.comune,r.tributo,r.phase,v.date,r.cents FROM riga_versamento r
        JOIN versamento v ON v.id=r.versamento
      WHERE v.persona=? AND r.year=? AND v.reversal_of IS NULL
        AND NOT EXISTS (SELECT 1 FROM versamento s WHERE s.reversal_of=v.id)
    ''',
      [persona, year],
    );
    return {
      'bundle': bundle,
      'year': year,
      'operation': operation,
      'as_of': civil(date),
      'subject': persona,
      'complete': complete,
      'assets': assets,
      'manual_rates': manual,
      'payments': payments,
    };
  });

  Future<Json> saveCalculation(Json request, Json result) async {
    final id = newId();
    final created = stamp();
    final who = request['subject'] as String;
    final year = request['year'] as int;
    final operation = request['operation'] as String;
    late String snapshot;
    await _private.transaction(() async {
      final identity = (await _private.rows(
        'SELECT first,last FROM persona WHERE id=?',
        [who],
      )).single;
      final assets = await _private.rows('SELECT id,label FROM bene');
      final ids = (request['assets'] as List).map((a) => a['id']).toSet();
      snapshot = jsonEncode({
        'input': request,
        'identity': identity,
        'assets': assets.where((a) => ids.contains(a['id'])).toList(),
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
    SELECT c.*,p.first,p.last FROM calcolo c JOIN persona p ON p.id=c.persona
    ORDER BY c.created DESC,c.id
  ''');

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
    await _private.transaction(() async {
      final key = newId();
      await _private.customStatement(
        'INSERT INTO versamento VALUES (?,?,?,?,?,?,NULL)',
        [key, calc['persona'], civil(date), receipt, cents, stamp()],
      );
      await _private.customStatement(
        'INSERT INTO riga_versamento VALUES (?,?,?,?,?,?,?,?,?)',
        [
          newId(),
          key,
          row['comune'],
          row['tributo'],
          calc['year'],
          phase,
          cents,
          calc['id'],
          row['key'],
        ],
      );
    });
  }

  Future<Uint8List> backup() async {
    final temp = File(p.join(location.path, 'backup-${newId()}.stage'));
    try {
      await _private.customStatement('VACUUM INTO ?', [temp.path]);
      final sources = {
        'private.sqlite': await temp.readAsBytes(),
        'public.sqlite': await File(
          p.join(location.path, 'public.sqlite'),
        ).readAsBytes(),
      };
      return Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'format': 1,
            'files': sources.map(
              (key, bytes) => MapEntry(key, {
                'sha256': checksum(bytes),
                'base64': base64Encode(bytes),
              }),
            ),
          }),
        ),
      );
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<Archive> restore(Uint8List bytes) async {
    if (bytes.length > 100 * 1024 * 1024)
      throw StateError('Backup troppo grande.');
    final backup = jsonDecode(utf8.decode(bytes)) as Json;
    if (backup['format'] != 1)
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
        final db = sqlite.sqlite3.open(
          target.path,
          mode: sqlite.OpenMode.readOnly,
        );
        try {
          db.execute('PRAGMA trusted_schema = OFF');
          if (db.select('PRAGMA integrity_check').single.values.single !=
                  'ok' ||
              db.select('PRAGMA foreign_key_check').isNotEmpty ||
              db.select('PRAGMA user_version').single.values.single != 1) {
            throw StateError('Archivio SQLite non compatibile o danneggiato.');
          }
          if (file == 'private.sqlite') {
            final actual = db.select(
              "SELECT name,sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY name",
            );
            final expected = await _private.rows(
              "SELECT name,sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY name",
            );
            if (jsonEncode(
                  actual
                      .toList()
                      .map((row) => {'name': row['name'], 'sql': row['sql']})
                      .toList(),
                ) !=
                jsonEncode(expected)) {
              throw StateError('Struttura dell’archivio non riconosciuta.');
            }
          }
        } finally {
          db.close();
        }
      }
      // I calcoli portano il loro bundle. Attivare il catalogo fidato dell'app.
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

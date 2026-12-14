import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;

import '../civil_date.dart';
import '../imu/mef_policy.dart';
import '../native/engine.dart';

const _project = 'ossacolsale/imu-manager';
const _publicKey = 'd5ABwiEQJQOdypQGUYUksP0r+gOB+V7Ij1UC+0YaCsQ=';
const bundledFiscalVersion = 3;
const bundledFiscalIntegrity =
    '2bf1c01d498369924c4fed6d164b9d0845b5297c15198d61c2c7d1f0969c00f7';
const _legacyV2Integrity =
    '289671bfaeccdd253c13852f15f4a895baf8d1410540b120fe9938be2d9a51c8';
final officialRulesUrl = Uri.https(
  'raw.githubusercontent.com',
  '/$_project/refs/heads/fiscal-rules/latest.json',
);

class FiscalRules {
  FiscalRules({
    required this.bundle,
    required this.mef,
    this.version = 0,
    this.integrity,
    this.revisionSource,
  });

  final Json bundle;
  final Map<int, MefPolicy> mef;
  final int version;
  final String? integrity;
  final String? revisionSource;
  List<int> get years =>
      (bundle['years'] as List).cast<int>().toList()
        ..sort((a, b) => b.compareTo(a));
  List<int> get rateYears => {
    for (final y in years) ...[y, y - 1],
  }.toList()..sort((a, b) => b.compareTo(a));
  bool supportsYear(int year) => years.contains(year);

  int defaultYear(DateTime now) =>
      years.firstWhere((year) => year <= now.year, orElse: () => years.last);

  String defaultPhase(DateTime now, {int? year}) {
    final selected = year ?? defaultYear(now);
    final today = now.toIso8601String().substring(0, 10);
    return today.compareTo(deadline(selected, 'acconto')) <= 0
        ? 'acconto'
        : 'saldo';
  }

  String deadline(int year, String phase) {
    final schedule = (bundle['calendar'] as List?)?.cast<Json>();
    final matching = schedule
        ?.where((item) => item['year'] == year)
        .firstOrNull;
    return matching?[phase == 'acconto' ? 'advance_due' : 'balance_due']
            as String? ??
        legacyDeadline(year, phase);
  }

  static String legacyDeadline(int year, String phase) =>
      '$year-${phase == 'acconto' ? '06-16' : '12-16'}';

  static String calculationDeadline(Json result) {
    final phase = result['operation'] as String;
    return result[phase == 'acconto' ? 'advance_due' : 'balance_due']
            as String? ??
        legacyDeadline(result['year'] as int, phase);
  }
}

class FiscalRuleStore {
  FiscalRuleStore(Directory root, {SimplePublicKey? verificationKey})
    : directory = Directory(p.join(root.path, 'fiscal-rules')),
      _verificationKey = verificationKey;

  final Directory directory;
  final SimplePublicKey? _verificationKey;
  static final _installing = <String, Future<void>>{};
  static const maxBytes = 10 * 1024 * 1024;
  static bool fileName(String name) =>
      RegExp(r'^[1-9][0-9]{0,8}\.json$').hasMatch(name);
  static bool conflictName(String name) =>
      RegExp(r'^[1-9][0-9]{0,8}\.conflict$').hasMatch(name);

  Future<FiscalRules> verify(Uint8List bytes) async {
    if (bytes.length > maxBytes)
      throw StateError('Pacchetto fiscale troppo grande.');
    try {
      final envelope = jsonDecode(utf8.decode(bytes)) as Json;
      final payload = base64Decode(envelope['payload'] as String);
      final digest = sha256.convert(payload).toString();
      if (digest != envelope['sha256']) {
        throw StateError('Il checksum del pacchetto fiscale non corrisponde.');
      }
      final signature = Signature(
        base64Decode(envelope['signature'] as String),
        publicKey:
            _verificationKey ??
            SimplePublicKey(
              base64Decode(_publicKey),
              type: KeyPairType.ed25519,
            ),
      );
      if (!await Ed25519().verify(payload, signature: signature)) {
        throw StateError(
          'La firma del pacchetto fiscale non appartiene al progetto.',
        );
      }
      final document = jsonDecode(utf8.decode(payload)) as Json;
      final version = document['version'] as int;
      if (document['project'] != _project ||
          document['format'] != (version >= bundledFiscalVersion ? 2 : 1) ||
          document['protocol'] != 1 ||
          version < 1 ||
          version > 999999999) {
        throw StateError('Versione del pacchetto fiscale incompatibile.');
      }
      if (_verificationKey == null &&
          (version == bundledFiscalVersion &&
                  digest != bundledFiscalIntegrity ||
              version == 2 && digest != _legacyV2Integrity)) {
        throw StateError(
          'Il digest non corrisponde alla versione ufficiale incorporata.',
        );
      }
      final bundle = document['rules'] as Json;
      if (bundle['schema_version'] !=
          (version >= bundledFiscalVersion ? 3 : 2)) {
        throw StateError(
          'Schema delle regole incompatibile con la versione del pacchetto.',
        );
      }
      if (bundle['calendar'] is! List) {
        throw StateError(
          'Il pacchetto deve dichiarare il calendario delle rate.',
        );
      }
      final validated = await engine('validate_bundle', bundle);
      if (validated['status'] != 'ok') {
        throw StateError('Regole fiscali incompatibili o non valide.');
      }
      if (bundle['ravvedimento'] case final Json schedule) {
        final cutoff = schedule['sanction_through'];
        if (cutoff is! String || parseDate(cutoff) != cutoff) {
          throw StateError('Manca una data di vigenza per le sanzioni.');
        }
      }
      final years = (bundle['years'] as List).cast<int>();
      final mef = MefPolicy.parse(document['mef'] as Json, years);
      final pack = FiscalRules(
        bundle: bundle,
        mef: mef,
        version: version,
        integrity: digest,
        revisionSource: document['revision_source'] as String?,
      );
      if (version > bundledFiscalVersion) {
        final baseline =
            jsonDecode(await rootBundle.loadString('assets/rules.json'))
                as Json;
        final policy =
            jsonDecode(await rootBundle.loadString('assets/mef_policy.json'))
                as Json;
        checkUpgrade(
          pack,
          FiscalRules(
            bundle: baseline,
            mef: MefPolicy.parse(
              policy,
              (baseline['years'] as List).cast<int>(),
            ),
            version: bundledFiscalVersion,
          ),
        );
      }
      return pack;
    } on FormatException {
      throw StateError('Formato del pacchetto fiscale non valido.');
    } on TypeError {
      throw StateError('Contenuto del pacchetto fiscale non valido.');
    } on ArgumentError {
      throw StateError('Firma o contenuto del pacchetto fiscale non valido.');
    }
  }

  static void checkUpgrade(FiscalRules incoming, FiscalRules previous) {
    if (!incoming.years.toSet().containsAll(previous.years)) {
      throw StateError(
        'Il pacchetto deve conservare le annualità già supportate.',
      );
    }
    if (incoming.version <= previous.version) return;
    final lastYear = previous.years.first;
    Json projection(Json bundle, Json policies) => {
      for (final section in [
        'rates',
        'farmland_zones',
        'month_rules',
        'calendar',
      ])
        section:
            (bundle[section] as List? ?? [])
                .cast<Json>()
                .where((row) => (row['year'] as int) <= lastYear)
                .map(_canonical)
                .toList()
              ..sort((a, b) => jsonEncode(a).compareTo(jsonEncode(b))),
      for (final section in ['bases', 'benefits', 'ravvedimento'])
        section: _canonical(bundle[section]),
      'mef': {
        for (final entry in policies.entries)
          if (int.parse(entry.key) <= lastYear) entry.key: entry.value,
      },
    };
    Json historical(FiscalRules pack) => projection(pack.bundle, {
      for (final entry in pack.mef.entries) '${entry.key}': entry.value.data,
    });
    if (jsonEncode(_canonical(historical(incoming))) ==
        jsonEncode(_canonical(historical(previous)))) {
      return;
    }
    final link = Uri.tryParse(incoming.revisionSource ?? '');
    if (link?.scheme != 'https' || link!.host.isEmpty) {
      throw StateError(
        'Le modifiche alle regole storiche richiedono una fonte esplicita nella revisione firmata.',
      );
    }
  }

  static Object? _canonical(Object? value) => switch (value) {
    Json map => {
      for (final key in map.keys.toList()..sort()) key: _canonical(map[key]),
    },
    List items => items.map(_canonical).toList(),
    _ => value,
  };

  Future<List<File>> backupFiles() async {
    if (!await directory.exists()) return [];
    final found = await directory
        .list(followLinks: false)
        .where((entry) {
          final name = p.basename(entry.path);
          return entry is File && (fileName(name) || conflictName(name));
        })
        .cast<File>()
        .toList();
    return found..sort((a, b) => _version(b).compareTo(_version(a)));
  }

  Future<List<File>> files() async => (await backupFiles())
      .where((file) => fileName(p.basename(file.path)))
      .toList();

  Future<Map<String, Uint8List>> backupEntries() => _serialize(() async {
    final entries = <String, Uint8List>{};
    for (final file in await backupFiles()) {
      if (await file.length() > maxBytes) {
        throw StateError(
          'Il backup contiene un pacchetto fiscale troppo grande.',
        );
      }
      final bytes = await file.readAsBytes();
      final name = p.basename(file.path);
      final pack = await verifyStored(name, bytes);
      entries['${pack == null || conflictName(name) ? 'fiscal-recovery' : 'fiscal-rules'}/$name'] =
          bytes;
    }
    return entries;
  });

  Future<FiscalRules?> verifyStored(String name, Uint8List bytes) async {
    try {
      final pack = await verify(bytes);
      return name == '${pack.version}${p.extension(name)}' ? pack : null;
    } on StateError {
      return null;
    }
  }

  static int _version(File file) =>
      int.parse(p.basenameWithoutExtension(file.path));

  Future<FiscalRules> _read(File file) async {
    if (await file.length() > maxBytes)
      throw StateError('Pacchetto fiscale troppo grande.');
    final pack = await verify(await file.readAsBytes());
    if (_version(file) != pack.version) {
      throw StateError(
        'Versione del pacchetto fiscale incoerente con l’archivio.',
      );
    }
    return pack;
  }

  File _conflict(int version) =>
      File(p.join(directory.path, '$version.conflict'));

  Future<({FiscalRules? pack, bool recoveryPending})> scan() async {
    var pending = false;
    final stored = await backupFiles();
    final conflicts = {
      for (final file in stored)
        if (conflictName(p.basename(file.path))) _version(file),
    };
    for (final file in stored) {
      if (_version(file) < bundledFiscalVersion) continue;
      try {
        if (conflicts.contains(_version(file))) {
          pending = true;
          continue;
        }
        return (pack: await _read(file), recoveryPending: pending);
      } on StateError {
        pending = true;
      } on FileSystemException {
        pending = true;
      }
    }
    return (pack: null, recoveryPending: pending);
  }

  Future<FiscalRules?> latest() async => (await scan()).pack;

  Future<FiscalRules> install(Uint8List bytes, FiscalRules active) =>
      _serialize(() => _install(bytes, active));

  Future<T> _serialize<T>(Future<T> Function() action) {
    final key = p.normalize(directory.absolute.path);
    final previous = _installing[key] ?? Future<void>.value();
    final installing = previous.then((_) => action());
    late final Future<void> settled;
    settled = installing
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() {
          if (identical(_installing[key], settled)) _installing.remove(key);
        });
    _installing[key] = settled;
    return installing;
  }

  Future<FiscalRules> _install(Uint8List bytes, FiscalRules active) async {
    final pack = await verify(bytes);
    if (!pack.years.toSet().containsAll(active.years)) {
      throw StateError(
        'Il pacchetto deve conservare le annualità già supportate.',
      );
    }
    await directory.create(recursive: true);
    final lock = await File(
      p.join(directory.path, '.lock'),
    ).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      final stored = await backupFiles();
      final highest = stored
          .where((file) => fileName(p.basename(file.path)))
          .firstOrNull;
      final highestVersion = stored.isEmpty ? 0 : _version(stored.first);
      if (pack.version < active.version || pack.version < highestVersion) {
        throw StateError('Questo aggiornamento è già installato o superato.');
      }
      final conflict = _conflict(pack.version);
      if (await conflict.exists()) {
        throw StateError(
          'Versione in conflitto. Serve una versione ufficiale successiva.',
        );
      }
      if (highest != null && pack.version == _version(highest)) {
        FiscalRules? installed;
        try {
          installed = await _read(highest);
        } on StateError {
          // A verified copy may repair the file at the version floor.
        }
        if (installed != null) {
          if (pack.integrity == installed.integrity) return installed;
          await conflict.writeAsBytes(bytes, flush: true);
          throw StateError(
            'Due pacchetti fiscali dichiarano la stessa versione.',
          );
        }
      } else if (pack.version == active.version) {
        if (pack.integrity != active.integrity) {
          throw StateError(
            'Due pacchetti fiscali dichiarano la stessa versione.',
          );
        }
        return active;
      }
      final current = await latest();
      if (current != null && current.version >= active.version) {
        checkUpgrade(pack, current);
      } else {
        checkUpgrade(pack, active);
      }
      final staging = await directory.createTemp('.staging-');
      try {
        final file = await File(
          p.join(staging.path, 'pack.json'),
        ).writeAsBytes(bytes, flush: true);
        await file.rename(p.join(directory.path, '${pack.version}.json'));
      } finally {
        await staging.delete(recursive: true);
      }
      return pack;
    } finally {
      await lock.close();
    }
  }

  Future<Uint8List?> download() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(officialRulesUrl);
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode == HttpStatus.notFound) return null;
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('GitHub non ha restituito un pacchetto fiscale.');
      }
      final content = BytesBuilder(copy: false);
      await for (final part in response.timeout(const Duration(seconds: 15))) {
        if (content.length + part.length > maxBytes) {
          throw StateError('Pacchetto fiscale troppo grande.');
        }
        content.add(part);
      }
      return content.takeBytes();
    } finally {
      client.close(force: true);
    }
  }
}

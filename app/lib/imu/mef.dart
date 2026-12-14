import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../native/engine.dart';
import 'mef_parser.dart';
import 'mef_policy.dart';

const _host = 'www1.finanze.gov.it';
const _path =
    '/finanze2/dipartimentopolitichefiscali/fiscalitalocale/nuova_imu';
const mefParserVersion = 4;

Uri mefIndex(int year, String code) =>
    Uri.https(_host, '$_path/risultato.htm', {'anno': '$year', 'cc': code});

const mefMessages = {
  'network': 'Il portale MEF non è raggiungibile. Riprova o consulta la fonte.',
  'unavailable': 'Il portale MEF ha risposto con un errore.',
  'interpretation':
      'Il documento pubblicato richiede una verifica delle condizioni locali.',
  'partial': 'I documenti MEF sono stati interpretati in parte.',
  'not_published': 'Il documento non risulta pubblicato per questa annualità.',
  'usable': 'I dati MEF necessari sono disponibili.',
  'manual': 'Dati integrati manualmente.',
  'publication_open': 'Il termine di pubblicazione è ancora aperto.',
  'minimum':
      'L’aliquota è disponibile. Verifica la soglia annuale nel regolamento.',
  'conflict': 'Il dato inserito e il prospetto ufficiale sono discordanti.',
};

class MefRates {
  MefRates(
    Directory root, {
    Directory? legacy,
    required this.policy,
    required this.bundledPolicy,
    this.clock = DateTime.now,
    this.download,
  }) : directory = Directory(p.join(root.path, 'mef-v1')),
       legacyDirectory = legacy == null
           ? null
           : Directory(p.join(legacy.path, 'mef-v1'));
  final Directory directory;
  final Directory? legacyDirectory;
  final Map<int, MefPolicy> policy;
  final Map<int, MefPolicy> bundledPolicy;
  final DateTime Function() clock;
  final Future<Uint8List> Function(Uri)? download;
  Future<Uint8List> _fetch(HttpClient client, Uri uri) =>
      download?.call(uri) ?? _download(client, uri);
  final _pending = <(int, String), Future<Json>>{};

  bool definitive(Json? data, int year, DateTime date) {
    final limit = policy[year]?.publishBy;
    final consulted = DateTime.tryParse('${data?['index_checked_on']}');
    final civilDate = DateTime(date.year, date.month, date.day);
    final now = clock();
    return limit != null &&
        civilDate.isAfter(limit) &&
        consulted != null &&
        consulted.isAfter(limit) &&
        !consulted.isAfter(DateTime(now.year, now.month, now.day)) &&
        data != null &&
        _catalogHtml(data) != null &&
        data['publication_verified'] == true &&
        data['publish_by'] == limit.toIso8601String().substring(0, 10) &&
        data['parser_version'] == mefParserVersion;
  }

  Json? reviewed(int year, String code, Json? acquired) {
    final entry = policy[year]?.reviewed(code);
    if (entry == null ||
        acquired == null ||
        (acquired['acquisition_status'] != null &&
            acquired['index_body'] == null))
      return entry;
    return (acquired['status'] == 'effective' &&
                entry['sha256'] == acquired['sha256'] ||
            acquired['status'] == 'carried' &&
                entry['carry_from'] == acquired['effective_year'] &&
                entry['sha256'] == acquired['effective_sha256'])
        ? entry
        : null;
  }

  bool verifiedPublication(Json? data, int year, String code, DateTime date) {
    if (definitive(data, year, date)) return true;
    final entry = reviewed(year, code, data);
    final today = DateTime(date.year, date.month, date.day);
    return entry != null &&
        today.isAfter(policy[year]!.publishBy) &&
        !DateTime.parse(entry['checked_on'] as String).isAfter(clock());
  }

  bool definitiveRegulation(Json? regulation, int year, DateTime date) {
    final checked = DateTime.tryParse('${regulation?['checked_on']}');
    final limit = policy[year]?.publishBy;
    return regulation?['verified_for_year'] == year &&
        regulation?['status'] == 'usable' &&
        checked != null &&
        !checked.isAfter(clock()) &&
        (limit == null || !date.isAfter(limit) || checked.isAfter(limit));
  }

  static bool cacheName(String filename) =>
      RegExp(r'^\d{4}-[A-Z][0-9]{3}\.json$').hasMatch(filename);

  String? _policyDigest(int year) {
    final current = policy[year];
    if (current == null) return null;
    final carry = current.carryFrom;
    return carry == null
        ? current.digest
        : '${current.digest}:${_policyDigest(carry)}';
  }

  bool _isBundledPolicy(int year) {
    final actual = policy[year];
    final original = bundledPolicy[year];
    if (actual == null || actual.digest != original?.digest) return false;
    final carry = actual.carryFrom;
    return carry == null || _isBundledPolicy(carry);
  }

  Stream<File> files() async* {
    final names = <String>{};
    for (final folder in [
      directory,
      if (legacyDirectory != null) legacyDirectory!,
    ]) {
      if (!await folder.exists()) continue;
      await for (final entry in folder.list(followLinks: false)) {
        final name = p.basename(entry.path);
        if (entry is File && cacheName(name) && names.add(name)) yield entry;
      }
    }
  }

  File _file(int year, String code) =>
      File(p.join(directory.path, '$year-$code.json'));

  bool _valid(int year, String code) =>
      policy.containsKey(year) && RegExp(r'^[A-Z][0-9]{3}$').hasMatch(code);

  Future<Json?> cached(int year, String code) =>
      _cached(year, code, migrate: true);

  Future<Json?> _cached(int year, String code, {required bool migrate}) async {
    if (!_valid(year, code)) return null;
    var file = _file(year, code);
    if (!await file.exists() && legacyDirectory != null) {
      file = File(p.join(legacyDirectory!.path, '$year-$code.json'));
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Json ||
          decoded['year'] != year ||
          decoded['comune'] != code) {
        return null;
      }
      final samePolicy =
          decoded['policy_digest'] == _policyDigest(year) ||
          (decoded['policy_digest'] == null && _isBundledPolicy(year));
      if (!samePolicy) {
        if (!['effective', 'carried'].contains(decoded['status']) ||
            _catalogHtml(decoded) == null)
          return null;
        decoded.remove('publication_verified');
        decoded.remove('parser_version');
      }
      if (decoded['document'] case final String original) {
        if (sha256.convert(base64Decode(original)).toString() !=
            decoded['sha256']) {
          return null;
        }
      }
      if (decoded['regulation'] case final Json regulation) {
        bool valid(String body, String digest) =>
            regulation[body] is! String ||
            sha256
                    .convert(base64Decode(regulation[body] as String))
                    .toString() ==
                regulation[digest];
        if (!valid('document', 'sha256') ||
            !valid('text_document', 'text_sha256')) {
          decoded.remove('regulation');
        }
      }
      if (migrate && decoded['parser_version'] != mefParserVersion) {
        final edition = decoded['effective_year'] as int? ?? year;
        if (edition != year && decoded['status'] == 'carried') {
          final html = _catalogHtml(decoded);
          final rows = html == null
              ? <List<String>>[]
              : _indexRows(html, regulatory: false);
          final absent =
              rows.isEmpty &&
              html?.contains(
                    "Non ci sono prospetti delle aliquote relativi all'anno selezionato.",
                  ) ==
                  true;
          final ineffective =
              rows.length == 1 &&
              _effectiveProspect(
                    rows.single,
                    policy[year]!,
                    html!,
                    code,
                    decoded['sha256'] as String?,
                  ) ==
                  _Effectiveness.ineffective;
          final prior =
              (absent || ineffective) && edition == policy[year]?.carryFrom
              ? await cached(edition, code)
              : null;
          if (prior?['parser_version'] == mefParserVersion &&
              prior?['rates'] != null)
            return await _save(year, code, {
              ...decoded,
              ..._rateData(prior!),
              'parser_version': mefParserVersion,
              'publication_verified': false,
            });
        }
        final html = _catalogHtml(decoded);
        final indexedName = html == null ? null : _town(html, code);
        final original = decoded['document'];
        if (indexedName != null && original is String) {
          final rows = _indexRows(html!, regulatory: false);
          if (rows.length == 1 &&
              _effectiveProspect(
                    rows.single,
                    policy[year]!,
                    html,
                    code,
                    decoded['sha256'] as String?,
                  ) ==
                  _Effectiveness.effective) {
            final parsed = await _interpret(original, year, indexedName);
            if (parsed != null)
              return await _save(year, code, {
                ...decoded,
                ...parsed,
                'town': indexedName,
                'status': 'effective',
                'parser_version': mefParserVersion,
              });
          }
        }
      }
      return decoded;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Only the public municipality code and year are used to make requests.
  Future<Json> acquire(
    int year,
    String code,
    DateTime today, {
    bool refresh = false,
    bool requireDefinitive = false,
  }) async {
    final key = (year, code);
    final pending = _pending[key];
    if (pending != null) {
      final result = await pending;
      if (!requireDefinitive ||
          definitive(result, year, today) ||
          result['acquisition_status'] != null)
        return result;
    }
    final request = _acquire(
      year,
      code,
      today,
      refresh: refresh,
      requireDefinitive: requireDefinitive,
    );
    _pending[key] = request;
    try {
      return await request;
    } finally {
      if (identical(_pending[key], request)) _pending.remove(key);
    }
  }

  Future<Json> _acquire(
    int year,
    String code,
    DateTime today, {
    required bool refresh,
    required bool requireDefinitive,
  }) async {
    if (!_valid(year, code)) return {'status': 'interpretation'};
    final rules = policy[year]!;
    final local = await cached(year, code);
    final index = mefIndex(year, code);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      if (local != null &&
          !refresh &&
          local['parser_version'] == mefParserVersion &&
          (definitive(local, year, today) ||
              (!requireDefinitive && local['rates'] != null))) {
        return await _withRegulation(client, year, code, local);
      }
      final indexBytes = await _fetch(client, index);
      final html = latin1.decode(indexBytes);
      final town = _town(html, code);
      final checked = clock();
      final checkedDate = DateTime(checked.year, checked.month, checked.day);
      final metadata = <String, dynamic>{
        'year': year,
        'comune': code,
        'index': '$index',
        'acquired': checked.toUtc().toIso8601String(),
        'index_checked_on': checkedDate.toIso8601String().substring(0, 10),
        'approve_by': rules.approveBy.toIso8601String().substring(0, 10),
        'publish_by': rules.publishBy.toIso8601String().substring(0, 10),
        'index_body': base64Encode(indexBytes),
        'index_sha256': sha256.convert(indexBytes).toString(),
        if (town != null) 'town': town,
      };
      if (town == null || !RegExp('Anno:\\s*$year\\b').hasMatch(html)) {
        return {'status': 'interpretation'};
      }
      final matches = _indexRows(html, regulatory: false);
      final noDocument = html.contains(
        "Non ci sono prospetti delle aliquote relativi all'anno selezionato.",
      );
      if (matches.length != 1 && !(matches.isEmpty && noDocument)) {
        return await _withRegulation(client, year, code, {
          ...metadata,
          'status': 'interpretation',
        });
      }

      if (matches.isNotEmpty) {
        final fields = matches.single;
        final link = _pdfLink.firstMatch(fields.length < 6 ? '' : fields[5]);
        if (fields.length < 6 || link == null) {
          return await _withRegulation(client, year, code, {
            ...metadata,
            'status': 'interpretation',
          });
        }
        final source = Uri.https(_host, '$_path/download_lib.php', {
          'key': link.group(1)!,
          'nome': link.group(2)!,
        });
        metadata.addAll({
          'source': '$source',
          'document_url': '$source',
          'published': fields[2],
          'approved': fields[1],
        });
        final Uint8List pdf;
        try {
          pdf = await _fetch(client, source);
        } on IOException {
          return await _save(year, code, {
            ...metadata,
            'status': 'interpretation',
            'acquisition_status': 'unavailable',
          });
        } on TimeoutException {
          return await _save(year, code, {
            ...metadata,
            'status': 'interpretation',
            'acquisition_status': 'network',
          });
        }
        metadata.addAll({
          'document': base64Encode(pdf),
          'sha256': sha256.convert(pdf).toString(),
        });
        final effective = _effectiveProspect(
          fields,
          rules,
          html,
          code,
          metadata['sha256'] as String,
        );
        if (effective == _Effectiveness.review) {
          return await _withRegulation(client, year, code, {
            ...metadata,
            'status': 'interpretation',
            'parser_version': mefParserVersion,
          });
        }
        if (effective == _Effectiveness.effective) {
          final normalized = await pdfText(pdf);
          final parsed = normalized == null
              ? null
              : parseMefRates(normalized, year, town);
          return await _withRegulation(client, year, code, {
            ...metadata,
            if (parsed != null) ...parsed,
            'town': town,
            'parser_version': mefParserVersion,
            'status': 'effective',
            'publication_verified': checkedDate.isAfter(rules.publishBy),
            if (rules.safeguard(code, metadata['sha256'] as String)
                case final Json proof)
              'effective_source': proof['source'],
          });
        }
        metadata['index_status'] = 'ineffective';
      } else {
        metadata['index_status'] = 'absent';
      }
      final todayCivil = DateTime(today.year, today.month, today.day);
      if (!todayCivil.isAfter(rules.publishBy) ||
          !checkedDate.isAfter(rules.publishBy)) {
        return await _save(year, code, {
          ...metadata,
          'status': 'publication_open',
        });
      }
      if (rules.baseRates case final Json rates) {
        return await _withRegulation(client, year, code, {
          ...metadata,
          'town': town,
          'parser_version': mefParserVersion,
          'status': 'statutory',
          'publication_verified': true,
          'source': rules.fallbackSource,
          'rates': rates,
        });
      }
      final previousYear = rules.carryFrom;
      if (previousYear == null) {
        return {...metadata, 'status': 'not_published'};
      }
      final prior = await acquire(
        previousYear,
        code,
        today,
        refresh: refresh,
        requireDefinitive: true,
      );
      if (prior['rates'] == null) {
        return await _save(year, code, {
          ...metadata,
          'status': 'interpretation',
          'source': prior['source'] ?? prior['index'],
        });
      }
      return await _withRegulation(client, year, code, {
        ...metadata,
        'town': town,
        'parser_version': mefParserVersion,
        'status': 'carried',
        'publication_verified': definitive(prior, previousYear, today),
        'source': prior['source'],
        'effective_source': rules.fallbackSource,
        'effective_year': previousYear,
        'effective_sha256': prior['sha256'],
        'effective_publication': prior['published'],
        ..._rateData(prior),
      });
    } on SocketException {
      return {
        ...?local,
        'acquisition_status': 'network',
        'status': local?['status'] ?? 'network',
        'index': '$index',
      };
    } on HandshakeException {
      return {
        ...?local,
        'acquisition_status': 'network',
        'status': local?['status'] ?? 'network',
        'index': '$index',
      };
    } on HttpException {
      return {
        ...?local,
        'acquisition_status': 'unavailable',
        'status': local?['status'] ?? 'unavailable',
        'index': '$index',
      };
    } on TimeoutException {
      return {
        ...?local,
        'acquisition_status': 'network',
        'status': local?['status'] ?? 'network',
        'index': '$index',
      };
    } on StateError {
      return {'status': 'interpretation', 'index': '$index'};
    } finally {
      client.close(force: true);
    }
  }

  Future<Json> _withRegulation(
    HttpClient client,
    int year,
    String code,
    Json data,
  ) async {
    final checkedOn = clock().toIso8601String().substring(0, 10);
    if (data['regulation_attempted_on'] == checkedOn) {
      return data;
    }
    if (data['regulation'] case final Json saved
        when definitiveRegulation(saved, year, clock()) &&
            saved['minimum_cents'] is int) {
      return _save(year, code, data);
    }
    Json? regulation;
    try {
      regulation = await _regulation(client, year, code, data);
    } on SocketException {
      // The rates remain available if a second public source is unreachable.
      regulation = {'status': 'network'};
    } on IOException {
      regulation = {'status': 'unavailable'};
    }
    final previous = data['regulation'] as Json?;
    final regulationWithEvidence =
        regulation?['source'] == null && previous != null
        ? {...previous, ...?regulation}
        : regulation;
    return await _save(year, code, {
      ...data,
      'regulation_attempted_on': checkedOn,
      'regulation': regulationWithEvidence,
      if (data['regulation'] != null &&
          regulationWithEvidence?['minimum_cents'] == null)
        'previous_regulation':
            data['previous_regulation'] ?? data['regulation'],
    });
  }

  Future<Json?> _regulation(
    HttpClient client,
    int year,
    String code,
    Json data,
  ) async {
    final town =
        data['town'] as String? ??
        (_catalogHtml(data) == null ? null : _town(_catalogHtml(data)!, code));
    if (town == null) return null;
    Future<(int, String)> index(int y) async => (
      y,
      y == year && _catalogHtml(data) != null
          ? _catalogHtml(data)!
          : latin1.decode(await _fetch(client, mefIndex(y, code))),
    );
    final checked = <Json>[];
    for (var y = year; y >= 2020; y--) {
      final (edition, html) = await index(y);
      if (_town(html, code) == null ||
          !RegExp('Anno:\\s*$edition\\b').hasMatch(html))
        return {'status': 'interpretation', 'checked': checked};
      checked.add({
        'year': edition,
        'index': '${mefIndex(edition, code)}',
        'sha256': sha256.convert(latin1.encode(html)).toString(),
      });
      final rows = _indexRows(html, regulatory: true);
      if (rows.isEmpty) {
        if (!html.contains(
          "Non ci sono regolamenti relativi all'anno selezionato.",
        ))
          return {'status': 'interpretation', 'checked': checked};
        continue;
      }
      final effective = <List<String>>[];
      for (final entry in rows) {
        if (entry.length < 6 ||
            _date(entry[2]) == null ||
            _notes(entry).isNotEmpty)
          return {'status': 'interpretation', 'checked': checked};
        if (!_date(entry[2])!.isAfter(policy[year]!.publishBy))
          effective.add(entry);
      }
      if (effective.isEmpty) continue;
      if (effective.length != 1)
        return {'status': 'interpretation', 'checked': checked};
      final row = effective.single;
      final link = _pdfLink.firstMatch(row[5]);
      final resolution = row.length > 6 ? _pdfLink.firstMatch(row[6]) : null;
      if (link == null) return {'status': 'interpretation', 'checked': checked};
      final reference = _pdfUri(link);
      final original = await _fetch(client, reference);
      final hash = sha256.convert(original).toString();
      final evidence = <String, dynamic>{
        'source': '$reference',
        'sha256': hash,
        'document': base64Encode(original),
        'publication_year': edition,
        'published': row[2],
        'checked': checked,
        if (resolution != null) 'resolution': '${_pdfUri(resolution)}',
      };
      var txt = await pdfText(original);
      if (txt == null || txt.trim().isEmpty) {
        evidence['scan'] = true;
        if (resolution != null) {
          try {
            final body = await _download(client, _pdfUri(resolution));
            final appendix = await pdfText(body);
            if (appendix != null &&
                RegExp(
                  r'\bregolamento\b',
                  caseSensitive: false,
                ).hasMatch(appendix) &&
                RegExp(
                      r'\bart(?:icolo|\.)\s*\d+',
                      caseSensitive: false,
                    ).allMatches(appendix).length >=
                    5 &&
                parseMefMinimum(appendix) != null) {
              txt = appendix;
              evidence.addAll({
                'text_source': '${_pdfUri(resolution)}',
                'text_sha256': sha256.convert(body).toString(),
                'text_document': base64Encode(body),
              });
            }
          } on IOException {
            // Keep the ministerial original when its second attachment is unreachable.
          }
        }
        if (txt == null || txt.trim().isEmpty) {
          final ocr = await _ocrText(original);
          final proposal = ocr == null ? null : parseMefMinimum(ocr);
          return {
            ...evidence,
            'status': 'interpretation',
            if (proposal != null) 'ocr_proposal': proposal,
          };
        }
      }
      if (!RegExp(
        r'\bIMU\b|imposta municipale propria',
        caseSensitive: false,
      ).hasMatch(txt))
        return {...evidence, 'status': 'interpretation'};
      final minimum = parseMefMinimum(txt);
      return {
        ...evidence,
        'status': minimum == null ? 'partial' : 'usable',
        if (minimum != null) ...{
          'verified_for_year': year,
          'checked_on': clock().toIso8601String().substring(0, 10),
          ...minimum,
        },
      };
    }
    return {'status': 'not_published', 'checked': checked};
  }

  Future<Json?> _interpret(String original, int year, String town) async {
    final raw = await pdfText(base64Decode(original));
    return raw == null ? null : parseMefRates(raw, year, town);
  }

  Future<Json> _save(int year, String code, Json payload) async {
    final old = await _cached(year, code, migrate: false);
    if (old != null) {
      final previous = (old['retained_evidence'] as List? ?? []).cast<Json>();
      final revisions = [...previous];
      final regulation = old['regulation'] as Json?;
      final newRegulation = payload['regulation'] as Json?;
      final changedOriginal =
          old['document'] is String && old['sha256'] != payload['sha256'];
      final changedRegulation =
          regulation?['document'] is String &&
          (regulation?['sha256'] != newRegulation?['sha256'] ||
              regulation?['text_sha256'] != newRegulation?['text_sha256']);
      if (changedOriginal || changedRegulation) {
        revisions.add({
          for (final k in [
            'source',
            'published',
            'index_body',
            'index_sha256',
            'document',
            'sha256',
          ])
            if (changedOriginal && old[k] != null) k: old[k],
          if (changedRegulation) 'regulation': regulation,
        });
      }
      if (revisions.isNotEmpty)
        payload = {...payload, 'retained_evidence': revisions};
    }
    payload = {...payload, 'policy_digest': _policyDigest(year)};
    await directory.create(recursive: true);
    final staging = await directory.createTemp('acquisition-');
    try {
      final copy = File(p.join(staging.path, 'document.json'));
      await copy.writeAsString(jsonEncode(payload), flush: true);
      await copy.rename(_file(year, code).path);
    } finally {
      await staging.delete(recursive: true);
    }
    return payload;
  }
}

Future<String?> _ocrText(Uint8List original) async {
  if (!Platform.isLinux && !Platform.isMacOS && !Platform.isWindows)
    return null;
  final folder = await Directory.systemTemp.createTemp('imu-mef-ocr-');
  try {
    final languages = await _localProcess('tesseract', ['--list-langs']);
    if (languages == null || !languages.split('\n').contains('ita'))
      return null;
    final pdf = await File(
      p.join(folder.path, 'regolamento.pdf'),
    ).writeAsBytes(original);
    final converted = await _localProcess('pdftoppm', [
      '-f',
      '1',
      '-l',
      '200',
      '-scale-to',
      '1700',
      '-gray',
      '-png',
      pdf.path,
      p.join(folder.path, 'pagina'),
    ]);
    if (converted == null) return null;
    final pages = await folder
        .list()
        .where((f) => f.path.endsWith('.png'))
        .map((f) => f.path)
        .toList();
    if (pages.isEmpty) return null;
    final list = await File(
      p.join(folder.path, 'pagine.txt'),
    ).writeAsString((pages..sort()).join('\n'));
    return await _localProcess('tesseract', [list.path, 'stdout', '-l', 'ita']);
  } on IOException {
    return null;
  } finally {
    await folder.delete(recursive: true);
  }
}

Future<String?> _localProcess(String executable, List<String> arguments) async {
  final process = await Process.start(executable, arguments);
  final stdout = process.stdout.transform(utf8.decoder).join();
  final stderr = process.stderr.drain<void>();
  final status = await process.exitCode.timeout(
    const Duration(seconds: 45),
    onTimeout: () {
      process.kill();
      return -1;
    },
  );
  await stderr;
  final output = await stdout;
  return status == 0 ? output : null;
}

Future<Uint8List> _download(HttpClient client, Uri uri) async {
  final request = await client
      .getUrl(uri)
      .timeout(
        const Duration(seconds: 8),
        onTimeout: () => throw const SocketException('Timeout MEF'),
      );
  request.followRedirects = false;
  final response = await request.close().timeout(
    const Duration(seconds: 8),
    onTimeout: () => throw const SocketException('Timeout MEF'),
  );
  if (response.statusCode != 200) throw HttpException('Risposta MEF', uri: uri);
  final builder = BytesBuilder(copy: false);
  await for (final data in response.timeout(
    const Duration(seconds: 8),
    onTimeout: (sink) => sink.addError(const SocketException('Timeout MEF')),
  )) {
    if (builder.length + data.length > 12 * 1024 * 1024) {
      throw HttpException('Documento MEF troppo grande', uri: uri);
    }
    builder.add(data);
  }
  return builder.takeBytes();
}

DateTime? _date(String text) {
  final fields = RegExp(r'^(\d\d)-(\d\d)-(\d{4})$').firstMatch(text);
  if (fields == null) return null;
  final d = int.parse(fields[1]!);
  final m = int.parse(fields[2]!);
  final y = int.parse(fields[3]!);
  final date = DateTime(y, m, d);
  return date.day == d && date.month == m ? date : null;
}

final _pdfLink = RegExp(
  r'/download_lib\.php\?key=([0-9a-f]+)(?:&amp;|&)nome=([A-Za-z0-9_.-]+\.pdf)',
);

Uri _pdfUri(RegExpMatch link) => Uri.https(_host, '$_path/download_lib.php', {
  'key': link[1]!,
  'nome': link[2]!,
});

String? _town(String html, String code) => RegExp(
  '<td class="blue">([^<>]+)</td>\\s*<td class="blue">$code</td>',
  caseSensitive: false,
).firstMatch(html)?[1]?.trim();

String? _catalogHtml(Json data) {
  if (data['index_body'] case final String value) {
    final bytes = base64Decode(value);
    if (sha256.convert(bytes).toString() == data['index_sha256'])
      return latin1.decode(bytes);
  }
  return null;
}

Map<String, dynamic> _rateData(Json entry) => {
  for (final key in ['rates', 'variants', 'restrictions'])
    if (entry[key] != null) key: entry[key],
};

List<List<String>> _indexRows(String html, {required bool regulatory}) {
  final marker = regulatory
      ? 'La tabella riporta i dati dei regolamenti'
      : 'La tabella riporta i dati delle aliquote';
  final matches = RegExp(
    r'<tr[^>]*>((?:(?!<tr).)*)</tr>',
    dotAll: true,
    caseSensitive: false,
  );
  final fields = RegExp(
    r'<td[^>]*>(.*?)</td>',
    dotAll: true,
    caseSensitive: false,
  );
  final position = html.indexOf(marker);
  if (position < 0) return [];
  final table = html.substring(position).split('</table>').first;
  return matches
      .allMatches(table)
      .map((m) => fields.allMatches(m[1]!).map((d) => d[1]!.trim()).toList())
      .where((row) => row.length >= 6 && row[3].toUpperCase() == 'IMU')
      .toList();
}

String _notes(List<String> fields) => fields[4]
    .replaceAll(RegExp(r'<[^>]*>'), ' ')
    .replaceAll('&nbsp;', '')
    .trim()
    .toUpperCase();

enum _Effectiveness { effective, ineffective, review }

_Effectiveness _effectiveProspect(
  List<String> fields,
  MefPolicy policy,
  String html,
  String code,
  String? digest,
) {
  final approved = _date(fields[1]);
  final published = _date(fields[2]);
  final notes = _notes(fields);
  if (approved == null ||
      published == null ||
      published.isBefore(approved) ||
      RegExp(r'ERRATA|AUTOTUTELA|DISSESTO').hasMatch(notes)) {
    return _Effectiveness.review;
  }
  if (RegExp(r'^(INEFFICACE PER IL|INAPPLICABILE PER IL)').hasMatch(notes))
    return _Effectiveness.ineffective;
  if (notes.isNotEmpty) return _Effectiveness.review;
  if (published.isAfter(policy.publishBy)) return _Effectiveness.ineffective;
  final provinces = policy.deferredProvinces.join('|');
  final deferred =
      provinces.isNotEmpty &&
      RegExp(
        '<td class="blue">$code</td>\\s*<td class="blue">(?:$provinces)</td>',
        caseSensitive: false,
      ).hasMatch(html);
  final limit = deferred ? policy.deferredApproveBy! : policy.approveBy;
  if (!approved.isAfter(limit)) return _Effectiveness.effective;
  final safeguardBy = policy.safeguardBy;
  if (safeguardBy != null &&
      !approved.isAfter(safeguardBy) &&
      digest != null &&
      policy.safeguard(code, digest) != null) {
    return _Effectiveness.effective;
  }
  return _Effectiveness.review;
}

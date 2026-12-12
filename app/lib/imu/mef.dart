import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../native/engine.dart';
import 'mef_parser.dart';

const _host = 'www1.finanze.gov.it';
const _path =
    '/finanze2/dipartimentopolitichefiscali/fiscalitalocale/nuova_imu';
const _instructions =
    'https://www.finanze.gov.it/export/sites/finanze/.galleries/Documenti/Fiscalita-locale';

Uri mefIndex(int year, String code) =>
    Uri.https(_host, '$_path/risultato.htm', {'anno': '$year', 'cc': code});

const mefMessages = {
  'network': 'Il portale MEF non è raggiungibile. Riprova o consulta la fonte.',
  'unavailable': 'Il portale MEF ha risposto con un errore.',
  'interpretation':
      'Il prospetto richiede una verifica delle condizioni locali.',
  'publication_open': 'Il termine di pubblicazione è ancora aperto.',
  'minimum':
      'L’aliquota è disponibile. Verifica la soglia annuale nel regolamento.',
  'conflict': 'Il dato inserito e il prospetto ufficiale sono discordanti.',
};

const _baseRates = {
  'main_home': 500,
  'rural': 100,
  'productive_d': 860,
  'farmland': 760,
  'building_land': 860,
  'ordinary': 860,
  'free_rent': 860,
  'agreed_rent': 860,
  'loan': 860,
};

class MefRates {
  MefRates(
    Directory root, {
    Directory? legacy,
    this.regulationCopies = const {},
  }) : directory = Directory(p.join(root.path, 'mef-v1')),
       legacyDirectory = legacy == null
           ? null
           : Directory(p.join(legacy.path, 'mef-v1'));
  final Directory directory;
  final Json regulationCopies;
  final Directory? legacyDirectory;
  static bool cacheName(String filename) =>
      RegExp(r'^202[56]-[A-Z][0-9]{3}\.json$').hasMatch(filename);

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
      (year == 2025 || year == 2026) &&
      RegExp(r'^[A-Z][0-9]{3}$').hasMatch(code);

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
      if (migrate && decoded['parser_version'] != 2) {
        final edition = decoded['effective_year'] as int? ?? year;
        if (edition != year && decoded['status'] == 'carried') {
          final prior = await cached(edition, code);
          if (prior != null)
            return await _save(year, code, {
              ...decoded,
              ..._rateData(prior),
              'parser_version': 2,
            });
        }
        final html = _catalogHtml(decoded);
        final indexedName = html == null ? null : _town(html, code);
        final original = decoded['document'];
        if (indexedName != null && original is String) {
          final rows = _indexRows(html!, regulatory: false);
          if (rows.length == 1 &&
              _effectiveProspect(rows.single, year, html, code)) {
            final parsed = await _interpret(original, year, indexedName);
            if (parsed != null)
              return await _save(year, code, {
                ...decoded,
                ...parsed,
                'town': indexedName,
                'status': 'effective',
                'parser_version': 2,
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
  Future<Json> acquire(int year, String code, DateTime today) async {
    if (!_valid(year, code)) return {'status': 'interpretation'};
    final local = await cached(year, code);
    final index = mefIndex(year, code);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      if (local != null) {
        return await _withRegulation(client, year, code, local);
      }
      final indexBytes = await _download(client, index);
      final html = latin1.decode(indexBytes);
      final town = _town(html, code);
      final metadata = <String, dynamic>{
        'year': year,
        'comune': code,
        'index': '$index',
        'acquired': DateTime.now().toUtc().toIso8601String(),
        'index_body': base64Encode(indexBytes),
        'index_sha256': sha256.convert(indexBytes).toString(),
      };
      if (town == null || !RegExp('Anno:\\s*$year\\b').hasMatch(html)) {
        return {'status': 'interpretation'};
      }
      final matches = _indexRows(html, regulatory: false);
      final noDocument = html.contains(
        "Non ci sono prospetti delle aliquote relativi all'anno selezionato.",
      );
      if (matches.length != 1 && !(matches.isEmpty && noDocument)) {
        return await _save(year, code, {
          ...metadata,
          'status': 'interpretation',
        });
      }

      if (matches.isNotEmpty) {
        final fields = matches.single;
        final link = _pdfLink.firstMatch(fields.length < 6 ? '' : fields[5]);
        if (fields.length < 6 || link == null) {
          return await _save(year, code, {
            ...metadata,
            'status': 'interpretation',
          });
        }
        final source = Uri.https(_host, '$_path/download_lib.php', {
          'key': link.group(1)!,
          'nome': link.group(2)!,
        });
        final pdf = await _download(client, source);
        metadata.addAll({
          'source': '$source',
          'document_url': '$source',
          'published': fields[2],
          'approved': fields[1],
          'document': base64Encode(pdf),
          'sha256': sha256.convert(pdf).toString(),
        });
        if (_notes(fields).isNotEmpty &&
                !RegExp(
                  r'^(INEFFICACE PER IL|INAPPLICABILE PER IL)',
                ).hasMatch(_notes(fields)) ||
            RegExp(r'ERRATA|AUTOTUTELA|DISSESTO').hasMatch(_notes(fields)) ||
            _date(fields[1]) == null ||
            _date(fields[2]) == null) {
          return await _save(year, code, {
            ...metadata,
            'status': 'interpretation',
            'parser_version': 2,
          });
        }
        if (_effectiveProspect(fields, year, html, code)) {
          final normalized = await pdfText(pdf);
          final parsed = normalized == null
              ? null
              : parseMefRates(normalized, year, town);
          return await _withRegulation(client, year, code, {
            ...metadata,
            if (parsed != null) ...parsed,
            'town': town,
            'parser_version': 2,
            'status': parsed == null ? 'interpretation' : 'effective',
          });
        }
        metadata['index_status'] = 'ineffective';
      } else {
        metadata['index_status'] = 'absent';
      }
      if (today.isBefore(DateTime(year, 10, 29))) {
        return {...metadata, 'status': 'publication_open'};
      }
      final instructions =
          '$_instructions/Indicazioni-versamento-seconda-rata-IMU-$year.pdf';
      if (year == 2025) {
        return await _withRegulation(client, year, code, {
          ...metadata,
          'town': town,
          'parser_version': 2,
          'status': 'statutory',
          'source': instructions,
          'rates': _baseRates,
        });
      }
      final prior = await acquire(2025, code, today);
      if (prior['rates'] == null) {
        return {
          ...metadata,
          'status': prior['status'],
          'source': prior['source'] ?? prior['index'],
        };
      }
      return await _withRegulation(client, year, code, {
        ...metadata,
        'town': town,
        'parser_version': 2,
        'status': 'carried',
        'source': prior['source'],
        'effective_source': instructions,
        'effective_year': 2025,
        'effective_sha256': prior['sha256'],
        'effective_publication': prior['published'],
        ..._rateData(prior),
      });
    } on SocketException {
      return {'status': 'network', 'index': '$index'};
    } on HandshakeException {
      return {'status': 'network', 'index': '$index'};
    } on HttpException {
      return {'status': 'unavailable', 'index': '$index'};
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
    if (data['rates'] == null || data['regulation'] != null)
      return _save(year, code, data);
    Json? regulation;
    try {
      regulation = await _regulation(client, year, code, data);
    } on IOException {
      // The rates remain available if a second public source is unreachable.
    }
    return await _save(year, code, {
      ...data,
      if (regulation != null) 'regulation': regulation,
    });
  }

  Future<Json?> _regulation(
    HttpClient client,
    int year,
    String code,
    Json data,
  ) async {
    final newer = year == 2025
        ? await _cached(2026, code, migrate: false)
        : null;
    if (newer?['regulation'] case final Json saved) {
      final adopted = saved['publication_year'] as int?;
      if (adopted != null && adopted < year) return saved;
    }
    final town =
        data['town'] as String? ??
        (_catalogHtml(data) == null ? null : _town(_catalogHtml(data)!, code));
    if (town == null) return null;
    Future<(int, String)> index(int y) async => (
      y,
      y == year && _catalogHtml(data) != null
          ? _catalogHtml(data)!
          : latin1.decode(await _download(client, mefIndex(y, code))),
    );
    for (var start = year; start >= 2020; start -= 3) {
      final batch = await Future.wait([
        for (var y = start; y >= 2020 && y > start - 3; y--) index(y),
      ]);
      for (final (edition, html) in batch) {
        if (_town(html, code) == null ||
            !RegExp('Anno:\\s*$edition\\b').hasMatch(html))
          return null;
        final rows = _indexRows(html, regulatory: true);
        if (rows.isEmpty) {
          if (!html.contains(
            "Non ci sono regolamenti relativi all'anno selezionato.",
          ))
            return null;
          continue;
        }
        final effective = <List<String>>[];
        for (final entry in rows) {
          if (entry.length < 6 ||
              _date(entry[2]) == null ||
              _notes(entry).isNotEmpty)
            return null;
          if (!_date(entry[2])!.isAfter(DateTime(year, 10, 28)))
            effective.add(entry);
        }
        if (effective.isEmpty) continue;
        if (effective.length != 1) return null;
        final row = effective.single;
        final link = _pdfLink.firstMatch(row[5]);
        if (link == null) return null;
        final reference = _pdfUri(link);
        final original = await _download(client, reference);
        final hash = sha256.convert(original).toString();
        final evidence = <String, dynamic>{
          'source': '$reference',
          'sha256': hash,
          'document': base64Encode(original),
          'publication_year': edition,
          'published': row[2],
        };
        var txt = await pdfText(original);
        if (txt == null || txt.trim().isEmpty) {
          final copy = regulationCopies[hash] as Json?;
          if (copy == null) return evidence;
          final url = Uri.tryParse(copy['document'] as String? ?? '');
          if (url == null || url.scheme != 'https' || url.host.isEmpty)
            return null;
          final twin = await _download(client, url);
          if (sha256.convert(twin).toString() != copy['sha256']) return null;
          txt = await pdfText(twin);
          evidence.addAll({
            'text_source': copy['document'],
            'authority': copy['authority'],
            'text_sha256': copy['sha256'],
            'text_document': base64Encode(twin),
          });
        }
        if (txt == null || !txt.toUpperCase().contains(town.toUpperCase()))
          return null;
        final minimum = parseMefMinimum(txt);
        return {...evidence, if (minimum != null) ...minimum};
      }
    }
    return null;
  }

  Future<Json?> _interpret(String original, int year, String town) async {
    final raw = await pdfText(base64Decode(original));
    return raw == null ? null : parseMefRates(raw, year, town);
  }

  Future<Json> _save(int year, String code, Json payload) async {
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
  final table = position < 0
      ? html
      : html.substring(position).split('</table>').first;
  return matches
      .allMatches(table)
      .map((m) => fields.allMatches(m[1]!).map((d) => d[1]!.trim()).toList())
      .where(
        (row) =>
            row.length >= 6 &&
            row[3].toUpperCase() == 'IMU' &&
            (regulatory
                ? row[5].contains('CIMUNIC')
                : !row[5].contains('CIMUNIC')) &&
            (_pdfLink.hasMatch(row[5]) || row[5].contains('download_lib')),
      )
      .toList();
}

String _notes(List<String> fields) => fields[4]
    .replaceAll(RegExp(r'<[^>]*>'), ' ')
    .replaceAll('&nbsp;', '')
    .trim()
    .toUpperCase();

bool _effectiveProspect(
  List<String> fields,
  int year,
  String html,
  String code,
) {
  final approved = _date(fields[1]);
  final published = _date(fields[2]);
  if (approved == null || published == null || _notes(fields).isNotEmpty)
    return false;
  final deferred = RegExp(
    '<td class="blue">$code</td>\\s*<td class="blue">(?:CZ|CS|KR|RC|VV|CA|NU|OR|SS|SU|CI|OG|OT|VS|AG|CL|CT|EN|ME|PA|RG|SR|TP)</td>',
    caseSensitive: false,
  ).hasMatch(html);
  final limit = year == 2025
      ? DateTime(2025, 9, 15)
      : deferred
      ? DateTime(2026, 3, 31)
      : DateTime(2026, 2, 28);
  return !approved.isAfter(limit) && !published.isAfter(DateTime(year, 10, 28));
}

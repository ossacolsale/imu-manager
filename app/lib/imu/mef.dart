import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../native/engine.dart';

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
  MefRates(Directory root, {Directory? legacy})
    : directory = Directory(p.join(root.path, 'mef-v1')),
      legacyDirectory = legacy == null
          ? null
          : Directory(p.join(legacy.path, 'mef-v1'));
  final Directory directory;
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

  Future<Json?> cached(int year, String code) async {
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
    if (local != null) return local;
    final index = mefIndex(year, code);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final indexBytes = await _download(client, index);
      final html = latin1.decode(indexBytes);
      final town = RegExp(
        '<td class="blue">([^<>]+)</td>\\s*<td class="blue">$code</td>',
        caseSensitive: false,
      ).firstMatch(html)?.group(1)?.trim();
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
      final matches =
          RegExp(
                r'<tr[^>]*>((?:(?!<tr).)*?/download_lib\.php\?key=[a-f0-9]+(?:&amp;|&)nome=[^"<>]+\.pdf[^<]*</a>.*?)</tr>',
                dotAll: true,
                caseSensitive: false,
              )
              .allMatches(html)
              .where(
                (m) => RegExp(
                  r'<td[^>]*>\s*IMU\s*</td>',
                  caseSensitive: false,
                ).hasMatch(m.group(1)!),
              )
              .toList();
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
        final row = matches.single.group(1)!;
        final fields = RegExp(
          r'<td[^>]*>(.*?)</td>',
          dotAll: true,
        ).allMatches(row).map((m) => m.group(1)!.trim()).toList();
        final link = RegExp(
          r'/download_lib\.php\?key=([0-9a-f]+)(?:&amp;|&)nome=([A-Za-z0-9_.-]+\.pdf)',
        ).firstMatch(row);
        if (fields.length < 6 || link == null) {
          return await _save(year, code, {
            ...metadata,
            'status': 'interpretation',
          });
        }
        final approved = _date(fields[1]);
        final published = _date(fields[2]);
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
        final notes = fields[4]
            .replaceAll(RegExp(r'<[^>]*>'), ' ')
            .replaceAll('&nbsp;', '')
            .trim()
            .toUpperCase();
        final deferred = RegExp(
          '<td class="blue">$code</td>\\s*'
          '<td class="blue">(?:CZ|CS|KR|RC|VV|CA|NU|OR|SS|SU|CI|OG|OT|VS|AG|CL|CT|EN|ME|PA|RG|SR|TP)</td>',
          caseSensitive: false,
        ).hasMatch(html);
        final approvalLimit = year == 2025
            ? DateTime(2025, 9, 15)
            : deferred
            ? DateTime(2026, 3, 31)
            : DateTime(2026, 2, 28);
        if (approved == null ||
            published == null ||
            RegExp(r'ERRATA|AUTOTUTELA|DISSESTO').hasMatch(notes) ||
            (notes.isNotEmpty &&
                !RegExp(
                  r'^(INEFFICACE PER IL|INAPPLICABILE PER IL)',
                  caseSensitive: false,
                ).hasMatch(notes))) {
          return await _save(year, code, {
            ...metadata,
            'status': 'interpretation',
          });
        }
        if (!approved.isAfter(approvalLimit) &&
            !published.isAfter(DateTime(year, 10, 28)) &&
            notes.isEmpty) {
          final normalized = await pdfText(pdf);
          final rates = normalized == null
              ? null
              : parseMefRates(normalized, year, town);
          return await _save(year, code, {
            ...metadata,
            'status': rates == null ? 'interpretation' : 'effective',
            if (rates != null) 'rates': rates,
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
        return await _save(year, code, {
          ...metadata,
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
      return await _save(year, code, {
        ...metadata,
        'status': 'carried',
        'source': prior['source'],
        'effective_source': instructions,
        'effective_year': 2025,
        'effective_sha256': prior['sha256'],
        'effective_publication': prior['published'],
        'rates': prior['rates'],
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

Map<String, int>? parseMefRates(String raw, int year, String town) {
  final t = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (!t.startsWith('Prospetto aliquote IMU - Comune di $town ') ||
      !RegExp("ID Prospetto [0-9]+ riferito all'anno $year\\b").hasMatch(t) ||
      !t.contains('aliquote differenziate nei preesistenti comuni: NO') ||
      !t.contains(
        'Elenco esenzioni e/o agevolazioni indicate dal comune: Nessuna esenzione presente.',
      )) {
    return null;
  }
  final header = t
      .split('Elenco esenzioni e/o agevolazioni indicate dal comune:')
      .first;
  const labels = {
    'main_home':
        r'Abitazione principale di categoria catastale A/1, A/8 e A/9 e relative pertinenze',
    'rural':
        r'Fabbricati rurali ad uso strumentale \(inclusa la categoria catastale D/10\)',
    'productive_d':
        r'Fabbricati appartenenti al gruppo catastale D \(esclusa la categoria catastale D/10\)',
    'farmland': r'Terreni agricoli',
    'building_land': r'Aree fabbricabili',
    'ordinary':
        r"Altri fabbricati \(fabbricati diversi dall'abitazione principale e dai fabbricati appartenenti al gruppo catastale D\)",
  };
  final values = <String, int>{};
  for (final entry in labels.entries) {
    final found = RegExp(
      '${entry.value} ([0-9]+)(?:,([0-9]{1,3}))?%',
    ).allMatches(header);
    if (found.length != 1) return null;
    final match = found.single;
    values[entry.key] =
        int.parse(match[1]!) * 1000 +
        int.parse((match[2] ?? '').padRight(3, '0'));
  }
  if (RegExp(r'[0-9]\s*%').allMatches(header).length != labels.length ||
      !RegExp(
        r'comma 741, lett\. c\), n\. 6\), della legge n\. 160 del 2019 NO\b',
      ).hasMatch(header)) {
    return null;
  }
  return {
    ...values,
    'free_rent': values['ordinary']!,
    'agreed_rent': values['ordinary']!,
    'loan': values['ordinary']!,
  };
}

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../imu/presentation.dart';
import '../imu/advance_mode.dart';
import '../imu/civil_input.dart';
import '../native/engine.dart';

const f24Version = 'f24-semplificato-novate-2024-overlay-1';

Future<pw.ThemeData> _documentTheme() async => pw.ThemeData.withFont(
  base: pw.Font.ttf(await rootBundle.load('assets/Roboto-Regular.ttf')),
  bold: pw.Font.ttf(await rootBundle.load('assets/Roboto-Bold.ttf')),
);

Future<void> exportPdf(Uint8List bytes, String kind) async {
  final location = await getSaveLocation(
    suggestedName: 'imu-$kind.pdf',
    acceptedTypeGroups: const [
      XTypeGroup(label: 'PDF', extensions: ['pdf']),
    ],
  );
  if (location != null)
    await File(location.path).writeAsBytes(bytes, flush: true);
}

Future<Uint8List> analytical(
  Json result,
  Json person,
  List<Json> assets,
) async {
  final document = pw.Document(
    title: 'Prospetto analitico IMU',
    creator: 'IMU Manager',
    theme: await _documentTheme(),
  );
  final labels = {for (final a in assets) a['id']: a['label']};
  final mode = result['advance_mode'] as String?;
  final saldo = result['operation'] == 'saldo';
  String balanceLabel() =>
      saldo && result.containsKey('ordinary_balance_total_cents')
      ? (result['ordinary_balance_total_cents'] is int
            ? 'Saldo ordinario ${euro(result['ordinary_balance_total_cents'] as int)}'
            : 'Saldo ordinario da verificare')
      : 'Residuo ${euro(result['remaining_cents'] as int)}';
  String rowSummary(Json row) => [
    '${row['comune']} / ${row['tributo']}',
    if (saldo && row['annual_cents'] is int)
      'Imposta annua ${euro(row['annual_cents'] as int)}',
    if (saldo && row['advance_cents'] is int)
      'Acconto teorico ${euro(row['advance_cents'] as int)}',
    if ((row['assumed_advance_cents'] as int? ?? 0) > 0)
      'Acconto assunto come versato ${euro(row['assumed_advance_cents'] as int)}',
    if ((row['declared_advance_cents'] as int? ?? 0) > 0)
      'Acconto dichiarato ${euro(row['declared_advance_cents'] as int)}',
    if ((row['documented_advance_cents'] as int? ?? 0) > 0)
      'Acconto con quietanza ${euro(row['documented_advance_cents'] as int)}',
    if (saldo && row['ordinary_balance_cents'] is int)
      'Saldo ordinario ${euro(row['ordinary_balance_cents'] as int)}',
    if (!saldo || mode != 'regular')
      'Residuo ${saldo ? 'annuo ' : ''}${euro(row['remaining_cents'] as int)}',
    if (!saldo || mode == null) 'Versato ${euro(row['paid_cents'] as int)}',
    if (row['manual'] == true) 'Aliquota manuale',
  ].join(' · ');
  final style = pw.TextStyle(fontSize: 10);
  document.addPage(
    pw.MultiPage(
      build: (_) => [
        pw.Header(level: 0, text: 'Prospetto IMU ${result['year']}'),
        pw.Text(
          '${person['first']} ${person['last']} · ${phaseLabel(result['operation'] as String)}',
        ),
        pw.Text(
          'Situazione al ${displayDate(result['as_of'] as String?)} · ${balanceLabel()}',
        ),
        if (mode != null) pw.Text(advanceModes[mode]!),
        pw.SizedBox(height: 14),
        for (final r in result['rows'] as List)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 8),
            child: pw.Text(rowSummary(r as Json), style: style),
          ),
        if ((result['rows'] as List).isEmpty)
          pw.Text('Nessuna imposta dovuta nel perimetro considerato.'),
        pw.Header(level: 1, text: 'Quante mensilità e quale regola'),
        for (final t in result['trace'] as List)
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                '${labels[t['asset']] ?? t['asset']} · ${t['months']} mesi · ${t['rule']}',
              ),
              pw.Text(
                'Base ${_exactMoney(t['base_cents'])} · Imposta esatta ${_exactMoney(t['tax_cents'])}'
                '${t['rate_per_100000'] == null ? '' : ' · aliquota ${_percent(t['rate_per_100000'] as int)}'}',
                style: style,
              ),
              pw.Text(t['source'] as String, style: style),
              if (t['rate_source'] != null)
                pw.Text(t['rate_source'] as String, style: style),
              if (t['advance_rate_source'] != null)
                pw.Text(
                  'Aliquota usata per l’acconto: ${t['advance_rate_source']}',
                  style: style,
                ),
              pw.SizedBox(height: 8),
            ],
          ),
        pw.Text('Arrotondamento: ${result['rounding_source']}', style: style),
        pw.Text('Rate: ${result['installments_source']}', style: style),
        pw.Text(
          'Motore ${result['core']} · Input ${result['input_digest']}',
          style: style,
        ),
      ],
    ),
  );
  return document.save();
}

String _exactMoney(Json value) {
  final n = BigInt.parse(value['n'] as String);
  final d = BigInt.parse(value['d'] as String);
  if (n % d == BigInt.zero) return euro((n ~/ d).toInt());
  final euros = d * BigInt.from(100);
  final factor = n.gcd(euros);
  return '${n ~/ factor}/${euros ~/ factor} €';
}

String _percent(int value) {
  final decimals = (value % 1000)
      .toString()
      .padLeft(3, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return '${value ~/ 1000}${decimals.isEmpty ? '' : ',$decimals'}%';
}

Future<Uint8List> f24Preview(Json result, Json person) async {
  if (result['status'] != 'ok') throw StateError('Serve un calcolo completo.');
  final fiscal = result['payment_candidate'] == true;
  final rows = (result['rows'] as List)
      .cast<Json>()
      .where(
        (r) => fiscal
            ? r['payment_line'] == true
            : (r['remaining_cents'] as int) > 0,
      )
      .map(
        (r) => fiscal && r['payment_cents'] != null
            ? {...r, 'remaining_cents': r['payment_cents']}
            : r,
      )
      .toList();
  final expected = fiscal
      ? (result['payment_total_cents'] ?? result['remaining_cents']) as int
      : result['remaining_cents'] as int;
  if (rows.isEmpty ||
      rows.length > 10 ||
      rows.any(
        (r) =>
            (r['count'] as int) > 99 ||
            (r['remaining_cents'] as int) > 999999999,
      ) ||
      rows.fold<int>(0, (sum, r) => sum + (r['remaining_cents'] as int)) !=
          expected) {
    throw StateError('Le righe non rientrano nel modello F24.');
  }
  final template = await rootBundle.load('assets/f24-semplificato.png');
  final image = pw.MemoryImage(
    template.buffer.asUint8List(template.offsetInBytes, template.lengthInBytes),
  );
  final document = pw.Document(
    title: 'Anteprima F24 - non pagabile',
    creator: 'IMU Manager',
    theme: await _documentTheme(),
  );
  final format = PdfPageFormat.a4;
  final normal = pw.TextStyle(fontSize: 8, color: PdfColors.black);
  final mark = pw.TextStyle(
    fontSize: 13,
    fontWeight: pw.FontWeight.bold,
    color: PdfColors.red900,
  );
  pw.Widget field(
    double x,
    double y,
    double width,
    String text, {
    pw.TextAlign align = pw.TextAlign.left,
    pw.TextStyle? style,
  }) => pw.Positioned(
    left: x,
    top: y,
    child: pw.SizedBox(
      width: width,
      child: pw.Text(
        text,
        textAlign: align,
        style: style ?? normal,
        maxLines: 1,
        overflow: pw.TextOverflow.clip,
      ),
    ),
  );
  final widgets = <pw.Widget>[
    pw.Image(
      image,
      width: format.width,
      height: format.height,
      fit: pw.BoxFit.fill,
    ),
  ];
  for (final offset in [0.0, 408.0]) {
    widgets.addAll([
      field(108, 96 + offset, 226, 'ANTEPRIMA - NON PAGABILE', style: mark),
      field(115, 118 + offset, 290, (person['last'] as String).toUpperCase()),
      field(417, 118 + offset, 145, (person['first'] as String).toUpperCase()),
      field(315, 169 + offset, 242, 'NON PRESENTARE', style: mark),
    ]);
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final y = 208.0 + 12 * i + offset;
      final amount = row['remaining_cents'] as int;
      widgets.addAll([
        field(35, y, 36, 'EL', align: pw.TextAlign.center),
        field(78, y, 50, row['tributo'] as String, align: pw.TextAlign.center),
        field(128, y, 36, row['comune'] as String, align: pw.TextAlign.center),
        if (row['changed'] == true) field(191, y, 10, 'X'),
        if (result['operation'] == 'acconto') field(211, y, 10, 'X'),
        if (result['operation'] == 'saldo') field(230, y, 10, 'X'),
        field(246, y, 19, '${row['count']}', align: pw.TextAlign.center),
        field(314, y, 25, '${result['year']}', align: pw.TextAlign.center),
        field(412, y, 55, '${amount ~/ 100}', align: pw.TextAlign.right),
        field(472, y, 15, (amount % 100).toString().padLeft(2, '0')),
      ]);
    }
    final total = expected;
    widgets.addAll([
      field(
        487,
        327 + offset,
        63,
        '${total ~/ 100}',
        align: pw.TextAlign.right,
      ),
      field(555, 327 + offset, 15, (total % 100).toString().padLeft(2, '0')),
    ]);
  }
  document.addPage(
    pw.Page(
      pageFormat: format,
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Stack(children: widgets),
    ),
  );
  return document.save();
}

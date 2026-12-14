import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../imu/calculation_report.dart';
import '../imu/presentation.dart';
import '../native/engine.dart';

import 'f24.dart';

const f24Version = 'f24-ade-semplificato-anteprima-vettoriale-2';

Future<pw.ThemeData> _documentTheme() async => pw.ThemeData.withFont(
  base: pw.Font.ttf(await rootBundle.load('assets/Roboto-Regular.ttf')),
  bold: pw.Font.ttf(await rootBundle.load('assets/Roboto-Bold.ttf')),
);

Future<void> exportPdf(
  Uint8List bytes,
  String name, {
  void Function()? beforeWrite,
}) async {
  final location = await getSaveLocation(
    suggestedName: name,
    acceptedTypeGroups: const [
      XTypeGroup(label: 'PDF', extensions: ['pdf']),
    ],
  );
  if (location != null) {
    beforeWrite?.call();
    await File(location.path).writeAsBytes(bytes, flush: true);
  }
}

Future<Uint8List> analytical(
  Json result,
  Json snapshot, {
  bool includeDetails = false,
}) async {
  final report = CalculationReport(result, snapshot);
  final person = snapshot['identity'] as Json;
  final symbol = await rootBundle.loadString('assets/brand/symbol.svg');
  final document = pw.Document(
    title: 'Riepilogo del calcolo IMU',
    creator: 'IMU Manager',
    theme: await _documentTheme(),
  );
  const navy = PdfColor.fromInt(0xff012d65);
  const shaded = PdfColor.fromInt(0xffeaf0f6);
  final style = pw.TextStyle(fontSize: 9.5);
  final bold = style.copyWith(fontWeight: pw.FontWeight.bold);
  pw.Widget header(String text) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
    child: pw.Text(text, style: bold),
  );
  List<String> amounts(ReportAmounts values) => [
    for (final v in [values.advance, values.balance, values.annual])
      if (v == null) '—' else amountText(v),
  ];
  List<String> propertyRow(ReportRow row, {bool adjustment = false}) => [
    [
      if (adjustment)
        'Rettifica • ${row.municipality ?? row.name}'
      else
        row.name,
      if (!adjustment && row.municipality != null) row.municipality!,
      if (row.note != null) row.note!,
    ].join('\n'),
    row.tribute ?? '—',
    ...amounts(row.amounts),
  ];
  pw.TableRow tableRow(
    List<String> cells, {
    bool headings = false,
    bool total = false,
  }) => pw.TableRow(
    repeat: headings,
    decoration: headings || total
        ? const pw.BoxDecoration(color: shaded)
        : null,
    children: [
      for (final (i, cell) in cells.indexed)
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: pw.Text(
            cell,
            style: headings || total ? bold : style,
            textAlign: i >= 2 ? pw.TextAlign.right : pw.TextAlign.left,
          ),
        ),
    ],
  );
  const widths = {0: pw.FlexColumnWidth(2), 1: pw.FlexColumnWidth(.75)};
  final usedRows = report.properties.fold<int>(0, (n, p) => n + p.rows.length);
  document.addPage(
    pw.MultiPage(
      maxPages:
          8 +
          usedRows +
          report.settlements.length +
          (includeDetails
              ? report.properties.fold<int>(0, (n, p) => n + p.periods.length) +
                    report.sources.length
              : 0),
      build: (_) => [
        pw.Row(
          children: [
            pw.SvgImage(svg: symbol, width: 35, height: 35),
            pw.SizedBox(width: 9),
            pw.Expanded(
              child: pw.Text(
                'Riepilogo IMU ${report.year}',
                style: pw.TextStyle(
                  color: navy,
                  fontSize: 19,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 8),
        pw.Text(
          "${person['first']} ${person['last']}   •   ${report.phase}   •   ${report.date}",
        ),
        if (isImuSimulation(result))
          pw.Text('Simulazione · importi da verificare prima del pagamento'),
        header('Importi per immobile in euro'),
        pw.Table(
          columnWidths: widths,
          border: const pw.TableBorder(
            horizontalInside: pw.BorderSide(color: shaded),
          ),
          children: [
            tableRow(reportColumns, headings: true),
            for (final property in report.properties)
              for (final row in property.rows) tableRow(propertyRow(row)),
            for (final row in report.adjustments)
              tableRow(propertyRow(row, adjustment: true)),
            tableRow(['Totale', '', ...amounts(report.totals)], total: true),
          ],
        ),
        if (report.accontoNote case final String note)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 6),
            child: pw.Text(note, style: style),
          ),
        if (report.adjustments.isNotEmpty)
          pw.Text(CalculationReport.adjustmentNote, style: style),
        if ([
          report.totals.advance,
          report.totals.balance,
          report.totals.annual,
        ].contains(null))
          pw.Text(CalculationReport.missingNote, style: style),
        if (!report.complete)
          pw.Text(CalculationReport.legacyNotice, style: style),
        if (report.f24Rows.isNotEmpty) ...[
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              header('Righi F24 del calcolo'),
              header(
                'Totale a debito ${euro(result['payment_total_cents'] as int)}',
              ),
            ],
          ),
          pw.Table(
            columnWidths: widths,
            children: [
              tableRow([
                'Comune',
                'Tributo',
                'Immobili',
                'Detrazione',
                'A debito',
              ], headings: true),
              for (final row in report.f24Rows)
                tableRow([
                  (snapshot['municipalities'] as Json?)?[row['comune']]
                          as String? ??
                      row['comune'] as String,
                  row['tributo'] as String,
                  '${row['count']}',
                  amountText(row['deduction_cents'] as int? ?? 0),
                  amountText(row['payment_cents'] as int),
                ]),
            ],
          ),
        ],
        if (includeDetails) ...[
          header('Formule e periodi'),
          for (final property in report.properties)
            for (final period in property.periods)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 8),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      '${property.name}   •   ${period.title}',
                      style: bold,
                    ),
                    for (final fact in period.facts)
                      pw.Text('${fact.label}  ${fact.value}', style: style),
                  ],
                ),
              ),
          if (report.settlements.isNotEmpty)
            header('Come è stato liquidato il tributo'),
          for (final (row, facts) in report.settlements) ...[
            pw.Text('${row.name} / ${row.tribute}', style: bold),
            for (final fact in facts)
              pw.Text('${fact.label}  ${fact.value}', style: style),
            pw.SizedBox(height: 6),
          ],
          if (report.sources.isNotEmpty) header('Fonti e riferimenti'),
          for (final source in report.sources) ...[
            if (source.link == null)
              pw.Text(source.label, style: bold)
            else
              pw.UrlLink(
                destination: source.link.toString(),
                child: pw.Text(
                  source.label,
                  style: style.copyWith(
                    color: navy,
                    decoration: pw.TextDecoration.underline,
                  ),
                ),
              ),
            if (source.reference != null)
              pw.Text(source.reference!, style: style),
          ],
        ],
      ],
    ),
  );
  return document.save();
}

Future<Uint8List> f24Preview(Json result, Json person) =>
    officialF24Layouts(f24Layout(result, person, preview: true));

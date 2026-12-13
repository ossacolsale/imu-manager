import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

import '../imu/calculation_report.dart';
import '../native/engine.dart';

import 'f24.dart';

const f24Version = 'f24-ade-semplificato-anteprima-vettoriale-2';

Future<pw.ThemeData> _documentTheme() async => pw.ThemeData.withFont(
  base: pw.Font.ttf(await rootBundle.load('assets/Roboto-Regular.ttf')),
  bold: pw.Font.ttf(await rootBundle.load('assets/Roboto-Bold.ttf')),
);

Future<void> exportPdf(Uint8List bytes, String name) async {
  final location = await getSaveLocation(
    suggestedName: name,
    acceptedTypeGroups: const [
      XTypeGroup(label: 'PDF', extensions: ['pdf']),
    ],
  );
  if (location != null)
    await File(location.path).writeAsBytes(bytes, flush: true);
}

Future<Uint8List> analytical(Json result, Json snapshot) async {
  final report = CalculationReport(result, snapshot);
  final person = snapshot['identity'] as Json;
  final document = pw.Document(
    title: 'Dettaglio del calcolo IMU',
    creator: 'IMU Manager',
    theme: await _documentTheme(),
  );
  final body = pw.TextStyle(fontSize: 10);
  Iterable<pw.Widget> section(ReportSection entry) sync* {
    yield pw.Header(level: 2, text: entry.title);
    if (entry.summary.isNotEmpty) yield pw.Text(entry.summary, style: body);
    for (final detail in entry.details)
      yield pw.Padding(
        padding: const pw.EdgeInsets.only(top: 5, bottom: 3),
        child: pw.Text(detail, style: body),
      );
  }

  document.addPage(
    pw.MultiPage(
      maxPages:
          4 +
          report.properties.fold<int>(
            0,
            (n, entry) => n + entry.details.length,
          ) +
          report.settlements.length,
      build: (_) => [
        pw.Header(level: 0, text: 'Dettaglio del calcolo IMU ${report.year}'),
        pw.Text(
          "${person['first']} ${person['last']} · ${report.phase} · ${report.date}",
        ),
        pw.Text(report.total),
        if (!report.complete)
          pw.Text(CalculationReport.legacyNotice, style: body),
        pw.Header(level: 1, text: 'Dettaglio per immobile'),
        for (final item in report.properties) ...section(item),
        pw.Header(level: 1, text: 'Liquidazione per Comune e tributo'),
        pw.Text(
          'Detrazioni, soglia, arrotondamenti e versamenti sono esposti sui righi cui si applicano.',
          style: body,
        ),
        for (final item in report.settlements) ...section(item),
        if (result['rounding_source'] case final String source)
          pw.Text(source, style: body),
        if (result['installments_source'] case final String source)
          pw.Text(source, style: body),
      ],
    ),
  );
  return document.save();
}

Future<Uint8List> f24Preview(Json result, Json person) =>
    officialF24Layouts(f24Layout(result, person, preview: true));

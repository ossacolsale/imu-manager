import 'package:flutter/services.dart';

import '../native/engine.dart';
import '../people/fiscal_code.dart';

const officialF24Version = 'f24-ade-semplificato-vettoriale-1';

Future<Uint8List> officialF24(List<(Json, Json)> documents) =>
    officialF24Layouts([
      for (final (result, person) in documents) ...f24Layout(result, person),
    ]);

Future<Uint8List> officialF24Layouts(List<List<Json>> layout) async {
  final template = await rootBundle.load('assets/f24-ade.pdf');
  return f24Bytes(
    template.buffer.asUint8List(template.offsetInBytes, template.lengthInBytes),
    layout,
  );
}

List<List<Json>> f24Layout(Json result, Json person) {
  final origin = result['operation'];
  final ravvedimento =
      origin == null &&
      (result['rows'] as List?)?.every((r) => r['ravvedimento'] == true) ==
          true;
  if (result['status'] != 'ok' ||
      (!ravvedimento && result['payment_candidate'] != true)) {
    throw StateError('Serve un calcolo fiscalmente verificato.');
  }
  String requiredField(String key, String label) {
    final value = (person[key] as String? ?? '')
        .trim()
        .toUpperCase()
        .replaceAll('’', "'");
    if (value.isEmpty) throw StateError('Completa $label nei dati anagrafici.');
    if (value.runes.any((r) => r < 32 || r > 255)) {
      throw StateError(
        'Il modello non riesce a rappresentare tutti i caratteri di $label.',
      );
    }
    return value;
  }

  final code = requiredField('cf', 'il codice fiscale');
  final first = requiredField('first', 'il nome');
  final last = requiredField('last', 'il cognome');
  final place = requiredField('birth_place', 'il luogo di nascita');
  final province = requiredField('birth_province', 'la provincia di nascita');
  final sex = requiredField('sex', 'il sesso anagrafico');
  final born = requiredField('born', 'la data di nascita');
  final problem = fiscalCodeProblem(code, person);
  if (problem != null) throw StateError(problem);
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(born) ||
      !RegExp(r'^[A-Z]{2}$').hasMatch(province) ||
      !['M', 'F'].contains(sex)) {
    throw StateError('Controlla data, provincia e sesso nei dati anagrafici.');
  }
  final parts = born.split('-');
  final rows = (result['rows'] as List)
      .cast<Json>()
      .where((r) => ravvedimento || r['payment_line'] == true)
      .toList();
  int amount(Json row) =>
      (row['payment_cents'] ?? row['remaining_cents']) as int;
  final actual = rows.fold<int>(0, (total, r) => total + amount(r));
  if (rows.isEmpty ||
      actual != result['payment_total_cents'] ||
      rows.any(
        (r) =>
            amount(r) <= 0 ||
            ![2025, 2026].contains(r['year']) ||
            !RegExp(r'^[A-Z][0-9]{3}$').hasMatch(r['comune'] as String) ||
            !RegExp(r'^[0-9]{4}$').hasMatch(r['tributo'] as String) ||
            (r['count'] as int) < 1 ||
            (r['count'] as int) > 999,
      )) {
    throw StateError('Verifica gli importi e i righi risultanti dal calcolo.');
  }

  final pages = <List<Json>>[];
  for (var start = 0; start < rows.length; start += 10) {
    final pageRows = rows.skip(start).take(10).toList();
    final list = <Json>[];
    void field(
      double x,
      double y,
      double width,
      String text, {
      bool center = false,
      bool right = false,
      double size = 8.5,
    }) {
      final needed = text.length * size * .6;
      if (needed > width) size *= width / needed;
      if (size < 5)
        throw StateError(
          'Un dato anagrafico o un importo non rientra nel modello.',
        );
      final used = text.length * size * .6;
      list.add({
        'x':
            x +
            (right
                ? width - used
                : center
                ? (width - used) / 2
                : 0),
        'y': y,
        'size': size,
        'text': text,
      });
    }

    void money(double comma, double y, int cents) {
      field(comma - 50, y, 48, '${cents ~/ 100}', right: true);
      field(comma + 3, y, 14, (cents % 100).toString().padLeft(2, '0'));
    }

    void cells(double x, double step, double y, String characters) {
      for (final (index, value) in characters.split('').indexed) {
        field(x + index * step, y, step, value, center: true, size: 9);
      }
    }

    for (final offset in [0.0, 408.0]) {
      cells(113.10, 14.40, 103 + offset, code);
      field(114, 125 + offset, 290, last);
      field(417, 125 + offset, 142, first);
      cells(113.10, 14.40, 151 + offset, '${parts[2]}${parts[1]}${parts[0]}');
      field(231, 151 + offset, 25, sex, center: true);
      field(262, 151 + offset, 278, place);
      field(541, 151 + offset, 23, province, center: true);
      for (final (index, row) in pageRows.indexed) {
        final y = 215 + 12.0 * index + offset;
        cells(30.4, 18.15, y, 'EL');
        field(77, y, 38, row['tributo'] as String, center: true);
        cells(117.0, 11.0, y, row['comune'] as String);
        if (row['ravvedimento'] == true) field(173, y, 10, 'X', center: true);
        if (row['changed'] == true) field(190, y, 10, 'X', center: true);
        if (row['acconto'] == true) field(210, y, 10, 'X', center: true);
        if (row['saldo'] == true) field(229, y, 10, 'X', center: true);
        field(245, y, 23, '${row['count']}', center: true);
        field(311, y, 33, '${row['year']}', center: true);
        if (row['deduction_cents'] case final int deduction
            when deduction > 0 && row['tributo'] == '3912')
          money(383, y, deduction);
        money(469, y, amount(row));
      }
      money(551, 335 + offset, pageRows.fold(0, (sum, r) => sum + amount(r)));
    }
    pages.add(list);
  }
  return pages;
}

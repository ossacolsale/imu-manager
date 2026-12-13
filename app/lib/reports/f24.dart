import 'package:flutter/services.dart';

import '../native/engine.dart';
import '../people/fiscal_code.dart';
import 'f24q.dart';

const officialF24Version = 'f24-ade-semplificato-vettoriale-2';

Future<Uint8List> officialF24(
  List<(Json, Json)> documents, {
  bool qr = false,
}) async {
  final pages = <Object>[];
  for (final (result, person) in documents) {
    final layout = f24Layout(result, person);
    final model = qr ? f24Data(result, person) : null;
    for (final (index, fields) in layout.indexed) {
      pages.add(fields);
      if (model != null) {
        final rows = model.rows.skip(index * 10).take(10).toList();
        pages.add({'qr': f24qMatrix(f24qText(model.person, rows))});
      }
    }
  }
  return officialF24Layouts(pages);
}

Future<Uint8List> officialF24Layouts(List<Object> layout) async {
  final template = await rootBundle.load('assets/f24-ade.pdf');
  return f24Bytes(
    template.buffer.asUint8List(template.offsetInBytes, template.lengthInBytes),
    layout,
  );
}

({Json person, List<Json> rows}) f24Data(
  Json result,
  Json person, {
  bool preview = false,
}) {
  final origin = result['operation'];
  final ravvedimento =
      origin == null &&
      (result['rows'] as List?)?.every((r) => r['ravvedimento'] == true) ==
          true;
  if (result['status'] != 'ok' ||
      (!preview && !ravvedimento && result['payment_candidate'] != true)) {
    throw StateError('Serve un calcolo fiscalmente verificato.');
  }
  String requiredField(String key, String label) {
    final value = (person[key] as String? ?? '')
        .trim()
        .toUpperCase()
        .replaceAll('’', "'");
    if (value.isEmpty && !preview)
      throw StateError('Completa $label nei dati anagrafici.');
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
  if (!preview && problem != null) throw StateError(problem);
  if (!preview &&
      (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(born) ||
          !RegExp(r'^[A-Z]{2}$').hasMatch(province) ||
          !['M', 'F'].contains(sex))) {
    throw StateError('Controlla data, provincia e sesso nei dati anagrafici.');
  }
  final usePayment = ravvedimento || result['payment_candidate'] == true;
  final rows = (result['rows'] as List)
      .cast<Json>()
      .where(
        (r) => usePayment
            ? ravvedimento || r['payment_line'] == true
            : (r['remaining_cents'] as int) > 0,
      )
      .toList();
  int amount(Json row) =>
      (usePayment
              ? row['payment_cents'] ?? row['remaining_cents']
              : row['remaining_cents'])
          as int;
  final actual = rows.fold<int>(0, (total, r) => total + amount(r));
  if (rows.isEmpty ||
      actual !=
          (usePayment
              ? result['payment_total_cents']
              : result['remaining_cents']) ||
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

  return (
    person: {
      'cf': code,
      'first': first,
      'last': last,
      'birth_place': place,
      'birth_province': province,
      'sex': sex,
      'born': born,
    },
    rows: [
      for (final row in rows)
        {
          for (final key in ['comune', 'tributo', 'year', 'count'])
            key: row[key],
          for (final flag in ['ravvedimento', 'changed', 'acconto', 'saldo'])
            flag: row[flag] == true,
          'deduction_cents': row['tributo'] == '3912'
              ? row['deduction_cents'] as int? ?? 0
              : 0,
          'amount_cents': amount(row),
        },
    ],
  );
}

List<List<Json>> f24Layout(Json result, Json person, {bool preview = false}) {
  final model = f24Data(result, person, preview: preview);
  final {
    'cf': code as String,
    'first': first as String,
    'last': last as String,
    'birth_place': place as String,
    'birth_province': province as String,
    'sex': sex as String,
    'born': born as String,
  } = model.person;
  final parts = born.split('-');
  final rows = model.rows;
  int amount(Json row) => row['amount_cents'] as int;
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
      bool warning = false,
    }) {
      if (text.isEmpty) return;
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
        if (warning) 'warning': true,
      });
    }

    void cells(double x, double step, double y, String characters) {
      for (final (index, value) in characters.split('').indexed) {
        field(x + index * step, y, step, value, center: true, size: 9);
      }
    }

    void money(double comma, double y, int cents, {double width = 60}) {
      field(comma - width - 2, y, width, '${cents ~/ 100}', right: true);
      cells(comma + .5, 7.1, y, (cents % 100).toString().padLeft(2, '0'));
    }

    for (final offset in [0.0, 408.0]) {
      if (preview) {
        field(
          342,
          54 + offset,
          219,
          'ANTEPRIMA - NON PAGABILE',
          size: 13,
          warning: true,
        );
        field(
          325,
          174 + offset,
          205,
          'NON PRESENTARE',
          size: 12,
          warning: true,
        );
      }
      if (code.length == 16) cells(113.10, 14.40, 104 + offset, code);
      field(115, 126 + offset, 291, last);
      field(418, 126 + offset, 145, first);
      if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(born)) {
        cells(113.10, 14.40, 151 + offset, '${parts[2]}${parts[1]}${parts[0]}');
      }
      field(242.5, 151 + offset, 14.5, sex, center: true);
      field(273, 151 + offset, 254, place);
      if (province.length == 2) cells(538.2, 14.2, 151 + offset, province);
      for (final (index, row) in pageRows.indexed) {
        final y = 214 + 12.0 * index + offset;
        cells(30.4, 18.15, y, 'EL');
        field(77, y, 38, row['tributo'] as String, center: true);
        cells(117.8, 10.55, y, row['comune'] as String);
        if (row['ravvedimento'] == true) field(173, y, 10, 'X', center: true);
        if (row['changed'] == true) field(190, y, 10, 'X', center: true);
        if (row['acconto'] == true) field(210, y, 10, 'X', center: true);
        if (row['saldo'] == true) field(229, y, 10, 'X', center: true);
        field(245, y, 23, '${row['count']}', center: true);
        field(311, y, 33, '${row['year']}', center: true);
        if (row['deduction_cents'] case final int deduction
            when deduction > 0 && row['tributo'] == '3912')
          money(384.0, y, deduction, width: 32);
        money(469.3, y, amount(row));
      }
      money(
        551.9,
        334.5 + offset,
        pageRows.fold(0, (sum, r) => sum + amount(r)),
      );
    }
    pages.add(list);
  }
  return pages;
}

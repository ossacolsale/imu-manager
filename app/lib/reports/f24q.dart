// Implements the F24Q2 wire specification by Giancarlo Mangiagli and the
// F24Q authors (CC-BY-4.0). See docs/F24-ATTRIBUTION.md.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:qr/qr.dart';

import '../native/engine.dart';

const _alphabet = r'0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:';

String f24qText(Json person, List<Json> rows) {
  if (rows.isEmpty || rows.length > 10) {
    throw StateError('Il QR F24Q richiede da uno a dieci righi per delega.');
  }
  final model = <int, Object>{
    15: <int, Object>{
      7: person['cf'] as String,
      11: person['last'] as String,
      13: person['birth_place'] as String,
      18: person['born'] as String,
      30: person['first'] as String,
      38: person['birth_province'] as String,
      47: person['sex'] as String,
    },
    42: [
      for (final row in rows)
        <int, Object>{
          if (row['acconto'] == true) 0: true,
          1: '${row['year']}',
          6: row['comune'] as String,
          9: row['tributo'] as String,
          20: row['amount_cents'] as int,
          if ((row['deduction_cents'] as int) > 0)
            22: row['deduction_cents'] as int,
          if (row['changed'] == true) 28: true,
          32: row['count'] as int,
          if (row['ravvedimento'] == true) 40: true,
          if (row['saldo'] == true) 43: true,
          48: 2,
        },
    ],
    44: rows.fold<int>(0, (total, row) => total + (row['amount_cents'] as int)),
    45: 1,
  };
  final bytes = BytesBuilder(copy: false);
  void head(int major, int value) {
    if (value < 0) throw StateError('Il QR F24Q richiede importi positivi.');
    final prefix = major << 5;
    if (value <= 23) {
      bytes.addByte(prefix | value);
      return;
    }
    final size = value <= 0xff
        ? 1
        : value <= 0xffff
        ? 2
        : value <= 0xffffffff
        ? 4
        : 8;
    bytes.addByte(
      prefix |
          (24 +
              (size == 1
                  ? 0
                  : size == 2
                  ? 1
                  : size == 4
                  ? 2
                  : 3)),
    );
    for (var shift = (size - 1) * 8; shift >= 0; shift -= 8) {
      bytes.addByte((value >> shift) & 255);
    }
  }

  void encode(Object item) {
    switch (item) {
      case final int value:
        head(0, value);
      case final String value:
        final text = utf8.encode(value);
        head(3, text.length);
        bytes.add(text);
      case final List<Object> list:
        head(4, list.length);
        for (final value in list) {
          encode(value);
        }
      case final Map<int, Object> map:
        head(5, map.length);
        for (final key in map.keys.toList()..sort()) {
          head(0, key);
          encode(map[key]!);
        }
      case final bool value:
        bytes.addByte(value ? 0xf5 : 0xf4);
      default:
        throw StateError('Dato non rappresentabile in F24Q.');
    }
  }

  encode(model);
  final cbor = bytes.takeBytes();
  if (cbor.length > 32768)
    throw StateError('Superato il limite del formato F24Q.');
  var crc = 0xffffffff;
  for (final byte in cbor) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0x82f63b78 : 0);
    }
  }
  final checksum = ByteData(4)..setUint32(0, crc ^ 0xffffffff);
  final compressed = ZLibCodec().encode([
    ...cbor,
    ...checksum.buffer.asUint8List(),
  ]);
  final encoded = StringBuffer('F24Q2:');
  for (var i = 0; i < compressed.length; i += 2) {
    final pair = i + 1 < compressed.length;
    final value = pair
        ? compressed[i] * 256 + compressed[i + 1]
        : compressed[i];
    encoded.write(_alphabet[value % 45]);
    encoded.write(_alphabet[(value ~/ 45) % 45]);
    if (pair) encoded.write(_alphabet[value ~/ 2025]);
  }
  if (encoded.length > 3391)
    throw StateError('Il QR F24Q supera la capienza del modello.');
  return encoded.toString();
}

List<String> f24qMatrix(String text) {
  for (var version = 1; version <= 40; version++) {
    try {
      final code = QrCode(version, QrErrorCorrectLevel.M)
        ..addAlphaNumeric(text);
      final qr = QrImage(code);
      return [
        for (var row = 0; row < qr.moduleCount; row++)
          [
            for (var col = 0; col < qr.moduleCount; col++)
              qr.isDark(row, col) ? '1' : '0',
          ].join(),
      ];
    } on InputTooLongException {
      // Select the smallest symbol that can contain the alphanumeric segment.
    }
  }
  throw StateError('Il QR F24Q supera la capienza del modello.');
}

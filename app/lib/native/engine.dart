import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

typedef Json = Map<String, dynamic>;

final class _Buffer extends Struct {
  external Pointer<Uint8> data;
  @Size()
  external int length;
}

DynamicLibrary _library() {
  final override = Platform.environment['IMU_LIBRARY'];
  if (override != null) return DynamicLibrary.open(override);
  if (Platform.isIOS) return DynamicLibrary.process();
  final name = Platform.isWindows
      ? 'imu_ffi.dll'
      : Platform.isMacOS
      ? 'libimu_ffi.dylib'
      : 'libimu_ffi.so';
  if (Platform.isLinux || Platform.isWindows) {
    final ifLinuxLib = Platform.isLinux ? 'lib' : '';
    return DynamicLibrary.open(
      p.join(p.dirname(Platform.resolvedExecutable), ifLinuxLib, name),
    );
  }
  return DynamicLibrary.open(name);
}

Future<Json> engine(String op, Json payload) => Isolate.run(
  () => _call(
    'imu_call_v1',
    utf8.encode(jsonEncode({'protocol': 1, 'op': op, 'payload': payload})),
  ),
);

Future<String?> pdfText(List<int> data) =>
    Isolate.run(() => _call('imu_pdf_text_v1', data)['text'] as String?);

Future<Uint8List> f24a0Bytes(Json request) => Isolate.run(() {
  final bytes = _callBytes('imu_f24a0_v1', utf8.encode(jsonEncode(request)));
  if (bytes.isEmpty)
    throw StateError(
      'Il file F24A0 richiede dati anagrafici ASCII e importi compatibili con il tracciato.',
    );
  return bytes;
});

Future<Uint8List> f24Bytes(Uint8List blank, List<Object> pages) =>
    Isolate.run(() {
      final header = ByteData(4)..setUint32(0, blank.length);
      final input = [
        ...header.buffer.asUint8List(),
        ...blank,
        ...utf8.encode(jsonEncode(pages)),
      ];
      final output = _callBytes('imu_f24_v1', input);
      if (output.isEmpty)
        throw StateError('Impossibile compilare il modello ufficiale.');
      return output;
    });

Json _call(String symbol, List<int> bytes) =>
    jsonDecode(utf8.decode(_callBytes(symbol, bytes))) as Json;

Uint8List _callBytes(String symbol, List<int> bytes) {
  final library = _library();
  final version = library.lookupFunction<Uint32 Function(), int Function()>(
    'imu_abi_version',
  )();
  if (version != 1) throw StateError('Motore IMU incompatibile.');
  final call = library
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, Size, Pointer<_Buffer>),
        int Function(Pointer<Uint8>, int, Pointer<_Buffer>)
      >(symbol);
  final free = library
      .lookupFunction<Void Function(_Buffer), void Function(_Buffer)>(
        'imu_free_v1',
      );
  final input = malloc<Uint8>(bytes.length);
  final output = calloc<_Buffer>();
  try {
    input.asTypedList(bytes.length).setAll(0, bytes);
    if (call(input, bytes.length, output) != 0) {
      throw StateError('Il motore IMU non ha completato la richiesta.');
    }
    try {
      return Uint8List.fromList(output.ref.data.asTypedList(output.ref.length));
    } finally {
      free(output.ref);
    }
  } finally {
    malloc.free(input);
    calloc.free(output);
  }
}

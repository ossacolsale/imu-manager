import 'dart:convert';
import 'dart:io';

import '../app/lib/imu/municipal_contribution.dart';
import '../app/lib/native/engine.dart';

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('Uso: validate-municipal.dart PACCHETTO CONTRIBUTI...');
    exitCode = 64;
    return;
  }
  final bundle = jsonDecode(await File(args.first).readAsString()) as Json;
  for (final path in args.skip(1)) {
    try {
      final result = await MunicipalContribution.validate(
        await File(path).readAsString(),
        bundle,
      );
      stdout.writeln(
        '${result.code}/${result.year} · ${result.passed} casi verificati',
      );
    } catch (error) {
      stderr.writeln('$path · $error');
      exitCode = 1;
    }
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:imu_manager/imu/mef.dart';
import 'package:imu_manager/imu/mef_parser.dart';
import 'package:imu_manager/imu/mef_policy.dart';

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('Uso: mef_check.dart <anno> <codice catastale> [...]');
    exitCode = 64;
    return;
  }
  final year = int.parse(args.first);
  final comuni = (jsonDecode(
    await File('app/assets/comuni.json').readAsString(),
  ) as List).where((r) => r[6] == '9999-12-31');
  final root = await Directory.systemTemp.createTemp('imu-mef-$year-');
  print(root.path);
  final bundle =
      jsonDecode(await File('app/assets/rules.json').readAsString()) as Map;
  final policies = MefPolicy.parse(
    jsonDecode(await File('app/assets/mef_policy.json').readAsString())
        as Map<String, dynamic>,
    (bundle['years'] as List).cast<int>(),
  );
  final mef = MefRates(root, policy: policies, bundledPolicy: policies);
  final codes = args.skip(1).toSet().toList();
  for (var start = 0; start < codes.length; start += 4) {
    await Future.wait(
      codes.skip(start).take(4).map((code) async {
        final name = comuni.firstWhere((r) => r[0] == code)[1];
        final data = await mef.acquire(year, code, DateTime.now());
        final reg = data['regulation'] as Map?;
        print(
          jsonEncode({
            'name': name,
            'code': code,
            'status': data['status'],
            'index': data['index_status'],
            'edition': data['effective_year'],
            'pdf': data['document_url'],
            'source': data['source'],
            'rates': data['rates'],
            'variants': data['variants'],
            'restrictions': (data['restrictions'] as List?)?.length,
            'verify_ordinary': mefRate(data, 'ordinary', 'A/2'),
            'regulation': reg?['source'] ?? reg?['resolution'],
            'reg_status': reg?['status'],
            'reg_year': reg?['publication_year'],
            'scan': reg?['scan'],
            'minimum': reg?['minimum_cents'],
          }),
        );
      }),
    );
  }
}

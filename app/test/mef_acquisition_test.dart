import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/imu/mef.dart';
import 'package:imu_manager/imu/mef_policy.dart';
import 'package:imu_manager/native/engine.dart';
import 'package:imu_manager/storage/db.dart';
import 'package:pdf/widgets.dart' as pdf;

import 'mef_parser_test.dart' show header, close;

Future<Uint8List> prospect(int year, String rate) async {
  final document = pdf.Document();
  final text = header
      .replaceFirst('COMUNE SINTETICO', 'ROMA')
      .replaceAll('2026', '$year')
      .replaceFirst('Terreni agricoli 1,06%', 'Terreni agricoli $rate');
  document.addPage(
    pdf.Page(
      build: (_) => pdf.Column(
        children: [
          for (final line in '$text$close'.split('\n'))
            if (line.isNotEmpty)
              pdf.Text(line, style: const pdf.TextStyle(fontSize: 8)),
        ],
      ),
    ),
  );
  return document.save();
}

Uint8List index(int year, String approval, String publication, String key) =>
    Uint8List.fromList(
      latin1.encode('''
<td class="blue">ROMA</td><td class="blue">H501</td><td class="blue">RM</td>
Anno: $year
<table summary="La tabella riporta i dati delle aliquote">
<tr><td>12</td><td>$approval</td><td>$publication</td><td>IMU</td><td></td>
<td><a href="/download_lib.php?key=$key&nome=prospetto.pdf">Prospetto</a></td></tr></table>
Non ci sono regolamenti relativi all'anno selezionato.
'''),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Il saldo aggiorna una copia di giugno e consente la simulazione offline',
    () async {
      final dir = await Directory.systemTemp.createTemp('imu-mef-saldo-');
      final db = await Archive.open(dir);
      addTearDown(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
      final pdfPrior = await prospect(2025, '1%');
      final pdfEarly = await prospect(2026, '1%');
      final pdfFinal = await prospect(2026, '1,06%');
      var today = DateTime(2026, 6, 1);
      var online = true;
      var consultation = 0;
      final mef = MefRates(
        db.location,
        policy: db.rules.mef,
        bundledPolicy: db.bundledMef,
        clock: () => today,
        download: (uri) async {
          if (!online) throw const SocketException('Prova offline');
          if (uri.path.endsWith('risultato.htm')) {
            consultation++;
            if (uri.queryParameters['anno'] == '2025') {
              return index(2025, '10-02-2025', '20-02-2025', 'ab01');
            }
            if (uri.queryParameters['anno'] == '2026') {
              return today.month < 10
                  ? index(2026, '10-02-2026', '20-02-2026', 'ab02')
                  : index(2026, '15-02-2026', '10-10-2026', 'ab03');
            }
            throw const HttpException('Regolamento fornito nel campione');
          }
          return switch (uri.queryParameters['key']) {
            'ab01' => pdfPrior,
            'ab02' => pdfEarly,
            _ => pdfFinal,
          };
        },
      );
      await mef.acquire(2025, 'H501', today);
      final early = await mef.acquire(2026, 'H501', today);
      expect(early['rates']['farmland'], 1000);

      await db.savePerson({'first': 'Carla', 'last': 'Esempio'});
      final who = (await db.people()).single['id'] as String;
      // 592,59 × 1,25 × 135 = 99.999,5625 euro.
      await db.saveHolding(
        {
          'label': 'Terreno sintetico',
          'kind': 'terreno',
          'comune': 'H501',
          'category': '',
          'income_cents': 59259,
          'valid_from': '2026-01-01',
        },
        {
          'persona': who,
          'right_type': 'ownership',
          'numerator': 1,
          'denominator': 1,
          'valid_from': '2026-01-01',
          'usage': 'available',
          'confirmed': 0,
          'changed': 0,
          'farmland_exemption': false,
        },
      );
      for (final year in [2025, 2026]) {
        await db.saveManual(
          year: year,
          comune: 'H501',
          scenario: 'ordinary',
          category: 'A/2',
          conditions: [],
          localCase: '',
          rate: 1000,
          minimum: 1200,
          inclusive: true,
          source: 'Soglia di un caso sintetico',
        );
      }
      await db.saveActualPayment(
        persona: who,
        year: 2026,
        comune: 'H501',
        tributo: '3914',
        phase: 'acconto',
        cents: 50000,
        date: DateTime(2026, 6, 16),
        receipt: '',
      );

      today = DateTime(2026, 12, 12);
      Future<Json> calculate() async => engine(
        'calculate',
        await db.assemble(
          who,
          2026,
          'saldo',
          true,
          today,
          paymentsConfirmed: true,
          advanceMode: 'actual',
        ),
      );
      online = false;
      final offline = await mef.acquire(
        2026,
        'H501',
        today,
        requireDefinitive: true,
      );
      expect(offline['acquisition_status'], 'network');
      final simulation = await calculate();
      expect(simulation['remaining_cents'], 50000);
      expect(simulation['payment_candidate'], false);
      expect(simulation['rows'][0]['payment_line'], false);

      online = true;
      final refreshed = await mef.acquire(
        2026,
        'H501',
        today,
        requireDefinitive: true,
      );
      expect(mef.definitive(refreshed, 2026, today), true);
      expect(refreshed['index_checked_on'], '2026-12-12');
      final result = await calculate();
      expect(result['payment_total_cents'], 56000);
      expect(result['payment_candidate'], true);
      final afterRefresh = consultation;
      await mef.acquire(2026, 'H501', today, requireDefinitive: true);
      expect(consultation, afterRefresh);
    },
  );

  test(
    'Una salvaguardia tardiva richiede la prova riferita al prospetto',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'imu-mef-delibera-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final document = await prospect(2026, '1,06%');
      final today = DateTime(2026, 12, 12);
      const base = {
        'approve_by': '2026-02-28',
        'publish_by': '2026-10-28',
        'safeguard_by': '2026-07-31',
      };
      for (final proof in [true, false]) {
        final policy = MefPolicy.parse(
          {
            '2026': {
              ...base,
              if (proof)
                'safeguards': [
                  {
                    'comune': 'H501',
                    'prospect_sha256': sha256.convert(document).toString(),
                    'title': 'tuel_193_3',
                    'source': 'https://www.comune.roma.it/delibera-sintetica',
                  },
                ],
            },
          },
          [2026],
        );
        final mef = MefRates(
          directory,
          policy: policy,
          bundledPolicy: policy,
          clock: () => today,
          download: (uri) async {
            if (uri.queryParameters['anno'] == '2026') {
              return index(2026, '20-07-2026', '10-10-2026', 'abcd');
            }
            if (uri.queryParameters['key'] == 'abcd') return document;
            throw const HttpException('Regolamento assente nel campione');
          },
        );
        final result = await mef.acquire(
          2026,
          'H501',
          today,
          refresh: true,
          requireDefinitive: true,
        );
        expect(result['status'], proof ? 'effective' : 'interpretation');
        expect(mef.definitive(result, 2026, today), proof);
        if (proof) {
          expect(result['rates']['farmland'], 1060);
          expect(result['effective_source'], contains('delibera-sintetica'));
        } else {
          expect(result['rates'], isNull);
        }
      }
    },
  );
}

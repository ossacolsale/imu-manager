import 'package:flutter_test/flutter_test.dart';
import 'package:imu_manager/imu/mef_parser.dart';

const header = '''
Prospetto aliquote IMU - Comune di COMUNE SINTETICO
ID Prospetto 1 riferito all'anno 2026
Comune oggetto di fusione/incorporazione che applica aliquote differenziate nei preesistenti comuni: NO
Abitazione principale di categoria catastale A/1, A/8 e A/9 e relative pertinenze 0,4%
Assimilazione all'abitazione principale dell'unità immobiliare posseduta da anziani o disabili di cui all'art.
1, comma 741, lett. c), n. 6), della legge n. 160 del 2019 NO
Fabbricati rurali ad uso strumentale (inclusa la categoria catastale D/10) 0,1%
Fabbricati appartenenti al gruppo catastale D (esclusa la categoria catastale D/10) 1,06%
Terreni agricoli 1,06%
Aree fabbricabili 1,06%
Altri fabbricati (fabbricati diversi dall'abitazione principale e dai fabbricati appartenenti al gruppo catastale D) 1,06%
''';
const close = '''
Elenco esenzioni e/o agevolazioni indicate dal comune:
Nessuna esenzione presente.
Precisazioni
''';

void main() {
  test(
    'Categorie selettive e condizioni per la sola fattispecie interessata',
    () {
      final parsed = parseMefRates(
        '''
$header
Fabbricati appartenenti al gruppo catastale D
Categoria catastale:
- D/2 Alberghi e pensioni (con fine di lucro)
- D/5 Istituti di credito, cambio e assicurazione (con fine di lucro)
0,96%
Fabbricati appartenenti al gruppo catastale D
Categoria catastale:
- D/7 Fabbricati industriali
- Destinazione d'uso: produzione di energia
1,02%
Altri fabbricati (fabbricati diversi dall'abitazione principale e dai fabbricati appartenenti al gruppo catastale D) Abitazione locata o in comodato
- Tipo contratto: Comodato
Categoria catastale: - A/2 Abitazioni di tipo civile
- Destinazione d'uso: abitazione principale
0,7%
$close''',
        2026,
        'Comune sintetico',
      )!;
      expect(mefRate(parsed, 'productive_d', 'D/2'), 960);
      expect(mefRate(parsed, 'productive_d', 'D/5'), 960);
      expect(mefRate(parsed, 'productive_d', 'D/1'), 1060);
      expect(mefRate(parsed, 'productive_d', 'D/7'), isNull);
      expect(mefRate(parsed, 'ordinary', 'A/2'), 1060);
      expect(mefRate(parsed, 'loan', 'A/2'), isNull);
      expect(mefRate(parsed, 'loan', 'A/3'), 1060);
      expect(
        unresolvedMefRule(parsed, 'loan', 'A/2')?['excerpt'],
        contains('Comodato'),
      );
    },
  );

  test('Soglia riferita all’imposta dell’anno, con modalità di confronto', () {
    expect(
      parseMefMinimum('''
Art. 8 - Versamenti
Non si fa luogo al versamento dell'imposta se l'importo dovuto è uguale o inferiore a 12,00 Euro.
Tale importo si intende riferito all'imposta complessivamente dovuta per l'anno e non alle singole rate.
'''),
      containsPair('minimum_cents', 1200),
    );
    expect(
      parseMefMinimum('''
Non si fa luogo al versamento se l'imposta annua complessivamente dovuta risulti inferiore a € 12,01.
'''),
      containsPair('inclusive', 0),
    );
    expect(
      parseMefMinimum(
        "Non si fa luogo al rimborso se l'imposta annua è inferiore a 12 euro.",
      ),
      isNull,
    );
  });
}

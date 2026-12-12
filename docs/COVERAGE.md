# Copertura IMU 2025–2026

Il percorso prioritario è il saldo ordinario 2026 delle persone fisiche. Lo schema privato 3 aggiunge il dettaglio dei versamenti di ravvedimento e la regola di rinvio dell’acconto sotto soglia. Le migrazioni additive preservano gli archivi degli schemi 1 e 2.

| Fattispecie | Perimetro implementato |
|---|---|
| Fabbricati con rendita | A/1–A/11, gruppi B, C e D. Moltiplicatori del comma 745 e rivalutazione del 5%. Gruppo E esente. Le categorie F, gli immobili privi di rendita imponibile e il valore contabile dei D richiedono un’altra procedura. |
| Abitazione principale | Esenzione delle categorie ordinarie. A/1, A/8 e A/9 imponibili con detrazione di 200 euro per anno, proporzionata ai mesi e ripartita fra i soggetti passivi aventi diritto. |
| Pertinenze | Collegamento alla principale nello stesso Comune e mese. Una per C/2, C/6, C/7, comprese quelle già nella visura della casa. Le altre unità si trattano come altri fabbricati. |
| Gruppo D e fabbricati rurali | Per D produttivo con rendita, quota Stato allo 0,76% e differenza al Comune. Fabbricati rurali strumentali confermati, incluso D/10, con codice comunale separato. |
| Terreni e aree | Reddito dominicale × 1,25 × 135 per terreni imponibili. Esenzione del comma 758 su presupposto documentato dall’utente. Valore venale immesso per le aree edificabili. |
| Altri benefici | Comodato qualificato e storicità o inagibilità sulla base imponibile. Cumulabilità di storicità e inagibilità. Canone concordato e pensione estera in convenzione sulla quota d’imposta. Occupazione abusiva indisponibile a condizioni documentate. Il motore blocca le altre combinazioni di riduzioni. |
| Diritti e tempo | Piena proprietà, usufrutto, uso, abitazione, enfiteusi e superficie. Nuda proprietà esclusa dall’imponibile. Quote distinte esplicitamente registrate e fiscalmente compatibili. Trasferimenti di quote successive con condizioni costanti, giorno del trasferimento attribuito all’acquirente e parità risolta a suo favore. Dalla scheda dell’immobile si possono suddividere periodi per atti e variazioni e aggiornare contestualmente cedente e acquirente censiti. |
| Liquidazione | Soglia sul totale annuo esatto per contribuente e Comune. Arrotondamento per codice tributo. Ogni immobile compare una volta per codice e rata. Acconto del primo semestre con aliquota precedente. Saldo ordinario, acconto carente, versamenti tardivi ed eccedenze esposti separatamente. |
| Prospetti locali | Milano e Torino inclusi. Acquisizione MEF on demand per 2025–2026. Catalogo di base e proroga dal 2025 quando ricorrono le condizioni ministeriali. L’inserimento manuale completa soglia o fattispecie documentate. L’acconto 2025 può richiedere dati 2024 documentati. |
| Ravvedimento spontaneo | Acconto e saldo 2025–2026 con tassi legali documentati fino al 31 dicembre 2026. Capitale residuo, sanzione ridotta e interessi per intervalli. Versamenti tempestivi parziali e quietanze tardive già regolarizzate con componenti documentate. Rigo F24 con flag Ravv. e registrazione distinta del capitale. |

## F24 e blocchi

I righi ordinari sono disponibili entro la scadenza con aliquote, perimetro e versamenti verificati. L’acconto omesso o insufficiente può essere regolarizzato separatamente dal saldo ordinario. La verifica prima di copiare controlla versione del motore e impronta dei dati. Il PDF conserva il contrassegno di anteprima.

Prospetti con condizioni comunali complesse, revisioni multiple o deroghe di efficacia richiedono verifica manuale. Un acconto vicino alla soglia può richiedere conferma della disciplina comunale. Somme tardive prive di imputazione verificata restano sospese. Restano fuori copertura ravvedimento dopo comunicazioni che richiedono un’istruttoria, regolarizzazione nelle annualità con tasso non confermato, compensazioni, differimenti e rimborsi.

IMI, IMIS, ILIA, assimilazioni locali non modellate, combinazioni agevolative non riconosciute e variazioni inframensili con criteri fiscali non verificati restano bloccati. Cambi di tipo del bene fra terreno, area e fabbricato richiedono un’estensione. Le delimitazioni di zone montane, i requisiti CD/IAP e le qualificazioni urbanistiche vanno documentati.

## Fonti e aggiornamento

- Soggetto, base, detrazione, aliquote e riparto, esenzioni, mesi e rate. [Legge 160/2019, art. 1, commi 740–762 e 767](https://www.normattiva.it/uri-res/N2Ls?urn:nir:stato:legge:2019-12-27;160) · [Corte costituzionale 209/2022](https://www.cortecostituzionale.it/scheda-pronuncia/2022/209) · [Legge 296/2006, art. 1, comma 166](https://www.normattiva.it/eli/stato/LEGGE/2006/12/27/296/CONSOLIDATED)
- Pensione in convenzione e cumulabilità tra storicità e inagibilità. [Legge 178/2020, art. 1, comma 48](https://www.normattiva.it/eli/id/2020/12/30/20G00202/ORIGINAL) · [Comune di Arenzano, saldo 2026](https://www.comune.arenzano.ge.it/novita/notizie/novita_328.html) · [Cassazione, rassegna marzo 2023](https://www.cortedicassazione.it/resources/cms/documents/Rassegna_mensile_MARZO_2023_1.pdf#page=178)
- [Manifest dei prospetti MEF e digest delle fonti](../data/mef-prospetti.json). [Archivio MEF 2025](https://www1.finanze.gov.it/finanze2/dipartimentopolitichefiscali/fiscalitalocale/nuova_imu/dati/download.htm?anno=2025) · [Archivio MEF 2026](https://www1.finanze.gov.it/finanze2/dipartimentopolitichefiscali/fiscalitalocale/nuova_imu/dati/download.htm?anno=2026) · [Milano, Relazione sulla gestione 2024, p. 39](https://www.comune.milano.it/documents/20118/1368143/Relazione%2Bsulla%2Bgestione%2B2024.pdf/cee896d5-69fc-c8a1-54fe-85dd504e195c#page=39) · [Regolamento Torino, art. 15](https://www.comune.torino.it/media/6596#page=20)
- Codici tributo e modello semplificato. Lo sfondo A4 a 300 dpi proviene dal PDF in pubblico dominio di Novate Milanese. Il font Roboto è incluso con licenza Apache 2.0. [Agenzia delle Entrate, codici IMU](https://www1.agenziaentrate.gov.it/servizi/codici/ricerca/Ricorrenti.php) · [Modello F24 semplificato](https://comune.novate-milanese.mi.it/documenti/2160159/modello-f24-semplificato)
- Base anagrafica ANPR con codice catastale e validità. [Archivio Comuni ANPR](https://www.anagrafenazionale.interno.it/wp-content/uploads/ANPR_archivio_comuni.csv)

- Efficacia delle pubblicazioni. [MEF, saldo 2025](https://www.finanze.gov.it/export/sites/finanze/.galleries/Documenti/Fiscalita-locale/Indicazioni-versamento-seconda-rata-IMU-2025.pdf) · [MEF, saldo 2026](https://www.finanze.gov.it/export/sites/finanze/.galleries/Documenti/Fiscalita-locale/Indicazioni-versamento-seconda-rata-IMU-2026.pdf) · [Comune di Palermo, IMU e soglia](https://docs.comune.palermo.it/tributo-locale-dettaglio.php?cat=155)
- Ravvedimento. [Comune di Milano, sanzioni e interessi](https://www.comune.milano.it/documents/20118/914204/Imu%2BRavvedimento%2BOperoso.pdf/b3457b37-1339-9dc9-dcdc-6e78f1d1993c) · [D.Lgs. 147/2026, art. 12](https://www.gazzettaufficiale.it/eli/id/2026/09/04/26A04701/sg) · [Tasso legale 2025](https://www.gazzettaufficiale.it/eli/id/2024/12/16/24A06721/sg) · [Tasso legale 2026](https://www.gazzettaufficiale.it/eli/id/2025/12/13/25A06705/sg) · [Agenzia delle Entrate, risoluzione 35/E](https://def.finanze.it/DocTribFrontend/getPrassiDetail.do?id=+3396BF4E-33EC-431F-9BA9-29824A6AC91A)

La cache pubblica conserva indice, PDF originale, digest, date, provenienza e valori estratti. Le richieste al MEF contengono esclusivamente codice catastale e anno. Lo storico conserva i parametri utilizzati. Sono rinviati i pacchetti indipendenti firmati.

## Verifiche mirate

I vettori Rust confrontano i risultati con importi indipendenti per saldo, acconti mancanti e parziali, detrazione e pertinenza, gruppo D, terreni e aree, soglie, quote concatenate e ravvedimento attraverso un cambio di tasso. Sul portale MEF è stato verificato Palermo, con prospetto 2025, assenza del prospetto 2026, proroga e rilettura offline della cache.

Il bundle release Linux è stato avviato con un archivio temporaneo e librerie native risolte. Il flusso grafico Linux ha verificato il saldo 2026, i righi copiabili, la produzione di entrambi i PDF, la persistenza e il ripristino dello schema 1. Ha inoltre riconciliato una quietanza di ravvedimento, verificato un trasferimento fra due contribuenti e calcolato il saldo di Palermo offline. Il runner Windows è predisposto per la verifica in GitHub Actions.

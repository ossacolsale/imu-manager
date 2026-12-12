# Copertura IMU 2025–2026

Il percorso prioritario è il saldo ordinario 2026 delle persone fisiche. Linux è il target verificato. L’archivio privato passa allo schema 2 con migrazioni additive. L’app può aprire o ripristinare lo schema 1 e conserva anagrafiche, immobili, titoli, aliquote manuali, versamenti, calcoli e PDF precedenti.

| Fattispecie | Perimetro implementato |
|---|---|
| Fabbricati con rendita | A/1–A/11, gruppi B, C e D. Moltiplicatori del comma 745 e rivalutazione del 5%. Gruppo E esente. Le categorie F, gli immobili privi di rendita imponibile e il valore contabile dei D richiedono un’altra procedura. |
| Abitazione principale | Esenzione delle categorie ordinarie. A/1, A/8 e A/9 imponibili con detrazione di 200 euro per anno, proporzionata ai mesi e ripartita fra i soggetti passivi aventi diritto. |
| Pertinenze | Collegamento alla principale nello stesso Comune e mese. Una per C/2, C/6, C/7, comprese quelle già nella visura della casa. Le altre unità si trattano come altri fabbricati. |
| Gruppo D e fabbricati rurali | Per D produttivo con rendita, quota Stato allo 0,76% e differenza al Comune. Fabbricati rurali strumentali confermati, incluso D/10, con codice comunale separato. |
| Terreni e aree | Reddito dominicale × 1,25 × 135 per terreni imponibili. Esenzione del comma 758 su presupposto documentato dall’utente. Valore venale immesso per le aree edificabili. |
| Altri benefici | Comodato qualificato e storicità o inagibilità sulla base imponibile. Cumulabilità di storicità e inagibilità. Canone concordato e pensione estera in convenzione sulla quota d’imposta. Occupazione abusiva indisponibile a condizioni documentate. Il motore blocca le altre combinazioni di riduzioni. |
| Diritti e tempo | Piena proprietà, usufrutto, uso, abitazione, enfiteusi e superficie. Nuda proprietà esclusa dall’imponibile. Intersezione di titoli, uso, categorie e valori. Periodi multipli, revisioni di rendita e variazioni a confine di mese. Il giorno del trasferimento spetta all’acquirente, anche in parità dichiarata. Una compravendita di quota inframensile con condizioni fiscali costanti applica il criterio alla quota trasferita. |
| Liquidazione | Soglia sul totale annuo esatto per contribuente e Comune, arrotondamento per codice tributo. Conteggio di ogni immobile una volta per codice e rata. Acconto del primo semestre con l’aliquota precedente. Saldo, acconto carente o tardivo ed eccedenze esposti separatamente. |
| Prospetti locali | PDF MEF di Milano e Torino per il 2025 e il 2026, nelle fattispecie ordinarie incluse. Milano 2024 da rendiconto comunale, per l’acconto 2025. L’aliquota agevolata milanese per il canone concordato richiede residenza e dimora dell’inquilino nell’immobile. Parametri manuali documentati per gli altri casi, con selezione per Comune, anno, categoria, fattispecie, fatti e condizione locale. |

Per un’altra condizione locale, selezionala nel periodo e cita il riferimento del prospetto. Dal calcolo l’app propone Comune, anno e fattispecie e apre il portale MEF su richiesta. Riutilizza la soglia già inserita. Le decisioni sui requisiti della singola delibera e sull’efficacia dei documenti manuali vanno confermate dall’utente. I prospetti MEF incorporati coprono le righe ordinarie dichiarate. Le ulteriori righe speciali possono essere inserite per il caso specifico.

## Prospetto F24 e blocchi

I righi copiabili sono disponibili entro la scadenza ordinaria, dopo aver confermato il perimetro e, per il saldo, l’elenco dei versamenti. Il calcolo viene ricontrollato prima di mostrare e prima di copiare i righi. Campi disponibili per la sezione IMU del modello semplificato comprendono ente, codice tributo, beneficiario, anno, numero immobili, flag, detrazione della rata, importi a debito e totale. Il PDF conserva il contrassegno di anteprima e attende la revisione documentale.

Aliquote precedenti mancanti possono lasciare visibile il residuo annuo analitico del saldo, con i righi bloccati. L’acconto mostra il valore del primo semestre anche quando il minimo annuo richiede verifica e blocca in quel caso i dati pagabili. Acconti tardivi o insufficienti bloccano i righi e segnalano la necessità di verificare il ravvedimento. Sanzioni, interessi, compensazioni, differimenti e rimborsi restano fuori copertura.

Restano bloccati IMI, IMIS, ILIA, regimi incerti, combinazioni agevolative non riconosciute, rendite con decorrenza fiscale ignota e variazioni inframensili di rendita, destinazione o diritto prive di un criterio applicabile verificato. Le assimilazioni diverse dalla residenza e dimora effettive, incluse quelle deliberate per il ricovero permanente, richiedono un’estensione. Le delimitazioni di zone montane, i requisiti CD/IAP e le qualificazioni urbanistiche vanno verificati prima dell’inserimento.

## Fonti e aggiornamento

- Soggetto, base, detrazione, aliquote e riparto, esenzioni, mesi e rate. [Legge 160/2019, art. 1, commi 740–762 e 767](https://www.normattiva.it/uri-res/N2Ls?urn:nir:stato:legge:2019-12-27;160) · [Corte costituzionale 209/2022](https://www.cortecostituzionale.it/scheda-pronuncia/2022/209) · [Legge 296/2006, art. 1, comma 166](https://www.normattiva.it/eli/stato/LEGGE/2006/12/27/296/CONSOLIDATED)
- Pensione in convenzione e cumulabilità tra storicità e inagibilità. [Legge 178/2020, art. 1, comma 48](https://www.normattiva.it/eli/id/2020/12/30/20G00202/ORIGINAL) · [Comune di Arenzano, saldo 2026](https://www.comune.arenzano.ge.it/novita/notizie/novita_328.html) · [Cassazione, rassegna marzo 2023](https://www.cortedicassazione.it/resources/cms/documents/Rassegna_mensile_MARZO_2023_1.pdf#page=178)
- [Manifest dei prospetti MEF e digest delle fonti](../data/mef-prospetti.json). [Archivio MEF 2025](https://www1.finanze.gov.it/finanze2/dipartimentopolitichefiscali/fiscalitalocale/nuova_imu/dati/download.htm?anno=2025) · [Archivio MEF 2026](https://www1.finanze.gov.it/finanze2/dipartimentopolitichefiscali/fiscalitalocale/nuova_imu/dati/download.htm?anno=2026) · [Milano, Relazione sulla gestione 2024, p. 39](https://www.comune.milano.it/documents/20118/1368143/Relazione%2Bsulla%2Bgestione%2B2024.pdf/cee896d5-69fc-c8a1-54fe-85dd504e195c#page=39) · [Regolamento Torino, art. 15](https://www.comune.torino.it/media/6596#page=20)
- Codici tributo e modello semplificato. Lo sfondo A4 a 300 dpi proviene dal PDF in pubblico dominio di Novate Milanese. Il font Roboto è incluso con licenza Apache 2.0. [Agenzia delle Entrate, codici IMU](https://www1.agenziaentrate.gov.it/servizi/codici/ricerca/Ricorrenti.php) · [Modello F24 semplificato](https://comune.novate-milanese.mi.it/documenti/2160159/modello-f24-semplificato)
- Base anagrafica ANPR con codice catastale e validità. [Archivio Comuni ANPR](https://www.anagrafenazionale.interno.it/wp-content/uploads/ANPR_archivio_comuni.csv)

`tools/mef_rates.py` proietta i PDF locali del manifest e rifiuta digest e strutture inattesi. `tools/mef_catalog.py` proietta i CSV territoriali ANPR e MEF. Il servizio applicativo invia al motore le aliquote dei soli Comuni e anni rilevanti e conserva questo sottoinsieme nello storico. I pacchetti indipendenti firmati restano da realizzare.

## Verifiche mirate

I vettori Rust confrontano i risultati con importi calcolati a parte per acconto e saldo, detrazione e pertinenza, gruppo D, terreni e aree, soglia per Comune, trasferimenti e selezione delle aliquote. Il flusso Linux registra un acconto senza calcolo precedente, calcola il saldo, genera i PDF e riapre e ripristina lo storico. Il ripristino dello schema 1 è stato provato con un backup sintetico prodotto dal bundle precedente e dati di prova.

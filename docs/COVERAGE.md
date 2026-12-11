# Copertura

## Percorso disponibile

Anagrafiche di persone fisiche, archivio Comuni, fabbricati, titolari e quote con intervalli, procedura guidata con bozza esplicita, calcolo, prospetto, anteprima PDF F24, storico, versamenti collegati a un calcolo, backup e ripristino locali. Le rettifiche dei titoli e le variazioni di categoria e rendita preservano la versione precedente. Linux è il target corrente. Windows, Android, iOS e macOS richiedono runner e verifiche specifici.

## Calcoli 2025 e 2026

| Caso | Perimetro |
|---|---|
| Abitazione a disposizione | Categoria A/1–A/9 o A/11, rendita nota, nessuna fattispecie speciale. |
| Abitazione principale esente | A/2–A/7 e A/11, una sola unità, dimora abituale e residenza anagrafica del titolare, senza pertinenze da trattare. |
| Canone libero o concordato | A/1–A/9, contratto registrato. Il ramo concordato riguarda la L. 431/1998, art. 2, comma 3, con abitazione principale del conduttore e requisiti locali verificati. Riduzione nazionale del 25% dell’imposta. |
| Quote e mesi | Una quota, un diritto imponibile, un uso e uno stato catastale applicabile per bene nel periodo dell’anno. Mesi posseduti per più della metà. Parità nel mese e più periodi del contribuente sullo stesso bene generano un blocco. |
| Annuo, acconto e saldo | Acconto calcolato sul primo semestre con aliquota precedente. Residuo determinato dai versamenti registrati. Il calcolo evidenzia residuo ed eccedenza, senza compensazioni. |
| Aliquote e soglia | Milano (F205), prospetti MEF 2025 e 2026 e valori 2024 usati per l’acconto 2025. Negli altri Comuni ordinari, aliquote e soglia annuale documentate dall’utente per ogni combinazione usata. |

Il perimetro esclude A/1, A/8 e A/9 adibite ad abitazione principale, detrazioni, pertinenze, altri fabbricati (incluso gruppo D e quota Stato), terreni, aree, nuda proprietà e diritti atipici, variazioni multiple annuali, agevolazioni diverse da quelle indicate, ravvedimento e regimi IMI, IMIS, ILIA o incerti. I blocchi impediscono il calcolo nel perimetro interessato. I risultati numerici disponibili sono utilizzabili per verifica del dovuto. Tutti gli F24 della versione sono anteprime prive di codice fiscale e marcate in entrambe le copie. L’abilitazione al pagamento richiede la seconda revisione prevista dalla specifica, incluse regole di liquidazione, condizioni locali e mappa dei campi.

## Fonti e aggiornamenti

- Soggetto, base, mensilità, esenzione, riduzione e rate. [Legge 160/2019, art. 1, commi 740–745, 754, 760–762 e 767](https://www.normattiva.it/uri-res/N2Ls?urn:nir:stato:legge:2019-12-27;160) · [Corte costituzionale 209/2022](https://www.cortecostituzionale.it/scheda-pronuncia/2022/209) · [Legge 296/2006, art. 1, comma 166](https://www.normattiva.it/eli/stato/LEGGE/2006/12/27/296/CONSOLIDATED)
- Anagrafe territoriale ANPR, proiezione delle righe utili per il biennio con codice ISTAT e date. SHA-256 dell’originale `2a83f63414e43eae4ceba69b3c752d41fe8d091ff5a793fed3a5733041535530`. L’elenco MEF segnala possibili fusioni con aliquote differenziate. [Ministero dell’Interno, ANPR](https://www.anagrafenazionale.interno.it/wp-content/uploads/ANPR_archivio_comuni.csv) · [MEF, elenchi 2026](https://www1.finanze.gov.it/finanze2/dipartimentopolitichefiscali/fiscalitalocale/nuova_imu/dati/download.htm?anno=2026)
- Manifest dei prospetti con fonti, pubblicazione e SHA-256 in [data/mef-milano.json](../data/mef-milano.json). Le annualità 2025 e 2026 sono state confrontate con le informative comunali. [Milano 2025](https://www.comune.milano.it/documents/20126/506584030/Informativa%2BIMU%2Banno%2B2025.pdf/ac9d1537-229d-390b-f098-aaa4ba2a5d04?t=1749466829869) · [Milano 2026](https://www.comune.milano.it/documents/20118/1022872/Informativa%2BIMU%2Banno%2B2026.pdf/2bc33db6-b030-7bf8-af67-3e462a52ff4b?download=true&t=1792146226726&version=3.0) · [Relazione sulla gestione 2024, p. 39](https://www.comune.milano.it/documents/20118/1368143/Relazione%2Bsulla%2Bgestione%2B2024.pdf/cee896d5-69fc-c8a1-54fe-85dd504e195c#page=39)
- F24 semplificato, modello in pubblico dominio pubblicato da Novate Milanese, usato a 300 dpi come sfondo A4 delle due copie. SHA-256 del modello originale `54d19bde466846da94579ef7bf7609e20f70146401e9fc3df324861461146167`. [Modello](https://comune.novate-milanese.mi.it/documenti/2160159/modello-f24-semplificato) · [Provvedimento 74461/2012](https://def.finanze.it/DocTribFrontend/getContent.do?id=%7B178C882C-D254-4B2B-BD1A-A612976801B1%7D) · [Tributo 3918](https://www1.agenziaentrate.gov.it/servizi/codici/ricerca/SezioneEntiLocali.php?CT=3918)

`tools/mef_catalog.py` proietta CSV ANPR e MEF. `tools/mef_rates.py` importa i PDF elencati nel manifest con `pdftotext` e blocca documenti o strutture inattesi. Entrambi leggono file locali e scrivono JSON su stdout. Gli asset aggiornati con l’app attivano un nuovo catalogo validato all’apertura. L’importazione di pacchetti fiscali esterni firmati e quella automatica delle aliquote di altri Comuni restano da realizzare.

Il font Roboto dei PDF è incluso con la relativa licenza Apache 2.0 in `app/assets/Roboto_LICENSE.txt`.

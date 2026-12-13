# IMU Manager · specifica di progetto

Applicazione locale open source (MIT per il codice del repository). Il primo rilascio deve rendere utilizzabile un perimetro fiscale piccolo e dichiarato. L'estensione della copertura avviene per anno, territorio, operazione e fattispecie verificati. Il documento definisce l'architettura, non certifica alcuna annualità.

## 1. Componenti e dipendenze

| Percorso previsto | Responsabilità e direzione delle dipendenze |
|---|---|
| `crates/imu-core/` | Libreria Rust pura. Tipi del dominio fiscale, compilazione del pacchetto JSON in regole tipizzate, controllo copertura, valutazione e traccia. Nessun filesystem, rete, database, orologio o stato globale mutabile. Serde per i DTO, razionali di precisione arbitraria per i calcoli. |
| `crates/imu-ffi/` | Adattatore sottile cdylib/staticlib che dipende dal core. Decodifica, limiti delle risorse e gestione della memoria al confine C. Il futuro gestionale può usare lo stesso core o la stessa ABI. |
| `app/` | Applicazione Flutter. In `lib/`, organizzare `people/` e `assets/` per dominio riusabile, `imu/` per procedura e storico, `storage/` per SQLite e migrazioni, `native/` per dart:ffi e `reports/` per PDF. Un servizio applicativo compone i dati, invoca il motore e salva il risultato. I moduli riusabili non importano IMU. |
| `data/` | Schemi JSON, pacchetti fiscali pubblici, manifest e riferimenti ai modelli ufficiali, distinti per versione. Distribuire asset di terzi solo con condizioni di riuso verificate. |
| `fixtures/` | Scenari sintetici condivisi, attesi indipendenti e relative fonti. Separare esplicitamente pacchetti dimostrativi e pubblicabili. |

Un workspace Cargo e una sola app Flutter. Usare SQLite tramite Drift sul lato Dart, con due connessioni e migrazioni indipendenti. La UI legge modelli di vista e invoca comandi applicativi. I widget e il generatore PDF non scelgono aliquote, arrotondamenti o codici tributo. FFI su isolate di lavoro per le operazioni onerose. Distribuire una libreria per ABI assieme all'app su Linux, Windows e Android. Mantenere portabili core, percorsi applicativi e contratto C per successivi bundle macOS e linking iOS. Nessun servizio remoto richiesto.

## 2. Modello relazionale e temporale

Lo schema privato 5 aggiunge conti, titolari, conto preferito con vincolo di cointestazione, conferme di F24 da pagare, ravvedimenti da esportare e preferenza QR. Gli aggiornamenti e il ripristino passano per le migrazioni transazionali esistenti. Gli snapshot nuovi includono la denominazione storica dei Comuni e l’anagrafica necessaria all’anteprima.

PK indica la chiave primaria. Gli identificativi privati sono UUID generati localmente. Date civili ISO Gregoriane senza fuso per gli effetti fiscali, istanti UTC per registrazione e audit. Ogni intervallo vale da `dal` incluso ad `al` escluso, con fine nulla per un periodo aperto. La UI che chiede l'ultimo giorno incluso lo converte una sola volta. Separare efficacia e conoscenza del dato. Un atto pubblicato dopo la decorrenza conserva entrambe le date.

### public.sqlite

Catalogo installato da asset verificati, aperto in sola lettura durante l'uso. Le PK delle righe di catalogo includono la release. Nessun riferimento a persone, immobili privati o ricerche dell'utente.

| Relazione | Chiave e contenuto |
|---|---|
| release | PK hash del manifest, versione formato, data di pubblicazione, versione minima interprete, digest di ciascun asset. |
| fonte | ID nella release, autorità, estremi atto, articolo/pagina/riga, URL, data acquisizione e pubblicazione, hash del documento acquisito e riferimento all'originale conservato secondo licenza. |
| territorio | ID stabile, codice catastale, codice ISTAT, nome, provincia, regime, dal/al, fonte. Versionare cambi di codice, confini e fusioni. Un codice deve risolversi univocamente alla data di interesse. |
| pacchetto | ID e versione immutabili, digest, JSON originale, anno/intervallo, ambito, fonti. Include regole nazionali, copertura e parametri verificati. |
| parametro_locale | ID, territorio, anno, selettore tipizzato di fattispecie, fase, intervallo, valore con unità, fonte, estremi e pubblicazione della delibera/prospetto. Le righe sono la proiezione indicizzata degli asset dichiarativi della release. |
| modello | ID, variante F24, versione, validità, fonte, hash PDF e versione mappa dei campi. Codici tributo e loro condizioni di utilizzo fanno parte del pacchetto. |

Installare un nuovo catalogo in staging, validare manifest, schema, integrità SQLite e riferimenti, poi attivarlo per i nuovi calcoli con sostituzione atomica a connessioni chiuse. Conservare il precedente fino all'attivazione riuscita. Il digest rileva alterazioni, l'autenticità deriva dalla distribuzione con l'app o da un manifest firmato verificato con chiave pubblica inclusa per gli aggiornamenti indipendenti. L'app importa file locali. Il percorso on demand cerca prima il dato locale, poi interroga il portale ufficiale solo con codice catastale e anno. Conserva separatamente indice, prospetto intero, digest, URL, pubblicazione, data di acquisizione, esito di efficacia e righe estratte. Distingue rete indisponibile, assenza, inefficacia e lettura ambigua. Proroghe e aliquote base si attivano solo per le condizioni documentate. Mantiene disponibile offline il dato acquisito. L’utente completa soltanto il dato mancante e risolve le discordanze con le integrazioni manuali.

I pacchetti fiscali firmati possono essere pubblicati indipendentemente dagli eseguibili. Il catalogo territoriale distribuito rimane in sola lettura. Il calcolo usa il pacchetto fiscale attivo e conserva le regole applicate nello snapshot. Il formato e il flusso di aggiornamento sono descritti nelle [istruzioni di pubblicazione](FISCAL-PACKAGES.md).

### private.sqlite

Foreign key attive su ogni connessione. Relazioni figlie con cancellazione impedita finché referenziate. Le tabelle modificabili hanno revisione intera, istanti di creazione/ultima modifica e tombstone. Aggiornamento condizionato alla revisione letta, incremento e scrittura delle righe dipendenti in un'unica transazione. Questo prepara un futuro adattatore CloudSyncDB con identità indipendenti dal dispositivo. Trasporto, merge e protocollo remoto sono rinviati.

| Relazione | Campi essenziali oltre alla PK |
|---|---|
| persona | Tipo soggetto, nome/cognome o denominazione, dati di nascita, CF, domicilio fiscale. Campi identificativi incompleti ammessi in bozza. CF normalizzato univoco fra identità attive se presente. |
| bene | Identità patrimoniale stabile, tipo (fabbricato, terreno, area), descrizione. |
| stato_catastale | FK bene, intervallo, territorio di riferimento, sezione/foglio/particella/subalterno, categoria, rendita/reddito dominicale o valore area e unità, provenienza. |
| titolo | FK bene e persona, tipo di diritto (anche nuda proprietà e usufrutto), quota numeratore/denominatore, intervallo, riferimento all'atto. Registrare anche i titoli non impositivi. |
| legame_bene | FK ai due beni, tipo (es. pertinenza), intervallo, evidenza. |
| fatto_imu | FK bene e/o persona secondo il tipo di fatto, intervallo, chiave e valore secondo vocabolario tipizzato del core, evidenza o dichiarazione datata. Esempi: utilizzo, residenza, dimora abituale, locazione, inagibilità. Assenza significa sconosciuto. |
| integrazione_locale | Territorio, anno, fase, selettore e parametro secondo schema pubblico, valore, unità, fonte documentale puntuale, data e motivazione. Conservare nel privato e distinguere nel prospetto. |
| bozza | Ambito anno/persona/operazione, passo e risposte incomplete, revisione. |
| calcolo | Persona, anno, operazione e perimetro, istante, versioni ABI/protocollo/core, release, hash input e output, snapshot integrale di richiesta (inclusi i dati pubblici utilizzati) e risposta, eventuale ID calcolo precedente. Append-only. |
| documento | FK calcolo, tipo/versione modello e mappa, byte PDF, hash, istante. L'originale emesso rimane consultabile dopo ogni aggiornamento. |
| versamento | Persona, data effettiva, estremi/quietanza facoltativi, importo totale, eventuale riferimento alla registrazione stornata. Registrazione esplicita, anche senza un calcolo locale. |
| riga_versamento | FK versamento, territorio, tributo, beneficiario, anno, rata, componenti pagate e importo, FK facoltativa alla riga logica del calcolo tramite (calcolo_id, chiave_riga). |

Per le relazioni con intervallo conservare le rettifiche con ID di versione, istante di registrazione e istante di sostituzione. Chiudere la versione precedente e inserire le nuove nella stessa transazione. Interrogare a data fiscale e, per la ricostruzione, a istante di conoscenza. Per ogni bene e giorno deve esistere al massimo uno stato catastale corrente. Controllare sovrapposizioni di titoli della stessa persona/bene/diritto e di fatti a valore singolo con la stessa chiave e ambito. Indicizzare FK e chiavi degli intervalli, validare le intersezioni in transazione di scrittura prima del commit. Lacune ammesse in archivio bloccano le operazioni che richiedono il dato.

Quota ridotta ai minimi termini, denominatore positivo, valore in (0,1]. Verificare su ogni tratto omogeneo che le quote nella stessa classe di diritti concorrenti non superino l'intero. Proprietà gravata e usufrutto possono coesistere. Il core risolve il soggetto passivo con regola documentata. Esplicitare quote di terzi fuori archivio e fatti ignoti quando influiscono sul risultato. Nessuna redistribuzione automatica del residuo.

Memorizzare importi pagati in centesimi interi e valori fiscali esatti come coppie di interi canonici in testo con unità. Controllare che la somma delle righe pagate coincida con la testata. Storni e correzioni contabili tramite movimenti collegati e transazione unica, con prevenzione del doppio storno. Le righe logiche dei calcoli sono identificabili nello snapshot; validare l'esistenza della chiave all'associazione. Nessuna FK tra file SQLite. Risolvere i riferimenti pubblici per ID/versione e digest durante la composizione dello snapshot.

Backup esplicito mediante API di backup consistente SQLite, con tutti i PDF e snapshot privati, manifest di versione e hash. Conservare anche il catalogo attivo nel backup per la ripresa offline. Ripristinare in staging, verificare digest, compatibilità, integrità e FK, migrare una copia, chiedere conferma prima di sostituire i dati. A connessioni chiuse attivare la coppia come una generazione mediante un unico puntatore atomico, conservando la precedente per recupero. File in directory privata dell'app, esclusione dai backup cloud automatici di piattaforma. Esportazione locale esplicita con avviso che il file contiene dati personali in chiaro.

## 3. Contratto del motore e della FFI

Due operazioni del core: validare un bundle e valutare una richiesta immutabile con quel bundle. L'adattatore espone ABI C v1: `imu_abi_version() -> uint32_t`, `imu_call_v1(const uint8_t *in, size_t len, ImuBuffer *out) -> int32_t`, `imu_free_v1(ImuBuffer buf)`. ImuBuffer contiene puntatore e lunghezza in quest'ordine (`uint8_t*`, `size_t`). Input UTF-8 preso in prestito per la durata della chiamata; output allocato da Rust e liberato esattamente una volta da Dart dopo la copia. Output azzerato all'ingresso se valido. Stato C zero per risposta JSON completa, diverso da zero per errore di trasporto/interno, senza buffer posseduto. Validare puntatori nulli e lunghezze, intercettare panic al confine, nessuna eccezione attraverso l'ABI.

| Messaggio JSON v1 | Campi e significato |
|---|---|
| Busta | `protocol: 1`, `op: validate_bundle / calculate`, `payload`. Verificare ABI prima della prima chiamata. Rifiutare versioni e campi sconosciuti con diagnostica strutturata. |
| validate_bundle | Manifest, pacchetti, tabelle pubbliche pertinenti, provenienza delle integrazioni. Risposta validata con digest oppure elenco errori. La validazione strutturale non attribuisce verifica normativa. |
| calculate | Stesso bundle, anno, operazione (annuale, acconto, saldo), data di valutazione esplicita, eventuale data pagamento prevista e obbligazione originaria, soggetto pseudonimo e lista completa dei beni nel perimetro dichiarato, stati/titoli/fatti/relazioni temporali e dati di anni precedenti. Per il saldo indicare la modalità di acconto e inviare tutti i movimenti effettivi pertinenti disponibili, con il riferimento di quietanza rappresentato da un flag. Dichiarare la completezza per soggetto/Comune. CF, nomi, indirizzi e PDF restano fuori dal core. |
| ravvedimento | Bundle con tassi, scadenze e coefficienti tipizzati. Obbligazione per Comune, tributo, rata e anno, data prevista, condizioni ostative, capitale originario e movimenti riconciliati. Restituisce capitale, sanzione, interessi per periodo e rigo F24 oppure una diagnosi. |
| Risposta calculate | Unione discriminata `ok / blocked / invalid`. Con ok: identificativi digest e versione core, esiti per soggetto/bene/periodo, righe aggregate per Comune/beneficiario/tributo/anno/fase, base, lordo, agevolazioni, detrazioni, dovuto, pagato, residuo, eventuali interessi e sanzioni, istruzioni F24 tipizzate, traccia. Importi eccedenti a credito evidenziati separatamente; compensazione solo se supportata. Un'esenzione verificata ha motivazione e importo zero. |
| Diagnostica | Codice stabile, percorso del dato, soggetto/bene/periodo interessati, fonte/regola ove applicabile, eventuale campo da chiedere. `invalid` per input malformato o incoerente; `blocked` per fatti mancanti, copertura insufficiente o incertezza fiscale. Entrambi privi di importi utilizzabili e righe F24. Traduzione e azioni di correzione in Flutter. |

Una richiesta riguarda un contribuente. L'app può prepararne più di una. Un blocco in un bene impedisce l'emissione per l'intero perimetro richiesto. Perimetri parziali esplicitamente etichettati possono servire all'analisi, ma non autorizzano F24 finché l'aggregazione necessaria è incompleta. Le operazioni annue non assumono che l'acconto sia stato versato. Distinguere acconto dovuto, movimenti effettivi e omissioni da regolarizzare senza addebitarle due volte. Un ravvedimento richiede date e importi della violazione, versamenti intervenuti, condizioni di ammissibilità, tassi e disciplina applicabile a ciascun intervallo. Il giornale conserva capitale, interessi, sanzione e totale effettivo della quietanza. La liquidazione ordinaria riconcilia soltanto il capitale. Una simulazione cambiando data non modifica il giornale. Una registrazione ricontrolla i movimenti attivi prima di salvare.

Serializzare numeratori e denominatori come stringhe decimali canoniche, denominatore positivo, zero come 0/1. Nessun float. Date e unità esplicite; intervalli e collezioni ordinati per chiavi stabili prima della valutazione. Traccia ordinata con ID passo, riferimenti ai predecessori, operandi/unità, risultato esatto, arrotondamento, regola/versione e fonti. Canonicalizzare JSON con RFC 8785 dopo normalizzazione delle collezioni non ordinate, usare SHA-256. I metadati di salvataggio e gli hash stessi sono esterni ai byte di cui si calcola il digest. Uguale richiesta normalizzata e uguale versione del core devono produrre identico output su tutte le piattaforme.

## 4. Regole dichiarative

Un bundle è chiuso e autocontenuto. Il manifest dichiara `schema_version`, ID e versione contenuto, intervalli di efficacia e conoscenza, regimi, operazioni, capacità minime dell'interprete, fonti, parametri e matrice di copertura. Ogni regola dichiara ID stabile, versione, fase, ambito, condizione, effetto e citazioni. La grammatica usa oggetti a discriminante e chiavi ammesse per variante. Esempio di una sola regola sintetica, con riferimenti risolti dal bundle dimostrativo:

```json
{
  "id": "demo.seleziona_aliquota",
  "version": 1,
  "phase": "aliquota",
  "scope": "demo.ordinario",
  "when": {"op": "eq", "fact": "bene.tipo", "value": "fabbricato"},
  "effect": {"op": "select_rate", "parameter": "demo.aliquota"},
  "sources": ["demo.fonte"]
}
```

Vocabolario chiuso in Rust. Tipi primitivi: booleano, enum di dominio, data, intero, quota, aliquota (frazione dell'unità), denaro EUR, quantità e durata con unità. Ogni parametro locale conserva anche valore e unità originali, ad esempio per mille, più la conversione esatta. Predicati ammessi: confronti tra tipi compatibili, appartenenza a enum, intervallo di date, all/any/not. Logica a tre valori: falso domina all, vero domina any, not preserva ignoto. Un ignoto che può cambiare la selezione o l'importo genera una richiesta di dati. Una condizione irrilevante per il ramo scelto non genera domande.

| Fase ordinata | Effetti disponibili |
|---|---|
| Ammissibilità | Identificare regime e copertura, risolvere soggettività, esenzione o blocco. |
| Periodizzazione | Intersecare anno, titoli, fatti, stati e vigenze. L'operatore versionato di attribuzione mesi tratta insieme gli eventi dello stesso mese, incluse parità e trasferimenti. Evitare di contare più volte un mese spezzato. |
| Base e aliquota | Selezionare metodo ammesso (es. base catastale), parametro di rivalutazione, moltiplicatore, fattore di riduzione e aliquota applicabile. Ogni operatore accetta solo i tipi e le unità della propria firma. |
| Liquidazione | Applicare quota e periodo, benefici e detrazioni con ambito/limite espliciti, ripartizione tra beneficiari, aggregazione per chiave fiscale. Dichiarare per ogni arrotondamento gruppo, modalità, precisione e punto di applicazione. |
| Rata e pagamento | Selezionare metodo di acconto/conguaglio, scadenze, soglie, codici tributo e istruzioni di riga. Per ravvedimento selezionare operatori e parametri temporali per interessi, sanzioni e imputazione dei pagamenti. |

Ogni effetto scrive uno slot tipizzato della fase. Il contratto Rust dello slot dichiara cardinalità, sorgenti leggibili e gruppo di esclusione. Una scelta obbligatoria richiede esattamente un candidato; priorità normative solo come relazione esplicita di deroga con fonte, senza cicli e con lo stesso slot. I benefici cumulabili dichiarano compatibilità bilaterale, ordine e operatore di composizione. Conflitto irrisolto, soglia o strategia mancante, ciclo o combinazione senza copertura bloccano. Il valore neutro deve essere previsto dal ramo verificato. Una fonte manuale può completare un parametro in uno slot supportato con documento e periodo verificabili; una discordanza con il dato ufficiale richiede risoluzione documentata prima dell'uso. Non abilita un territorio, un operatore o una copertura.

Validare in ordine: limiti di byte/profondità/nodi dichiarati dall'interprete, JSON UTF-8 senza chiavi duplicate, JSON Schema chiuso per la versione, deserializzazione in enum Rust, integrità riferimenti e fonti, tipi/unità/range, intervalli e chiavi, compatibilità interprete, conflitti/ambiguità staticamente rilevabili, fixture della matrice prima di pubblicare. Ricontrollare cardinalità e copertura sul caso concreto. Il valutatore visita solo fasi ordinate e collezioni finite, con limite di lavoro e dimensione degli interi e con errore esplicito al superamento. Vietati script, SQL, accesso a I/O, ricorsione e formule testuali. Nuovi valori, intervalli e combinazioni degli operatori conosciuti viaggiano in JSON; una nuova nozione giuridica o un nuovo algoritmo richiede un operatore Rust con firma, versione e fixture.

## 5. Funzioni, percorsi e completamento

- **Ingresso.** Avvio offline, scelta di anno e persona, ripresa bozza. Consentire più persone sullo stesso bene con una sola scheda patrimoniale. Mostrare fin dall'inizio anno e territori supportati e lo stato delle fonti.
- **Raccolta.** Chiedere prima «In quale Comune?», poi «Che diritto hai?», «Quale quota?», «Da quando?». Dopo la classificazione proporre soli campi pertinenti attraverso i codici di diagnostica del core. «Non so» salva la bozza. Anteprima grafica dei periodi con equivalente testuale, riepilogo modificabile e ritorno al campo. Modalità avanzata con tabelle di quote, intervalli, parametri e fonti, sugli stessi comandi e validazioni.
- **Revisione.** Prima della liquidazione confermare beni inclusi, completezza del perimetro, anno e rata. Per il saldo scegliere tra acconto teorico assunto regolarmente versato, importi effettivi dichiarati o documentati e acconto irregolare. Proporre gli importi già registrati quando presenti. Conservare la scelta nello snapshot. Acquisizione manuale guidata di un parametro con unità, delibera e pagina. Mostrare provenienza ufficiale/manuale accanto al risultato. Per un blocco indicare bene, periodo, motivo e dato da correggere, oppure dichiarare la fattispecie fuori copertura. Nessun comando di forzatura.
- **Risultato.** Presentare dovuto, pagato e residuo per Comune e rata. Il prospetto analitico locale, consultabile ed esportabile in PDF, collega ogni riga ai beni, periodi, basi e regole. Storico immutabile con ricalcolo in nuova revisione e confronto per riga. Registrare un pagamento parziale o totale con data e ripartizione, riconciliare anche versamenti pregressi. La creazione del PDF non genera movimenti.
- **F24.** Usare come sfondo il PDF ufficiale verificato per versione e sovrapporre localmente i dati mediante mappa di campi/coordinate validata. Completare anagrafica, codice ente, tributo, anno, numero immobili, flag di rata/ravvedimento/variazione, detrazione e importi secondo le istruzioni della variante. Riconciliare righe e totali con l'output, verificare capienza, leggibilità e gestione delle copie. Impaginazione su più modelli solo quando verificata; altrimenti blocco di emissione con motivo. Separare le cause documentali (es. CF mancante) dal calcolo fiscale già valido. Salvare PDF con il suo snapshot, poi esportare su percorso scelto. Nessun invio o disposizione di pagamento.
- **Interazione.** Mobile a singolo passo con azione principale raggiungibile, desktop a elenco e dettaglio con riepilogo persistente. Etichette brevi, unità visibili, aiuto contestuale su focus, tocco e tastiera. Errori e blocchi sempre leggibili senza tooltip o colore. Focus prevedibile, semantica per lettori di schermo, testo ridimensionabile al 200% senza perdita di azioni, contrasto WCAG AA e controlli tattili di almeno 48 pixel logici.
- **Privacy.** Nessun account, telemetria, pubblicità, font remoti o SDK di analisi. Nessuna trasmissione di dati personali. Diagnostica locale per codice tecnico senza payload o CF. Esportazione e ripristino attivati dall'utente. Il futuro gestionale riusa domini, servizio applicativo e core senza obbligare l'app autonoma a un account.

Un incremento fiscale è completo quando ciascuna cella dichiarata supportata ha evidenze e fixture approvate, output riconciliato e percorso offline utilizzabile. Per il rilascio verificare almeno inserimento guidato e avanzato equivalenti, modifica di una quota in corso d'anno, blocco prima dell'F24 per dato ignoto o regime speciale, corrispondenza visiva del modello e delle somme, storico invariato dopo aggiornamento e recupero integrale dopo ripristino. Provare gli stessi vettori su Linux, Windows e Android; verificare flusso principale con tastiera, lettore di schermo e ingrandimento.

## 6. Sequenza operativa

1. **Chiudere una cella verticale.** Scegliere una singola annualità conclusa, un Comune in regime ordinario, fabbricato a base catastale, persona fisica con piena proprietà per l'intero anno e operazione annuale. Reperire fonti e risultato indipendente, definire esclusioni esplicite. Preparare una fixture positiva e varianti bloccate (dato mancante, regime diverso). Dati dimostrativi sempre marcati, esportazione pagabile disabilitata.
2. **Attraversare il confine nativo.** Implementare i soli tipi, operatori e bundle della cella, risposta e traccia. Riprodurre il vettore Rust dalla chiamata Flutter su Linux prima di ampliare il vocabolario.
3. **Chiudere il ciclo locale.** Due file SQLite, persona, bene, stato, titolo, procedura breve, calcolo, snapshot, prospetto e riapertura dello storico dopo riavvio. Questo è il primo prototipo end-to-end.
4. **Dal calcolo al documento.** Estendere la stessa cella ad acconto e saldo documentati, includendo i dati dell'annualità precedente quando richiesti. Verificare tabella tributi, arrotondamenti e modello F24 ufficiale con un confronto indipendente. Aggiungere registrazione pagamento, riconciliazione e backup/ripristino. Consegnare un percorso offline da archivio vuoto a PDF e quietanza registrata.
5. **Ampliare per rischio.** Portare subito il percorso verticale su Windows e Android. Poi quote, più titolari, diritti concorrenti, variazioni infrannuali, pertinenze, detrazioni, benefici/incompatibilità, categorie con quota Stato, terreni/aree e ravvedimento per intervalli. Attivare ciascuna combinazione solo con criteri del §7. iOS e macOS seguono dopo la verifica di packaging, storage e accessibilità.

## 7. Fonti e matrice di copertura

Per ogni nuova cella il curatore registra imposta, territorio, anno, fase, tipo soggetto/bene/diritto, condizioni incluse ed escluse, interazioni con altre celle, stato, fonti puntuali, data di verifica, ID regole e fixture. Stati ammessi: pianificata, in verifica, supportata, bloccata. Solo «supportata» autorizza il percorso corrispondente; una combinazione di due casi verificati singolarmente richiede evidenza della loro interazione. Conservare il motivo dei blocchi. Dichiarare il regime per territorio e periodo prima di applicare regole ordinarie; prevedere blocchi distinti per IMI, IMIS, ILIA e territorio non risolto.

| Controllo | Procedura ed evidenza |
|---|---|
| Disciplina nazionale | Partire dalla legge 160/2019, art. 1, commi 738 e seguenti, ricostruire il testo applicabile alla data, modifiche, transitori, pronunce e atti attuativi pertinenti alla sola cella. Registrare articolo, comma, decorrenza e ragione dell'interpretazione. [Normattiva, legge 160/2019](https://www.normattiva.it/uri-res/N2Ls?urn:nir:stato:legge:2019-12-27;160) |
| Identità territoriale | Verificare denominazione, codice e variazioni presso l'Agenzia delle Entrate, quindi il regime nella normativa territoriale vigente. Non inferire il regime dal solo nome del Comune. [Archivio Comuni e Stati esteri](https://arcom.agenziaentrate.gov.it/CitizenArCom/) |
| Aliquote e fattispecie locali | Consultare l'annualità pertinente sul portale del Dipartimento delle Finanze, archiviare prospetto/delibera e regolamento necessari, verificare pubblicazione, efficacia, eventuali rettifiche e disciplina della rata. La data di download non determina la vigenza. In mancanza di atto usare una regola di continuità solo se documentata per la cella. [Archivio MEF, esempio di annualità](https://www1.finanze.gov.it/finanze2/dipartimentopolitichefiscali/fiscalitalocale/nuova_imu/dati/download.htm?anno=2026) |
| F24 e ravvedimento | Verificare modello e istruzioni correnti, risoluzioni e codici per ciascuna riga e beneficiario. Per ritardi verificare separatamente violazione, transitori sanzionatori, ammissibilità, tassi per periodo e scadenze. Acquisire tali fonti prima di abilitare l'operazione. [Agenzia delle Entrate, sezione IMU F24](https://www1.agenziaentrate.gov.it/servizi/codici/ricerca/SezioneEntiLocali.php) · [Esempio ufficiale di modello](https://telematici.agenziaentrate.gov.it/pdf/ModF24_1copia.pdf) |

Conservare per ogni cella almeno un calcolo atteso ricostruito dalle fonti indipendentemente dal motore, i confini di validità e un caso che deve bloccarsi. Per periodizzazione verificare cambi nel mese, parità, anno bisestile e trasferimenti; per benefici verificare capienza e incompatibilità; per riparto e rate riconciliare prima e dopo arrotondamento; per ravvedimento attraversare cambi di tasso/regime e pagamenti parziali. Verificare determinismo anche permutando l'ordine degli input. Un secondo revisore controlla fonte, interpretazione e attesi prima della pubblicazione come supportata. Un aggiornamento produce nuova release e confronto degli esiti nelle celle interessate. Se emergono contrasti irrisolti sospendere la cella nei nuovi pacchetti, preservare lo storico e rendere visibile la revisione all'utente.

## Implementazione iniziale

[docs/COVERAGE.md](COVERAGE.md) riporta i casi e i blocchi effettivi. La versione iniziale usa un vocabolario chiuso per l’uso e la categoria dei fabbricati. La validazione Rust per deserializzazione stretta e vincoli semantici è l’unica definizione eseguibile del formato v1. Le pubblicazioni indipendenti richiederanno uno schema di distribuzione e verifica delle firme. Le migrazioni iniziali Drift usano DDL esplicito, così gli intervalli e i vincoli SQLite sono leggibili nel repository. Il ripristino attiva il catalogo dell’app installata, mentre ogni calcolo conserva il bundle usato. Il modello definitivo mantiene il PDF vettoriale ufficiale e vi sovrappone i campi verificati su entrambe le copie. L’anteprima mantiene il contrassegno. Il PDF non attesta un versamento. I tracciati telematici, l’invio automatico e l’addebito bancario sono fuori perimetro.


Le date civili si inseriscono in formato italiano, con calendario facoltativo, e si salvano in ISO. L’inizio del possesso convenzionale va marcato separatamente dalla data effettiva. Un calcolo può usare una data convenzionale solo per periodi coperti dalla dichiarazione di possesso già in essere. Il collegamento fra diritti complementari è facoltativo, raggruppa porzioni riconosciute e non cambia la validazione fiscale. Le anagrafiche possono appartenere a più gruppi organizzativi senza duplicare soggetti o immobili.

La posizione dell’archivio attivo è separata dai dati. `IMU_DATA_DIR` prevale sulla preferenza. Dopo validazione e apertura della destinazione si attiva il nuovo percorso. Il ripristino installa una generazione nuova, mantenendo la precedente, e incorpora i prospetti e cache MEF con checksum. Le fonti pubbliche in cache restano distinte dal database privato.

### Calcolo, documenti ed esportazioni

La versione 1 del dettaglio conserva nel risultato Rust la base e la quota mensile, le fonti e gli importi lordi esatti per immobile, fase e tributo. Ogni rigo conserva detrazione, azzeramento per soglia, arrotondamento, acconto sottratto, versamenti e importo F24. La schermata e il PDF usano la stessa rappresentazione. Lo storico legge i risultati conservati e indica l’assenza di dettaglio negli snapshot precedenti.

La presentazione aggrega i periodi omogenei e usa i centesimi per gli importi visibili. Il saldo individuale è quello liquidato se il rigo è attribuibile a un solo immobile. Per i righi condivisi si mostra il contributo teorico e si espongono a parte le rettifiche fino al totale liquidato per Comune e tributo. La rigenerazione esplicita del dettaglio storico usa gli input salvati con il loro pacchetto fiscale e richiede la corrispondenza del digest, dei righi e del residuo originale. La ricostruzione serve alla consultazione e al PDF del riepilogo.

PDF e F24A0 usano la stessa selezione di righi validati. L’esportazione telematica scrive in Rust i record A/M/V/Z del profilo contribuente con un massimo di quattro righi EL per record V e una sola detrazione per V. I dati personali e i conti restano locali. Il destinatario prepara il file in File Internet. Il PDF vettoriale usa il modello AdE per entrambe le copie, con sovrastampe rosse sulle anteprime. L’allegato F24Q2 facoltativo è una pagina abbinata a ciascuna delega definitiva. [Attribuzioni e riferimenti](F24-ATTRIBUTION.md)

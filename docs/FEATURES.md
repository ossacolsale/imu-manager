# Funzionalità di IMU Manager

La guida descrive le funzionalità della v0.6.0 per Windows e Linux. Le annualità supportate sono il 2025 e il 2026. Per le fattispecie fiscali, le fonti e i limiti di applicazione consulta la [copertura IMU](COVERAGE.md).

## Archivio patrimoniale

- **Persone** raggruppa i contribuenti, anche per nucleo familiare, e mostra le loro quote e i periodi di possesso. Registra conti e cointestatari. L’identità del contribuente è verificata al momento di generare documenti pagabili.
- **Immobili** raccoglie fabbricati, terreni e aree edificabili in più Comuni. Ogni bene conserva titoli, quote, cointestazioni, utilizzi e dati catastali storici. Si possono collegare diritti complementari, come nuda proprietà e usufrutto, e archiviare un bene mantenendo i periodi rilevanti.

## Variazioni patrimoniali

- **Registra una variazione** gestisce più quote, immobili e titolari nella stessa operazione. Per compravendite, donazioni e successioni con quote definite puoi indicare anche una controparte esterna. Il riepilogo mostra quote residue e acquisite prima del salvataggio.
- **Abitazione principale e pertinenze.** Il cambio usa le date individuali di residenza e dimora. Il programma propone le vecchie posizioni e chiede la nuova destinazione. Controlla il diritto del titolare e il limite delle pertinenze, comprese quelle accatastate insieme alla casa.
- **Locazioni, comodati e dati catastali.** Un nuovo contratto o conduttore richiede nuove conferme sui requisiti pertinenti. Una modifica dello stesso contratto conserva le conferme ancora valide. Puoi registrare cambi di diritto reale, condizioni fiscali e nuove visure. Il consolidamento guidato per estinzione dell’usufrutto richiede due titoli complementari già collegati sulla stessa quota.
- **Decorrenze e storico.** L’app conserva la data dell’evento e la decorrenza fiscale. Per una variazione inframensile con possesso e quota invariati usa un criterio locale verificato o la scelta documentata dall’utente nei casi rappresentabili. [Fonti e casi fuori copertura](COVERAGE.md)

## Calcolo IMU e regole comunali

**Calcolo** distingue acconto, saldo e imposta annua per contribuente e Comune. Il dettaglio mostra quote, mesi, basi imponibili, aliquote e annualità delle fonti, riduzioni, detrazioni, soglie e arrotondamenti. Il riepilogo si può esportare in PDF, anche con formule e riferimenti.

L’app acquisisce prospetti e regolamenti disponibili nell’archivio del Ministero dell’Economia e delle Finanze (MEF). Le richieste contengono solo codice catastale e anno. Per il saldo verifica la pubblicazione applicabile e conserva i documenti consultati. Se mancano dati, chiede soltanto quelli pertinenti, come aliquota, soglia o condizione di un’agevolazione, con il riferimento all’atto. Le condizioni non verificabili sospendono l’emissione pagabile. [Fonti ministeriali e perimetro fiscale](COVERAGE.md#fonti-e-aggiornamento)

## Versamenti e ravvedimento operoso

Registra i versamenti e le quietanze. Il saldo distingue l’acconto assunto regolare, registrato o irregolare e riconcilia gli importi. Lo storico conserva le ipotesi e i documenti già emessi.

Il ravvedimento pagabile parte dalla rata di una liquidazione attuale. L’app verifica il capitale residuo e applica sanzioni e interessi secondo le regole disponibili. Se il criterio sanzionatorio deve essere verificato, puoi confrontare gli importi e documentare la disciplina applicabile. Una quietanza tardiva che può modificare il saldo richiede di distinguere capitale, sanzioni e interessi. Per una data trascorsa rimangono disponibili il prospetto e la registrazione di un versamento effettuato. La data viene ricontrollata prima di una nuova emissione. [Condizioni e limiti del ravvedimento](COVERAGE.md#f24-e-blocchi)

## Modelli F24

- **PDF e righi.** Genera il modello F24 semplificato, copia i righi o consulta un’anteprima. Una nuova delega pagabile richiede un calcolo fiscalmente attuale. La simulazione è identificata nell’app.
- **F24A0.** Esporta il file per il servizio File Internet di Desktop Telematico. L’eventuale IBAN italiano va confermato per il contribuente. Dopo aver confermato la data prevista, controlla il tracciato e predisponi il file in File Internet. Trasmetti il file predisposto dal portale dell’Agenzia delle Entrate e verifica ricevuta e addebito. Nello ZIP ogni file è una fornitura per il singolo contribuente.
- **F24Q.** Attiva nelle opzioni la pagina QR sperimentale allegata al PDF. La pagina contiene i dati fiscali della delega ed è leggibile da chiunque vi abbia accesso. [Attribuzioni e riferimenti F24](F24-ATTRIBUTION.md)
- **Esporta F24 per gruppo.** Seleziona contribuenti, anno e rata o data di versamento. Puoi esportare acconti, saldi e ravvedimenti confermati con i requisiti verificati. I formati comprendono PDF individuali in cartella o ZIP, un PDF multipagina e file F24A0 individuali in uno ZIP.

## Archivio locale, backup e ripristino

Anagrafiche, immobili, quietanze e documenti restano sul dispositivo. In **Opzioni → Archivio dati** puoi cambiare cartella o copia di lavoro, creare un backup e ripristinarlo. Il backup include dati patrimoniali, storico, documenti, cache MEF e pacchetti fiscali. Il ripristino accetta anche formati precedenti. Se un pacchetto fiscale è corrotto o in conflitto, il ripristino mantiene la sospensione delle emissioni finché non viene recuperata una versione valida.

## Aggiornamenti fiscali firmati

La v0.6.0 include il pacchetto v3. In **Opzioni → Aggiorna regole fiscali** puoi consultare la versione attiva, controllare il canale ufficiale, disattivare gli aggiornamenti automatici o importare un pacchetto firmato offline. L’app verifica firma, digest, versione, calendario e politiche MEF prima dell’attivazione. Se manca un’annualità verificata, restano consultabili gli anni supportati. [Pubblicazione e recupero dei pacchetti](FISCAL-PACKAGES.md)

## Lacune comunali e contribuzione assistita

Quando il calcolo richiede un dato comunale, puoi integrare una fonte, aprire una segnalazione su GitHub o via email, oppure copiare un prompt per un assistente AI con i soli dati pubblici della fattispecie. Un contributo JSON può essere importato da testo o file, verificato con casi sintetici, esportato e utilizzato in simulazione. La pubblicazione sul canale ufficiale richiede revisione e firma separate. [Ramo fiscal-rules](https://github.com/ossacolsale/imu-manager/tree/fiscal-rules) · [Istruzioni e contatti](../CONTRIBUTING.md) · [Specifica delle regole comunali](MUNICIPAL-SCHEMA.md)

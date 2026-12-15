# IMU Manager

<img src="app/assets/brand/logo.svg" alt="Logo IMU Manager" width="148">

Applicazione offline per organizzare immobili e persone e calcolare l’IMU. Il catalogo pubblico e l’archivio privato sono distinti. Codice IMU Manager MIT. I materiali riutilizzati mantengono le rispettive [licenze](docs/F24-ATTRIBUTION.md).

## Scarica IMU Manager

Apri [l’ultima versione ufficiale](https://github.com/ossacolsale/imu-manager/releases/latest) e scegli il pacchetto per il tuo sistema a 64 bit.

| Sistema | Installazione | Versione portatile |
| --- | --- | --- |
| Windows | Apri `imu-manager-windows-x64-setup.exe` e scegli se installare per te o per tutti gli utenti. | Estrai lo ZIP e apri `imu_manager.exe`. |
| Debian 12 e derivate compatibili | Apri il file `imu-manager-linux-x64.deb` con il gestore dei pacchetti oppure esegui `sudo apt install ./imu-manager-linux-x64.deb`. | Estrai il file `.tar.gz` e avvia `./imu_manager` dalla cartella estratta. |
| Altre distribuzioni Linux compatibili | Esegui `sh imu-manager-linux-x64.run` per installare nella tua cartella utente e aggiungere l’app al menu. | Estrai il file `.tar.gz` e avvia `./imu_manager` dalla cartella estratta. |

Su Linux servono GTK 3 e libsecret. I file `.sha256` permettono di verificare i download. I pacchetti portatili si avviano dalla cartella estratta e usano l’archivio locale dell’utente. Per scegliere dove conservare l’archivio usa **Opzioni → Archivio dati**.

## Compilazione locale

Installa Rust, Flutter stabile con supporto desktop Linux, CMake, Clang, Ninja, pkg-config e gli header GTK 3. Con `cargo` e `flutter` sul PATH:

```sh
./imu
```

`./imu build` crea il bundle in `app/build/linux/<arch>/release/bundle`. Il primo build scarica le dipendenze. L’app usa la rete per acquisire i prospetti pubblici MEF mancanti. I dati acquisiti restano disponibili offline. `IMU_DATA_DIR` può indicare una cartella dati alternativa per le prove.

In **Persone** puoi cercare, raggruppare o aprire una persona per vedere diritti, quote e periodi sui suoi immobili. Da quella scheda puoi aggiungere un immobile con il titolare preselezionato.

In **Immobili → Registra una variazione** puoi registrare passaggi di quote, cambio di abitazione principale, contratti, diritti, condizioni fiscali e variazioni catastali. Controlla il riepilogo prima di salvare tutti i periodi. [Guida alle funzionalità](docs/FEATURES.md)

Quando mancano dati comunali, il calcolo propone l’integrazione documentata, la segnalazione e il contributo assistito. I contributi verificati automaticamente possono essere provati in simulazione. [Contribuisci alle regole](CONTRIBUTING.md) · [Copertura fiscale](docs/COVERAGE.md)

In **Calcolo** e **Storico** trovi subito acconto, saldo e imposta annuale per immobile. Apri un immobile per vedere i periodi, le quote e le aliquote. **Liquidazione, fonti e riferimenti** mostra detrazioni, soglie, arrotondamenti e versamenti. **Genera F24** è disponibile quando il calcolo è utilizzabile. Da **Altre azioni** puoi esportare il riepilogo PDF, anche con formule e fonti.

**Esporta F24 per gruppo** raccoglie i documenti validi in uno ZIP. Seleziona anno, rata e scadenza. Puoi confermare un F24 **Da pagare** nel calcolo e includere esplicitamente gli F24 con stato sconosciuto. Per il ravvedimento parti dalla rata di una liquidazione aggiornata e conferma la delega per renderla disponibile al gruppo.

L’app consulta il MEF per codice catastale e anno. Per il saldo verifica che l’indice copra il termine di pubblicazione. Se offline è disponibile solo una copia precedente, l’importo resta una simulazione. Un dubbio su una condizione locale blocca la fattispecie interessata. **Aggiorna i documenti MEF** ripete l’acquisizione. Con Poppler e Tesseract italiano installati, l’app può proporre un passaggio estratto dalle scansioni da verificare sul regolamento.

### Regole fiscali aggiornabili

IMU Manager v0.6.0 incorpora il pacchetto v3 per il 2025 e il 2026. La stessa versione è disponibile firmata sul [canale fiscale ufficiale](https://raw.githubusercontent.com/ossacolsale/imu-manager/refs/heads/fiscal-rules/latest.json).

All’avvio l’app controlla il canale ufficiale in background, al massimo una volta ogni 24 ore. Al cambio d’anno effettua un controllo aggiuntivo se l’annualità appena iniziata è ancora da coprire. L’app segnala l’attivazione di una nuova versione.

In **Opzioni → Aggiorna regole fiscali** trovi la versione attiva, la data dell’ultimo controllo riuscito e l’interruttore degli aggiornamenti automatici. Puoi usare **Cerca sul GitHub ufficiale** o importare un pacchetto JSON firmato anche offline. L’app verifica firma, checksum, compatibilità e progressione della versione prima di attivare il pacchetto. Il backup include le versioni installate.

Se mancano regole per l’anno corrente, l’app lo segnala e lascia disponibili gli anni già supportati. Consulta le [istruzioni di pubblicazione dei pacchetti](docs/FISCAL-PACKAGES.md).

### File Internet e allegato QR

1. Dal calcolo utilizzabile o dal ravvedimento scegli **Esporta F24A0** e conferma la data prevista.
2. In Desktop Telematico, apri File Internet e controlla il file.
3. Predisponi il file per l’invio e indica o conferma il conto di addebito.
4. Trasmetti il file predisposto dal portale dell’Agenzia delle Entrate.
5. Verifica la ricevuta e l’addebito.

Il controllo ministeriale verifica il tracciato. La verifica del calcolo IMU rimane consultabile nell’app. In **Persone → Conti bancari** puoi associare conti e cointestatari, scegliere il preferito e copiare l’IBAN. Per un F24A0 singolo l’IBAN italiano è facoltativo e va confermato per il contribuente. I file F24A0 nello ZIP sono forniture distinte per i rispettivi contribuenti.

In **Opzioni → Esportazione PDF** puoi attivare **Allega pagina QR F24Q (sperimentale)**. L’allegato contiene i dati fiscali della delega e può essere letto da chiunque vi abbia accesso. Per licenze, riferimenti e versioni consulta le [attribuzioni](docs/F24-ATTRIBUTION.md).

L’apertura migra gli archivi esistenti. Puoi consultare i documenti storici. Per un nuovo F24 da pagare parti da un calcolo aggiornato. Il wizard consente di aggiungere più titolari insieme e proporre il diritto complementare di usufrutto o nuda proprietà. Per i terreni agricoli chiede i dati ancora necessari sulla delimitazione o sulle altre esenzioni.

In **Archivio dati** puoi cambiare cartella o copia di lavoro. Il percorso viene ricordato al riavvio. Con `IMU_DATA_DIR` impostato, la variabile prevale sulla preferenza. Il backup include la cache MEF e i pacchetti fiscali installati. Il ripristino accetta anche le versioni precedenti del formato. Chiudi l’app prima di sincronizzare la cartella su un altro dispositivo. Il perimetro fiscale e i blocchi sono in [docs/COVERAGE.md](docs/COVERAGE.md).

## Verifiche mirate

```sh
cargo test --locked
./imu build
cd app
IMU_LIBRARY="$PWD/../target/release/libimu_ffi.so" flutter test test
flutter test -d linux integration_test/imu_flow_test.dart
```

Il test di integrazione usa un archivio temporaneo e dati sintetici. Per conservare i PDF, i file F24A0 e il testo F24Q di prova, imposta `IMU_TEST_OUTPUT` su una directory locale già esistente. Su un host senza display puoi anteporre `xvfb-run -a`.

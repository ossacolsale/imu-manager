# IMU Manager

Applicazione offline per organizzare immobili e persone e calcolare l’IMU. Il catalogo pubblico e l’archivio privato sono distinti. Codice IMU Manager MIT. I materiali riutilizzati mantengono le rispettive [licenze](docs/F24-ATTRIBUTION.md).

## Pacchetti portatili

Scarica ed estrai il pacchetto completo da [GitHub Releases](https://github.com/ossacolsale/imu-manager/releases), dove trovi anche il checksum SHA-256. Su Linux x86-64 avvia `./imu_manager` con GTK 3 disponibile. Su Windows x64 apri `imu_manager.exe` dalla cartella estratta. Verifiche e limiti della prerelease sono riportati nelle note.

## Compilazione locale

Installa Rust, Flutter stabile con supporto desktop Linux, CMake, Clang, Ninja, pkg-config e gli header GTK 3. Con `cargo` e `flutter` sul PATH:

```sh
./imu
```

`./imu build` crea il bundle in `app/build/linux/<arch>/release/bundle`. Il primo build scarica le dipendenze. L’app usa la rete per acquisire i prospetti pubblici MEF mancanti. I dati acquisiti restano disponibili offline. `IMU_DATA_DIR` può indicare una cartella dati alternativa per le prove.

In **Persone** puoi cercare, raggruppare o aprire una persona per vedere diritti, quote e periodi sui suoi immobili. Da quella scheda puoi aggiungere un immobile con il titolare preselezionato.

In **Calcolo** e **Storico**, apri **Dettaglio per immobile** per controllare aliquote, basi, periodi e importi. **Esporta dettaglio del calcolo** salva lo stesso dettaglio in PDF. I righi di liquidazione spiegano detrazioni, soglia e arrotondamenti. Per il saldo distinguono anche l’acconto assunto da quello dichiarato o con quietanza.

**Esporta F24 per gruppo** raccoglie i documenti validi in uno ZIP. Seleziona anno, rata e scadenza. Puoi confermare un F24 **Da pagare** nel calcolo e includere esplicitamente gli F24 con stato sconosciuto. Nel ravvedimento, conferma la delega da pagare per renderla disponibile al gruppo.

Per aliquote e soglie mancanti l’app consulta il MEF per codice catastale e anno. Un dubbio su una condizione locale blocca la fattispecie interessata. **Aggiorna i documenti MEF** ripete l’acquisizione. Con Poppler e Tesseract italiano installati, l’app può proporre un passaggio estratto dalle scansioni da verificare sul regolamento.

### File Internet e allegato QR

1. Dal calcolo utilizzabile o dal ravvedimento scegli **Esporta F24A0** e conferma la data prevista.
2. In Desktop Telematico, apri File Internet e controlla il file.
3. Predisponi il file per l’invio e indica o conferma il conto di addebito.
4. Trasmetti il file predisposto dal portale dell’Agenzia delle Entrate.
5. Verifica la ricevuta e l’addebito.

Il controllo ministeriale verifica il tracciato. La verifica del calcolo IMU rimane consultabile nell’app. In **Persone → Conti bancari** puoi associare conti e cointestatari, scegliere il preferito e copiare l’IBAN. Per un F24A0 singolo l’IBAN italiano è facoltativo e va confermato per il contribuente. I file F24A0 nello ZIP sono forniture distinte per i rispettivi contribuenti.

In **Opzioni → Esportazione PDF** puoi attivare **Allega pagina QR F24Q (sperimentale)**. L’allegato contiene i dati fiscali della delega e può essere letto da chiunque vi abbia accesso. Per licenze, riferimenti e versioni consulta le [attribuzioni](docs/F24-ATTRIBUTION.md).

L’apertura migra gli archivi esistenti. Il wizard consente di aggiungere più titolari insieme e proporre il diritto complementare di usufrutto o nuda proprietà. I dati dei terreni usano il reddito dominicale per il calcolo.

In **Archivio dati** puoi cambiare cartella o copia di lavoro. Il percorso viene ricordato al riavvio. Con `IMU_DATA_DIR` impostato, la variabile prevale sulla preferenza. Il backup include la cache MEF e accetta le versioni precedenti del formato. Chiudi l’app prima di sincronizzare la cartella su un altro dispositivo. Il perimetro fiscale e i blocchi sono in [docs/COVERAGE.md](docs/COVERAGE.md).

## Verifiche mirate

```sh
cargo test --locked
./imu build
cd app
IMU_LIBRARY="$PWD/../target/release/libimu_ffi.so" flutter test test
flutter test -d linux integration_test/imu_flow_test.dart
```

Il test di integrazione usa un archivio temporaneo e dati sintetici. Per conservare i PDF, i file F24A0 e il testo F24Q di prova, imposta `IMU_TEST_OUTPUT` su una directory locale già esistente. Su un host senza display puoi anteporre `xvfb-run -a`.

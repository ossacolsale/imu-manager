# IMU Manager

<img src="app/assets/brand/logo.svg" alt="Logo IMU Manager" width="148">

IMU Manager è un software gratuito e open source per gestire immobili, contribuenti e patrimoni immobiliari familiari nel tempo, calcolare acconto e saldo IMU, gestire il ravvedimento operoso e predisporre i modelli F24.

**Windows e Linux a 64 bit · IMU 2025 e 2026 · Dati conservati sul dispositivo · [Licenza MIT](LICENSE)**

[Scarica l’ultima release](https://github.com/ossacolsale/imu-manager/releases/latest) · [Pagina ufficiale](https://www.giancarlomangiagli.it/imu-manager.html) · [English README](README.en.md)

## Cosa puoi fare

| Funzione | A cosa serve |
| --- | --- |
| Archivio patrimoniale | Tieni insieme persone, gruppi familiari, fabbricati, terreni e aree edificabili in più Comuni. Registra cointestazioni, quote, diritti reali e rendite catastali. |
| Variazioni e storico | Aggiorna più quote e immobili in una sola operazione per compravendite, donazioni o successioni con quote definite. Registra cambi di abitazione principale e pertinenze, locazioni, comodati e dati catastali mantenendo lo storico. |
| Calcolo IMU | Calcola acconto, saldo e imposta annua per contribuente e Comune. Consulta periodi, basi imponibili, detrazioni, arrotondamenti e fonti. |
| Aliquote e agevolazioni comunali | Acquisisci i prospetti e gli atti disponibili sul MEF per Comune e anno. Integra i dati mancanti con riferimenti agli atti. I casi incerti restano sospesi o in simulazione. |
| Versamenti e ravvedimento operoso | Registra pagamenti e quietanze, riconcilia l’acconto con il saldo e calcola capitale residuo, sanzioni e interessi nei casi coperti. |
| Modelli F24 | Genera il PDF semplificato, copia i righi o esporta un file F24A0 per File Internet. Sono disponibili l’allegato QR F24Q sperimentale e le esportazioni per più contribuenti. |
| Backup e ripristino | Scegli la cartella dell’archivio locale e crea una copia completa di storico, documenti, cache MEF e pacchetti fiscali installati. |
| Aggiornamenti fiscali | Usa il canale ufficiale o importa un pacchetto firmato anche offline. La v0.6.0 incorpora il pacchetto v3 per il 2025 e il 2026. |
| Contribuzione assistita | Segnala una lacuna comunale, copia un prompt per un assistente AI o verifica un contributo JSON con dati sintetici per usarlo in simulazione. |

[Guida alle funzionalità](docs/FEATURES.md) · [Copertura fiscale, fonti e limiti](docs/COVERAGE.md)

### Esempi

- «Io e mia sorella abbiamo ereditato quote di immobili in Comuni diversi. Vorrei tenere un archivio unico e calcolare l’IMU per ciascuna.»
- «A luglio ho cambiato abitazione principale e devo aggiornare anche il garage. Vorrei conservare la situazione precedente.»
- «Ho versato solo una parte dell’acconto. Vorrei distinguere il saldo ordinario dalla somma da regolarizzare e preparare i relativi F24.»

## Download e installazione

Dalla [pagina dei download su GitHub](https://github.com/ossacolsale/imu-manager/releases/latest), scegli il pacchetto del tuo sistema.

| Sistema | Installazione | Versione portatile |
| --- | --- | --- |
| Windows 64 bit | Apri `imu-manager-windows-x64-setup.exe` e scegli se installare per te o per tutti gli utenti. | Estrai lo ZIP e apri `imu_manager.exe`. |
| Debian 12 e derivate compatibili | Apri `imu-manager-linux-x64.deb` con il gestore dei pacchetti oppure esegui `sudo apt install ./imu-manager-linux-x64.deb`. | Estrai il file `.tar.gz` e avvia `./imu_manager`. |
| Altre distribuzioni Linux compatibili | Esegui `sh imu-manager-linux-x64.run` per installare l’app nella tua cartella utente. | Estrai il file `.tar.gz` e avvia `./imu_manager`. |

Su Linux servono GTK 3 e libsecret. I file `.sha256` permettono di verificare i download. Anche le versioni portatili usano l’archivio locale selezionato in **Opzioni → Archivio dati**.

## Dati fiscali e contributi

L’app conserva in locale anagrafiche, immobili, documenti e backup. Per interrogare il Ministero dell’Economia e delle Finanze (MEF) usa codice catastale e anno. Le fonti raccolte restano consultabili offline. [Archivio MEF 2026](https://www1.finanze.gov.it/finanze2/dipartimentopolitichefiscali/fiscalitalocale/nuova_imu/dati/download.htm?anno=2026)

Il [ramo fiscal-rules](https://github.com/ossacolsale/imu-manager/tree/fiscal-rules) ospita i [pacchetti ufficiali firmati](https://raw.githubusercontent.com/ossacolsale/imu-manager/refs/heads/fiscal-rules/latest.json), le proposte e i contributi. I contributi sono utilizzabili in simulazione. Per entrare nel canale ufficiale serve una revisione seguita da una firma separata. [Istruzioni per contribuire](CONTRIBUTING.md) · [Specifica delle regole comunali](docs/MUNICIPAL-SCHEMA.md) · [regole-imu@giancarlomangiagli.it](mailto:regole-imu@giancarlomangiagli.it)

Il codice e la documentazione del progetto sono distribuiti con licenza MIT. I materiali di terze parti mantengono le rispettive licenze. [Licenza](LICENSE) · [Attribuzioni e riferimenti](docs/F24-ATTRIBUTION.md)

## Sviluppo e test

Per compilare su Linux installa Rust, Flutter stabile con supporto desktop Linux, CMake, Clang, Ninja, pkg-config e gli header GTK 3. Con `cargo` e `flutter` sul PATH:

```sh
./imu
```

`./imu build` crea il bundle in `app/build/linux/<arch>/release/bundle`. Il primo build scarica le dipendenze. `IMU_DATA_DIR` può indicare una cartella dati alternativa e prevale sulla preferenza salvata.

```sh
cargo test --locked
./imu build
cd app
IMU_LIBRARY="$PWD/../target/release/libimu_ffi.so" flutter test test
flutter test -d linux integration_test/imu_flow_test.dart
```

Il test di integrazione usa un archivio temporaneo e dati sintetici. Per conservare i PDF, i file F24A0 e il testo F24Q di prova, imposta `IMU_TEST_OUTPUT` su una cartella locale esistente. Su un host senza display puoi anteporre `xvfb-run -a`. [Specifica del progetto](docs/SPECIFICATION.md) · [Gestione dei pacchetti fiscali](docs/FISCAL-PACKAGES.md)

# IMU Manager

Applicazione offline per organizzare immobili e persone e calcolare l’IMU. Il catalogo pubblico e l’archivio privato sono distinti. Codice MIT.

## Pacchetti portatili

Scarica ed estrai il pacchetto completo da [GitHub Releases](https://github.com/ossacolsale/imu-manager/releases), dove trovi anche il checksum SHA-256. Su Linux x86-64 avvia `./imu_manager` con GTK 3 disponibile. Su Windows x64 apri `imu_manager.exe` dalla cartella estratta. Verifiche e limiti della prerelease sono riportati nelle note.

## Compilazione locale

Installa Rust, Flutter stabile con supporto desktop Linux, CMake, Clang, Ninja, pkg-config e gli header GTK 3. Con `cargo` e `flutter` sul PATH:

```sh
./imu
```

`./imu build` crea il bundle in `app/build/linux/<arch>/release/bundle`. Il primo build scarica le dipendenze. L’app usa la rete per acquisire i prospetti pubblici MEF mancanti. I dati acquisiti restano disponibili offline. `IMU_DATA_DIR` può indicare una cartella dati alternativa per le prove.

Apri **Aggiungi un immobile** e segui le domande. In **Calcolo**, seleziona **Saldo** per una persona o per tutti i contribuenti. L’opzione preselezionata assume che l’acconto dovuto sia stato versato regolarmente, anche se manca la quietanza. Puoi usare gli importi registrati o inserirli al momento. Per un acconto omesso, insufficiente o tardivo puoi consultare l’eventuale regolarizzazione separatamente. Quando la verifica fiscale è completa, **Copia righi F24** rende disponibili i dati per l’home banking. Con un calcolo attuale e l’anagrafica completa puoi anche generare il PDF sul modello ufficiale. In **Opzioni → Esporta più F24** puoi produrre più modelli di acconto o saldo. In **Storico** trovi i risultati e i prospetti analitici.

Per un’aliquota o una soglia mancante il calcolo cerca il prospetto ufficiale e il regolamento comunale applicabile. Se serve un dato aggiuntivo, propone la fonte e il campo da completare, poi riprende il calcolo. Apri **Ravvedimento** da **Opzioni** o dal calcolo per simulare una data, copiare il rigo F24 e registrare la quietanza.

L’apertura migra gli archivi esistenti. Il wizard consente di aggiungere più titolari insieme e proporre il diritto complementare di usufrutto o nuda proprietà. I dati dei terreni usano il reddito dominicale per il calcolo.

In **Archivio dati** puoi cambiare cartella o copia di lavoro. Il percorso viene ricordato al riavvio. Con `IMU_DATA_DIR` impostato, la variabile prevale sulla preferenza. Il backup include la cache MEF e accetta le versioni precedenti del formato. Chiudi l’app prima di sincronizzare la cartella su un altro dispositivo. Il perimetro fiscale e i blocchi sono in [docs/COVERAGE.md](docs/COVERAGE.md).

## Verifiche mirate

```sh
cargo test --locked
./imu build
cd app
flutter test -d linux integration_test/imu_flow_test.dart
```

Il test di integrazione usa un archivio temporaneo e dati sintetici. Per conservare i due PDF di prova, imposta `IMU_TEST_OUTPUT` su una directory locale già esistente. Su un host senza display puoi anteporre `xvfb-run -a`.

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

Apri **Aggiungi un immobile** e segui le domande. In **Calcolo** puoi registrare l’acconto dalla ricevuta anche senza un calcolo precedente, poi selezionare **Saldo** per una persona o per tutti i contribuenti. Quando la verifica fiscale è completa, **Copia righi F24** rende disponibili i dati per l’home banking. Il PDF F24 resta un’anteprima. In **Storico** trovi i risultati e i prospetti analitici.

Per un’aliquota mancante il calcolo cerca il prospetto ufficiale per Comune e anno. Se serve un dato aggiuntivo, propone la fonte e il campo da completare. Quando l’acconto è insufficiente, il saldo ordinario resta distinto dalla regolarizzazione. Apri **Ravvedimento** dal menu o dal calcolo per simulare una data, copiare il rigo F24 e registrare la quietanza.

L’apertura migra gli archivi esistenti. Il menu dell’archivio offre backup e ripristino locali. Il perimetro fiscale e i blocchi sono in [docs/COVERAGE.md](docs/COVERAGE.md).

## Verifiche mirate

```sh
cargo test --locked
./imu build
cd app
flutter test -d linux integration_test/imu_flow_test.dart
```

Il test di integrazione usa un archivio temporaneo e dati sintetici. Per conservare i due PDF di prova, imposta `IMU_TEST_OUTPUT` su una directory locale già esistente. Su un host senza display puoi anteporre `xvfb-run -a`.

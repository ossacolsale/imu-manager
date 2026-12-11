# IMU Manager

Applicazione offline per organizzare immobili e persone e calcolare l’IMU. Il catalogo pubblico e l’archivio privato sono distinti. Codice MIT.

## Avvio su Linux

Installa Rust, Flutter stabile con supporto desktop Linux, CMake, Clang, Ninja, pkg-config e gli header GTK 3. Con `cargo` e `flutter` sul PATH:

```sh
./imu
```

`./imu build` crea il bundle in `app/build/linux/<arch>/release/bundle`. Il primo build scarica le dipendenze. L’app installata lavora offline. `IMU_DATA_DIR` può indicare una cartella dati alternativa per le prove.

Apri **Aggiungi un immobile** e segui le domande. In **Calcolo** scegli persona, anno e rata. Da **Storico** puoi riaprire un risultato, esportare il prospetto e registrare un versamento. Il menu dell’archivio offre backup e ripristino locali. Il modello F24 compilato viene esportato come anteprima contrassegnata, senza codice fiscale. Lo stato fiscale e il perimetro di emissione sono in [docs/COVERAGE.md](docs/COVERAGE.md).

## Verifiche mirate

```sh
cargo test --locked
./imu build
cd app
flutter test -d linux integration_test/imu_flow_test.dart
```

Il test di integrazione usa un archivio temporaneo e dati sintetici. Per conservare i due PDF di prova, imposta `IMU_TEST_OUTPUT` su una directory locale già esistente. Su un host senza display puoi anteporre `xvfb-run -a`.

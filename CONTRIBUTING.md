# Contribuire alle regole IMU

Proponi correzioni e dati comunali nel ramo [fiscal-rules](https://github.com/ossacolsale/imu-manager/tree/fiscal-rules). Per una segnalazione basta indicare Comune, codice catastale, anno, lacuna e fonte pubblica. L’app prepara la segnalazione per GitHub o per regole-imu@giancarlomangiagli.it. Ometti dati personali e patrimoniali.

## Proporre una regola

1. Cerca il prospetto, il regolamento, le modifiche successive e le relative date di pubblicazione. Documenta separatamente aliquote, soglie, esenzioni e altre regole.
2. Crea un file `contributions/CODICE/ANNO/nome.json` conforme allo [schema](SCHEMA.md). Usa il [contributo di esempio](examples/F205-2026.json) e aggiungi casi sintetici con esiti ricavati indipendentemente.
3. Dichiara la provenienza e la licenza dei dati, le fattispecie coperte e le incertezze. Inserisci collegamenti e riferimenti puntuali agli atti. Prima di importare una banca dati esterna controlla licenza, attribuzioni, qualità e completezza.
4. Valida il file con l’applicazione o da una copia del ramo main. Puoi usare l’app o il comando qui sotto dopo aver preparato le dipendenze Flutter.

```sh
cargo build --locked --release -p imu-ffi
IMU_LIBRARY="$PWD/target/release/libimu_ffi.so" \
  dart --packages=app/.dart_tool/package_config.json tools/validate-municipal.dart \
  app/assets/rules.json app/assets/municipal-example.json
```

Per una pull request usa come base `fiscal-rules`. Il controllo automatico esegue il validatore con il motore corrente. La revisione umana confronta valori, testo degli atti, efficacia, ambito e risultati. La firma e la pubblicazione ufficiale richiedono un’operazione separata. Il merge lascia il contributo disponibile per la revisione e le simulazioni.

I dati originali dei contributi possono essere rilasciati in CC BY 4.0 o CC0 1.0. Per dati riusati documenta la licenza compatibile e conserva le attribuzioni, comprese quelle previste da IODL 2.0. I documenti ministeriali e comunali conservano i rispettivi riferimenti e condizioni d’uso. [Licenza CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)

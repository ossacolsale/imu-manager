# Pacchetti fiscali IMU Manager

`latest.json` è il pacchetto ufficiale firmato, versione 3. Copre l’IMU ordinaria 2025 e 2026 con le fonti e i limiti indicati in `rules.json` e `mef_policy.json`. Le scadenze ordinarie del pacchetto cadono in giorni lavorativi. La versione 3 richiede IMU Manager v0.6.0 o successivo e include le verifiche di pubblicazione MEF, le condizioni comunali documentate e la gestione dichiarativa delle esenzioni agricole e del ravvedimento locale.

Per il formato e le verifiche di pubblicazione consulta la [documentazione](https://github.com/ossacolsale/imu-manager/blob/main/docs/FISCAL-PACKAGES.md).

## Collaborazione

Per segnalare o proporre correzioni consulta [CONTRIBUTING.md](CONTRIBUTING.md) e lo [schema comunale](SCHEMA.md). I contributi si organizzano in `contributions/CODICE/ANNO`. La CI esegue i casi sintetici usando il motore dal ramo main.

Le fonti e la proposta per la v0.6.0 sono organizzate in `proposals/national` e `proposals/municipal/CODICE/ANNO`. I dati originali della proposta sono in CC BY 4.0, con attribuzione a IMU Manager. Gli atti pubblici e i dati riusati mantengono le proprie condizioni. Il pacchetto ufficiale rimane identificato da `latest.json` e dalla firma del progetto. Revisione e pubblicazione seguono la [procedura dei pacchetti](https://github.com/ossacolsale/imu-manager/blob/main/docs/FISCAL-PACKAGES.md).

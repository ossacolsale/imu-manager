# Lavorare su IMU Manager

La fonte delle decisioni di progetto è [docs/SPECIFICATION.md](docs/SPECIFICATION.md). Parti dal primo incremento incompleto della sequenza operativa compatibile con l'incarico. Crea directory e dipendenze solo quando servono a quell'incremento.

- Ispeziona stato Git, modifiche locali e chiamanti prima di intervenire. Mantieni le modifiche circoscritte e conserva il lavoro altrui. Chiedi prima di operazioni distruttive, modifiche a dati reali o ampliamenti sostanziali. Commit, push e distribuzione richiedono autorizzazione.
- Mantieni la fiscalità in Rust puro. Una regola nuova richiede fonte puntuale, ambito temporale e territoriale, traccia e casi di confine. Una fattispecie incerta deve produrre un blocco visibile fino all'output F24.
- Conserva la riproducibilità dei calcoli salvati. Per modifiche a schema, pacchetti o protocollo verifica esplicitamente dati precedenti e gestione di versioni incompatibili.
- Usa esclusivamente dati sintetici per esempi, segnalazioni e fixture. Mantieni i dati personali sul dispositivo, inclusi log, PDF, backup e diagnostica.
- Esegui prima le verifiche economiche pertinenti, poi quelle necessarie per il rischio della modifica. Per un aggiornamento documentale controlla coerenza, riferimenti e diff. Evita modifiche o campagne estranee all'incarico.
- Comunica in italiano. Riporta risultato verificato, limiti residui e azioni richieste. Aggiorna la specifica insieme a ogni decisione che ne cambi i contratti.

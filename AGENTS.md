# Lavorare su IMU Manager

La [specifica](docs/SPECIFICATION.md) definisce l'architettura e i requisiti. Il [README](README.md) descrive avvio e verifiche riproducibili. La [copertura](docs/COVERAGE.md) documenta i casi fiscali e i limiti correnti. Aggiorna la [guida alle funzionalità](docs/FEATURES.md) quando cambia un flusso utente.

- Ispeziona stato Git, modifiche locali e chiamanti prima di intervenire. Parti da ricerche mirate ed estendi l'indagine quando serve. Preserva le modifiche altrui e riusa i contratti esistenti.
- Completa una funzionalità verticale alla volta. Scegli la soluzione completa più semplice. Introduci dipendenze, astrazioni e automazione per esigenze attuali. Conserva compatibilità, invarianti e riproducibilità.
- L’utente deve descrivere la propria situazione patrimoniale attraverso domande semplici. Il software deve dedurne autonomamente, ove possibile, le conseguenze giuridiche e fiscali. Chiedi solo informazioni indipendenti e usa spiegazioni contestuali.
- Rendi visivamente riconoscibili le funzionalità importanti con etichette esplicite e controlli accessibili. Mantieni a vista le azioni frequenti.
- Nell’interfaccia ordinaria presenta risultati e azioni dell’utente. Rendi i dettagli tecnici disponibili con approfondimenti progressivi e facoltativi. Collega le azioni primarie agli obiettivi concreti dell’utente e privilegia tabelle sintetiche, etichette comprensibili e valori allineati.
- Mantieni la fiscalità in Rust puro. Una regola richiede fonte puntuale, ambito, traccia e casi di confine. Un caso ignoto o non verificato impedisce l'emissione di F24 pagabili.
- Mantieni indipendenti i pacchetti JSON fiscali e gli eseguibili. Salvo modifiche normative strutturali, una nuova annualità deve richiedere soltanto un pacchetto verificato, con fonti, vigenza, scadenze effettive e criteri MEF dichiarati nei dati. Valida firma, integrità, compatibilità e progressione della versione prima di attivarla. Conserva pacchetti e snapshot per riprodurre lo storico. Se mancano regole per l’anno corrente, rendi esplicito il limite e lascia accessibili gli anni già supportati. Verifica il cambio d’anno e le scadenze festive senza estendere automaticamente norme, sanzioni o tassi.
- Proteggi dati e segreti. Usa dati sintetici per prove e segnalazioni. Mantieni sul dispositivo anagrafiche, PDF, backup e diagnostica. Per consultare il MEF usa solo codice catastale e anno.
- Per autorizzare il saldo, verifica l’indice MEF oltre il termine applicabile oppure usa un prospetto incorporato con verifica documentata. Conserva gli snapshot storici e richiedi un nuovo calcolo per le nuove emissioni pagabili.
- Scegli le verifiche proporzionate al rischio. Controlla in particolare persistenza, migrazioni, arrotondamenti e confini tra componenti. Diagnostica gli errori prima di riprovare e dichiara le verifiche effettivamente eseguite.
- Conserva la storia delle variazioni patrimoniali e separa data dell’evento e decorrenza fiscale. Verifica gli aggiornamenti di tutte le quote e di tutti gli immobili nella stessa transazione.
- Revisiona i contributi comunali nel ramo `fiscal-rules`. La validazione automatica controlla l’uso in simulazione. Pubblica e firma le regole ufficiali con un passaggio separato.
- Trasforma i casi reali forniti dall’utente in test di regressione con dati sintetici. Le regole di produzione devono derivare da fonti e criteri generali verificabili.
- Mantieni ogni decisione in una sede autorevole. Aggiorna i documenti pertinenti quando cambiano contratti, avvio o copertura. Rivedi il diff prima di concludere.
- Al termine di ogni ciclo di sviluppo puoi fare autonomamente commit e push sul repository, dopo le verifiche pertinenti. Richiedono autorizzazione operazioni distruttive, accessi o modifiche a dati reali, pubblicazioni di release, deploy e costi significativi.
- Comunica in italiano, con esiti verificati, limiti residui e azioni richieste.

I criteri operativi generali sono adattati da [AgentForge](https://github.com/ossacolsale/AgentForge-Universal-AGENTS.md).

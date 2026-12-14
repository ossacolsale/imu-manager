# Funzionalità di IMU Manager

IMU Manager conserva sul dispositivo persone, immobili, quote, versamenti, documenti e backup. Rust esegue la liquidazione con aritmetica esatta. Flutter guida l’inserimento e SQLite conserva periodi e documenti. Le richieste ai servizi ministeriali usano codice catastale e anno.

## Archivio e variazioni

- **Persone** gestisce contribuenti, gruppi e conti con cointestatari. L’identità è verificata al momento di generare documenti pagabili.
- **Immobili** mostra fabbricati, terreni e aree edificabili con titoli, quote, utilizzo e storia catastale. L’archiviazione organizzativa conserva i periodi fiscalmente rilevanti.
- **Registra una variazione** raccoglie più immobili e titolari in un’operazione. Le compravendite, donazioni e successioni con quote già definite permettono di indicare più passaggi e la controparte esterna. Il riepilogo mostra quote residue e acquisite e viene salvato in una transazione.
- Il cambio di abitazione principale acquisisce le date individuali di residenza e dimora. Il programma propone le vecchie posizioni e chiede la nuova destinazione. Controlla il diritto del titolare e una pertinenza per C/2, C/6 e C/7, comprese quelle accatastate insieme alla casa.
- Per locazioni e comodati si distingue un nuovo contratto o un nuovo conduttore dalla variazione che mantiene in essere il contratto. Le conferme legate al rapporto precedente vanno reinserite per il nuovo periodo. I dati indipendenti dall’evento e lo storico sono conservati. Nei periodi di locazione registrati con la bozza precedente all’audit, servono nuove conferme se il programma non può attribuirle al contratto corretto. Diritti reali, condizioni fiscali e visure propongono i dati pertinenti al periodo. Per l’ultimazione dei lavori si può indicare il primo utilizzo precedente. Per l’estinzione dell’usufrutto servono due titoli complementari già collegati sulla stessa quota.
- Le date dell’evento e della decorrenza possono differire. Il motore tratta il giorno di acquisto secondo il comma 761. Usa il criterio locale verificato o la scelta documentata dall’utente per attribuire il mese a una delle due situazioni con possesso e quota invariati. [Normativa e limiti](COVERAGE.md)

Le trasformazioni tra terreno, area edificabile e fabbricato e le fusioni o frazionamenti catastali richiedono un modello di successione tra unità. Restano fuori copertura. L’inserimento di unità indipendenti in loro sostituzione può duplicare l’imponibile.

## Calcolo, versamenti e documenti

- Il calcolo distingue acconto, saldo e imposta annua. Acconto e saldo riportano fonti e annualità delle aliquote. Il dettaglio include quote, mesi, condizioni, riduzioni, detrazioni, soglie e arrotondamenti.
- Si possono registrare versamenti e quietanze e riconciliare il saldo con l’acconto regolare, effettivo o irregolare. Lo storico conserva i calcoli e gli F24 già emessi.
- Il PDF ufficiale, F24A0, F24Q, copia dei righi ed esportazione cumulativa richiedono un calcolo fiscalmente attuale. Le simulazioni hanno etichetta distinta e possono produrre un riepilogo o un’anteprima.
- Il ravvedimento pagabile parte dalla rata di una liquidazione attuale. Il sistema ricontrolla capitale e regole, poi applica i versamenti e calcola sanzione e interessi. Inserendo un importo direttamente si ottiene una simulazione. La finestra in cui i criteri sanzionatori divergono mostra i due importi e consente di documentare la disciplina applicabile alla rata. Una quietanza tardiva che può modificare il saldo richiede la distinzione tra capitale, sanzioni e interessi prima di emettere la delega. Per una data trascorsa rimangono disponibili il prospetto e la registrazione di un versamento già effettuato. PDF, F24A0, F24Q, copia ed esportazioni cumulative controllano la data di nuovo all’emissione.

## Dati comunali e aggiornamenti

Quando una fattispecie richiede dati aggiuntivi, il calcolo mostra il dato mancante e la fonte disponibile. Si possono integrare aliquota, soglia e disciplina dell’acconto con il riferimento all’atto e registrare fatti documentali sul periodo dell’immobile. Le condizioni locali fuori schema restano sospese.

Dalla stessa schermata si può copiare una segnalazione, aprire un’email o una issue precompilata e copiare il prompt per un assistente AI. Il prompt usa dati pubblici. Un contributo JSON può essere importato da testo o file, verificato con casi sintetici, esportato e utilizzato in simulazione. La pubblicazione delle regole ufficiali richiede revisione e firma separata. [Contribuzione](../CONTRIBUTING.md)

Gli aggiornamenti verificano firma, digest, versione, calendario e politiche MEF. Se una versione locale è danneggiata o in conflitto, è possibile consultare l’archivio e simulare con la versione integra più recente. Il ripristino ufficiale riabilita le emissioni. La versione dell’app compare accanto al logo. Le versioni delle regole e le annualità si consultano nelle opzioni. [Pacchetti fiscali](FISCAL-PACKAGES.md)

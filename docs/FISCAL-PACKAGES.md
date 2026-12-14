# Pubblicazione dei pacchetti fiscali

Il canale dati ufficiale è il ramo `fiscal-rules` di IMU Manager. Il controllo automatico e **Cerca sul GitHub ufficiale** leggono il suo [latest.json](https://raw.githubusercontent.com/ossacolsale/imu-manager/refs/heads/fiscal-rules/latest.json). Lo stesso file può essere importato e verificato offline.

Il pacchetto contiene un payload JSON codificato in Base64, il suo SHA-256 e la firma Ed25519 sui byte del payload. Il payload identifica il progetto `ossacolsale/imu-manager`, il formato `1`, il protocollo del motore `1` e la versione progressiva del pacchetto. La chiave privata del progetto va custodita fuori dal repository. La chiave pubblica è distribuita con l’app.

## Preparare un pacchetto

1. Parti dall’ultimo pacchetto verificato. Aggiorna le regole e le fonti puntuali in `rules`. Includi un anno in `years` solo dopo aver verificato basi, agevolazioni, aliquote applicabili e rate. Per le basi e le agevolazioni con vigenza limitata indica i singoli anni nel campo `years` della regola. Conserva le annualità già supportate.
2. Includi in `calendar` una voce per ogni anno. Indica `advance_nominal`, `balance_nominal`, `advance_due` e `balance_due` in formato ISO, le festività rilevanti in `holidays` e la fonte in `source`. Il motore verifica che la scadenza effettiva sia il primo giorno utile dopo sabati, domeniche e festività dichiarate. Controlla eventuali rinvii specifici sulle fonti ufficiali. [Riferimento sulle scadenze festive](https://www.comune.roma.it/web/it/scheda-servizi.page?contentId=INF737103&pagina=3).
3. Per il ravvedimento allinea le scadenze a quelle ordinarie e verifica `sanction_through`, i divisori e la fonte di ciascun tasso. In `local_boundaries` associa il criterio locale documentato al Comune e all’intervallo delle date di violazione. Usa `review` quando l’applicabilità resta da chiarire.
4. Aggiorna `mef` con `approve_by` e `publish_by` per anno. Usa `deferred_approve_by` con `deferred_provinces` per le proroghe territoriali, e `safeguard_by` con `safeguards` per gli atti comprovati ex art. 193, comma 3, TUEL. Associa ogni atto al Comune, allo SHA-256 del prospetto e alla fonte che prova il titolo. Usa `base_rates` o `carry_from` con una fonte MEF quando la disciplina di rinvio è verificata.
5. In `reviewed`, associa le aliquote incorporate al digest del prospetto, a una consultazione successiva a `publish_by` e alle fattispecie del documento che richiedono ancora verifica. In `farmland_zones` indica per Comune e anno la delimitazione verificata e la fonte ufficiale. Le condizioni dei righi in `when` richiedono dati dichiarati o desunti della situazione del contribuente.
6. Firma e importa il pacchetto in un archivio sintetico partendo da una versione precedente. Verifica gli esiti prima e dopo le scadenze, l’accesso agli anni precedenti e i casi da bloccare. Incrementa la versione per ogni pubblicazione.

```sh
python3 tools/sign-fiscal-pack.py \
  --version NUMERO --rules rules.json --mef mef_policy.json \
  --key /percorso/privato/rules-ed25519.pem --output latest.json
```

Pubblica `latest.json` e i JSON sorgente revisionati sul ramo dati. Ogni versione ha un solo SHA-256. Se due buste firmate condividono la versione e differiscono per digest, l’app conserva l’evidenza del conflitto e richiede una versione ufficiale successiva. Dopo corruzione si può reinstallare un esemplare firmato integro alla stessa versione. Fino al recupero l’ultimo pacchetto integro è disponibile per simulare. Una politica MEF è obbligatoria per ogni anno dichiarato.

I contributi nel ramo dati sono separati dai pacchetti ufficiali. Il controllo automatico valida i dati proposti senza firmarli. Il canale resta `latest.json` nel formato corrente. Se la crescita richiederà distribuzione per Comune, un nuovo formato dovrà autenticare manifest e singole risorse; i client precedenti rifiuteranno i pacchetti incompatibili. Le correzioni incorporate nella v0.6.0 si applicano anche quando è presente la busta v2 con il digest ufficiale. Una versione pubblicata successiva deve includerle. [Specifiche dei contributi](MUNICIPAL-SCHEMA.md)

## Release applicativa

Dopo le verifiche crea il tag annotato. Se è autorizzata la sostituzione di una release precedente, aggiungi il trailer Git `Replaces-Release: vX.Y.Z`. Il workflow prepara una bozza, compila Linux e Windows, carica installer e pacchetti portatili e verifica i checksum. Dopo l’esito favorevole dell’audit indipendente, avvia il workflow con l’opzione `publish`. La release sostituita viene rimossa dopo la pubblicazione verificata. Il tag Git storico resta disponibile.

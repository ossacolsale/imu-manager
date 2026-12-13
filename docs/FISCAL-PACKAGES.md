# Pubblicazione dei pacchetti fiscali

Il canale dati ufficiale è il ramo `fiscal-rules` di IMU Manager. La funzione **Cerca sul GitHub ufficiale** legge il suo `latest.json`. Lo stesso file può essere distribuito per l’importazione locale e verificato offline.

Il pacchetto contiene un payload JSON codificato in Base64, il suo SHA-256 e la firma Ed25519 sui byte del payload. Il payload identifica il progetto `ossacolsale/imu-manager`, il formato `1`, il protocollo del motore `1` e la versione progressiva del pacchetto. La chiave privata del progetto va custodita fuori dal repository. La chiave pubblica è distribuita con l’app.

## Preparare un pacchetto

1. Parti dall’ultimo pacchetto verificato. Aggiorna le regole e le fonti puntuali in `rules`. Includi un anno in `years` solo dopo aver verificato per quell’anno basi, agevolazioni, aliquote applicabili, rate e relativi limiti di vigenza. Conserva le annualità già supportate.
2. Includi in `calendar` una voce per ogni anno. Indica `advance_nominal`, `balance_nominal`, `advance_due` e `balance_due` in formato ISO, le festività rilevanti in `holidays` e la fonte in `source`. Il motore verifica che la scadenza effettiva sia il primo giorno utile dopo sabati, domeniche e festività dichiarate. Controlla eventuali rinvii specifici sulle fonti ufficiali. [Riferimento sulle scadenze festive](https://www.comune.roma.it/web/it/scheda-servizi.page?contentId=INF737103&pagina=3).
3. Per il ravvedimento, se supportato, allinea le scadenze a quelle ordinarie e verifica il termine `sanction_through`, i divisori e la fonte di ciascun tasso annuale. Un tasso o una sanzione senza copertura per la data richiesta impedisce di produrre un F24 pagabile.
4. Aggiorna `mef` per gli anni in cui è prevista l’acquisizione. Ogni voce dichiara `approve_by` e `publish_by` e può includere `deferred_approve_by` e `deferred_provinces`. Usa `base_rates` o `carry_from` soltanto quando il rinvio alle aliquote di base o all’anno precedente risulta verificato. Indica `fallback_source` come URL HTTPS del Ministero.
5. Firma e importa il pacchetto su un archivio sintetico. Verifica gli esiti prima e dopo le scadenze, l’accesso agli anni precedenti e i casi da bloccare. Incrementa la versione per ogni pubblicazione.

```sh
python3 tools/sign-fiscal-pack.py \
  --version NUMERO --rules rules.json --mef mef_policy.json \
  --key /percorso/privato/rules-ed25519.pem --output latest.json
```

Pubblica `latest.json` e i JSON sorgente revisionati sul ramo dati. Evita di riutilizzare i numeri di versione. Il ramo non genera eseguibili o artefatti Actions. L’app conserva i pacchetti precedenti e include negli snapshot le regole effettivamente usate. I file sorgente e i riferimenti precisano la copertura di ogni versione.

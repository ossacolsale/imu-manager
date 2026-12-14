# Contributi comunali IMU

Il formato 1 è un oggetto JSON associato a un Comune e a un anno. Gli importi sono interi in centesimi. Le aliquote sono in centomillesimi. Ad esempio 1,06% è `1060`. L’anno delle aliquote può precedere di un anno l’annualità della liquidazione.

| Campo | Valore |
|---|---|
| `format` | `1` |
| `comune`, `year` | Codice catastale, ad esempio `A028`, e anno intero |
| `license` | `CC0-1.0`, `CC-BY-4.0` o `IODL-2.0` |
| `sources` | Oggetti con `kind` uguale a `official` o `open_dataset`, `url` HTTPS e `reference` con l’atto, la pagina o il riferimento del dataset |
| `coverage` | Indicazione testuale dell’ambito, della vigenza e delle lacune per ogni sezione usata |
| `rates` | Righi del motore con Comune, anno, scenario, aliquota, soglia e URL della fonte |
| `farmland_zones` | Comune, anno, `territory` uguale a `entire`, `partial` o `outside` e URL della fonte |
| `month_rules` | Comune, anno, criterio di maggior durata e `tie` uguale a `earlier` o `later` per il pareggio di due condizioni |
| `local_boundaries` | Comune, date ISO inclusive di violazione, `criterion` uguale a `anniversary` o `review` e URL della fonte |
| `tests` | Da uno a cinquanta casi sintetici con `asset` e importo atteso in `annual_cents` oppure codice di blocco in `blocked` |

Ogni regola indica `source` con un URL elencato in `sources`. Le sezioni dei dati sono facoltative singolarmente. Serve almeno una regola. Usa la sezione `other` della copertura per descrivere differimenti, condizioni o effetti non rappresentabili dal formato. Le regole nazionali, il calendario ufficiale e la decisione di distribuire un aggiornamento appartengono al pacchetto fiscale.

Per `rates`, gli scenari sono `ordinary`, `main_home`, `rural`, `productive_d`, `farmland`, `building_land`, `free_rent`, `agreed_rent` e `loan`. Si può specificare `category` o `categories`, fatti positivi in `requires`, condizioni documentali vere in `when` e un identificativo locale `local_case` con il fatto `local_special`. Una condizione assente resta sconosciuta. La soglia `minimum` comprende `cents`, `inclusive` ed eventualmente `defer_advance`. Una detrazione autonoma o un’esenzione soggettiva complessa richiede la revisione del contratto fiscale prima di diventare una regola ufficiale.

I test eseguono il motore su un immobile sintetico. Valori impliciti dell’esempio sono fabbricato A/2 a disposizione, rendita di €500, piena proprietà e quota intera. Il caso può specificare categoria, tipo, valore, quota, date, diritto, uso, fatti, condizioni e informazioni sul terreno. Usa `annual_cents` per il totale della prova. Per una sola aliquota storica la prova usa l’acconto dell’anno successivo. Non inserire anagrafiche, identificativi di persone, coordinate catastali reali o indirizzi.

La validazione controlla struttura, ambito, licenza dichiarata, riferimenti, compatibilità del motore ed esiti sintetici. Il revisore verifica il significato delle fonti, la loro titolarità e le disposizioni non rappresentate. Il [contributo di esempio](../app/assets/municipal-example.json) documenta un caso didattico, comprensivo di lacune.

## Prompt riutilizzabile

> Studia le fonti pubbliche elencate per il Comune, il codice catastale e l’anno. Verifica gli atti vigenti e le date di pubblicazione. Confronta le condizioni con le regole già disponibili. Produci un oggetto JSON nel formato descritto in questa pagina. Indica gli estremi puntuali e riporta ogni incertezza nella copertura. Usa solo dati sintetici per i test e calcola gli attesi a partire dalle fonti. Ometti regole che richiedono interpretazioni non verificabili. Non inventare dati, fonti o aliquote.

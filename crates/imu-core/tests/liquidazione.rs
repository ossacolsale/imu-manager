use imu_core::call;
use serde_json::{json, Value};

fn request() -> Value {
    let bundle: Value =
        serde_json::from_str(include_str!("../../../app/assets/rules.json")).unwrap();
    json!({"protocol":1,"op":"calculate","payload":{
        "bundle":bundle,"year":2026,"operation":"saldo","as_of":"2026-12-11",
        "subject":"sintetico","complete":true,"payments_confirmed":true,"revised_assessment":true,"assets":[{
            "id":"a","comune":"F205","regime":"imu","usage":"available",
            "circumstances_confirmed":true,"category":"A/2","income_cents":50000,
            "right":"ownership","numerator":1,"denominator":1,
            "from":"2025-01-01","until":null,"changed":false
        }],"payments":[{"comune":"F205","tributo":"3918","phase":"acconto",
            "date":"2026-06-16","cents":47900}],"manual_rates":[]
    }})
}

fn run(value: &Value) -> Value {
    serde_json::from_slice(&call(&serde_json::to_vec(value).unwrap())).unwrap()
}

#[test]
fn conguaglio_con_acconto_effettivo() {
    // 500 × 1,05 × 160 = 84.000. All'1,14% = 957,60, arrotondato a 958.
    // Primo semestre 478,80, arrotondato a 479. Residuo 479.
    let mut input = request();
    let result = run(&input);
    assert_eq!(result["status"], "ok", "{result}");
    assert_eq!(result["rows"][0]["annual_cents"], 95800);
    assert_eq!(result["rows"][0]["advance_cents"], 47900);
    assert_eq!(result["remaining_cents"], 47900);
    assert_eq!(result["payment_candidate"], true);
    input["payload"]["payments"][0]["phase"] = json!("annual");
    assert_eq!(run(&input)["remaining_cents"], 47900);
    input["payload"]["payments"] = json!([]);
    let missing = run(&input);
    assert_eq!(missing["payment_candidate"], true);
    assert_eq!(missing["payment_total_cents"], 47900);
    assert_eq!(missing["rows"][0]["advance_shortage_cents"], 47900);
    assert_eq!(missing["rows"][0]["ordinary_balance_cents"], 47900);
}

#[test]
fn riduzione_quota_e_esenzione() {
    let mut input = request();
    input["payload"]["operation"] = json!("annual");
    input["payload"]["payments"] = json!([]);
    let a = &mut input["payload"]["assets"][0];
    a["usage"] = json!("agreed_rent");
    a["denominator"] = json!(2);
    assert_eq!(
        run(&input)["diagnostic"]["code"],
        "unverified_rental_contract"
    );
    input["payload"]["assets"][0]["conditions"] =
        json!({"agreed_documented":true,"contract_registered":true});
    assert_eq!(run(&input)["diagnostic"]["code"], "missing_rate_condition");
    input["payload"]["assets"][0]["conditions"] = json!({"agreed_art2":true,"tenant_main":true,"agreed_documented":true,"contract_registered":true});
    // 84.000 × 0,0073 × 0,75 × 0,5 = 229,95.
    assert_eq!(run(&input)["remaining_cents"], 23000);
    input["payload"]["assets"][0]["usage"] = json!("main_home");
    input["payload"]["assets"][0]["facts"] = json!([]);
    assert_eq!(run(&input)["remaining_cents"], 0);
}

#[test]
fn caso_incerto_senza_righe() {
    let mut input = request();
    input["payload"]["assets"][0]["from"] = json!("2026-04-16");
    let result = run(&input);
    assert_eq!(result["diagnostic"]["code"], "transfer_tie");
    assert!(result.get("rows").is_none());
    input["payload"]["assets"][0]["regime"] = json!("ilia");
    assert_eq!(run(&input)["diagnostic"]["code"], "regime_ilia");
}

#[test]
fn soglia_e_protocollo_chiuso() {
    let mut input = request();
    input["payload"]["assets"][0]["income_cents"] = json!(625);
    // 6,25 × 1,05 × 160 × 1,14% = 11,97, entro la soglia.
    assert_eq!(run(&input)["rows"][0]["annual_cents"], 0);
    input["extra"] = json!(true);
    assert_eq!(run(&input)["status"], "invalid");
}

#[test]
fn torino_gruppo_d_terreni_aree_e_soglia() {
    let mut input = request();
    let p = &mut input["payload"];
    p["operation"] = json!("annual");
    p["payments"] = json!([]);
    let a = &mut p["assets"][0];
    a["comune"] = json!("L219");
    a["category"] = json!("D/1");
    a["income_cents"] = json!(100000);
    let result = run(&input);
    // 1.000 × 1,05 × 65 = 68.250. Stato 0,76%, Comune 0,30%.
    assert_eq!(result["rows"][0]["tributo"], "3925");
    assert_eq!(result["rows"][0]["annual_cents"], 51900);
    assert_eq!(result["rows"][1]["tributo"], "3930");
    assert_eq!(result["rows"][1]["annual_cents"], 20500);
    input["payload"]["assets"][0]["income_cents"] = json!(2200);
    // I due righi sono entrambi sotto €12, il totale esatto è €15,9159.
    assert_eq!(run(&input)["remaining_cents"], 1600);
    let p = &mut input["payload"];
    p["assets"][0]["kind"] = json!("terreno");
    p["assets"][0]["category"] = json!("");
    p["assets"][0]["income_cents"] = json!(4000);
    p["assets"][0]["inside_farmland_zone"] = json!(false);
    p["assets"][0]["farmland_exemption"] = json!(false);
    let mut area = p["assets"][0].clone();
    area["id"] = json!("b");
    area["kind"] = json!("area");
    area["income_cents"] = json!(1_000_000);
    p["assets"].as_array_mut().unwrap().push(area);
    let result = run(&input);
    assert_eq!(result["rows"][0]["annual_cents"], 7200);
    assert_eq!(result["rows"][1]["annual_cents"], 9600);
}

#[test]
fn detrazione_abitazione_e_pertinenza() {
    let mut input = request();
    let p = &mut input["payload"];
    p["assets"][0]["category"] = json!("A/1");
    p["assets"][0]["usage"] = json!("main_home");
    let mut garage = p["assets"][0].clone();
    garage["id"] = json!("g");
    garage["category"] = json!("C/6");
    garage["usage"] = json!("appurtenance");
    garage["main_home_id"] = json!("a");
    garage["income_cents"] = json!(10000);
    p["assets"].as_array_mut().unwrap().push(garage);
    p["payments"][0]["tributo"] = json!("3912");
    p["payments"][0]["cents"] = json!(24300);
    let result = run(&input);
    // (84.000 + 16.800) × 0,0068 − 200 = 485,44. Primo semestre 242,72.
    assert_eq!(result["rows"][0]["annual_cents"], 48500);
    assert_eq!(result["rows"][0]["deduction_cents"], 10000);
    assert_eq!(result["rows"][0]["count"], 2);
    assert_eq!(result["remaining_cents"], 24200);
    input["payload"]["assets"][0]["included_appurtenances"] = json!(["C/6"]);
    assert_eq!(run(&input)["diagnostic"]["code"], "appurtenance_limit");
}

#[test]
fn trasferimento_paritario_e_quota_incrementale() {
    let mut input = request();
    let p = &mut input["payload"];
    p["operation"] = json!("annual");
    p["payments"] = json!([]);
    p["assets"][0]["denominator"] = json!(2);
    p["assets"][0]["until"] = json!("2026-04-16");
    let mut next = p["assets"][0].clone();
    next["from"] = json!("2026-04-16");
    next["until"] = Value::Null;
    next["denominator"] = json!(1);
    next["transfer_in"] = json!(true);
    p["assets"].as_array_mut().unwrap().push(next);
    let result = run(&input);
    // 3 mesi al 50% e 9 al 100%, totale esatto 837,90.
    assert_eq!(result["remaining_cents"], 83800);
    assert_eq!(result["rows"][0]["count"], 1);
    input["payload"]["assets"].as_array_mut().unwrap().remove(0);
    assert_eq!(run(&input)["remaining_cents"], 71800);
}

#[test]
fn acconto_solo_con_aliquota_precedente() {
    let mut input = request();
    let p = &mut input["payload"];
    p["operation"] = json!("acconto");
    p["as_of"] = json!("2026-06-11");
    p["assets"][0]["comune"] = json!("H999");
    p["payments"] = json!([]);
    p["manual_rates"] = json!([{"year":2025,"comune":"H999","scenario":"ordinary",
        "category":"A/2","per_100000":900,"minimum":{"cents":1200,"inclusive":false},
        "source":"Valori sintetici per verifica del protocollo"}]);
    let result = run(&input);
    assert_eq!(result["rows"][0]["annual_cents"], Value::Null);
    assert_eq!(result["remaining_cents"], 37800);
    assert_eq!(result["rows"][0]["acconto"], true);
}

#[test]
fn catalogo_e_selettore_comunale() {
    let mut input = request();
    let p = &mut input["payload"];
    p["operation"] = json!("annual");
    p["payments"] = json!([]);
    for index in 0..2100 {
        let code = format!(
            "{}{:03}",
            char::from(b'M' + (index / 1000) as u8),
            index % 1000
        );
        p["bundle"]["rates"].as_array_mut().unwrap().push(json!({
            "year":2026,"comune":code,"scenario":"ordinary","per_100000":860,
            "minimum_euros":12,"source":"Voce sintetica del catalogo di prova"
        }));
    }
    p["assets"][0]["facts"] = json!(["historic", "local_special"]);
    p["assets"][0]["local_case"] = json!("vincolo documentato");
    p["manual_rates"] = json!([{"year":2026,"comune":"F205","scenario":"ordinary",
        "category":"A/2","local_case":"vincolo documentato","requires":["historic","local_special"],
        "per_100000":750,"minimum_euros":12,"source":"Parametro sintetico di prova"}]);
    let result = run(&input);
    // 84.000 × 50% di base × 0,75% di aliquota locale.
    assert_eq!(result["remaining_cents"], 31500);
    input["payload"]["assets"][0]["local_case"] = json!("altro vincolo");
    assert_eq!(run(&input)["diagnostic"]["code"], "missing_rate");
}

#[test]
fn saldo_parziale_senza_conteggiare_la_carenza_dell_acconto() {
    let mut input = request();
    input["payload"]["payments"] = json!([
        {"comune":"F205","tributo":"3918","phase":"acconto","date":"2026-06-16","cents":12000},
        {"comune":"F205","tributo":"3918","phase":"saldo","date":"2026-12-10","cents":20000}
    ]);
    let result = run(&input);
    let row = &result["rows"][0];
    assert_eq!(row["remaining_cents"], 63800);
    assert_eq!(row["advance_outstanding_cents"], 35900);
    assert_eq!(row["payment_cents"], 27900);
    assert_eq!(result["payment_total_cents"], 27900);
    input["payload"]["payments"][1]["phase"] = json!("annual");
    assert_eq!(run(&input)["payment_candidate"], false);
}

#[test]
fn quote_successive_e_vendita_nello_stesso_mese() {
    let mut input = request();
    let p = &mut input["payload"];
    p["operation"] = json!("annual");
    p["payments"] = json!([]);
    let a = p["assets"][0].clone();
    p["assets"] = json!([]);
    for (from, until, n) in [
        ("2026-04-01", "2026-04-10", 1),
        ("2026-04-10", "2026-04-16", 2),
        ("2026-04-16", "2026-04-25", 3),
        ("2026-04-25", "2026-05-01", 4),
    ] {
        let mut segment = a.clone();
        segment["from"] = json!(from);
        segment["until"] = json!(until);
        segment["denominator"] = json!(4);
        segment["numerator"] = json!(n);
        segment["transfer_in"] = json!(true);
        p["assets"].as_array_mut().unwrap().push(segment);
    }
    let out = run(&input);
    // Le tre tranche valgono 30, 21 e 15 giorni, la quarta ne vale 6.
    // 957,60 × 0,75 / 12 = 59,85.
    assert_eq!(out["remaining_cents"], 6000);
    assert_eq!(out["rows"][0]["count"], 1);
    let mut held = a;
    held["from"] = json!("2026-04-04");
    held["until"] = json!("2026-04-24");
    input["payload"]["assets"] = json!([held]);
    assert_eq!(run(&input)["remaining_cents"], 8000);
}

#[test]
fn diritti_distinti_e_condizione_inframensile() {
    let mut input = request();
    let p = &mut input["payload"];
    p["operation"] = json!("annual");
    p["payments"] = json!([]);
    p["assets"][0]["denominator"] = json!(2);
    let mut usufruct = p["assets"][0].clone();
    usufruct["right"] = json!("usufruct");
    usufruct["share_track"] = json!("quota-separata");
    p["assets"].as_array_mut().unwrap().push(usufruct);
    let result = run(&input);
    assert_eq!(result["remaining_cents"], 95800);
    assert_eq!(result["rows"][0]["count"], 1);
    let p = &mut input["payload"];
    p["assets"].as_array_mut().unwrap().pop();
    let mut change = p["assets"][0].clone();
    p["assets"][0]["until"] = json!("2026-04-20");
    change["from"] = json!("2026-04-20");
    change["usage"] = json!("main_home");
    p["assets"].as_array_mut().unwrap().push(change);
    assert_eq!(run(&input)["diagnostic"]["code"], "intra_month_change");
}

#[test]
fn ravvedimento_tra_due_tassi_con_acconto_parziale() {
    let bundle: Value =
        serde_json::from_str(include_str!("../../../app/assets/rules.json")).unwrap();
    let mut input = json!({"protocol":1,"op":"ravvedimento","payload":{
        "bundle":bundle,"input":{
            "year":2025,"phase":"saldo","date":"2026-01-15","comune":"F205",
            "tributo":"3918","count":1,"changed":false,"deduction_cents":0,
            "due_cents":100000,"scope_confirmed":true,
            "assessment_notified":false,"control_known":false,
            "payments":[{"date":"2025-12-12","principal_cents":20000,"settled":false}]
        }
    }});
    let out = run(&input);
    // €800 × 1,25% = €10; 15 giorni al 2% e 15 all'1,6% = €1,18.
    assert_eq!(out["principal_cents"], 80000);
    assert_eq!(out["penalty_cents"], 1000);
    assert_eq!(out["interest_cents"], 118);
    assert_eq!(out["payment_total_cents"], 81100);
    assert_eq!(out["rows"][0]["ravvedimento"], true);
    input["payload"]["input"]["payments"][0]["date"] = json!("2025-12-20");
    assert_eq!(run(&input)["diagnostic"]["code"], "unallocated_late");
    input["payload"]["input"]["payments"][0]["settled"] = json!(true);
    assert_eq!(run(&input)["payment_total_cents"], 81100);
    input["payload"]["input"]["assessment_notified"] = json!(true);
    assert_eq!(run(&input)["diagnostic"]["code"], "assessment");
}

#[test]
fn saldo_con_acconto_assunto_o_effettivo() {
    let mut input = request();
    input["payload"]["payments_confirmed"] = json!(false);
    input["payload"]["advance_mode"] = json!("regular");
    input["payload"]["payments"] = json!([]);
    let regular = run(&input);
    assert_eq!(regular["ordinary_balance_total_cents"], 47900);
    assert_eq!(regular["remaining_cents"], 47900);
    assert_eq!(regular["payment_candidate"], true);
    assert_eq!(regular["rows"][0]["paid_cents"], 0);
    assert_eq!(regular["rows"][0]["assumed_advance_cents"], 47900);
    assert!(regular["rows"][0]["advance_shortage_cents"].is_null());

    input["payload"]["payments"] = request()["payload"]["payments"].clone();
    input["payload"]["payments"][0]["documented"] = json!(true);
    let documented = run(&input);
    assert_eq!(documented["rows"][0]["documented_advance_cents"], 47900);
    assert_eq!(documented["rows"][0]["assumed_advance_cents"], 0);
    assert_eq!(documented["payment_total_cents"], 47900);

    input["payload"]["payments"][0]["cents"] = json!(40000);
    assert_eq!(run(&input)["diagnostic"]["code"], "advance_mode_conflict");
    input["payload"]["advance_mode"] = json!("actual");
    input["payload"]["payments_confirmed"] = json!(true);
    let partial = run(&input);
    assert_eq!(partial["payment_total_cents"], 47900);
    assert_eq!(partial["remaining_cents"], 55800);
    assert_eq!(partial["rows"][0]["advance_outstanding_cents"], 7900);

    input["payload"]["payments"][0]["cents"] = json!(50000);
    input["payload"]["payments"][0]["documented"] = json!(false);
    let excess = run(&input);
    assert_eq!(excess["payment_total_cents"], 45800);
    assert_eq!(excess["rows"][0]["declared_advance_cents"], 50000);
    assert_eq!(excess["rows"][0]["advance_overpayment_cents"], 2100);

    input["payload"]["advance_mode"] = json!("regular");
    input["payload"]["payments"][0]["cents"] = json!(47900);
    input["payload"]["payments"][0]["date"] = json!("2026-06-17");
    assert_eq!(run(&input)["diagnostic"]["code"], "advance_mode_conflict");

    input["payload"]["payments"] = json!([]);
    input["payload"]["advance_mode"] = json!("actual");
    assert_eq!(
        run(&input)["diagnostic"]["code"],
        "advance_payments_missing"
    );
    input["payload"]["advance_mode"] = json!("irregular");
    let omitted = run(&input);
    assert_eq!(omitted["remaining_cents"], 95800);
    assert_eq!(omitted["rows"][0]["advance_outstanding_cents"], 47900);
    assert_eq!(omitted["payment_total_cents"], 47900);

    input["payload"]["advance_mode"] = json!("regular");
    input["payload"]["bundle"]["rates"]
        .as_array_mut()
        .unwrap()
        .retain(|r| r["year"] != 2025);
    let unknown = run(&input);
    assert!(unknown["ordinary_balance_total_cents"].is_null());
    assert_eq!(unknown["payment_candidate"], false);
}

#[test]
fn calendario_verificato_rinvia_festivi_e_fine_settimana() {
    let mut input = request();
    let bundle = &mut input["payload"]["bundle"];
    bundle["ravvedimento"] = Value::Null;
    bundle["calendar"] = json!([
        {"year":2025,
         "advance_nominal":"2025-06-16","advance_due":"2025-06-16",
         "balance_nominal":"2025-12-16","balance_due":"2025-12-16",
         "holidays":[],"source":"Calendario sintetico per test"},
        {"year":2026,
         "advance_nominal":"2026-06-16","advance_due":"2026-06-17",
         "balance_nominal":"2026-12-19","balance_due":"2026-12-22",
         "holidays":["2026-06-16","2026-12-21"],"source":"Calendario sintetico per test"}
    ]);
    input["payload"]["as_of"] = json!("2026-12-22");
    input["payload"]["payments"][0]["phase"] = json!("annual");
    input["payload"]["payments"][0]["date"] = json!("2026-06-17");
    let result = run(&input);
    assert_eq!(result["status"], "ok", "{result}");
    assert_eq!(result["advance_due"], "2026-06-17");
    assert_eq!(result["balance_due"], "2026-12-22");
    assert_eq!(result["payment_candidate"], true);
    assert_eq!(result["remaining_cents"], 47900);

    input["payload"]["as_of"] = json!("2026-12-23");
    assert_eq!(run(&input)["payment_candidate"], false);
    input["payload"]["bundle"]["calendar"][1]["balance_due"] = json!("2026-12-21");
    assert_eq!(run(&input)["diagnostic"]["field"], "calendar");
}

#[test]
fn cambio_anno_senza_regole_verificate() {
    let mut input = request();
    input["payload"]["as_of"] = json!("2026-12-31");
    assert_eq!(run(&input)["status"], "ok");
    input["payload"]["year"] = json!(2027);
    input["payload"]["as_of"] = json!("2027-01-01");
    assert_eq!(run(&input)["diagnostic"]["code"], "unsupported_year");
}

#[test]
fn prospetto_milano_inagibilita_e_contratti() {
    let mut input = request();
    let p = &mut input["payload"];
    p["payments"] = json!([]);
    p["assets"][0]["facts"] = json!(["uninhabitable"]);
    p["assets"][0]["conditions"] = json!({"former_main_home":true,"natural_disaster":true});
    // Nel 2025 calamità e nel 2026 precedente abitazione principale:
    // 500 × 1,05 × 160 × 50% × 0% = 0.
    let exempt = run(&input);
    assert_eq!(exempt["remaining_cents"], 0);
    assert_eq!(exempt["trace"][0]["rate_per_100000"], 0);
    assert_eq!(exempt["payment_candidate"], false);
    input["payload"]["assets"][0]["conditions"] = json!({"natural_disaster":true});
    assert_eq!(run(&input)["diagnostic"]["condition"], "former_main_home");
    input["payload"]["assets"][0]["conditions"]["former_main_home"] = json!(false);
    assert_eq!(run(&input)["rows"][0]["annual_cents"], 47900);

    let a = &mut input["payload"]["assets"][0];
    a["usage"] = json!("agreed_rent");
    a["from"] = json!("2026-07-01");
    a["facts"] = json!(["tenant_main"]);
    a["conditions"] = json!({"agreed_art2":false,"student_contract":true,"tenant_main":true,"agreed_documented":true,"contract_registered":true});
    // 84.000 × 1,04% × 75% × 6/12 = 327,60.
    let student = run(&input);
    assert_eq!(student["payment_total_cents"], 32800);
    assert_eq!(student["payment_candidate"], true);
    input["payload"]["assets"][0]["conditions"]["agreed_art2"] = json!(true);
    input["payload"]["assets"][0]["conditions"]["student_contract"] = json!(false);
    assert_eq!(run(&input)["payment_total_cents"], 23000);
    input["payload"]["assets"][0]["conditions"]["tenant_main"] = json!(false);
    assert_eq!(run(&input)["payment_total_cents"], 32800);
}

#[test]
fn delimitazione_terreno_torino() {
    let mut input = request();
    let p = &mut input["payload"];
    p["payments"] = json!([]);
    let a = &mut p["assets"][0];
    a["comune"] = json!("L219");
    a["kind"] = json!("terreno");
    a["category"] = json!("");
    a["income_cents"] = json!(4000);
    a["circumstances_confirmed"] = json!(false);
    assert_eq!(
        run(&input)["diagnostic"]["code"],
        "unknown_farmland_exemption"
    );
    input["payload"]["assets"][0]["inside_farmland_zone"] = json!(true);
    let exempt = run(&input);
    assert_eq!(exempt["remaining_cents"], 0);
    assert_eq!(exempt["payment_candidate"], false);
    input["payload"]["assets"][0]["inside_farmland_zone"] = json!(false);
    assert_eq!(
        run(&input)["diagnostic"]["code"],
        "unknown_farmland_exemption"
    );
    input["payload"]["assets"][0]["farmland_exemption"] = json!(false);
    // 40 × 1,25 × 135 × 1,06% = 71,55.
    assert_eq!(run(&input)["rows"][0]["annual_cents"], 7200);
}

#[test]
fn capienza_annuale_con_variazione_quota_e_riproduzione_storica() {
    let mut input = request();
    let p = &mut input["payload"];
    p["payments"] = json!([]);
    let a = &mut p["assets"][0];
    a["category"] = json!("A/1");
    a["usage"] = json!("main_home");
    a["denominator"] = json!(10);
    a["occupants"] = json!(1);
    a["until"] = json!("2026-07-01");
    let mut next = a.clone();
    next["from"] = json!("2026-07-01");
    next["until"] = Value::Null;
    next["denominator"] = json!(1);
    p["assets"].as_array_mut().unwrap().push(next);
    let corrected = run(&input);
    // Lordo 28,56 + 285,60. Acconto assorbito, detrazione annua 200.
    assert_eq!(corrected["rows"][0]["advance_cents"], 0);
    assert_eq!(corrected["rows"][0]["annual_deduction_cents"], 20000);
    assert_eq!(corrected["payment_total_cents"], 11400);
    assert_eq!(corrected["detail_version"], 2);
    input["payload"]
        .as_object_mut()
        .unwrap()
        .remove("revised_assessment");
    assert_eq!(run(&input)["payment_total_cents"], 18600);
}

#[test]
fn pubblicazione_provvisoria_blocca_righi_e_importo_pagabile() {
    let mut input = request();
    input["payload"]["unverified_publications"] = json!([[2026, "F205"]]);
    let simulation = run(&input);
    assert_eq!(simulation["remaining_cents"], 47900);
    assert_eq!(simulation["payment_total_cents"], 0);
    assert_eq!(simulation["payment_candidate"], false);
    assert_eq!(simulation["rows"][0]["payment_line"], false);
    input["payload"]["rate_reviews"] = json!([{
        "year":2026,"comune":"F205","scenario":"ordinary","categories":["A/2"],
        "reason":"Condizioni non interpretabili","source":"Prospetto sintetico"
    }]);
    let unresolved = run(&input);
    assert_eq!(unresolved["diagnostic"]["code"], "unresolved_mef_rule");
    assert!(unresolved.get("rows").is_none());
}

#[test]
fn ravvedimento_divisore_nazionale_e_finestra_controversa() {
    let bundle = request()["payload"]["bundle"].clone();
    let mut input = json!({"protocol":1,"op":"ravvedimento","payload":{
        "bundle":bundle,"input":{"year":2025,"phase":"saldo","date":"2026-07-01",
        "comune":"F205","tributo":"3918","count":1,"changed":false,"deduction_cents":0,
        "due_cents":100000,"payments":[],"scope_confirmed":true,
        "assessment_notified":false,"control_known":false}
    }});
    // Sanzione minima 25%: 250 / 8 = 31,25; 250 / 7 = 35,71.
    assert_eq!(run(&input)["penalty_cents"], 3571);
    input["payload"]["input"]["comune"] = json!("B157");
    let review = run(&input);
    assert_eq!(review["boundary_status"], "local_unverified");
    assert_eq!(review["boundary_review_required"], true);
    assert!(
        review["alternative_payment_cents"].as_i64().unwrap()
            < review["payment_total_cents"].as_i64().unwrap()
    );
    input["payload"]["input"]["boundary_evidence"] =
        json!({"criterion":"national","source":"https://comune.example/regolamento"});
    assert_eq!(run(&input)["boundary_status"], "national_verified");
    assert_eq!(run(&input)["boundary_review_required"], false);
    input["payload"]["input"]
        .as_object_mut()
        .unwrap()
        .remove("boundary_evidence");
    input["payload"]["input"]["date"] = json!("2026-06-30");
    assert_eq!(run(&input)["penalty_cents"], 3125);
    assert_eq!(run(&input)["boundary_review_required"], false);
    input["payload"]["input"]["date"] = json!("2026-12-17");
    assert_eq!(run(&input)["penalty_cents"], 3571);
    input["payload"]["input"]["date"] = json!("2026-07-01");
    input["payload"]["bundle"]["ravvedimento"]["local_boundaries"][0]["criterion"] =
        json!("anniversary");
    assert_eq!(run(&input)["penalty_cents"], 3125);
}

#[test]
fn acconto_milano_2025_usa_la_disciplina_danni_del_2024() {
    let mut input = request();
    let p = &mut input["payload"];
    p["year"] = json!(2025);
    p["operation"] = json!("saldo");
    p["as_of"] = json!("2025-12-13");
    p["payments"] = json!([]);
    p["advance_mode"] = json!("irregular");
    p["payments_confirmed"] = json!(true);
    let a = &mut p["assets"][0];
    a["from"] = json!("2025-01-01");
    a["facts"] = json!(["uninhabitable"]);
    a["conditions"] =
        json!({"former_main_home":true,"natural_disaster":false,"force_majeure":true});
    // 500 × 1,05 × 160 × 50% × 1,14% = 478,80 nell'anno di liquidazione.
    let result = run(&input);
    assert_eq!(result["rows"][0]["advance_cents"], 0);
    assert_eq!(result["payment_total_cents"], 47900);
}

#[test]
fn mezzo_mese_con_criterio_comunale_e_cambio_catastale() {
    let mut input = request();
    let p = &mut input["payload"];
    p["operation"] = json!("annual");
    p["payments"] = json!([]);
    p["bundle"]["rates"] = json!([{
        "year":2026,"comune":"L279","scenario":"ordinary","per_100000":1000,
        "minimum_euros":12,"source":"Aliquota sintetica di prova"
    }]);
    let first = &mut p["assets"][0];
    first["comune"] = json!("L279");
    first["until"] = json!("2026-04-16");
    let mut after = first.clone();
    after["from"] = json!("2026-04-16");
    after["until"] = Value::Null;
    after["income_cents"] = json!(100000);
    p["assets"].as_array_mut().unwrap().push(after);
    // Tre mesi da 840 euro annui e nove da 1.680 euro annui.
    let result = run(&input);
    assert_eq!(result["rows"][0]["annual_cents"], 147000);
    assert!(result["trace"][3]["rule"]
        .to_string()
        .contains("local.non_transfer_month"));
    input["payload"]["bundle"]["month_rules"] = json!([]);
    let blocked = run(&input);
    assert_eq!(blocked["diagnostic"]["code"], "intra_month_change");
    let key = blocked["diagnostic"]["month_evidence"]["key"]
        .as_str()
        .unwrap();
    input["payload"]["monthly_evidence"][key] =
        json!({"use_after":false,"source":"https://comune.example/regolamento"});
    assert_eq!(run(&input)["rows"][0]["annual_cents"], 140000);
    input["payload"]["assets"][1]["income_cents"] = json!(110000);
    assert_eq!(run(&input)["diagnostic"]["code"], "intra_month_change");
}

#[test]
fn assimilazione_milano_solo_con_requisito_individuale_accertato() {
    let mut input = request();
    let p = &mut input["payload"];
    p["operation"] = json!("annual");
    p["payments"] = json!([]);
    p["rate_reviews"] = json!([{
        "year":2026,"comune":"F205","scenario":"ordinary","categories":["A/2"],
        "reason":"Assimilazione comunale per anziani o disabili","source":"Prospetto 13159",
        "condition":"retired_care","assimilates_home":true
    }]);
    assert_eq!(run(&input)["diagnostic"]["condition"], "retired_care");
    for (answer, due) in [(true, 0), (false, 95800)] {
        input["payload"]["assets"][0]["conditions"] = json!({"retired_care":answer});
        assert_eq!(run(&input)["remaining_cents"], due);
    }
}

#[test]
fn bellusco_sanzione_entro_un_anno() {
    let bundle = request()["payload"]["bundle"].clone();
    let result = run(&json!({"protocol":1,"op":"ravvedimento","payload":{
        "bundle":bundle,"input":{
            "year":2025,"phase":"saldo","date":"2026-07-14","comune":"A759","tributo":"3918",
            "count":1,"changed":false,"deduction_cents":0,"due_cents":200000,
            "payments":[],"scope_confirmed":true,"assessment_notified":false,"control_known":false
        }
    }}));
    // €2.000 × 3,125% = €62,50. Con €18,74 di interessi l'F24 arrotonda a €2.081.
    assert_eq!(result["penalty_cents"], 6250);
    assert_eq!(result["interest_cents"], 1874);
    assert_eq!(result["payment_total_cents"], 208100);
}

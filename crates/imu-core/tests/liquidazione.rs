use imu_core::call;
use serde_json::{json, Value};

fn request() -> Value {
    let bundle: Value =
        serde_json::from_str(include_str!("../../../app/assets/rules.json")).unwrap();
    json!({"protocol":1,"op":"calculate","payload":{
        "bundle":bundle,"year":2026,"operation":"saldo","as_of":"2026-12-11",
        "subject":"sintetico","complete":true,"assets":[{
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
    input["payload"]["payments"] = json!([]);
    assert_eq!(run(&input)["payment_candidate"], false);
}

#[test]
fn riduzione_quota_e_esenzione() {
    let mut input = request();
    input["payload"]["operation"] = json!("annual");
    input["payload"]["payments"] = json!([]);
    let a = &mut input["payload"]["assets"][0];
    a["usage"] = json!("agreed_rent");
    a["denominator"] = json!(2);
    // 84.000 × 0,0073 × 0,75 × 0,5 = 229,95.
    assert_eq!(run(&input)["remaining_cents"], 23000);
    input["payload"]["assets"][0]["usage"] = json!("main_home");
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

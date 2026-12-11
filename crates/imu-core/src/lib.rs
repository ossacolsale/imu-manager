use chrono::{Datelike, NaiveDate};
use num_rational::BigRational as Rational;
use num_traits::ToPrimitive;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet};

type Result<T> = std::result::Result<T, Value>;

fn error(status: &str, code: &str, field: &str, asset: Option<&str>) -> Value {
    json!({"status":status,"diagnostic":{"code":code,"field":field,"asset":asset}})
}

fn invalid(field: &str) -> Value {
    error("invalid", "invalid_input", field, None)
}

fn blocked(code: &str, field: &str, asset: Option<&str>) -> Value {
    error("blocked", code, field, asset)
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "snake_case")]
enum Use {
    Available,
    MainHome,
    AgreedRent,
    FreeRent,
    Other,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Rule {
    id: String,
    usage: Use,
    categories: Vec<String>,
    multiplier: u16,
    uplift_percent: u8,
    tax_percent: u8,
    tributo: Option<String>,
    source: String,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Rate {
    year: i32,
    comune: String,
    usage: Use,
    per_100000: u16,
    minimum_euros: u16,
    source: String,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Bundle {
    schema_version: u8,
    id: String,
    years: Vec<i32>,
    rules: Vec<Rule>,
    rates: Vec<Rate>,
    rounding_source: String,
    installments_source: String,
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
enum Operation {
    Annual,
    Acconto,
    Saldo,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Asset {
    id: String,
    comune: String,
    regime: String,
    usage: Option<Use>,
    circumstances_confirmed: bool,
    category: String,
    income_cents: i64,
    right: String,
    numerator: u32,
    denominator: u32,
    from: NaiveDate,
    until: Option<NaiveDate>,
    changed: bool,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Payment {
    comune: String,
    tributo: String,
    phase: Operation,
    date: NaiveDate,
    cents: i64,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Request {
    bundle: Bundle,
    year: i32,
    operation: Operation,
    as_of: NaiveDate,
    subject: String,
    complete: bool,
    assets: Vec<Asset>,
    manual_rates: Vec<Rate>,
    payments: Vec<Payment>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Envelope {
    protocol: u8,
    #[serde(flatten)]
    message: Message,
}

#[derive(Deserialize)]
#[serde(
    tag = "op",
    content = "payload",
    rename_all = "snake_case",
    deny_unknown_fields
)]
enum Message {
    ValidateBundle(Bundle),
    Calculate(Request),
}

pub fn call(bytes: &[u8]) -> Vec<u8> {
    let result = match serde_json::from_slice::<Envelope>(bytes) {
        Ok(body) if body.protocol == 1 => match body.message {
            Message::ValidateBundle(mut bundle) => bundle
                .validate()
                .map(|_| json!({"status":"ok","digest": digest(&bundle)})),
            Message::Calculate(request) => calculate(request),
        },
        _ => Err(invalid("protocol")),
    };
    serde_json_canonicalizer::to_vec(&result.unwrap_or_else(|e| e))
        .expect("internal response is serializable")
}

fn digest(value: &impl Serialize) -> String {
    format!(
        "{:x}",
        Sha256::digest(serde_json_canonicalizer::to_vec(value).unwrap())
    )
}

fn code_ok(code: &str) -> bool {
    code.len() == 4
        && code.as_bytes()[0].is_ascii_uppercase()
        && code.as_bytes()[1..].iter().all(u8::is_ascii_digit)
}

fn source_ok(s: &str) -> bool {
    !s.trim().is_empty() && s.len() <= 1500
}

fn valid_rates(rates: &[Rate]) -> bool {
    let mut keys = BTreeSet::new();
    rates.len() <= 2048
        && rates.iter().all(|r| {
            code_ok(&r.comune)
                && (2020..=2100).contains(&r.year)
                && r.per_100000 <= 1140
                && source_ok(&r.source)
                && keys.insert((r.year, &r.comune, r.usage))
        })
}

impl Bundle {
    fn validate(&mut self) -> Result<()> {
        let mut selectors = BTreeSet::new();
        let mut ids = BTreeSet::new();
        let valid = self.schema_version == 1
            && source_ok(&self.id)
            && source_ok(&self.rounding_source)
            && source_ok(&self.installments_source)
            && !self.years.is_empty()
            && self.years.iter().all(|y| (2020..=2100).contains(y))
            && !self.rules.is_empty()
            && self.rules.len() <= 64
            && self.rules.iter_mut().all(|r| {
                r.categories.sort();
                source_ok(&r.id)
                    && ids.insert(r.id.clone())
                    && source_ok(&r.source)
                    && r.multiplier > 0
                    && r.multiplier <= 1000
                    && r.uplift_percent <= 100
                    && r.tax_percent <= 100
                    && (r.tax_percent == 0) == r.tributo.is_none()
                    && r.tributo
                        .as_ref()
                        .is_none_or(|t| t.len() == 4 && t.bytes().all(|b| b.is_ascii_digit()))
                    && !r.categories.is_empty()
                    && r.categories.len() <= 32
                    && r.categories
                        .iter()
                        .all(|c| selectors.insert((r.usage, c.clone())))
            })
            && valid_rates(&self.rates);
        self.years.sort_unstable();
        if !valid || self.years.windows(2).any(|p| p[0] == p[1]) {
            return Err(invalid("bundle"));
        }
        self.rules.sort_by(|a, b| a.id.cmp(&b.id));
        sort_rates(&mut self.rates);
        Ok(())
    }
}

fn sort_rates(rates: &mut [Rate]) {
    rates.sort_by(|a, b| (a.year, &a.comune, a.usage).cmp(&(b.year, &b.comune, b.usage)));
}

fn ratio(n: i64, d: i64) -> Rational {
    Rational::new(n.into(), d.into())
}

fn exact(r: &Rational) -> Value {
    json!({"n":r.numer().to_string(),"d":r.denom().to_string()})
}

fn day(year: i32, month: u32, day: u32) -> NaiveDate {
    NaiveDate::from_ymd_opt(year, month, day).unwrap()
}

fn months(a: &Asset, year: i32, end_month: u32) -> Result<i64> {
    let mut count = 0;
    for month in 1..=end_month {
        let start = day(year, month, 1);
        let end = if month == 12 {
            day(year + 1, 1, 1)
        } else {
            day(year, month + 1, 1)
        };
        let held = (end.min(a.until.unwrap_or(end)) - start.max(a.from)).num_days();
        let length = (end - start).num_days();
        if 2 * held == length {
            return Err(blocked("transfer_tie", "period", Some(&a.id)));
        }
        count += i64::from(2 * held > length);
    }
    Ok(count)
}

#[derive(Default)]
struct Group {
    annual: Rational,
    advance: Rational,
    count: u32,
    advance_count: u32,
    minimum: u16,
    changed: bool,
    advance_known: bool,
    manual: bool,
}

impl Request {
    fn rate(&self, a: &Asset, usage: Use, year: i32) -> Result<Option<(&Rate, bool)>> {
        let matches = |r: &&Rate| r.comune == a.comune && r.usage == usage && r.year == year;
        let official = self.bundle.rates.iter().find(matches);
        let manual = self.manual_rates.iter().find(matches);
        if matches!((official, manual), (Some(o), Some(m)) if o.per_100000 != m.per_100000 || o.minimum_euros != m.minimum_euros)
        {
            return Err(blocked("rate_conflict", "rate", Some(&a.id)));
        }
        Ok(official
            .map(|r| (r, false))
            .or_else(|| manual.map(|r| (r, true))))
    }
}

fn round_euros(cents: &Rational) -> Result<i64> {
    ((cents + ratio(50, 1)) / ratio(100, 1))
        .to_integer()
        .to_i64()
        .and_then(|n| n.checked_mul(100))
        .ok_or_else(|| invalid("amount"))
}

fn calculate(mut req: Request) -> Result<Value> {
    req.bundle.validate()?;
    if req.subject.is_empty()
        || req.assets.len() > 512
        || req.payments.len() > 2048
        || !valid_rates(&req.manual_rates)
        || req
            .payments
            .iter()
            .any(|p| p.cents <= 0 || p.cents > 1_000_000_000_00 || !code_ok(&p.comune))
    {
        return Err(invalid("request"));
    }
    if !req.bundle.years.contains(&req.year) {
        return Err(blocked("unsupported_year", "year", None));
    }
    if !req.complete || req.assets.is_empty() {
        return Err(blocked("incomplete_scope", "complete", None));
    }
    req.assets.sort_by(|a, b| a.id.cmp(&b.id));
    if let Some(pair) = req.assets.windows(2).find(|p| p[0].id == p[1].id) {
        return Err(blocked("multiple_periods", "period", Some(&pair[0].id)));
    }
    sort_rates(&mut req.manual_rates);
    req.payments.sort_by(|a, b| {
        (&a.comune, &a.tributo, a.date, a.cents, a.phase as u8).cmp(&(
            &b.comune,
            &b.tributo,
            b.date,
            b.cents,
            b.phase as u8,
        ))
    });
    let mut groups = BTreeMap::<(&str, &str), Group>::new();
    let mut trace = Vec::new();
    let mut main_homes = Vec::new();
    for a in &req.assets {
        let at = Some(a.id.as_str());
        if a.regime != "imu" || !code_ok(&a.comune) {
            let code = match a.regime.as_str() {
                "imi" => "regime_imi",
                "imis" => "regime_imis",
                "ilia" => "regime_ilia",
                _ => "unsupported_regime",
            };
            return Err(blocked(code, "comune", at));
        }
        if !matches!(
            a.right.as_str(),
            "ownership" | "usufruct" | "use" | "habitation" | "surface" | "emphyteusis"
        ) {
            return Err(blocked("unsupported_right", "right", at));
        }
        if !a.circumstances_confirmed {
            return Err(blocked("unknown_circumstances", "usage", at));
        }
        let usage = a.usage.ok_or_else(|| blocked("missing_use", "usage", at))?;
        let rule = req
            .bundle
            .rules
            .iter()
            .find(|r| r.usage == usage && r.categories.contains(&a.category))
            .ok_or_else(|| blocked("unsupported_case", "category", at))?;
        if a.income_cents <= 0
            || a.income_cents > 100_000_000_00
            || a.numerator == 0
            || a.numerator > a.denominator
            || a.until.is_some_and(|end| end <= a.from)
        {
            return Err(invalid("asset"));
        }
        if usage == Use::MainHome {
            let start = a.from.max(day(req.year, 1, 1));
            let next_year = day(req.year + 1, 1, 1);
            let end = a.until.unwrap_or(next_year).min(next_year);
            if main_homes
                .iter()
                .any(|&(from, until)| from < end && start < until)
            {
                return Err(blocked("overlapping_main_homes", "usage", at));
            }
            main_homes.push((start, end));
        }
        let count = months(a, req.year, 12)?;
        let first = months(a, req.year, 6)?;
        let base = ratio(a.income_cents, 1)
            * ratio(100 + i64::from(rule.uplift_percent), 100)
            * ratio(i64::from(rule.multiplier), 1);
        let taxable = &base
            * ratio(i64::from(a.numerator), i64::from(a.denominator))
            * ratio(i64::from(rule.tax_percent), 100)
            / ratio(12, 1);
        let mut step = json!({"asset":a.id,"rule":rule.id,"source":rule.source,
            "months":count,"first_semester":first,"base_cents":exact(&base),"tax_cents":exact(&ratio(0,1))});
        if let Some(tributo) = &rule.tributo {
            let (current, manual) = req
                .rate(a, usage, req.year)?
                .ok_or_else(|| blocked("missing_rate", "rate", at))?;
            let previous = req.rate(a, usage, req.year - 1)?;
            let annual = &taxable * ratio(count * i64::from(current.per_100000), 100000);
            let group = groups.entry((&a.comune, tributo)).or_insert_with(|| Group {
                minimum: current.minimum_euros,
                advance_known: true,
                ..Default::default()
            });
            if group.minimum != current.minimum_euros {
                return Err(blocked("minimum_conflict", "rate", at));
            }
            group.count += u32::from(count > 0);
            group.advance_count += u32::from(first > 0);
            group.changed |= a.changed;
            group.manual |= manual;
            group.annual += &annual;
            if let Some((rate, manual)) = previous {
                group.advance += &taxable * ratio(first * i64::from(rate.per_100000), 100000);
                group.manual |= manual;
                step["advance_rate_source"] = json!(rate.source);
            } else if first > 0 {
                group.advance_known = false;
            }
            step["tax_cents"] = exact(&annual);
            step["rate_source"] = json!(current.source);
            step["rate_per_100000"] = json!(current.per_100000);
        }
        trace.push(step);
    }
    let mut rows = Vec::new();
    let mut total = 0i64;
    let mut payment_ready = req.operation != Operation::Annual;
    for ((comune, tributo), group) in groups {
        if !group.advance_known && req.operation != Operation::Annual {
            return Err(blocked("missing_previous_rate", "rate", None));
        }
        let minimum = ratio(i64::from(group.minimum) * 100, 1);
        let annual = if group.annual <= minimum {
            0
        } else {
            round_euros(&group.annual)?
        };
        let advance = if annual == 0 {
            0
        } else {
            round_euros(&group.advance)?
        };
        let relevant = req
            .payments
            .iter()
            .filter(|p| p.comune == comune && p.tributo == tributo && p.date <= req.as_of);
        let paid: i64 = relevant
            .clone()
            .filter(|p| req.operation != Operation::Acconto || p.phase == Operation::Acconto)
            .map(|p| p.cents)
            .sum();
        let timely: i64 = relevant
            .filter(|p| p.phase == Operation::Acconto && p.date <= day(req.year, 6, 16))
            .map(|p| p.cents)
            .sum();
        let due = if req.operation == Operation::Acconto {
            advance
        } else {
            annual
        };
        let remaining = (due - paid).max(0);
        let count = if req.operation == Operation::Acconto {
            group.advance_count
        } else {
            group.count
        };
        // Estimates and previously overdue obligations are never payment instructions.
        payment_ready &= !group.manual
            && count <= 99
            && remaining % 100 == 0
            && req.as_of.year() == req.year
            && match req.operation {
                Operation::Acconto => req.as_of <= day(req.year, 6, 16) && paid == 0,
                Operation::Saldo => {
                    req.as_of >= day(req.year, 10, 28)
                        && req.as_of <= day(req.year, 12, 16)
                        && timely == advance
                        && paid == timely
                }
                Operation::Annual => false,
            };
        total += remaining;
        rows.push(json!({"key":format!("{comune}:{tributo}"),"comune":comune,"tributo":tributo,
            "beneficiary":"comune","annual_cents":annual,"advance_cents":group.advance_known.then_some(advance),
            "due_cents":due,"paid_cents":paid,"remaining_cents":remaining,"excess_cents":(paid-due).max(0),
            "count":count,"changed":group.changed,"manual":group.manual}));
    }
    Ok(
        json!({"status":"ok","core":env!("CARGO_PKG_VERSION"),"input_digest":digest(&req),
        "bundle_digest":digest(&req.bundle),"year":req.year,"operation":req.operation,
        "as_of":req.as_of,"rows":rows,"trace":trace,"remaining_cents":total,
        "payment_candidate":payment_ready && total>0,"rounding_source":req.bundle.rounding_source,
        "installments_source":req.bundle.installments_source}),
    )
}

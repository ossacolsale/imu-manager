use chrono::{Datelike, NaiveDate};
use num_rational::BigRational as Rational;
use num_traits::ToPrimitive;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet};
mod rules;
use rules::{
    rate_issue, sort_and_check_rates, Bundle, Effect, Fact, Kind, Minimum, Rate, Rates, Scenario,
    Use,
};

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
    #[serde(default)]
    kind: Kind,
    #[serde(default)]
    facts: BTreeSet<Fact>,
    #[serde(default)]
    local_case: Option<String>,
    #[serde(default)]
    main_home_id: Option<String>,
    #[serde(default)]
    included_appurtenances: BTreeSet<String>,
    #[serde(default)]
    occupants: Option<u16>,
    #[serde(default)]
    transfer_in: bool,
    #[serde(default)]
    transfer_out: bool,
    #[serde(default)]
    period_id: Option<String>,
    #[serde(default)]
    unknown_basis: bool,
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
    #[serde(default)]
    payments_confirmed: bool,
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

fn ratio(n: i64, d: i64) -> Rational {
    Rational::new(n.into(), d.into())
}

fn exact(r: &Rational) -> Value {
    json!({"n":r.numer().to_string(),"d":r.denom().to_string()})
}

fn day(year: i32, month: u32, day: u32) -> NaiveDate {
    NaiveDate::from_ymd_opt(year, month, day).unwrap()
}

#[derive(Default)]
struct Amounts<'a> {
    tax: Rational,
    deduction: Rational,
    assets: BTreeSet<&'a str>,
    changed: bool,
    manual: bool,
}

type Key<'a> = (&'a str, &'static str);
type Ledger<'a> = BTreeMap<Key<'a>, Amounts<'a>>;
type Month<'a> = (&'a Asset, u32, Rational, bool);

fn taxable_right(a: &Asset) -> bool {
    matches!(
        a.right.as_str(),
        "ownership" | "usufruct" | "use" | "habitation" | "surface" | "emphyteusis"
    )
}

fn same_terms(a: &Asset, b: &Asset) -> bool {
    a.comune == b.comune
        && a.regime == b.regime
        && a.usage == b.usage
        && a.circumstances_confirmed == b.circumstances_confirmed
        && a.kind == b.kind
        && a.category == b.category
        && a.income_cents == b.income_cents
        && a.facts == b.facts
        && a.local_case == b.local_case
        && a.main_home_id == b.main_home_id
        && a.occupants == b.occupants
        && a.included_appurtenances == b.included_appurtenances
        && a.unknown_basis == b.unknown_basis
}

fn share(a: &Asset) -> Rational {
    ratio(i64::from(a.numerator), i64::from(a.denominator))
}

fn months(req: &Request) -> Result<Vec<Month<'_>>> {
    let mut months = Vec::new();
    let mut groups = BTreeMap::<&str, Vec<&Asset>>::new();
    for a in &req.assets {
        groups.entry(&a.id).or_default().push(a);
    }
    for (id, parts) in groups {
        if parts
            .windows(2)
            .any(|p| p[0].until.is_none_or(|end| end > p[1].from))
        {
            return Err(blocked("overlapping_periods", "period", Some(id)));
        }
        let limit = if req.operation == Operation::Acconto {
            6
        } else {
            12
        };
        for month in 1..=limit {
            let start = day(req.year, month, 1);
            let end = if month == 12 {
                day(req.year + 1, 1, 1)
            } else {
                day(req.year, month + 1, 1)
            };
            let present: Vec<_> = parts
                .iter()
                .copied()
                .filter(|a| a.from < end && a.until.is_none_or(|until| until > start))
                .collect();
            if let Some(a) = present
                .iter()
                .find(|a| !taxable_right(a) && a.right != "bare")
            {
                return Err(blocked("unsupported_right", "right", Some(&a.id)));
            }
            let active: Vec<_> = present
                .iter()
                .copied()
                .filter(|a| taxable_right(a))
                .collect();
            let held: i64 = active
                .iter()
                .map(|a| (end.min(a.until.unwrap_or(end)) - start.max(a.from)).num_days())
                .sum();
            let length = (end - start).num_days();
            if held == 0 || 2 * held < length {
                continue;
            }
            let first = active[0];
            let last = active[active.len() - 1];
            if 2 * held == length {
                let contiguous = active.windows(2).all(|p| p[0].until == Some(p[1].from));
                if contiguous
                    && first.from > start
                    && last.until.is_none_or(|d| d >= end)
                    && first.transfer_in
                {
                    // In parità l'intero mese spetta all'acquirente.
                } else if contiguous
                    && first.from <= start
                    && last.until.is_some_and(|d| d < end)
                    && last.transfer_out
                {
                    continue;
                } else {
                    return Err(blocked("transfer_tie", "period", Some(id)));
                }
            }
            if active.iter().any(|a| !same_terms(first, a)) {
                return Err(blocked("intra_month_change", "period", Some(id)));
            }
            let mut effective = share(first);
            if active.iter().any(|a| share(a) != effective) {
                let plain_transfer = active.len() == 2
                    && held == length
                    && first.until == Some(last.from)
                    && first.right == last.right
                    && (last.transfer_in || first.transfer_out);
                if !plain_transfer {
                    return Err(blocked("intra_month_change", "period", Some(id)));
                }
                let after = share(last);
                let days_after = (end - last.from).num_days();
                if (after > effective && last.transfer_in)
                    || (after < effective && first.transfer_out)
                {
                    if 2 * days_after >= length {
                        effective = after;
                    }
                } else {
                    return Err(blocked("transfer_tie", "period", Some(id)));
                }
            }
            months.push((first, month, effective, active.iter().any(|a| a.changed)));
        }
    }
    Ok(months)
}

fn set_minimum(minima: &mut BTreeMap<String, Minimum>, code: &str, min: Minimum) -> Result<()> {
    if minima
        .insert(code.into(), min)
        .is_some_and(|old| old != min)
    {
        return Err(blocked("minimum_conflict", "rate", None));
    }
    Ok(())
}

fn eligible_local(usage: Use, a: &Asset) -> Result<Option<(Scenario, &'static str)>> {
    let building = match usage {
        Use::MainHome if matches!(a.category.as_str(), "A/1" | "A/8" | "A/9") => {
            (Scenario::MainHome, "3912")
        }
        Use::MainHome
            if matches!(
                a.category.as_str(),
                "A/2" | "A/3" | "A/4" | "A/5" | "A/6" | "A/7" | "A/11"
            ) =>
        {
            return Ok(None)
        }
        Use::MainHome | Use::Other | Use::Appurtenance => {
            return Err(blocked("unsupported_case", "usage", Some(&a.id)))
        }
        Use::Rural => (Scenario::Rural, "3913"),
        _ if a.category == "D/10" => {
            return Err(blocked("rural_confirmation", "usage", Some(&a.id)))
        }
        Use::Available if a.category.starts_with("D/") => (Scenario::ProductiveD, "3930"),
        Use::Available => (Scenario::Ordinary, "3918"),
        Use::AgreedRent | Use::FreeRent | Use::Loan
            if !a.category.starts_with("A/") || a.category == "A/10" =>
        {
            return Err(blocked("unsupported_case", "usage", Some(&a.id)))
        }
        Use::AgreedRent => (Scenario::AgreedRent, "3918"),
        Use::FreeRent => (Scenario::FreeRent, "3918"),
        Use::Loan => (Scenario::Loan, "3918"),
    };
    Ok(Some(match (a.kind, usage) {
        (Kind::Fabbricato, _) => building,
        (Kind::Terreno, Use::Available) => (Scenario::Farmland, "3914"),
        (Kind::Area, Use::Available) => (Scenario::BuildingLand, "3916"),
        _ => return Err(blocked("unsupported_case", "usage", Some(&a.id))),
    }))
}

struct Assessed<'a> {
    asset: &'a Asset,
    month: u32,
    base: Rational,
    share: Rational,
    changed: bool,
    reduction: Rational,
    local: Option<(Scenario, &'static str)>,
    home: Option<&'a Asset>,
    rules: Vec<(&'a str, &'a str)>,
}

fn assess<'a>(req: &'a Request, months: &[Month<'a>]) -> Result<Vec<Assessed<'a>>> {
    let mut result = Vec::new();
    let mut homes = BTreeMap::new();
    let mut links = BTreeSet::new();
    let mut pension_home = None;
    for &(a, m, _, _) in months {
        if a.usage == Some(Use::MainHome) && homes.insert(m, a).is_some() {
            return Err(blocked("overlapping_main_homes", "usage", Some(&a.id)));
        }
    }
    for &(a, m, ref share, changed) in months {
        let at = Some(a.id.as_str());
        if a.unknown_basis {
            return Err(blocked("unknown_basis", "category", at));
        }
        let usage = a.usage.ok_or_else(|| blocked("missing_use", "usage", at))?;
        if !a.circumstances_confirmed {
            return Err(blocked("unknown_circumstances", "usage", at));
        }
        if a.facts.contains(&Fact::LocalSpecial)
            && a.local_case
                .as_ref()
                .is_none_or(|name| name.trim().is_empty() || name.len() > 120)
        {
            return Err(blocked("missing_local_case", "usage", at));
        }
        let home = if usage == Use::Appurtenance {
            let home = homes
                .get(&m)
                .copied()
                .filter(|h| {
                    Some(&h.id) == a.main_home_id.as_ref()
                        && h.comune == a.comune
                        && h.id != a.id
                        && h.circumstances_confirmed
                })
                .ok_or_else(|| blocked("missing_home_link", "usage", at))?;
            if !matches!(a.category.as_str(), "C/2" | "C/6" | "C/7")
                || home.included_appurtenances.contains(&a.category)
                || !links.insert((m, &home.id, &a.category))
            {
                return Err(blocked("appurtenance_limit", "usage", at));
            }
            Some(home)
        } else if usage == Use::MainHome {
            Some(a)
        } else {
            None
        };
        let base = req
            .bundle
            .base(a)
            .ok_or_else(|| blocked("unsupported_case", "category", at))?;
        let mut rules = vec![(base.id.as_str(), base.source.as_str())];
        let mut local = if let Some(h) = home {
            eligible_local(Use::MainHome, h)?
        } else {
            eligible_local(usage, a)?
        };
        let mut basis_percent = 100i64;
        let mut tax_percent = 100;
        for b in &req.bundle.benefits {
            if b.kind != a.kind
                || b.usage.is_some_and(|u| u != usage)
                || b.requires.is_some_and(|f| !a.facts.contains(&f))
                || (!b.categories.is_empty() && !b.categories.contains(&a.category))
            {
                continue;
            }
            rules.push((&b.id, &b.source));
            match b.effect {
                Effect::Exempt => local = None,
                Effect::BasePercent { percent }
                    if basis_percent == 100
                        || (a.facts.contains(&Fact::Historic)
                            && a.facts.contains(&Fact::Uninhabitable)
                            && matches!(
                                b.requires,
                                Some(Fact::Historic | Fact::Uninhabitable)
                            )) =>
                {
                    basis_percent = basis_percent * i64::from(percent) / 100;
                }
                Effect::TaxPercent { percent } if tax_percent == 100 => tax_percent = percent,
                _ => return Err(blocked("benefit_conflict", "usage", at)),
            }
        }
        if a.facts.contains(&Fact::PensionAbroad) {
            if pension_home.replace(&a.id).is_some_and(|id| id != &a.id)
                || !matches!(a.right.as_str(), "ownership" | "usufruct")
            {
                return Err(blocked("benefit_conflict", "usage", at));
            }
        }
        if (usage == Use::Loan
            && a.facts.contains(&Fact::QualifiedLoan)
            && matches!(a.category.as_str(), "A/1" | "A/8" | "A/9"))
            || (basis_percent < 100 && tax_percent < 100)
            || (a.facts.contains(&Fact::PensionAbroad)
                && (usage != Use::Available
                    || a.category == "A/10"
                    || !a.category.starts_with("A/")))
            || a.facts.contains(&Fact::RetiredCare)
            || (a.facts.contains(&Fact::Uninhabitable) && usage != Use::Available)
        {
            return Err(blocked("benefit_conflict", "usage", at));
        }
        if a.facts.iter().any(|f| {
            *f != Fact::LocalSpecial
                && !(*f == Fact::TenantMain && usage == Use::AgreedRent)
                && !req.bundle.benefits.iter().any(|b| {
                    b.requires == Some(*f) && b.kind == a.kind && b.usage.is_none_or(|u| u == usage)
                })
        }) {
            return Err(blocked("benefit_conflict", "usage", at));
        }
        if local.is_some() && a.income_cents == 0 {
            return Err(blocked("missing_basis", "category", at));
        }
        let base_amount = ratio(a.income_cents, 1)
            * ratio(i64::from(100 + u16::from(base.uplift_percent)), 100)
            * ratio(i64::from(base.multiplier), 1)
            * ratio(basis_percent, 100);
        result.push(Assessed {
            asset: a,
            month: m,
            base: base_amount,
            share: share.clone(),
            changed,
            reduction: ratio(i64::from(tax_percent), 100),
            local,
            home,
            rules,
        });
    }
    Ok(result)
}

struct Evaluation<'a> {
    annual: Ledger<'a>,
    advance: Ledger<'a>,
    prior_year_basis: Ledger<'a>,
    current_minima: BTreeMap<String, Minimum>,
    prior_minima: BTreeMap<String, Minimum>,
    missing_prior: BTreeSet<&'a str>,
    prior_issue: Option<Value>,
    trace: Vec<Value>,
}

fn book<'a>(
    ledger: &mut Ledger<'a>,
    deductions: &mut BTreeMap<(Key<'a>, &'a str, u32), (Rational, Rational)>,
    item: &Assessed<'a>,
    rate: &Rate,
    manual: bool,
) -> Result<Rational> {
    let (scenario, code) = item.local.unwrap();
    let a = item.asset;
    let base = &item.base * &item.share * &item.reduction / ratio(12, 1);
    let total = &base * ratio(i64::from(rate.per_100000), 100000);
    let state = if scenario == Scenario::ProductiveD {
        &base * ratio(760, 100000)
    } else {
        ratio(0, 1)
    };
    for (code, amount) in [(code, &total - &state), ("3925", state)] {
        if amount == ratio(0, 1) {
            continue;
        }
        let key = (a.comune.as_str(), code);
        let row = ledger.entry(key).or_default();
        row.tax += &amount;
        row.assets.insert(&a.id);
        row.changed |= item.changed;
        row.manual |= manual;
        if let Some(home) = item.home {
            let count = home
                .occupants
                .filter(|n| *n > 0)
                .or_else(|| (home.numerator == home.denominator).then_some(1))
                .ok_or_else(|| blocked("missing_occupants", "usage", Some(&home.id)))?;
            let entry = deductions.entry((key, &home.id, item.month)).or_default();
            entry.0 += &amount;
            entry.1 = ratio(20000, 12 * i64::from(count));
        }
    }
    Ok(total)
}

type Deductions<'a> = BTreeMap<(Key<'a>, &'a str, u32), (Rational, Rational)>;

fn apply_deductions<'a>(ledger: &mut Ledger<'a>, deductions: Deductions<'a>) {
    for ((key, _, _), (gross, discount)) in deductions {
        let cap = gross.min(discount);
        let row = ledger.get_mut(&key).unwrap();
        row.deduction += &cap;
        row.tax -= cap;
    }
}

fn evaluate<'a>(
    req: &Request,
    rates: &Rates<'_>,
    assessed: &[Assessed<'a>],
) -> Result<Evaluation<'a>> {
    let mut out = Evaluation {
        annual: BTreeMap::new(),
        advance: BTreeMap::new(),
        prior_year_basis: BTreeMap::new(),
        current_minima: BTreeMap::new(),
        prior_minima: BTreeMap::new(),
        missing_prior: BTreeSet::new(),
        prior_issue: None,
        trace: Vec::new(),
    };
    let (mut current_d, mut advance_d, mut previous_d) =
        (BTreeMap::new(), BTreeMap::new(), BTreeMap::new());
    for a in assessed {
        let asset = a.asset;
        let mut step = json!({"asset":asset.id,"rule":a.rules.iter().map(|r|r.0).collect::<Vec<_>>().join(", "),
            "source":a.rules.iter().map(|r|r.1).collect::<Vec<_>>().join(" · "),
            "month":a.month,"months":1,"first_semester":i32::from(a.month<=6),"share":exact(&a.share),
            "base_cents":exact(&a.base),"tax_cents":exact(&ratio(0,1))});
        if let Some((scenario, _)) = a.local {
            if req.operation != Operation::Acconto {
                let (r, manual) = rates
                    .find(asset, scenario, req.year)?
                    .ok_or_else(|| rate_issue("missing_rate", asset, scenario, req.year))?;
                set_minimum(&mut out.current_minima, &asset.comune, r.minimum().unwrap())
                    .map_err(|_| rate_issue("minimum_conflict", asset, scenario, req.year))?;
                let tax = book(&mut out.annual, &mut current_d, a, r, manual)?;
                step["rate_source"] = json!(r.source);
                step["rate_per_100000"] = json!(r.per_100000);
                step["tax_cents"] = exact(&tax);
            }
            if req.operation != Operation::Annual {
                match rates.find(asset, scenario, req.year - 1)? {
                    Some((r, manual)) => {
                        set_minimum(&mut out.prior_minima, &asset.comune, r.minimum().unwrap())
                            .map_err(|_| {
                                rate_issue("minimum_conflict", asset, scenario, req.year - 1)
                            })?;
                        if a.month <= 6 {
                            let tax = book(&mut out.advance, &mut advance_d, a, r, manual)?;
                            step["advance_rate_source"] = json!(r.source);
                            if req.operation == Operation::Acconto {
                                step["tax_cents"] = exact(&tax)
                            }
                        }
                        book(&mut out.prior_year_basis, &mut previous_d, a, r, manual)?;
                    }
                    None if req.operation == Operation::Acconto || a.month <= 6 => {
                        let issue =
                            rate_issue("missing_previous_rate", asset, scenario, req.year - 1);
                        if req.operation == Operation::Acconto {
                            return Err(issue);
                        }
                        out.missing_prior.insert(&asset.comune);
                        out.prior_issue.get_or_insert(issue["diagnostic"].clone());
                    }
                    None => {}
                }
            }
        }
        out.trace.push(step);
    }
    apply_deductions(&mut out.annual, current_d);
    apply_deductions(&mut out.advance, advance_d);
    apply_deductions(&mut out.prior_year_basis, previous_d);
    Ok(out)
}

fn round_cents(value: &Rational, scale: i64) -> Result<i64> {
    ((value + ratio(scale, 2)) / ratio(scale, 1))
        .to_integer()
        .to_i64()
        .and_then(|n| n.checked_mul(scale))
        .ok_or_else(|| invalid("amount"))
}

fn below_minimum(ledger: &Ledger<'_>, minima: &BTreeMap<String, Minimum>) -> BTreeSet<String> {
    let mut totals = BTreeMap::<&str, Rational>::new();
    for (&(comune, _), row) in ledger {
        *totals.entry(comune).or_default() += &row.tax;
    }
    totals
        .into_iter()
        .filter(|(comune, total)| {
            minima.get(*comune).is_some_and(|m| {
                let limit = ratio(i64::from(m.cents), 1);
                *total < limit || (m.inclusive && *total == limit)
            })
        })
        .map(|(c, _)| c.to_string())
        .collect()
}

fn calculate(mut req: Request) -> Result<Value> {
    req.bundle.validate()?;
    if req.subject.is_empty()
        || !sort_and_check_rates(&mut req.manual_rates)
        || req
            .payments
            .iter()
            .any(|p| p.cents <= 0 || p.cents > 100_000_000_000 || !code_ok(&p.comune))
    {
        return Err(invalid("request"));
    }
    if !req.bundle.years.contains(&req.year) {
        return Err(blocked("unsupported_year", "year", None));
    }
    if !req.complete || req.assets.is_empty() {
        return Err(blocked("incomplete_scope", "complete", None));
    }
    for a in &req.assets {
        let at = Some(a.id.as_str());
        if a.regime != "imu" || !code_ok(&a.comune) {
            return Err(blocked(
                match a.regime.as_str() {
                    "imi" => "regime_imi",
                    "imis" => "regime_imis",
                    "ilia" => "regime_ilia",
                    _ => "unsupported_regime",
                },
                "comune",
                at,
            ));
        }
        if a.id.is_empty()
            || a.numerator == 0
            || a.numerator > a.denominator
            || a.until.is_some_and(|d| d <= a.from)
            || (a.right != "bare" && !(0..=100_000_000_000).contains(&a.income_cents))
        {
            return Err(invalid("asset"));
        }
    }
    req.assets
        .sort_by(|a, b| (&a.id, a.from, a.until).cmp(&(&b.id, b.from, b.until)));
    req.payments.sort_by(|a, b| {
        (&a.comune, &a.tributo, a.date, a.cents, a.phase as u8).cmp(&(
            &b.comune,
            &b.tributo,
            b.date,
            b.cents,
            b.phase as u8,
        ))
    });
    let candidate_months = months(&req)?;
    let assessed = assess(&req, &candidate_months)?;
    let rates = Rates::new(&req.bundle.rates, &req.manual_rates);
    let ledger = evaluate(&req, &rates, &assessed)?;
    let annual_min = below_minimum(&ledger.annual, &ledger.current_minima);
    let prior_min = below_minimum(&ledger.prior_year_basis, &ledger.prior_minima);
    let mut keys: BTreeSet<(&str, &str)> = ledger
        .annual
        .keys()
        .chain(ledger.advance.keys())
        .copied()
        .collect();
    keys.extend(
        req.payments
            .iter()
            .filter(|p| p.date <= req.as_of)
            .map(|p| (p.comune.as_str(), p.tributo.as_str())),
    );
    let due_date = day(req.year, 6, 16);
    let mut total = 0i64;
    let mut rows = Vec::new();
    let mut payment_ready = req.operation != Operation::Annual;
    for (comune, tributo) in keys {
        let current = ledger.annual.get(&(comune, tributo));
        let prior = ledger.advance.get(&(comune, tributo));
        let annual = match current {
            Some(row) if !annual_min.contains(comune) => round_cents(&row.tax, 100)?,
            _ => 0,
        };
        let advance = match prior {
            Some(row) if req.operation == Operation::Acconto || !annual_min.contains(comune) => {
                round_cents(&row.tax, 100)?
            }
            _ => 0,
        };
        let relevant = req
            .payments
            .iter()
            .filter(|p| p.comune == comune && p.tributo == tributo && p.date <= req.as_of);
        let as_advance = |p: &&Payment| {
            p.phase == Operation::Acconto || (p.phase == Operation::Annual && p.date <= due_date)
        };
        let timely: i64 = relevant
            .clone()
            .filter(as_advance)
            .filter(|p| p.date >= day(req.year, 1, 1) && p.date <= due_date)
            .map(|p| p.cents)
            .sum();
        let paid_advance: i64 = relevant.clone().filter(as_advance).map(|p| p.cents).sum();
        let paid: i64 = relevant.map(|p| p.cents).sum();
        let due = if req.operation == Operation::Acconto {
            advance
        } else {
            annual
        };
        let matched_paid = if req.operation == Operation::Acconto {
            paid_advance
        } else {
            paid
        };
        let missing = ledger.missing_prior.contains(comune);
        let shortage = (!missing && req.as_of > due_date && req.operation != Operation::Annual)
            .then_some((advance - timely).max(0));
        let balance = (!missing && req.operation == Operation::Saldo)
            .then_some((annual - timely.max(advance) - (paid - paid_advance)).max(0));
        let remaining = (due - matched_paid).max(0);
        let participating = if req.operation == Operation::Acconto {
            prior
        } else {
            current
        };
        let count = participating.map_or(0, |r| r.assets.len());
        let manual = current.is_some_and(|r| r.manual) || prior.is_some_and(|r| r.manual);
        let annual_deduction = current
            .map(|row| round_cents(&row.deduction, 1))
            .transpose()?
            .unwrap_or(0);
        let advance_deduction = prior
            .map(|row| round_cents(&row.deduction, 1))
            .transpose()?
            .unwrap_or(0);
        let deduction = match req.operation {
            Operation::Annual => annual_deduction,
            Operation::Acconto => advance_deduction,
            Operation::Saldo => (annual_deduction - advance_deduction).max(0),
        };
        let candidate = count <= 99
            && remaining % 100 == 0
            && req.as_of.year() == req.year
            && match req.operation {
                Operation::Acconto => {
                    req.as_of <= due_date && paid == 0 && !prior_min.contains(comune)
                }
                Operation::Saldo => {
                    req.payments_confirmed
                        && !missing
                        && req.as_of >= day(req.year, 10, 28)
                        && req.as_of <= day(req.year, 12, 16)
                        && timely >= advance
                        && paid == timely
                }
                Operation::Annual => false,
            };
        payment_ready &= (remaining == 0 && shortage.unwrap_or(0) == 0 && !missing) || candidate;
        total += remaining;
        rows.push(json!({"key":format!("{comune}:{tributo}"),"comune":comune,"tributo":tributo,
            "beneficiary":if tributo=="3925" {"stato"} else {"comune"},
            "annual_cents":(req.operation!=Operation::Acconto).then_some(annual),
            "advance_cents":(!missing && req.operation!=Operation::Annual).then_some(advance),
            "due_cents":due,"paid_cents":matched_paid,"remaining_cents":remaining,"excess_cents":(matched_paid-due).max(0),
            "advance_shortage_cents":shortage,"ordinary_balance_cents":balance,
            "advance_late_cents":paid_advance-timely,"deduction_cents":deduction,
            "count":count,"changed":participating.is_some_and(|row|row.changed),"manual":manual,"annual_deduction_cents":annual_deduction,
            "year":req.year,"acconto":req.operation==Operation::Acconto,"saldo":req.operation==Operation::Saldo,
            "ravvedimento":false,"section":"EL","payment_line":candidate && remaining>0}));
    }
    Ok(
        json!({"status":"ok","core":env!("CARGO_PKG_VERSION"),"input_digest":digest(&req),
        "bundle_digest":digest(&req.bundle),"year":req.year,"operation":req.operation,"as_of":req.as_of,
        "rows":rows,"trace":ledger.trace,"remaining_cents":total,"payment_candidate":payment_ready && total>0,
        "rounding_source":req.bundle.rounding_source,"installments_source":req.bundle.installments_source,
        "prior_rate_diagnostic":ledger.prior_issue}),
    )
}

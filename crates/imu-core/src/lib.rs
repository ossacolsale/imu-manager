use chrono::{Datelike, NaiveDate};
use num_rational::BigRational as Rational;
use num_traits::ToPrimitive;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet};
mod ravvedimento;
mod rules;
use rules::{
    merge_minimum, rate_issue, sort_and_check_rates, Bundle, Condition, Effect, Fact, Kind,
    Minimum, MonthTie, Rate, Rates, Scenario, Territory, Use,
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

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
enum AdvanceMode {
    Regular,
    Actual,
    Irregular,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Asset {
    #[serde(default)]
    kind: Kind,
    #[serde(default)]
    facts: BTreeSet<Fact>,
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    conditions: BTreeMap<Condition, bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    farmland_exemption: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    inside_farmland_zone: Option<bool>,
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
    #[serde(default, skip_serializing_if = "Option::is_none")]
    share_track: Option<String>,
    #[serde(default)]
    unknown_basis: bool,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    possession_start_uncertain: bool,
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
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    principal_confirmed: bool,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    documented: bool,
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
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    revised_assessment: bool,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    fiscal_recovery_pending: bool,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    simulation_only: bool,
    #[serde(default, skip_serializing_if = "BTreeSet::is_empty")]
    unverified_publications: BTreeSet<(i32, String)>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    rate_reviews: Vec<RateReview>,
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    monthly_evidence: BTreeMap<String, MonthlyEvidence>,
    #[serde(default)]
    payments_confirmed: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    advance_mode: Option<AdvanceMode>,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct MonthlyEvidence {
    use_after: bool,
    source: String,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct RateReview {
    year: i32,
    comune: String,
    scenario: Option<Scenario>,
    categories: Option<Vec<String>>,
    reason: String,
    source: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    condition: Option<Condition>,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    assimilates_home: bool,
}

impl Request {
    fn find_rate<'a>(
        &self,
        rates: &Rates<'a>,
        asset: &Asset,
        scenario: Scenario,
        year: i32,
    ) -> Result<Option<(&'a Rate, bool, Minimum)>> {
        if let Some(review) = self.rate_reviews.iter().find(|r| {
            !r.assimilates_home
                && r.year == year
                && r.comune == asset.comune
                && r.scenario.is_none_or(|s| s == scenario)
                && r.categories
                    .as_ref()
                    .is_none_or(|c| c.contains(&asset.category))
                && r.condition
                    .is_none_or(|condition| asset.conditions.get(&condition) != Some(&false))
        }) {
            let mut issue = rate_issue("unresolved_mef_rule", asset, scenario, year);
            issue["diagnostic"]["rate"]["mef_condition"] = json!(review.reason);
            issue["diagnostic"]["rate"]["mef_source"] = json!(review.source);
            if let Some(condition) = review.condition {
                issue["diagnostic"]["condition"] = json!(condition);
            }
            return Err(issue);
        }
        rates.find(asset, scenario, year)
    }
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
    Ravvedimento {
        bundle: Bundle,
        input: ravvedimento::Input,
    },
}

pub fn call(bytes: &[u8]) -> Vec<u8> {
    let result = match serde_json::from_slice::<Envelope>(bytes) {
        Ok(body) if body.protocol == 1 => match body.message {
            Message::ValidateBundle(mut bundle) => bundle
                .validate()
                .map(|_| json!({"status":"ok","digest": digest(&bundle)})),
            Message::Calculate(request) => calculate(request),
            Message::Ravvedimento { mut bundle, input } => bundle.validate().and_then(|_| {
                let schedule = bundle
                    .ravvedimento
                    .ok_or_else(|| blocked("unsupported_year", "year", None))?;
                ravvedimento::calculate(schedule, input)
            }),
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
type Month<'a> = (&'a Asset, u32, Rational, bool, Option<&'a str>);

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
        && a.conditions == b.conditions
        && a.farmland_exemption == b.farmland_exemption
        && a.inside_farmland_zone == b.inside_farmland_zone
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
    let mut months = BTreeMap::<(&str, u32), Month<'_>>::new();
    let mut groups = BTreeMap::<(&str, Option<&str>), Vec<&Asset>>::new();
    let mut quotas = BTreeMap::<(&str, NaiveDate), Rational>::new();
    for a in &req.assets {
        groups
            .entry((&a.id, a.share_track.as_deref()))
            .or_default()
            .push(a);
        if taxable_right(a) {
            *quotas.entry((&a.id, a.from)).or_default() += share(a);
            if let Some(end) = a.until {
                *quotas.entry((&a.id, end)).or_default() -= share(a);
            }
        }
    }
    let mut previous = "";
    let mut active_quota = ratio(0, 1);
    for ((id, _), change) in quotas {
        if id != previous {
            active_quota = ratio(0, 1);
            previous = id;
        }
        active_quota += change;
        if active_quota > ratio(1, 1) {
            return Err(blocked("overlapping_periods", "period", Some(id)));
        }
    }
    for ((id, _), parts) in groups {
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
            let length = (end - start).num_days();
            let levels: BTreeSet<_> = active.iter().map(|a| share(a)).collect();
            let mut lower = ratio(0, 1);
            let mut effective = ratio(0, 1);
            let mut representative = None;
            let mut month_source = None;
            let mut changed = false;
            for upper in levels {
                // A step changes only the portion above the common share.
                let band: Vec<_> = active
                    .iter()
                    .copied()
                    .filter(|a| share(a) >= upper)
                    .collect();
                let first = band[0];
                let last = band[band.len() - 1];
                let held: i64 = band
                    .iter()
                    .map(|a| (end.min(a.until.unwrap_or(end)) - start.max(a.from)).num_days())
                    .sum();
                let width = &upper - &lower;
                lower = upper;
                if !band.windows(2).all(|p| p[0].until == Some(p[1].from)) {
                    return Err(blocked("disjoint_quota", "period", Some(id)));
                }
                if 2 * held < length {
                    continue;
                }
                if 2 * held == length {
                    if first.from > start
                        && last.until.is_none_or(|d| d >= end)
                        && first.transfer_in
                    {
                        // The buyer holds the transfer day and wins a tie.
                    } else if first.from <= start
                        && last.until.is_some_and(|d| d < end)
                        && last.transfer_out
                    {
                        continue;
                    } else {
                        return Err(blocked("transfer_tie", "period", Some(id)));
                    }
                }
                let mut basis = first;
                if band.iter().any(|a| !same_terms(first, a)) {
                    if held != length
                        || band.len() != 2
                        || first.right != last.right
                        || first.comune != last.comune
                        || first.kind != last.kind
                        || share(first) != share(last)
                        || first.transfer_out
                        || last.transfer_in
                        || first.unknown_basis
                        || last.unknown_basis
                    {
                        return Err(blocked("intra_month_change", "period", Some(id)));
                    }
                    if let Some(rule) = req
                        .bundle
                        .month_rules
                        .iter()
                        .find(|rule| rule.year == req.year && rule.comune == first.comune)
                    {
                        let earlier = (last.from - start).num_days() * 2;
                        if earlier < length
                            || (earlier == length && matches!(rule.tie, MonthTie::Later))
                        {
                            basis = last;
                        }
                        month_source = Some(rule.source.as_str());
                    } else {
                        let within_month = |asset: &Asset| {
                            let mut value = json!(asset);
                            value["from"] = json!(asset.from.max(start));
                            value["until"] = json!(asset.until.unwrap_or(end).min(end));
                            value
                        };
                        let key = digest(&(within_month(first), within_month(last)));
                        if let Some(evidence) = req.monthly_evidence.get(&key) {
                            if !source_ok(&evidence.source) || evidence.source.trim().len() < 8 {
                                return Err(invalid("monthly_evidence"));
                            }
                            if evidence.use_after {
                                basis = last;
                            }
                            month_source = Some(evidence.source.as_str());
                        } else {
                            let mut issue = blocked("intra_month_change", "period", Some(id));
                            issue["diagnostic"]["month_evidence"] = json!({
                                "key": key, "month": month, "comune": first.comune,
                                "effective": last.from,
                            });
                            return Err(issue);
                        }
                    }
                }
                if !same_terms(*representative.get_or_insert(basis), basis) {
                    return Err(blocked("intra_month_change", "period", Some(id)));
                }
                changed |= band.iter().any(|a| a.changed);
                effective += width;
            }
            if let Some(first) = representative {
                if let Some((old, _, sum, was_changed, source)) = months.get_mut(&(id, month)) {
                    if !same_terms(old, first) {
                        return Err(blocked("intra_month_change", "period", Some(id)));
                    }
                    *sum += effective;
                    if *sum > ratio(1, 1) {
                        return Err(blocked("overlapping_periods", "period", Some(id)));
                    }
                    *was_changed |= changed;
                    *source = source.or(month_source);
                } else {
                    months.insert(
                        (id, month),
                        (first, month, effective, changed, month_source),
                    );
                }
            }
        }
    }
    Ok(months.into_values().collect())
}

fn set_minimum(minima: &mut BTreeMap<String, Minimum>, code: &str, min: Minimum) -> Result<()> {
    let minimum = match minima.get(code) {
        Some(old) => {
            merge_minimum(*old, min).ok_or_else(|| blocked("minimum_conflict", "rate", None))?
        }
        None => min,
    };
    minima.insert(code.into(), minimum);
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
    basis_percent: i64,
    multiplier: u16,
    uplift_percent: u8,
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
    for &(a, m, _, _, _) in months {
        if a.usage == Some(Use::MainHome) && homes.insert(m, a).is_some() {
            return Err(blocked("overlapping_main_homes", "usage", Some(&a.id)));
        }
    }
    for &(a, m, ref share, changed, month_source) in months {
        let at = Some(a.id.as_str());
        if a.unknown_basis {
            return Err(blocked("unknown_basis", "category", at));
        }
        let usage = a.usage.ok_or_else(|| blocked("missing_use", "usage", at))?;
        if req.revised_assessment && usage == Use::AgreedRent {
            if a.conditions.get(&Condition::AgreedArt2) == Some(&true)
                && a.conditions.get(&Condition::StudentContract) == Some(&true)
            {
                return Err(blocked("benefit_conflict", "usage", at));
            }
            for condition in [Condition::AgreedDocumented, Condition::ContractRegistered] {
                if a.conditions.get(&condition) != Some(&true) {
                    let mut issue = blocked("unverified_rental_contract", "usage", at);
                    issue["diagnostic"]["condition"] = json!(condition);
                    issue["diagnostic"]["condition_state"] =
                        json!(if a.conditions.get(&condition) == Some(&false) {
                            "excluded"
                        } else {
                            "unknown"
                        });
                    issue["diagnostic"]["period_id"] = json!(a.period_id);
                    return Err(issue);
                }
            }
        }
        if !a.circumstances_confirmed && !(req.revised_assessment && a.kind == Kind::Terreno) {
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
            .base(a, req.year)
            .ok_or_else(|| blocked("unsupported_case", "category", at))?;
        let mut rules = vec![(base.id.as_str(), base.source.as_str())];
        if let Some(source) = month_source {
            rules.push(("local.non_transfer_month", source));
        }
        let mut local = if let Some(h) = home {
            eligible_local(Use::MainHome, h)?
        } else {
            eligible_local(usage, a)?
        };
        if let Some(review) = req.rate_reviews.iter().find(|r| {
            usage == Use::Available
                && r.assimilates_home
                && r.condition == Some(Condition::RetiredCare)
                && r.year == req.year
                && r.comune == a.comune
                && r.categories
                    .as_ref()
                    .is_some_and(|c| c.contains(&a.category))
        }) {
            match a.conditions.get(&Condition::RetiredCare) {
                Some(false) => {}
                None if homes.contains_key(&m) => {}
                Some(true)
                    if matches!(
                        a.category.as_str(),
                        "A/2" | "A/3" | "A/4" | "A/5" | "A/6" | "A/7" | "A/11"
                    ) =>
                {
                    if homes.contains_key(&m)
                        || req.assets.iter().any(|other| {
                            other.id != a.id
                                && other.conditions.get(&Condition::RetiredCare) == Some(&true)
                                && other.from < a.until.unwrap_or(NaiveDate::MAX)
                                && a.from < other.until.unwrap_or(NaiveDate::MAX)
                        })
                    {
                        return Err(blocked("benefit_conflict", "usage", at));
                    }
                    local = None;
                    rules.push(("local.retired_care", &review.source));
                }
                _ => {
                    let mut issue = blocked("unresolved_mef_rule", "usage", at);
                    issue["diagnostic"]["condition"] = json!(Condition::RetiredCare);
                    issue["diagnostic"]["source"] = json!(review.source);
                    issue["diagnostic"]["period_id"] = json!(a.period_id);
                    return Err(issue);
                }
            }
        }
        let mut basis_percent = 100i64;
        let mut tax_percent = 100;
        if req.revised_assessment
            && a.kind == Kind::Terreno
            && !a.facts.contains(&Fact::AgriculturalExemption)
        {
            let zone = req
                .bundle
                .farmland_zones
                .iter()
                .find(|z| z.year == req.year && z.comune == a.comune);
            let exempt = if a.farmland_exemption == Some(true) {
                Some(true)
            } else {
                match zone.map(|z| z.territory) {
                    Some(Territory::Entire) => Some(true),
                    Some(Territory::Partial) => {
                        match (a.inside_farmland_zone, a.farmland_exemption) {
                            (Some(true), _) => Some(true),
                            (Some(false), Some(false)) => Some(false),
                            _ => None,
                        }
                    }
                    Some(Territory::Outside) | None => {
                        match (a.inside_farmland_zone, a.farmland_exemption) {
                            (Some(true), _) => None,
                            (_, other) => other,
                        }
                    }
                }
            };
            if exempt == Some(true) {
                local = None;
            } else if exempt.is_none() {
                let mut issue = blocked("unknown_farmland_exemption", "usage", at);
                issue["diagnostic"]["comune"] = json!(a.comune);
                issue["diagnostic"]["year"] = json!(req.year);
                if let Some(zone) = zone {
                    issue["diagnostic"]["source"] = json!(zone.source);
                    issue["diagnostic"]["territory"] = json!(zone.territory);
                }
                return Err(issue);
            }
            rules.push((
                "it.758.delimitazione",
                zone.map_or("L. 160/2019, art. 1, comma 758 · dichiarazione", |z| {
                    &z.source
                }),
            ));
        }
        for b in &req.bundle.benefits {
            if (!b.years.is_empty() && !b.years.contains(&req.year))
                || b.kind != a.kind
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
                    (b.years.is_empty() || b.years.contains(&req.year))
                        && b.requires == Some(*f)
                        && b.kind == a.kind
                        && b.usage.is_none_or(|u| u == usage)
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
            basis_percent,
            multiplier: base.multiplier,
            uplift_percent: base.uplift_percent,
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
    current_minima: BTreeMap<String, Minimum>,
    prior_minima: BTreeMap<String, Minimum>,
    missing_prior: BTreeSet<&'a str>,
    prior_issue: Option<Value>,
    trace: Vec<Value>,
}

fn book<'a>(
    ledger: &mut Ledger<'a>,
    deductions: &mut Deductions<'a>,
    item: &Assessed<'a>,
    rate: &Rate,
    manual: bool,
    revised: bool,
) -> Result<(Rational, Vec<Value>)> {
    let (scenario, code) = item.local.unwrap();
    let a = item.asset;
    let base = &item.base * &item.share * &item.reduction / ratio(12, 1);
    let total = &base * ratio(i64::from(rate.per_100000), 100000);
    let state = if scenario == Scenario::ProductiveD {
        &base * ratio(760, 100000)
    } else {
        ratio(0, 1)
    };
    let mut parts = Vec::new();
    for (code, amount) in [(code, &total - &state), ("3925", state)] {
        let key = (a.comune.as_str(), code);
        if amount != ratio(0, 1) {
            parts.push(json!({"tributo":code,"gross_cents":exact(&amount)}));
            let row = ledger.entry(key).or_default();
            row.tax += &amount;
            row.assets.insert(&a.id);
            row.changed |= item.changed;
            row.manual |= manual;
        } else if !revised || code != "3912" {
            continue;
        }
        if let Some(home) = item.home {
            let count = home
                .occupants
                .filter(|n| *n > 0)
                .or_else(|| (home.numerator == home.denominator).then_some(1))
                .ok_or_else(|| blocked("missing_occupants", "usage", Some(&home.id)))?;
            let entry = deductions
                .entry((key, &home.id))
                .or_default()
                .entry(item.month)
                .or_default();
            entry.0 += &amount;
            entry.1 = ratio(20000, 12 * i64::from(count));
        }
    }
    Ok((total, parts))
}

type Deductions<'a> = BTreeMap<(Key<'a>, &'a str), BTreeMap<u32, (Rational, Rational)>>;
type DeductionFactors<'a> = BTreeMap<(Key<'a>, &'a str), Rational>;

fn apply_deductions<'a>(
    ledger: &mut Ledger<'a>,
    deductions: Deductions<'a>,
    revised: bool,
) -> DeductionFactors<'a> {
    let mut factors = BTreeMap::new();
    for ((key, home), months) in deductions {
        let gross: Rational = months.values().map(|(gross, _)| gross).sum();
        let discount: Rational = if revised {
            months.values().map(|(_, discount)| discount).sum()
        } else {
            months
                .values()
                .map(|(gross, discount)| gross.min(discount))
                .sum()
        };
        let cap = gross.clone().min(discount);
        if revised && gross != ratio(0, 1) {
            factors.insert((key, home), &cap / gross);
        }
        if let Some(row) = ledger.get_mut(&key) {
            row.deduction += &cap;
            row.tax -= cap;
        }
    }
    factors
}

fn evaluate<'a>(
    req: &Request,
    rates: &Rates<'_>,
    assessed: &[Assessed<'a>],
) -> Result<Evaluation<'a>> {
    let mut out = Evaluation {
        annual: BTreeMap::new(),
        advance: BTreeMap::new(),
        current_minima: BTreeMap::new(),
        prior_minima: BTreeMap::new(),
        missing_prior: BTreeSet::new(),
        prior_issue: None,
        trace: Vec::new(),
    };
    let (mut current_d, mut advance_d) = (BTreeMap::new(), BTreeMap::new());
    for a in assessed {
        let asset = a.asset;
        let mut step = json!({"asset":asset.id,"rule":a.rules.iter().map(|r|r.0).collect::<Vec<_>>().join(", "),
            "source":a.rules.iter().map(|r|r.1).collect::<Vec<_>>().join(" · "),
            "month":a.month,"months":1,"first_semester":i32::from(a.month<=6),"share":exact(&a.share),
            "base_cents":exact(&a.base),"tax_cents":exact(&ratio(0,1)),"exempt":a.local.is_none()});
        step["property"] = json!({"comune":asset.comune,"category":asset.category,"kind":asset.kind,
            "usage":asset.usage,"from":asset.from,"until":asset.until,
            "income_cents":asset.income_cents,"basis_percent":a.basis_percent,"multiplier":a.multiplier,
            "uplift_percent":a.uplift_percent,"tax_factor":exact(&a.reduction)});
        step["phase_amounts"] = json!({});
        if let Some((scenario, _)) = a.local {
            if req.operation != Operation::Acconto {
                let (r, manual, minimum) = req
                    .find_rate(rates, asset, scenario, req.year)?
                    .ok_or_else(|| rate_issue("missing_rate", asset, scenario, req.year))?;
                set_minimum(&mut out.current_minima, &asset.comune, minimum)
                    .map_err(|_| rate_issue("minimum_conflict", asset, scenario, req.year))?;
                let (tax, parts) = book(
                    &mut out.annual,
                    &mut current_d,
                    a,
                    r,
                    manual,
                    req.revised_assessment,
                )?;
                step["phase_amounts"]["annual"] =
                    json!({"rate_per_100000":r.per_100000,"source":r.source,"parts":parts});
                step["rate_source"] = json!(r.source);
                step["rate_per_100000"] = json!(r.per_100000);
                step["exempt"] = json!(r.per_100000 == 0);
                step["tax_cents"] = exact(&tax);
            }
            if req.operation != Operation::Annual && a.month <= 6 {
                match req.find_rate(rates, asset, scenario, req.year - 1) {
                    Ok(Some((r, manual, minimum))) => {
                        set_minimum(&mut out.prior_minima, &asset.comune, minimum).map_err(
                            |_| rate_issue("minimum_conflict", asset, scenario, req.year - 1),
                        )?;
                        let (tax, parts) = book(
                            &mut out.advance,
                            &mut advance_d,
                            a,
                            r,
                            manual,
                            req.revised_assessment,
                        )?;
                        step["phase_amounts"]["advance"] =
                            json!({"rate_per_100000":r.per_100000,"source":r.source,"parts":parts});
                        step["advance_rate_source"] = json!(r.source);
                        if req.operation == Operation::Acconto {
                            step["tax_cents"] = exact(&tax);
                            step["exempt"] = json!(r.per_100000 == 0);
                        }
                    }
                    missing => {
                        let issue = missing.err().unwrap_or_else(|| {
                            rate_issue("missing_previous_rate", asset, scenario, req.year - 1)
                        });
                        if req.operation == Operation::Acconto {
                            return Err(issue);
                        }
                        out.missing_prior.insert(&asset.comune);
                        out.prior_issue.get_or_insert(issue["diagnostic"].clone());
                    }
                }
            }
        }
        out.trace.push(step);
    }
    let annual = apply_deductions(&mut out.annual, current_d, req.revised_assessment);
    let advance = apply_deductions(&mut out.advance, advance_d, req.revised_assessment);
    if req.revised_assessment {
        for (item, step) in assessed.iter().zip(&mut out.trace) {
            let (Some(home), Some((_, code))) = (item.home, item.local) else {
                continue;
            };
            let key = ((item.asset.comune.as_str(), code), home.id.as_str());
            for (phase, factors) in [("annual", &annual), ("advance", &advance)] {
                let Some(details) = step["phase_amounts"].get_mut(phase) else {
                    continue;
                };
                let rate = details["rate_per_100000"].as_i64().unwrap();
                if let (Some(factor), Some(parts)) =
                    (factors.get(&key), details["parts"].as_array_mut())
                {
                    for part in parts {
                        let gross = &item.base * &item.share * &item.reduction / ratio(12, 1)
                            * ratio(rate, 100000);
                        part["deduction_cents"] = exact(&(gross * factor));
                    }
                }
            }
        }
    }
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
        if a.possession_start_uncertain && taxable_right(a) {
            let mut issue = blocked("unknown_possession_start", "period", at);
            issue["diagnostic"]["period_id"] = json!(a.period_id);
            return Err(issue);
        }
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
            || a.share_track
                .as_ref()
                .is_some_and(|s| s.is_empty() || s.len() > 64)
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
    if req.advance_mode.is_some() && req.operation != Operation::Saldo {
        return Err(invalid("advance_mode"));
    }
    let candidate_months = months(&req)?;
    let assessed = assess(&req, &candidate_months)?;
    let rates = Rates::new(&req.bundle.rates, &req.manual_rates);
    let ledger = evaluate(&req, &rates, &assessed)?;
    let annual_min = below_minimum(&ledger.annual, &ledger.current_minima);
    let advance_minima = if req.operation == Operation::Saldo {
        &ledger.current_minima
    } else {
        &ledger.prior_minima
    };
    let advance_under_min = below_minimum(&ledger.advance, advance_minima);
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
    let (due_date, saldo_date) = req.bundle.due_dates(req.year);
    let regular = req.advance_mode == Some(AdvanceMode::Regular);
    let advance_registered = req.payments.iter().any(|p| {
        p.date <= req.as_of
            && (p.phase == Operation::Acconto
                || (p.phase == Operation::Annual && p.date <= due_date))
    });
    let mut total = 0i64;
    let mut ordinary_total = Some(0i64);
    let mut payment_total = 0i64;
    let mut rows = Vec::new();
    let mut threshold_issue = None;
    let pending_publication: BTreeSet<_> = assessed
        .iter()
        .filter(|item| item.local.is_some())
        .flat_map(|item| {
            req.unverified_publications
                .iter()
                .filter(move |(year, comune)| {
                    comune == &item.asset.comune
                        && (*year == req.year && req.operation != Operation::Acconto
                            || *year == req.year - 1
                                && item.month <= 6
                                && req.operation != Operation::Annual)
                })
        })
        .collect();
    let mut payment_ready = req.operation != Operation::Annual
        && pending_publication.is_empty()
        && !req.fiscal_recovery_pending
        && !req.simulation_only;
    for (comune, tributo) in keys {
        let current = ledger.annual.get(&(comune, tributo));
        let prior = ledger.advance.get(&(comune, tributo));
        let annual = match current {
            Some(row) if !annual_min.contains(comune) => round_cents(&row.tax, 100)?,
            _ => 0,
        };
        let local_advance_policy = advance_minima.get(comune).and_then(|m| m.defer_advance);
        let under_min = advance_under_min.contains(comune) && !annual_min.contains(comune);
        let advance = match prior {
            Some(row)
                if !annual_min.contains(comune)
                    && !(under_min && local_advance_policy == Some(true)) =>
            {
                round_cents(&row.tax, 100)?
            }
            _ => 0,
        };
        let threshold_review = under_min
            && advance > 0
            && (local_advance_policy.is_none() || req.operation == Operation::Acconto);
        if threshold_review && req.operation == Operation::Saldo && threshold_issue.is_none() {
            if let Some((asset, scenario)) = assessed.iter().find_map(|a| {
                a.local
                    .filter(|(scenario, code)| {
                        a.asset.comune == comune
                            && *code == tributo
                            && rates
                                .find(a.asset, *scenario, req.year)
                                .is_ok_and(|r| r.is_some())
                    })
                    .map(|(scenario, _)| (a.asset, scenario))
            }) {
                if let Some((rate, _, _)) = rates.find(asset, scenario, req.year)? {
                    let mut issue =
                        rate_issue("advance_threshold_review", asset, scenario, req.year);
                    issue["diagnostic"]["rate"]["mef_rate"] = json!(rate.per_100000);
                    issue["diagnostic"]["rate"]["mef_source"] = json!(rate.source);
                    threshold_issue = Some(issue["diagnostic"].clone());
                }
            }
        }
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
        let unallocated_advance = relevant
            .clone()
            .filter(as_advance)
            .any(|p| p.date > due_date && !p.principal_confirmed);
        let known_advance = relevant
            .clone()
            .filter(as_advance)
            .filter(|p| p.date <= due_date || p.principal_confirmed)
            .map(|p| p.cents)
            .sum::<i64>();
        let unallocated = relevant.clone().any(|p| {
            p.date < day(req.year, 1, 1) || (p.phase == Operation::Annual && p.date > due_date)
        });
        let documented_advance = relevant
            .clone()
            .filter(as_advance)
            .filter(|p| p.documented)
            .map(|p| p.cents)
            .sum::<i64>();
        // An unknown split of a late advance can reduce the balance only
        // if its gross amount could bring the credited advance above the amount due.
        let balance_advance_uncertain = unallocated_advance && paid_advance > advance;
        let balance_payment_uncertain = req.operation == Operation::Saldo
            && relevant.clone().any(|p| {
                p.phase == Operation::Saldo && p.date > saldo_date && !p.principal_confirmed
            });
        let advance_reconciled = !unallocated && !unallocated_advance;
        let balance_reconciled =
            !unallocated && !balance_advance_uncertain && !balance_payment_uncertain;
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
        let missing_rate = ledger.missing_prior.contains(comune);
        let missing = missing_rate || threshold_review;
        if req.advance_mode == Some(AdvanceMode::Actual)
            && !advance_registered
            && !missing
            && advance > 0
        {
            return Err(blocked("advance_payments_missing", "advance_mode", None));
        }
        if regular
            && (unallocated
                || paid_advance != timely
                || (!missing && advance_registered && timely != advance))
        {
            return Err(blocked("advance_mode_conflict", "advance_mode", None));
        }
        let assumed = if regular && !missing && !advance_registered {
            advance
        } else {
            0
        };
        let credited_advance = known_advance + assumed;
        let shortage =
            (!regular && !missing && req.as_of > due_date && req.operation != Operation::Annual)
                .then_some((advance - timely).max(0));
        let balance = (!missing && balance_reconciled && req.operation == Operation::Saldo)
            .then_some((annual - credited_advance.max(advance) - (paid - paid_advance)).max(0));
        if req.operation == Operation::Saldo {
            ordinary_total = ordinary_total.zip(balance).map(|(total, row)| total + row);
        }
        let outstanding_advance = shortage
            .filter(|_| !unallocated_advance)
            .map(|due| (due - (known_advance - timely)).max(0));
        let reconciled = matched_paid - paid_advance + credited_advance;
        let remaining = (due - reconciled).max(0);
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
        let payable = if req.operation == Operation::Saldo {
            balance.unwrap_or(0)
        } else {
            remaining
        };
        let assessment_verified = !req.fiscal_recovery_pending
            && !req.simulation_only
            && !pending_publication.iter().any(|e| e.1 == comune)
            && count <= 99
            && !missing
            && match req.operation {
                Operation::Acconto => {
                    paid == paid_advance && (paid_advance == 0 || req.payments_confirmed)
                }
                Operation::Saldo => regular || req.payments_confirmed,
                Operation::Annual => false,
            };
        let debt_verified = assessment_verified
            && match req.operation {
                Operation::Acconto => advance_reconciled,
                Operation::Saldo => balance_reconciled,
                Operation::Annual => false,
            };
        let candidate = debt_verified
            && pending_publication.is_empty()
            && count > 0
            && payable % 100 == 0
            && payable <= 999999999
            && req.as_of.year() == req.year
            && match req.operation {
                Operation::Acconto => {
                    req.as_of <= due_date
                        && paid == paid_advance
                        && !threshold_review
                        && (paid_advance == 0 || req.payments_confirmed)
                }
                Operation::Saldo => {
                    (regular || req.payments_confirmed)
                        && !missing
                        && (req.revised_assessment || req.as_of >= day(req.year, 10, 28))
                        && req.as_of <= saldo_date
                }
                Operation::Annual => false,
            };
        let reconciled_for_phase = match req.operation {
            Operation::Acconto => advance_reconciled,
            Operation::Saldo => balance_reconciled,
            Operation::Annual => false,
        };
        payment_ready &= (payable == 0 && !missing && reconciled_for_phase) || candidate;
        if candidate {
            payment_total += payable;
        }
        total += remaining;
        let explain = |row: Option<&Amounts>,
                       minimum: Option<&Minimum>,
                       waived: bool,
                       rounded: i64| {
            let net = row.map_or_else(|| ratio(0, 1), |r| r.tax.clone());
            let deduction = row.map_or_else(|| ratio(0, 1), |r| r.deduction.clone());
            let before_rounding = if waived { ratio(0, 1) } else { net.clone() };
            json!({"gross_cents":exact(&(&net + &deduction)),"deduction_cents":exact(&deduction),
                "threshold_cents":exact(&(&net - &before_rounding)),"rounding_cents":exact(&(ratio(rounded,1) - before_rounding)),
                "minimum":minimum,"rounded_cents":rounded})
        };
        rows.push(json!({"key":format!("{comune}:{tributo}"),"comune":comune,"tributo":tributo,
            "beneficiary":if tributo=="3925" {"stato"} else {"comune"},
            "annual_cents":(req.operation!=Operation::Acconto).then_some(annual),
            "advance_cents":(!missing_rate && req.operation!=Operation::Annual).then_some(advance),
            "debt_verified":debt_verified,"assessment_verified":assessment_verified,
            "advance_reconciled":advance_reconciled,"balance_reconciled":balance_reconciled,
            "threshold_review":threshold_review,
            "due_cents":due,"paid_cents":matched_paid,"remaining_cents":remaining,"excess_cents":(matched_paid-due).max(0),
            "advance_shortage_cents":shortage,"advance_outstanding_cents":outstanding_advance,
            "advance_overpayment_cents":(!missing && req.operation==Operation::Saldo).then_some((known_advance-advance).max(0)),
            "assumed_advance_cents":assumed,"declared_advance_cents":paid_advance-documented_advance,
            "documented_advance_cents":documented_advance,
            "ordinary_balance_cents":balance,"payment_cents":payable,
            "saldo_due_cents":balance.map(|_| (annual - credited_advance.max(advance)).max(0)),
            "settlement":{
                "annual":(req.operation!=Operation::Acconto).then(|| explain(current,ledger.current_minima.get(comune),annual_min.contains(comune),annual)),
                "advance":(!missing_rate && req.operation!=Operation::Annual).then(|| explain(prior,advance_minima.get(comune),
                    annual_min.contains(comune) || under_min && local_advance_policy == Some(true),advance)),
                "credited_advance_cents":credited_advance,
                "advance_subtracted_cents":balance.map(|_| credited_advance.max(advance)),
                "other_paid_cents":if req.operation==Operation::Acconto {0} else {paid-paid_advance},
                "matched_payment_cents":reconciled,
                "f24_cents":(candidate && payable>0).then_some(payable)
            },
            "advance_late_unallocated":unallocated_advance,
            "advance_count":prior.map(|p|p.assets.len()),"advance_deduction_cents":advance_deduction,
            "unallocated_payment":unallocated,
            "advance_late_cents":paid_advance-timely,"deduction_cents":deduction,
            "count":count,"changed":participating.is_some_and(|row|row.changed),"manual":manual,"annual_deduction_cents":annual_deduction,
            "year":req.year,"acconto":req.operation==Operation::Acconto,"saldo":req.operation==Operation::Saldo,
            "ravvedimento":false,"section":"EL","payment_line":candidate && payable>0}));
    }
    let mut result = json!({"status":"ok","core":env!("CARGO_PKG_VERSION"),"input_digest":digest(&req),
        "bundle_digest":digest(&req.bundle),"year":req.year,"operation":req.operation,"as_of":req.as_of,
        "rows":rows,"trace":ledger.trace,"remaining_cents":total,"detail_version":if req.revised_assessment {2} else {1},
        "advance_mode":req.advance_mode,
        "ordinary_balance_total_cents":if req.operation==Operation::Saldo {ordinary_total} else {None},"payment_total_cents":payment_total,"payment_candidate":payment_ready && payment_total>0,"payment_ready":payment_ready,
        "rounding_source":req.bundle.rounding_source,"installments_source":req.bundle.installments_source,
        "prior_rate_diagnostic":ledger.prior_issue,"threshold_diagnostic":threshold_issue});
    if req.bundle.calendar.is_some() {
        result["advance_due"] = json!(due_date);
        result["balance_due"] = json!(saldo_date);
    }
    if !pending_publication.is_empty() {
        result["unverified_publications"] = json!(pending_publication);
    }
    if req.fiscal_recovery_pending {
        result["fiscal_recovery_pending"] = json!(true);
    }
    if req.simulation_only {
        result["simulation_only"] = json!(true);
    }
    Ok(result)
}

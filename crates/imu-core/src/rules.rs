use super::{blocked, code_ok, invalid, source_ok, Asset, Result};
use chrono::NaiveDate;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Use {
    Available,
    MainHome,
    Appurtenance,
    AgreedRent,
    FreeRent,
    Loan,
    Rural,
    Other,
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Fact {
    Historic,
    Uninhabitable,
    QualifiedLoan,
    AgriculturalExemption,
    OccupiedUnlawfully,
    PensionAbroad,
    RetiredCare,
    LocalSpecial,
    TenantMain,
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Condition {
    AgreedArt2,
    StudentContract,
    TenantMain,
    FormerMainHome,
    NaturalDisaster,
    ForceMajeure,
    AgreedDocumented,
    ContractRegistered,
    RetiredCare,
    ReceptionProvider,
    EntityOwner,
    PublicHousing,
    CommercialWorksZone,
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Scenario {
    Ordinary,
    MainHome,
    AgreedRent,
    FreeRent,
    Loan,
    Rural,
    ProductiveD,
    Farmland,
    BuildingLand,
}

#[derive(Clone, Copy, Debug, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Kind {
    #[default]
    Fabbricato,
    Terreno,
    Area,
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Basis {
    Rendita,
    RedditoDominicale,
    ValoreVenale,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct BaseRule {
    pub id: String,
    pub method: Basis,
    pub categories: Vec<String>,
    pub multiplier: u16,
    pub uplift_percent: u8,
    pub source: String,
    #[serde(default, skip_serializing_if = "BTreeSet::is_empty")]
    pub years: BTreeSet<i32>,
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
pub(crate) enum Effect {
    Exempt,
    BasePercent { percent: u8 },
    TaxPercent { percent: u8 },
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Benefit {
    pub id: String,
    pub kind: Kind,
    #[serde(default)]
    pub usage: Option<Use>,
    #[serde(default)]
    pub requires: Option<Fact>,
    #[serde(default)]
    pub categories: Vec<String>,
    pub effect: Effect,
    pub source: String,
    #[serde(default, skip_serializing_if = "BTreeSet::is_empty")]
    pub years: BTreeSet<i32>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Minimum {
    pub cents: u32,
    pub inclusive: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub defer_advance: Option<bool>,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Rate {
    pub year: i32,
    pub comune: String,
    #[serde(default)]
    pub usage: Option<Use>,
    #[serde(default)]
    pub scenario: Option<Scenario>,
    #[serde(default)]
    pub category: Option<String>,
    #[serde(default, skip_serializing_if = "BTreeSet::is_empty")]
    pub categories: BTreeSet<String>,
    #[serde(default)]
    pub requires: BTreeSet<Fact>,
    #[serde(default, skip_serializing_if = "BTreeSet::is_empty")]
    pub when: BTreeSet<Condition>,
    #[serde(default)]
    pub local_case: Option<String>,
    pub per_100000: u16,
    #[serde(default)]
    pub minimum_euros: Option<u16>,
    #[serde(default)]
    pub minimum: Option<Minimum>,
    pub source: String,
}

impl Rate {
    pub fn scenario(&self) -> Option<Scenario> {
        self.scenario.or(match self.usage {
            Some(Use::Available) => Some(Scenario::Ordinary),
            Some(Use::AgreedRent) => Some(Scenario::AgreedRent),
            Some(Use::FreeRent) => Some(Scenario::FreeRent),
            _ => None,
        })
    }

    pub fn minimum(&self) -> Option<Minimum> {
        self.minimum.or(self.minimum_euros.map(|euros| Minimum {
            cents: u32::from(euros) * 100,
            inclusive: true,
            defer_advance: None,
        }))
    }

    fn key(
        &self,
    ) -> (
        i32,
        &str,
        Option<Scenario>,
        Option<&str>,
        &BTreeSet<String>,
        &BTreeSet<Fact>,
        &BTreeSet<Condition>,
        Option<&str>,
    ) {
        (
            self.year,
            &self.comune,
            self.scenario(),
            self.category.as_deref(),
            &self.categories,
            &self.requires,
            &self.when,
            self.local_case.as_deref(),
        )
    }

    fn narrower_than(&self, other: &Self) -> bool {
        self.key() != other.key()
            && other.requires.is_subset(&self.requires)
            && other.when.is_subset(&self.when)
            && (other.category.is_none() && other.categories.is_empty()
                || self
                    .category
                    .as_ref()
                    .is_some_and(|c| other.includes_category(c))
                || !self.categories.is_empty()
                    && self.categories.iter().all(|c| other.includes_category(c)))
    }

    fn includes_category(&self, category: &str) -> bool {
        self.category.as_ref().is_none_or(|c| c == category)
            && (self.categories.is_empty() || self.categories.contains(category))
    }
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct PaymentCalendar {
    year: i32,
    advance_nominal: NaiveDate,
    balance_nominal: NaiveDate,
    advance_due: NaiveDate,
    balance_due: NaiveDate,
    holidays: BTreeSet<NaiveDate>,
    source: String,
}

impl PaymentCalendar {
    fn effective(&self, mut date: NaiveDate) -> NaiveDate {
        use chrono::{Datelike, Weekday};
        while matches!(date.weekday(), Weekday::Sat | Weekday::Sun) || self.holidays.contains(&date)
        {
            date = date.succ_opt().unwrap();
        }
        date
    }

    fn valid(&self) -> bool {
        use chrono::Datelike;
        source_ok(&self.source)
            && self.holidays.iter().all(|d| d.year() == self.year)
            && [
                self.advance_nominal,
                self.balance_nominal,
                self.advance_due,
                self.balance_due,
            ]
            .iter()
            .all(|d| d.year() == self.year)
            && self.advance_due < self.balance_due
            && self.advance_due == self.effective(self.advance_nominal)
            && self.balance_due == self.effective(self.balance_nominal)
    }
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Bundle {
    pub schema_version: u8,
    pub id: String,
    pub years: Vec<i32>,
    pub bases: Vec<BaseRule>,
    pub benefits: Vec<Benefit>,
    pub rates: Vec<Rate>,
    pub rounding_source: String,
    pub installments_source: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub calendar: Option<Vec<PaymentCalendar>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ravvedimento: Option<crate::ravvedimento::Schedule>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub farmland_zones: Vec<FarmlandZone>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub month_rules: Vec<MonthRule>,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct MonthRule {
    pub year: i32,
    pub comune: String,
    pub tie: MonthTie,
    pub source: String,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub(crate) enum MonthTie {
    Earlier,
    Later,
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub(crate) enum Territory {
    Entire,
    Partial,
    Outside,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct FarmlandZone {
    pub year: i32,
    pub comune: String,
    pub territory: Territory,
    pub source: String,
}

pub(crate) fn sort_and_check_rates(rates: &mut [Rate]) -> bool {
    rates.sort_by(|a, b| a.key().cmp(&b.key()));
    rates.windows(2).all(|p| p[0].key() != p[1].key())
        && rates.iter().all(|r| {
            let bounds = match r.scenario() {
                Some(Scenario::ProductiveD) => (760, 1140),
                Some(Scenario::MainHome) => (0, 680),
                Some(Scenario::Farmland) => (0, 1060),
                Some(Scenario::Rural) => (0, 100),
                Some(_) => (0, 1140),
                None => return false,
            };
            code_ok(&r.comune)
                && (2020..=9998).contains(&r.year)
                && source_ok(&r.source)
                && (bounds.0..=bounds.1).contains(&r.per_100000)
                && (r.usage.is_some() != r.scenario.is_some())
                && (r.minimum_euros.is_some() != r.minimum.is_some())
                && (r.category.is_none() || r.categories.is_empty())
                && (r.local_case.is_some() == r.requires.contains(&Fact::LocalSpecial))
                && r.local_case
                    .as_ref()
                    .is_none_or(|name| !name.trim().is_empty() && name.len() <= 120)
        })
}

impl Bundle {
    pub fn validate(&mut self) -> Result<()> {
        if self.ravvedimento.as_ref().is_some_and(|s| !s.valid()) {
            return Err(invalid("ravvedimento"));
        }
        self.years.sort_unstable();
        if let Some(calendar) = &mut self.calendar {
            calendar.sort_by_key(|c| c.year);
            if !calendar
                .iter()
                .map(|c| c.year)
                .eq(self.years.iter().copied())
                || !calendar.iter().all(PaymentCalendar::valid)
                || self.ravvedimento.as_ref().is_some_and(|schedule| {
                    schedule.sanction_through.is_none()
                        || schedule.years.iter().any(|year| {
                            calendar
                                .iter()
                                .find(|c| c.year == year.year)
                                .is_none_or(|c| {
                                    c.advance_due != year.advance_due
                                        || c.balance_due != year.balance_due
                                })
                        })
                })
            {
                return Err(invalid("calendar"));
            }
        }
        self.bases.sort_by(|a, b| a.id.cmp(&b.id));
        self.benefits.sort_by(|a, b| a.id.cmp(&b.id));
        let mut selectors = BTreeSet::new();
        let mut ids = BTreeSet::new();
        let bases_valid = self.bases.iter_mut().all(|b| {
            b.categories.sort();
            let categories: Vec<&str> = match b.method {
                Basis::Rendita if !b.categories.is_empty() => {
                    b.categories.iter().map(String::as_str).collect()
                }
                Basis::RedditoDominicale if b.categories.is_empty() => vec!["terreno"],
                Basis::ValoreVenale if b.categories.is_empty() => vec!["area"],
                _ => return false,
            };
            let selector = self
                .years
                .iter()
                .filter(|y| b.years.is_empty() || b.years.contains(y))
                .all(|y| {
                    categories
                        .iter()
                        .all(|c| selectors.insert((*y, (*c).to_owned())))
                });
            selector
                && b.years.iter().all(|y| self.years.contains(y))
                && source_ok(&b.id)
                && ids.insert(b.id.clone())
                && source_ok(&b.source)
                && b.multiplier > 0
                && b.multiplier <= 1000
                && b.uplift_percent <= 100
        });
        let effects_valid = self.benefits.iter().all(|b| {
            source_ok(&b.id)
                && ids.insert(b.id.clone())
                && source_ok(&b.source)
                && b.years.iter().all(|y| self.years.contains(y))
                && (b.usage.is_some() || b.requires.is_some() || !b.categories.is_empty())
                && match b.effect {
                    Effect::Exempt => true,
                    Effect::BasePercent { percent } | Effect::TaxPercent { percent } => {
                        (1..100).contains(&percent)
                    }
                }
        });
        if !matches!(self.schema_version, 2 | 3)
            || !source_ok(&self.id)
            || !source_ok(&self.rounding_source)
            || !source_ok(&self.installments_source)
            || self.years.is_empty()
            || self.years.iter().any(|y| !(2020..=9998).contains(y))
            || self.years.windows(2).any(|p| p[0] == p[1])
            || self.bases.is_empty()
            || !bases_valid
            || !effects_valid
            || !self
                .farmland_zones
                .iter()
                .all(|z| self.years.contains(&z.year) && code_ok(&z.comune) && source_ok(&z.source))
            || self
                .farmland_zones
                .iter()
                .map(|z| (z.year, &z.comune))
                .collect::<BTreeSet<_>>()
                .len()
                != self.farmland_zones.len()
            || !self.month_rules.iter().all(|rule| {
                self.years.contains(&rule.year) && code_ok(&rule.comune) && source_ok(&rule.source)
            })
            || self
                .month_rules
                .iter()
                .map(|rule| (rule.year, &rule.comune))
                .collect::<BTreeSet<_>>()
                .len()
                != self.month_rules.len()
            || !sort_and_check_rates(&mut self.rates)
        {
            return Err(invalid("bundle"));
        }
        Ok(())
    }

    pub fn due_dates(&self, year: i32) -> (NaiveDate, NaiveDate) {
        self.calendar
            .as_ref()
            .and_then(|dates| dates.iter().find(|c| c.year == year))
            .map(|dates| (dates.advance_due, dates.balance_due))
            .unwrap_or_else(|| (super::day(year, 6, 16), super::day(year, 12, 16)))
    }

    pub fn base(&self, a: &Asset, year: i32) -> Option<&BaseRule> {
        self.bases.iter().find(|r| {
            (r.years.is_empty() || r.years.contains(&year))
                && match (a.kind, r.method) {
                    (Kind::Fabbricato, Basis::Rendita) => r.categories.contains(&a.category),
                    (Kind::Terreno, Basis::RedditoDominicale)
                    | (Kind::Area, Basis::ValoreVenale) => true,
                    _ => false,
                }
        })
    }
}

/// Cataloghi indicizzati per Comune, anno e fattispecie. Le condizioni locali
/// restringono il selettore tramite inclusione, senza precedenze implicite tra
/// condizioni differenti.
pub(crate) struct Rates<'a> {
    entries: BTreeMap<(i32, &'a str, Scenario), Vec<(&'a Rate, bool)>>,
}

impl<'a> Rates<'a> {
    pub fn new(official: &'a [Rate], manual: &'a [Rate]) -> Self {
        let mut entries = BTreeMap::<_, Vec<_>>::new();
        for (rate, is_manual) in official
            .iter()
            .map(|r| (r, false))
            .chain(manual.iter().map(|r| (r, true)))
        {
            entries
                .entry((rate.year, rate.comune.as_str(), rate.scenario().unwrap()))
                .or_default()
                .push((rate, is_manual));
        }
        Self { entries }
    }

    pub fn find(
        &self,
        a: &Asset,
        scenario: Scenario,
        year: i32,
    ) -> Result<Option<(&'a Rate, bool, Minimum)>> {
        let Some(entries) = self.entries.get(&(year, a.comune.as_str(), scenario)) else {
            return Ok(None);
        };
        let applicable = |r: &Rate| {
            r.includes_category(&a.category)
                && r.requires.is_subset(&a.facts)
                && r.local_case == a.local_case
                && !r.when.iter().any(|c| a.conditions.get(c) == Some(&false))
        };
        let conflict = || rate_issue("rate_conflict", a, scenario, year);
        let pick = |manual| {
            let matching = || {
                entries
                    .iter()
                    .copied()
                    .filter(|(r, is_manual)| *is_manual == manual && applicable(r))
                    .map(|(r, _)| r)
            };
            let mut best: Option<(&Rate, Minimum)> = None;
            for r in matching() {
                if matching().any(|other| {
                    other.narrower_than(r)
                        && other
                            .when
                            .iter()
                            .all(|c| a.conditions.get(c) == Some(&true))
                }) {
                    continue;
                }
                if let Some(condition) = r.when.iter().find(|c| !a.conditions.contains_key(c)) {
                    let mut issue = rate_issue("missing_rate_condition", a, scenario, year);
                    issue["diagnostic"]["condition"] = json!(condition);
                    return Err(issue);
                }
                let minimum = r.minimum().unwrap();
                best = Some(match best {
                    Some((old, before)) if r.per_100000 == old.per_100000 => {
                        (old, merge_minimum(before, minimum).ok_or_else(conflict)?)
                    }
                    Some(_) => return Err(conflict()),
                    None => (r, minimum),
                });
            }
            Ok(best)
        };
        match (pick(false)?, pick(true)?) {
            (Some((official, min)), Some((manual, other))) => {
                if official.per_100000 != manual.per_100000 {
                    return Err(conflict());
                }
                Ok(Some((
                    official,
                    false,
                    merge_minimum(min, other).ok_or_else(conflict)?,
                )))
            }
            (Some((rate, min)), None) => Ok(Some((rate, false, min))),
            (None, Some((rate, min))) => Ok(Some((rate, true, min))),
            (None, None) => Ok(None),
        }
    }
}

pub(crate) fn merge_minimum(a: Minimum, b: Minimum) -> Option<Minimum> {
    if a.cents != b.cents
        || a.inclusive != b.inclusive
        || (a.defer_advance.is_some()
            && b.defer_advance.is_some()
            && a.defer_advance != b.defer_advance)
    {
        return None;
    }
    Some(Minimum {
        defer_advance: a.defer_advance.or(b.defer_advance),
        ..a
    })
}

pub(crate) fn rate_issue(code: &str, a: &Asset, scenario: Scenario, year: i32) -> Value {
    let mut result = blocked(code, "rate", Some(&a.id));
    result["diagnostic"]["rate"] = json!({
        "year":year,"comune":a.comune,"scenario":scenario,"category":a.category,
        "requires":a.facts,"local_case":a.local_case
    });
    result
}

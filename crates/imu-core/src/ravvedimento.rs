use super::{blocked, code_ok, day, invalid, ratio, round_cents, source_ok, Operation, Result};
use chrono::{Datelike, Months, NaiveDate};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Schedule {
    pub sanction_percent: u8,
    pub half_through_days: u8,
    pub daily_divisor: u8,
    pub short_through_days: u8,
    pub short_divisor: u8,
    pub medium_divisor: u8,
    pub declaration_divisor: u8,
    pub later_divisor: u8,
    pub relaxed_from: NaiveDate,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sanction_through: Option<NaiveDate>,
    pub years: Vec<Year>,
    pub source: String,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    local_boundaries: Vec<LocalBoundary>,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct LocalBoundary {
    comune: String,
    violation_from: NaiveDate,
    violation_through: NaiveDate,
    criterion: LocalCriterion,
    source: String,
}

#[derive(Clone, Copy, Debug, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
enum LocalCriterion {
    Anniversary,
    National,
    Review,
}
#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Year {
    pub year: i32,
    pub advance_due: NaiveDate,
    pub balance_due: NaiveDate,
    declaration_due: NaiveDate,
    interest_per_10000: u16,
    interest_source: String,
}

impl Schedule {
    pub fn valid(&self) -> bool {
        (1..=100).contains(&self.sanction_percent)
            && self.daily_divisor > 0
            && self.daily_divisor <= self.short_through_days
            && self.short_through_days <= self.half_through_days
            && self.short_divisor > 0
            && self.medium_divisor > 0
            && self.declaration_divisor > 0
            && self.later_divisor > 0
            && source_ok(&self.source)
            && self.local_boundaries.iter().all(|entry| {
                code_ok(&entry.comune)
                    && source_ok(&entry.source)
                    && entry.violation_from <= entry.violation_through
                    && self.local_boundaries.iter().all(|other| {
                        std::ptr::eq(entry, other)
                            || other.comune != entry.comune
                            || entry.violation_through < other.violation_from
                            || other.violation_through < entry.violation_from
                    })
            })
            && !self.years.is_empty()
            && self.years.windows(2).all(|p| p[0].year < p[1].year)
            && self.years.iter().all(|y| {
                (2020..=9998).contains(&y.year)
                    && y.advance_due.year() == y.year
                    && y.balance_due.year() == y.year
                    && y.advance_due < y.balance_due
                    && y.declaration_due.year() == y.year + 1
                    && source_ok(&y.interest_source)
                    && y.interest_per_10000 <= 10_000
            })
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct BoundaryEvidence {
    criterion: LocalCriterion,
    source: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Input {
    pub year: i32,
    pub phase: Operation,
    pub date: NaiveDate,
    pub comune: String,
    pub tributo: String,
    pub count: u8,
    pub changed: bool,
    pub deduction_cents: i64,
    pub due_cents: i64,
    pub payments: Vec<Payment>,
    pub scope_confirmed: bool,
    pub assessment_notified: bool,
    pub control_known: bool,
    #[serde(default)]
    pub formal_stage: bool,
    #[serde(default)]
    boundary_evidence: Option<BoundaryEvidence>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Payment {
    pub date: NaiveDate,
    pub principal_cents: i64,
    pub settled: bool,
}

pub(crate) fn calculate(schedule: Schedule, i: Input) -> Result<Value> {
    if !schedule.valid()
        || i.due_cents <= 0
        || i.due_cents > 999_999_999
        || !(0..=99999).contains(&i.deduction_cents)
        || !code_ok(&i.comune)
        || !(1..=99).contains(&i.count)
        || !matches!(
            i.tributo.as_str(),
            "3912" | "3913" | "3914" | "3916" | "3918" | "3925" | "3930"
        )
    {
        return Err(invalid("ravvedimento"));
    }
    let y = schedule
        .years
        .iter()
        .find(|y| y.year == i.year)
        .ok_or_else(|| blocked("unsupported_year", "year", None))?;
    let due = match i.phase {
        Operation::Acconto => y.advance_due,
        Operation::Saldo => y.balance_due,
        Operation::Annual => return Err(invalid("phase")),
    };
    if schedule.sanction_through.is_some_and(|end| i.date > end) {
        return Err(blocked("missing_sanction", "date", None));
    }
    let delay = (i.date - due).num_days();
    if delay < 1 {
        return Err(blocked("not_late", "date", None));
    }
    if i.assessment_notified || (i.date < schedule.relaxed_from && i.control_known) {
        return Err(blocked("assessment", "eligibility", None));
    }
    // Reduced rates after a formal finding use another schedule.
    if !i.scope_confirmed || i.formal_stage {
        return Err(blocked("review_ravvedimento", "eligibility", None));
    }
    let mut residual = i.due_cents;
    for payment in &i.payments {
        if payment.principal_cents <= 0 || payment.date > i.date || payment.date < day(i.year, 1, 1)
        {
            return Err(invalid("payments"));
        }
        if payment.date > due && !payment.settled {
            return Err(blocked("unallocated_late", "payments", None));
        }
        residual = residual
            .checked_sub(payment.principal_cents)
            .filter(|n| *n >= 0)
            .ok_or_else(|| blocked("overallocated_ravvedimento", "payments", None))?;
    }
    let mut interest = ratio(0, 1);
    let mut trace = Vec::new();
    if residual == 0 {
        return Ok(json!({"status":"ok","due_date":due,"rows":[]}));
    }
    let mut cursor = due.succ_opt().unwrap();
    while cursor <= i.date {
        let y = schedule
            .years
            .iter()
            .find(|y| y.year == cursor.year())
            .ok_or_else(|| blocked("missing_interest", "date", None))?;
        let through = i.date.min(day(y.year, 12, 31));
        let days = (through - cursor).num_days() + 1;
        let length = (day(y.year + 1, 1, 1) - day(y.year, 1, 1)).num_days();
        interest +=
            ratio(residual, 1) * ratio(i64::from(y.interest_per_10000) * days, 10000 * length);
        trace.push(json!({"from":cursor,"through":through,"days":days,"source":y.interest_source}));
        cursor = through.succ_opt().unwrap();
    }
    let violation = due.succ_opt().unwrap();
    let anniversary = due.checked_add_months(Months::new(12)).unwrap();
    let local = schedule.local_boundaries.iter().find(|r| {
        r.comune == i.comune && (r.violation_from..=r.violation_through).contains(&violation)
    });
    let signed = local.filter(|r| !matches!(r.criterion, LocalCriterion::Review));
    let manual = i.boundary_evidence.as_ref();
    if manual.is_some_and(|e| {
        !source_ok(&e.source)
            || e.source.trim().len() < 8
            || matches!(e.criterion, LocalCriterion::Review)
    }) {
        return Err(invalid("boundary_evidence"));
    }
    let criterion = signed.map(|r| r.criterion).or(manual.map(|e| e.criterion));
    let boundary = if matches!(criterion, Some(LocalCriterion::Anniversary)) {
        anniversary
    } else {
        y.declaration_due
    };
    let divergent = delay > i64::from(schedule.half_through_days)
        && schedule.declaration_divisor != schedule.later_divisor
        && (i.date <= y.declaration_due) != (i.date <= anniversary);
    let status = match criterion {
        Some(LocalCriterion::National) => "national_verified",
        Some(LocalCriterion::Anniversary) => "local_verified",
        _ => "local_unverified",
    };
    let divisor = if delay <= i64::from(schedule.short_through_days) {
        schedule.short_divisor
    } else if delay <= i64::from(schedule.half_through_days) {
        schedule.medium_divisor
    } else if i.date <= boundary {
        schedule.declaration_divisor
    } else {
        schedule.later_divisor
    };
    let mut penalty = ratio(residual, 1)
        * ratio(
            i64::from(schedule.sanction_percent),
            100 * i64::from(divisor),
        );
    if delay <= i64::from(schedule.half_through_days) {
        penalty /= ratio(2, 1);
    }
    if delay < i64::from(schedule.daily_divisor) {
        penalty *= ratio(delay, i64::from(schedule.daily_divisor));
    }
    let payment = round_cents(&(ratio(residual, 1) + &penalty + &interest), 100)?;
    if !(100..=999_999_999).contains(&payment) {
        return Err(blocked("ravvedimento_rounding", "amount", None));
    }
    let mut result = json!({
        "status":"ok","due_date":due,"date":i.date,"days":delay,"source":schedule.source,"trace":trace,
        "principal_cents":residual,"penalty_cents":round_cents(&penalty,1)?,
        "interest_cents":round_cents(&interest,1)?,"payment_total_cents":payment,
        "rows":[{
            "section":"EL","comune":i.comune,"tributo":i.tributo,"year":i.year,"count":i.count,
            "beneficiary":if i.tributo=="3925" {"stato"} else {"comune"},
            "acconto":i.phase==Operation::Acconto,"saldo":i.phase==Operation::Saldo,
            "ravvedimento":true,"changed":i.changed,"payment_cents":payment,"deduction_cents":i.deduction_cents
        }]
    });
    result["boundary_status"] = json!(status);
    result["boundary_review_required"] = json!(false);
    if let Some(source) = signed.map(|r| &r.source).or(manual.map(|e| &e.source)) {
        result["local_boundary_source"] = json!(source);
    }
    if divergent && criterion.is_none() {
        let alternative = if i.date <= anniversary {
            schedule.declaration_divisor
        } else {
            schedule.later_divisor
        };
        let penalty = ratio(residual, 1)
            * ratio(
                i64::from(schedule.sanction_percent),
                100 * i64::from(alternative),
            );
        let alternative_payment = round_cents(&(ratio(residual, 1) + &penalty + interest), 100)?;
        if alternative_payment != payment || result["penalty_cents"] != round_cents(&penalty, 1)? {
            result["boundary_review_required"] = json!(true);
            result["alternative_payment_cents"] = json!(alternative_payment);
            if let Some(review) = local {
                result["boundary_review_source"] = json!(review.source);
            }
        }
    }
    Ok(result)
}

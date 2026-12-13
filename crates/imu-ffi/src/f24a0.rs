// Contributor-only IMU adaptation of F24Q, Git revision
// a44d7b44aa31662003ddeaeab02a1562134b3d01. Copyright the F24Q authors.
// Apache-2.0. See docs/F24-ATTRIBUTION.md.
use serde::Deserialize;

const RECORD_LEN: usize = 1900;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Person {
    cf: String,
    first: String,
    last: String,
    birth_place: String,
    birth_province: String,
    sex: String,
    born: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Row {
    comune: String,
    tributo: String,
    year: u32,
    count: u32,
    ravvedimento: bool,
    changed: bool,
    acconto: bool,
    saldo: bool,
    deduction_cents: u64,
    amount_cents: u64,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    person: Person,
    rows: Vec<Row>,
    date: String,
    iban: Option<String>,
}

struct Record([u8; RECORD_LEN]);

impl Record {
    fn new(kind: u8) -> Self {
        let mut bytes = [b' '; RECORD_LEN];
        bytes[0] = kind;
        bytes[1897..].copy_from_slice(b"A\r\n");
        Self(bytes)
    }

    fn set(&mut self, pos: usize, width: usize, value: &str) -> Option<()> {
        if value.len() > width || !value.bytes().all(|b| (32..=126).contains(&b)) {
            return None;
        }
        self.0
            .get_mut(pos - 1..pos - 1 + value.len())?
            .copy_from_slice(value.as_bytes());
        Some(())
    }

    fn num(&mut self, pos: usize, width: usize, value: u64) -> Option<()> {
        self.set(pos, width, &format!("{value:0width$}"))
    }

    fn summary(&mut self, pos: usize, amount: u64) -> Option<()> {
        self.num(pos, 15, amount)?;
        self.num(pos + 15, 15, 0)?;
        if amount > 0 {
            self.set(pos + 30, 1, "P")?;
        }
        self.num(pos + 31, 15, amount)
    }
}

fn display_date(date: &str, separator: &str) -> Option<String> {
    let parts: [&str; 3] = date.split('-').collect::<Vec<_>>().try_into().ok()?;
    let [y, m, d] = parts;
    if [y.len(), m.len(), d.len()] != [4, 2, 2]
        || !parts.iter().all(|s| s.bytes().all(|c| c.is_ascii_digit()))
    {
        return None;
    }
    Some([d, m, y].join(separator))
}

impl Person {
    fn write(
        &self,
        record: &mut Record,
        cf_pos: usize,
        [last, first, sex, born, place, province]: [usize; 6],
        place_width: usize,
    ) -> Option<()> {
        if self.cf.len() != 16
            || self.birth_province.len() != 2
            || self.first.is_empty()
            || self.last.is_empty()
            || self.birth_place.is_empty()
            || !matches!(self.sex.as_str(), "M" | "F")
        {
            return None;
        }
        record.set(cf_pos, 16, &self.cf)?;
        record.set(last, 24, &self.last)?;
        record.set(first, 20, &self.first)?;
        record.set(sex, 1, &self.sex)?;
        record.set(born, 8, &display_date(&self.born, "")?)?;
        record.set(place, place_width, &self.birth_place)?;
        record.set(province, 2, &self.birth_province)
    }
}

fn versamento(req: &Request, rows: &[Row]) -> Option<Record> {
    let mut record = Record::new(b'V');
    record.set(2, 16, &req.person.cf)?;
    record.num(18, 8, 1)?;
    record.set(90, 1, "A")?;
    record.num(94, 11, 0)?;
    for (first, step, slots, offset, total) in [
        (105, 58, 6, 24, 453),
        (813, 44, 4, 10, 989),
        (1053, 68, 4, 34, 1325),
    ] {
        for pos in (first..).step_by(step).take(slots) {
            if first == 813 {
                record.num(pos, 2, 0)?;
            }
            if first == 1053 {
                record.num(pos + 4, 22, 0)?;
            }
            record.num(pos + offset, 34, 0)?;
        }
        if first != 1053 {
            record.summary(total, 0)?;
        }
    }
    for pos in (499..767).step_by(67) {
        record.num(pos, 4, 0)?;
        record.num(pos + 25, 42, 0)?;
    }
    for pos in (1371..1527).step_by(52) {
        record.num(pos, 21, 0)?;
        record.num(pos + 22, 30, 0)?;
    }
    record.num(1573, 4, 0)?;
    for pos in (1577..1697).step_by(60) {
        record.num(pos + 9, 51, 0)?;
    }
    for pos in [767, 1527, 1697] {
        record.summary(pos, 0)?;
    }
    let mut sum = 0u64;
    for (index, row) in rows.iter().enumerate() {
        let pos = 1053 + index * 68;
        if row.comune.len() != 4
            || row.tributo.len() != 4
            || row.amount_cents == 0
            || (!row.acconto && !row.saldo)
            || row.count == 0
            || (row.deduction_cents != 0 && row.tributo != "3912")
        {
            return None;
        }
        record.set(pos, 4, &row.comune)?;
        for (i, flag) in [row.ravvedimento, row.changed, row.acconto, row.saldo]
            .into_iter()
            .enumerate()
        {
            record.num(pos + 4 + i, 1, u64::from(flag))?;
        }
        record.num(pos + 8, 3, u64::from(row.count))?;
        record.num(pos + 11, 15, row.deduction_cents)?;
        record.set(pos + 26, 4, &row.tributo)?;
        record.num(pos + 34, 4, u64::from(row.year))?;
        record.num(pos + 38, 15, row.amount_cents)?;
        sum = sum.checked_add(row.amount_cents)?;
    }
    record.summary(1325, sum)?;
    record.num(1793, 15, sum)?;
    record.set(1808, 8, &display_date(&req.date, "")?)?;
    Some(record)
}

pub fn render(input: &[u8]) -> Option<Vec<u8>> {
    let req: Request = serde_json::from_slice(input).ok()?;
    if req.rows.is_empty() {
        return None;
    }
    let sum = req
        .rows
        .iter()
        .try_fold(0u64, |sum, r| sum.checked_add(r.amount_cents))?;
    let mut header = Record::new(b'A');
    header.set(16, 5, "F24A0")?;
    header.set(21, 2, "04")?;
    req.person
        .write(&mut header, 23, [39, 63, 83, 84, 92, 132], 40)?;
    for pos in [211, 353, 435] {
        header.num(pos, 5, 0)?;
    }
    header.set(522, 6, "001001")?;

    let mut middle = Record::new(b'M');
    req.person
        .write(&mut middle, 2, [438, 462, 490, 482, 491, 516], 25)?;
    middle.num(18, 8, 1)?;
    middle.set(91, 3, "E00")?;
    middle.num(110, 1, 0)?;
    middle.num(156, 8, 0)?;
    middle.num(248, 5, 0)?;
    middle.num(330, 5, 0)?;
    if let Some(iban) = &req.iban {
        if iban.len() != 27 || !iban.starts_with("IT") {
            return None;
        }
        middle.set(1741, 27, iban)?;
    }
    middle.set(1869, 4, "EURO")?;
    let digits = (sum / 100).to_string();
    let mut euros = String::new();
    for (i, digit) in digits.chars().enumerate() {
        if i != 0 && (digits.len() - i) % 3 == 0 {
            euros.push('.');
        }
        euros.push(digit);
    }
    let balance = format!("{euros},{:02}", sum % 100);
    middle.set(
        1873,
        15,
        &if balance.len() <= 15 {
            balance
        } else {
            format!("{},{:02}", sum / 100, sum % 100)
        },
    )?;
    middle.set(1888, 10, &display_date(&req.date, "-")?)?;

    let mut output = Vec::new();
    output.extend_from_slice(&header.0);
    output.extend_from_slice(&middle.0);
    let mut start = 0;
    let mut count = 0;
    while start < req.rows.len() {
        let mut len = 0;
        let mut deduction = false;
        for row in req.rows[start..].iter().take(4) {
            if deduction && row.deduction_cents > 0 {
                break;
            }
            deduction |= row.deduction_cents > 0;
            len += 1;
        }
        count += 1;
        if count > 999 {
            return None;
        }
        output.extend_from_slice(&versamento(&req, &req.rows[start..start + len])?.0);
        start += len;
    }
    let mut trailer = Record::new(b'Z');
    trailer.num(16, 9, count)?;
    trailer.num(25, 9, 1)?;
    output.extend_from_slice(&trailer.0);
    Some(output)
}

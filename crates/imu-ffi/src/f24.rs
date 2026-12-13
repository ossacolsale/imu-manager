use lopdf::{
    content::{Content, Operation},
    dictionary, Document, Object,
};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Field {
    x: f32,
    y: f32,
    size: f32,
    text: String,
    #[serde(default)]
    warning: bool,
}

#[derive(Deserialize)]
#[serde(untagged)]
enum Page {
    Overlay(Vec<Field>),
    Qr { qr: Vec<String> },
}

pub fn render(input: &[u8]) -> Option<Vec<u8>> {
    let len = u32::from_be_bytes(input.get(..4)?.try_into().ok()?) as usize;
    let (template, fields) = input.get(4..)?.split_at_checked(len)?;
    let fields = serde_json::from_slice::<Vec<Page>>(fields).ok()?;
    if fields.is_empty() || fields.len() > u16::MAX as usize {
        return None;
    }
    let mut pdf = Document::load_mem(template).ok()?;
    let pages = pdf.get_pages();
    if pages.len() != 1 {
        return None;
    }
    let first = *pages.get(&1)?;
    let page = pdf.get_dictionary(first).ok()?.clone();
    let parent = page.get(b"Parent").ok()?.as_reference().ok()?;
    let nearest = pdf.get_page_resources(first).ok()?;
    let mut resources = match nearest {
        (Some(d), _) => d.clone(),
        (None, refs) => pdf.get_dictionary(*refs.first()?).ok()?.clone(),
    };
    let font_id = pdf.add_object(dictionary!{
        "Type" => "Font", "Subtype" => "Type1", "BaseFont" => "Courier-Bold", "Encoding" => "WinAnsiEncoding"
    });
    let mut fonts = resources
        .get(b"Font")
        .ok()
        .and_then(|v| {
            v.as_dict()
                .ok()
                .cloned()
                .or_else(|| pdf.get_dictionary(v.as_reference().ok()?).ok().cloned())
        })
        .unwrap_or_default();
    fonts.set("IMUText", Object::Reference(font_id));
    resources.set("Font", fonts);
    let mut kids = Vec::new();
    for (index, part) in fields.into_iter().enumerate() {
        let page_id = if index == 0 {
            first
        } else {
            pdf.add_object(page.clone())
        };
        pdf.get_dictionary_mut(page_id)
            .ok()?
            .set("Resources", resources.clone());
        let mut operations = vec![Operation::new("q", vec![])];
        let fields = match part {
            Page::Overlay(fields) => fields,
            Page::Qr { qr } => {
                let page = pdf.get_dictionary_mut(page_id).ok()?;
                page.remove(b"Contents");
                let link = dictionary! {
                    "Type" => "Annot", "Subtype" => "Link", "Rect" => vec![42.into(),235.into(),315.into(),251.into()],
                    "Border" => vec![0.into(),0.into(),0.into()],
                    "A" => dictionary! { "S" => "URI", "URI" => Object::string_literal("https://github.com/ossacolsale/F24Q") }
                };
                page.set("Annots", vec![Object::Dictionary(link)]);
                qr_page(&qr, &mut operations)?
            }
        };
        for field in fields {
            if !(0.0..=595.3).contains(&field.x)
                || !(0.0..=841.9).contains(&field.y)
                || !(5.0..=16.0).contains(&field.size)
            {
                return None;
            }
            let text = field
                .text
                .chars()
                .map(|c| u8::try_from(u32::from(c)))
                .collect::<Result<Vec<_>, _>>()
                .ok()?;
            if field.warning {
                operations.extend([
                    Operation::new("q", vec![]),
                    Operation::new("rg", vec![0.72.into(), 0.into(), 0.into()]),
                ]);
            }
            operations.extend([
                Operation::new("BT", vec![]),
                Operation::new(
                    "Tf",
                    vec![Object::Name(b"IMUText".to_vec()), field.size.into()],
                ),
                Operation::new(
                    "Tm",
                    vec![
                        1.into(),
                        0.into(),
                        0.into(),
                        1.into(),
                        field.x.into(),
                        (841.89 - field.y).into(),
                    ],
                ),
                Operation::new("Tj", vec![Object::string_literal(text)]),
                Operation::new("ET", vec![]),
            ]);
            if field.warning {
                operations.push(Operation::new("Q", vec![]));
            }
        }
        operations.push(Operation::new("Q", vec![]));
        pdf.add_page_contents(page_id, Content { operations }.encode().ok()?)
            .ok()?;
        kids.push(Object::Reference(page_id));
    }
    let root = pdf.get_dictionary_mut(parent).ok()?;
    root.set("Count", kids.len() as i64);
    root.set("Kids", kids);
    let mut output = Vec::new();
    pdf.save_to(&mut output).ok()?;
    Some(output)
}

fn qr_page(matrix: &[String], operations: &mut Vec<Operation>) -> Option<Vec<Field>> {
    let size = matrix.len();
    if !(21..=177).contains(&size)
        || matrix
            .iter()
            .any(|r| r.len() != size || !r.bytes().all(|b| matches!(b, b'0' | b'1')))
    {
        return None;
    }
    let module = 325.0 / (size as f32 + 8.0);
    let left = (595.28 - 325.0) / 2.0 + 4.0 * module;
    let top = 704.0 - 4.0 * module;
    for (row, line) in matrix.iter().enumerate() {
        for (column, byte) in line.bytes().enumerate() {
            if byte == b'1' {
                operations.push(Operation::new(
                    "re",
                    vec![
                        (left + column as f32 * module).into(),
                        (top - (row + 1) as f32 * module).into(),
                        module.into(),
                        module.into(),
                    ],
                ));
            }
        }
    }
    operations.push(Operation::new("f", vec![]));
    Some(
        [
            (82.0, 16.0, "Allegato QR F24Q"),
            (
                521.0,
                11.0,
                "F24Q è un protocollo sperimentale indipendente.",
            ),
            (
                541.0,
                11.0,
                "Il QR non costituisce un canale ufficiale di pagamento.",
            ),
            (
                561.0,
                11.0,
                "Il QR contiene dati fiscali leggibili da chiunque vi abbia accesso.",
            ),
            (605.0, 11.0, "https://github.com/ossacolsale/F24Q"),
        ]
        .into_iter()
        .map(|(y, size, text)| Field {
            x: 42.0,
            y,
            size,
            text: text.into(),
            warning: false,
        })
        .collect(),
    )
}

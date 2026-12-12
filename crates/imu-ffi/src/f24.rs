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
}

pub fn render(input: &[u8]) -> Option<Vec<u8>> {
    let len = u32::from_be_bytes(input.get(..4)?.try_into().ok()?) as usize;
    let (template, fields) = input.get(4..)?.split_at_checked(len)?;
    let fields = serde_json::from_slice::<Vec<Vec<Field>>>(fields).ok()?;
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
        "Type" => "Font", "Subtype" => "Type1", "BaseFont" => "Courier", "Encoding" => "WinAnsiEncoding"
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
    for (index, fields) in fields.into_iter().enumerate() {
        let page_id = if index == 0 {
            first
        } else {
            pdf.add_object(page.clone())
        };
        pdf.get_dictionary_mut(page_id)
            .ok()?
            .set("Resources", resources.clone());
        let mut operations = vec![Operation::new("q", vec![])];
        for field in fields {
            if !(0.0..=595.3).contains(&field.x)
                || !(0.0..=841.9).contains(&field.y)
                || !(5.0..=12.0).contains(&field.size)
            {
                return None;
            }
            let text = field
                .text
                .chars()
                .map(|c| u8::try_from(u32::from(c)))
                .collect::<Result<Vec<_>, _>>()
                .ok()?;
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

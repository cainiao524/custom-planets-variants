//! Display-only community text. The trusted catalog still decides membership,
//! operation parameters, group membership, grants and numeric editability.
use crate::{atomic_write, read_json};
use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};
use std::{collections::{BTreeMap, BTreeSet}, path::Path};

const FILE: &str = "effect-texts.json";
#[cfg(test)]
#[path = "effect_texts_tests.rs"]
mod tests;
const LIMIT: usize = 3 * 1024 * 1024;
const FIELDS: [&str; 4] = ["name", "englishName", "description", "englishDescription"];
const HASHES: [&str; 5] = [
    "gameplayEffectId32", "nameHash", "descriptionFluffHash",
    "descriptionGamePlayLongHash", "descriptionGamePlayShortHash",
];

// Never substitute a missing field using an old guide. Live proxy rows use
// identityTypes/identityValues. Full GWE definitions use valueTypes/values.
fn identity(row: &Value) -> Option<Value> {
    if row["unreviewedParameters"] == true {
        return None;
    }
    let id = row["id"].as_u64().filter(|v| (1..=i32::MAX as u64).contains(v))?;
    let kind = u32::try_from(row["effectType"].as_u64()?).ok()?;
    let flags = u32::try_from(row["flags"].as_u64()?).ok()?;
    let mut key = json!({"id":id, "effectType":kind, "flags":flags});
    for field in HASHES {
        let n = row[field].as_i64()?;
        if !(i32::MIN as i64..=u32::MAX as i64).contains(&n) {
            return None;
        }
        key[field] = json!(n as u32);
    }
    let types = row.get("identityTypes").unwrap_or(&row["valueTypes"]).as_array()?;
    let values = row.get("identityValues").unwrap_or(&row["values"]).as_array()?;
    if types.len() != 2 || values.len() != 2 ||
        !types.iter().all(|t| t.as_u64().is_some_and(|x| x <= u32::MAX as u64)) {
        return None;
    }
    let mut params = Vec::new();
    for value in values {
        let n = value.as_f64()?;
        if n.fract() != 0.0 || n < i32::MIN as f64 || n > u32::MAX as f64 {
            return None;
        }
        params.push(n as i64); // preserve negative cooldowns and other signed parameters
    }
    key["valueTypes"] = json!(types);
    key["values"] = json!(params);
    Some(key)
}

fn text(value: &Value, title: bool) -> Result<&str> {
    let s = value.as_str().context("Missing effect text")?.trim();
    ensure!(!s.is_empty() && s.chars().count() <= if title { 180 } else { 6000 },
            "Invalid effect text length");
    ensure!(!s.chars().any(|c| (c.is_control() && (title || c != '\n')) ||
        matches!(c, '<' | '>' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')),
        "Invalid effect text");
    Ok(s)
}

// Project the public file onto the exact numeric key and four plain strings.
// Nothing else from the remote JSON reaches the local profile or the UI.
fn project(source: &Value) -> Result<Value> {
    let revision = text(&source["catalog_revision"], true)?;
    let rows = source["effects"].as_array().context("Missing effects")?;
    ensure!((1..=8192).contains(&rows.len()), "Invalid effect count");
    let mut seen = BTreeSet::new();
    let mut records = Vec::new();
    for row in rows {
        ensure!(seen.insert(row["id"].as_u64().context("Missing ID")?), "Duplicate effect");
        if row["effectType"] == 32 {
            continue;
        }
        ensure!(row.get("identityTypes").is_none() && row.get("identityValues").is_none(),
            "Expected unmodified public definition fields");
        let mut record = identity(row).context("Incomplete effect identity")?;
        for field in FIELDS {
            record[field] = json!(text(&row[field], field == "name" || field == "englishName")?);
        }
        records.push(record);
    }
    ensure!(!records.is_empty(), "No ordinary effects");
    Ok(json!({"catalog_revision":revision, "effects":records}))
}

fn read(profile: &Path) -> Result<Value> {
    let stored = read_json(&profile.join(FILE))?;
    ensure!(stored["schema"] == 1 && stored["updated"].is_number(), "Invalid text cache");
    let mut clean = project(&stored)?;
    clean["updated"] = stored["updated"].clone();
    clean["etag"] = stored["etag"].clone();
    clean["schema"] = json!(1);
    Ok(clean)
}

pub fn save(profile: &Path, args: &Value, now: f64) -> Result<bool> {
    let raw = args["remote"].as_str().context("Missing catalog")?;
    ensure!(raw.len() <= LIMIT, "Oversized catalog");
    let mut clean = project(&serde_json::from_str(raw)?)?;
    let etag = args["etag"].as_str().unwrap_or("");
    ensure!(etag.len() <= 128 && etag.bytes().all(|b| b.is_ascii_graphic()), "Invalid ETag");
    clean["schema"] = json!(1);
    clean["etag"] = json!(etag);
    if let Ok(old) = read(profile) {
        clean["updated"] = old["updated"].clone();
        if old == clean {
            return Ok(false);
        }
    }
    clean["updated"] = json!(now);
    let bytes = serde_json::to_vec(&clean)?;
    ensure!(bytes.len() <= LIMIT, "Oversized text cache");
    atomic_write(&profile.join(FILE), &bytes)?;
    Ok(true)
}

fn placeholder(name: &str) -> bool {
    ["未确认效果", "未解效果", "未知效果", "Unresolved effect", "Unknown effect"]
        .iter().any(|prefix| name.starts_with(prefix))
}

pub(crate) fn apply(profile: &Path, effects: &mut Value, live: &Value) -> Value {
    let Ok(cache) = read(profile) else {
        return json!({"matched":0,"updatedRows":0,"mismatched":0});
    };
    let by_id = |row: &'_ Value| row["id"].as_u64().unwrap_or_default();
    let guides: BTreeMap<_, _> = cache["effects"].as_array().unwrap().iter()
        .map(|r| (by_id(r), r)).collect();
    let observed: BTreeMap<_, _> = ["effects", "definitions"].into_iter()
        .flat_map(|k| live[k].as_array().into_iter().flatten())
        .map(|r| (by_id(r), r)).collect();
    let (mut matched, mut changed, mut mismatched) = (0, 0, 0);
    let mut missing = Vec::new();
    for row in effects.as_array_mut().unwrap() {
        if row["effectType"] == 32 {
            continue;
        }
        let id = by_id(row);
        let Some(guide) = guides.get(&id) else {
            missing.push(id);
            continue;
        };
        let definition = observed.get(&id).copied().unwrap_or(row);
        if row["effectType"] != guide["effectType"] ||
            row["unreviewedParameters"] == true || identity(definition) != identity(guide) {
            mismatched += 1;
            continue;
        }
        matched += 1;
        if placeholder(guide["name"].as_str().unwrap()) &&
            !placeholder(row["name"].as_str().unwrap_or_default()) {
            continue;
        }
        let mut updated = false;
        for field in FIELDS {
            // 2.5.4 cached instructions described the old single-marker presets.
            // Do not let those obsolete lines replace the bundled pair guidance.
            if matches!(field, "description" | "englishDescription")
                && row[field].is_string()
                && crate::surge_pairs().iter().any(|(_, marker, modifier)| {
                    let s = guide[field].as_str().unwrap();
                    (id == *modifier as u64 && (s.contains("激增组只选标记")
                        || s.contains("CPV surge group selects the associated marker")))
                    || (id == *marker as u64 && (s.contains(&format!("数值词条 #{modifier} 另选"))
                        || s.contains(&format!("Numeric modifier #{modifier} is separate"))))
                }) {
                continue;
            }
            if row[field] != guide[field] {
                row[field] = guide[field].clone();
                updated = true;
            }
        }
        if updated {
            row["onlineText"] = json!(true);
            changed += 1;
        }
    }
    json!({"revision":cache["catalog_revision"], "etag":cache["etag"], "updated":cache["updated"], "missing":missing,
        "matched":matched, "updatedRows":changed, "mismatched":mismatched, "available":guides.len()})
}

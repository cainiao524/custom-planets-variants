//! Terrain selections never enter the normal planet effects or inventory.
use anyhow::{Context, Result, ensure};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use serde::{Deserialize, Serialize};
use cpv_core::{integer, read_json, write_json};
use serde_json::{Value, json};
use std::{collections::BTreeMap, path::Path, sync::LazyLock};

static CATALOG: LazyLock<Value> = LazyLock::new(|| {
    serde_json::from_str(include_str!("../../assets/terrain_catalog.json")).unwrap()
});

pub fn hashes() -> Vec<u32> {
    CATALOG["planets"]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| r["settingsHash"].as_u64().unwrap() as u32)
        .collect()
}

pub fn biomes() -> BTreeMap<u32, u32> {
    CATALOG["planets"].as_array().unwrap().iter().map(|p| {
        (p["settingsHash"].as_u64().unwrap() as u32, p["biomeHash"].as_u64().unwrap() as u32)
    }).collect()
}

// HSL-T1 shares only the existing planet terrain overrides. Never deserialize a
// profile or trust a biome identifier supplied by the other machine.
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct TerrainCode {
    #[serde(default, skip_serializing_if="std::ops::Not::not")]
    k: bool,
    #[serde(default, skip_serializing_if="std::ops::Not::not")]
    a: bool,
    o: Vec<CodeRow>,
}
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct CodeRow {
    planet: u32,
    source_settings_hash: u32,
    #[serde(default)]
    expected_settings_hash: u32,
    #[serde(default, skip_serializing_if="String::is_empty")]
    note: String,
}

fn template(hash: u32) -> bool {
    CATALOG["planets"].as_array().unwrap().iter().any(|p|
        p["settingsHash"] == hash && p["isTemplate"] == true)
}

fn encode_code(plan: &Value, original: &Value) -> Result<String> {
    let clean = validate(plan, original)?;
    let rows: Vec<_> = clean["changes"].as_array().unwrap().iter().map(|r| CodeRow {
        planet: r["targetIndex"].as_u64().unwrap() as u32,
        source_settings_hash: r["sourceSettingsHash"].as_u64().unwrap() as u32,
        expected_settings_hash: r["expectedSettingsHash"].as_u64().unwrap() as u32,
        note: String::new(),
    }).collect();
    let mut bytes = serde_json::to_vec(&TerrainCode {
        k: clean["syncBiome"] != true,
        a: rows.iter().any(|row| template(row.source_settings_hash)),
        o: rows,
    })?;
    bytes.extend_from_slice(&crc32fast::hash(&bytes).to_be_bytes());
    Ok(format!("HSL-T1-{}", URL_SAFE_NO_PAD.encode(bytes)))
}

fn decode_code(code: &str, original: &Value) -> Result<Value> {
    let body = code.trim().strip_prefix("HSL-T1-").context("Invalid terrain code prefix")?;
    ensure!((8..=65536).contains(&body.len()), "Invalid terrain code size");
    let bytes = URL_SAFE_NO_PAD.decode(body)?;
    let (json_bytes, crc) = bytes.split_at(bytes.len()-4);
    ensure!(crc32fast::hash(json_bytes).to_be_bytes() == crc, "Terrain code checksum mismatch");
    let payload: TerrainCode = serde_json::from_slice(json_bytes)?;
    ensure!((1..=64).contains(&payload.o.len()), "Invalid terrain count");
    let mut rows = Vec::new();
    for item in payload.o {
        ensure!(payload.a || !template(item.source_settings_hash), "Template flag missing");
        let expected = if item.expected_settings_hash == 0 {
            original["planetInfos"].as_array().context("Invalid reference")?.iter()
                .find(|p| p["index"] == item.planet).context("Unknown planet")?["settingsHash"].clone()
        } else {
            json!(item.expected_settings_hash)
        };
        rows.push(json!({"targetIndex":item.planet, "sourceSettingsHash":item.source_settings_hash,
                        "expectedSettingsHash":expected}));
    }
    validate(&json!({"build":CATALOG["build"], "warId":original["warId"],
           "layoutVersion":original["layoutVersion"],"syncBiome":!payload.k,"changes":rows}), original)
}

pub(super) fn reference(root: &Path) -> Result<(Value, bool)> {
    let path = root.join("terrain-reference.json");
    if let Some(public) = root.parent().and_then(cpv_core::official::current) {
        let cached = path
            .metadata()
            .ok()
            .and_then(|m| m.modified().ok())
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
            .map(|t| t.as_secs_f64())
            .unwrap_or_default();
        if public["updated"].as_f64().unwrap_or_default() > cached {
            let entries: Vec<_> = public["planets"]
                .as_array()
                .unwrap()
                .iter()
                .map(|p| json!({"index":p["index"],"settingsHash":p["settingsHash"]}))
                .collect();
            return Ok((
                json!({"warId":public["warId"],"layoutVersion":public["layoutVersion"],"planetInfos":entries,"public":true}),
                true,
            ));
        }
    }
    if path.exists() {
        return Ok((read_json(&path)?, true));
    }
    Ok((
        serde_json::from_str(include_str!("../../assets/terrain_reference.json"))?,
        false,
    ))
}

fn hash(v: &Value) -> Result<i64> {
    integer(v, 1, u32::MAX.into())
}

// Called after save_planet_catalog has validated the war and unique planet indices.
// Reuse the existing startup fetch, without requiring an initial game launch.
pub fn cache_catalog(root: &Path, catalog: &Value) -> Result<()> {
    let Ok(layout) = integer(&catalog["layoutVersion"], 0, u32::MAX.into()) else {
        return Ok(());
    };
    let mut entries = Vec::new();
    for row in catalog["planets"]
        .as_array()
        .context("Invalid planet catalog")?
    {
        let Ok(value) = hash(&row["settingsHash"]) else {
            return Ok(());
        };
        entries.push(json!({"index": row["index"], "settingsHash": value}));
    }
    write_json(
        &root.join("terrain-reference.json"),
        &json!({
            "warId":catalog["warId"], "layoutVersion":layout, "planetInfos":entries
        }),
    )
}

pub(super) fn validate(plan: &Value, original: &Value) -> Result<Value> {
    // 8.0.0 and 8.0.1 share an identical planet table. All other checks still apply.
    let previous = CATALOG["build"] == 27243501 && plan["build"] == 26926980;
    ensure!(
        previous || plan["build"] == CATALOG["build"],
        "Unsupported terrain catalog"
    );
    for key in ["warId", "layoutVersion"] {
        integer(&plan[key], 0, u32::MAX.into())?;
        ensure!(
            plan[key] == original[key],
            "战局或布局已更换 / War or layout changed"
        );
    }
    let mut planets = BTreeMap::new();
    for row in original["planetInfos"]
        .as_array()
        .context("Invalid WarInfo")?
    {
        let index = integer(&row["index"], 0, 10000)?;
        ensure!(
            planets.insert(index, hash(&row["settingsHash"])?).is_none(),
            "Duplicate planet"
        );
    }
    let rows = plan["changes"]
        .as_array()
        .context("Missing terrain selection")?;
    ensure!((1..=64).contains(&rows.len()), "Select 1 to 64 terrains");
    let allowed = hashes();
    let mut changes = BTreeMap::new();
    for row in rows {
        let index = integer(&row["targetIndex"], 0, 10000)?;
        let expected = hash(&row["expectedSettingsHash"])?;
        let source = hash(&row["sourceSettingsHash"])?;
        ensure!(
            planets.get(&index) == Some(&expected),
            "原地形已变更 / Original terrain changed"
        );
        ensure!(
            expected != source && allowed.contains(&(source as u32)),
            "Invalid terrain source"
        );
        let clean = json!({"targetIndex":index, "expectedSettingsHash":expected, "sourceSettingsHash":source});
        ensure!(
            changes.insert(index, clean).is_none(),
            "Duplicate terrain override"
        );
    }
    let mut clean = json!({"build": CATALOG["build"], "warId": original["warId"],
        "layoutVersion": original["layoutVersion"], "changes": changes.into_values().collect::<Vec<_>>()});
    if let Some(flag) = plan.get("syncBiome") {
        ensure!(flag.is_boolean(), "Invalid biome option");
        clean["syncBiome"] = flag.clone();
    }
    Ok(clean)
}

pub fn request(root: &Path, args: &Value) -> Result<Value> {
    let path = root.join("terrain-plan.json");
    if let Some(code) = args.get("previewCode") {
        return decode_code(code.as_str().context("Expected terrain code")?, &reference(root)?.0);
    }
    if args["exportCode"] == true {
        return Ok(json!(encode_code(&read_json(&path)?, &reference(root)?.0)?));
    }
    // Reset must also work when a previous plan is stale or damaged.
    if args.get("plan") == Some(&Value::Null) {
        write_json(&path, &Value::Null)?;
        return Ok(Value::Null);
    }
    let (original, captured) = reference(root)?;
    if let Some(plan) = args.get("plan") {
        let clean = validate(plan, &original)?;
        write_json(&path, &clean)?;
        return Ok(clean);
    }
    let stored = if path.exists() {
        read_json(&path).unwrap_or(json!(false))
    } else {
        Value::Null
    };
    let plan = validate(&stored, &original).ok();
    let public = root.parent().and_then(cpv_core::official::current).unwrap_or_default();
    let cities: Vec<u64> = if public["warId"] == original["warId"]
        && public["layoutVersion"] == original["layoutVersion"]
        && public["planetRegions"].as_array().is_some_and(|a| !a.is_empty()) {
        public["planetRegions"].as_array().unwrap().iter().filter_map(|r| r["planetIndex"].as_u64()).collect()
    } else {
        cpv_core::atlas::data()["worlds"].as_object().unwrap().iter()
            .filter(|(_,v)| v["regions"].as_array().is_some_and(|a| !a.is_empty()))
            .filter_map(|(k,_)| k.parse().ok()).collect()
    };
    Ok(
        json!({"catalog": &*CATALOG, "snapshot": original, "captured": captured,
        "regionPlanets":cities,
        "stale": !stored.is_null() && plan.is_none(), "plan": plan}),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    fn code_for(body: &str) -> String {
        let mut buf=body.as_bytes().to_vec();
        buf.extend_from_slice(&crc32fast::hash(body.as_bytes()).to_be_bytes());
        format!("HSL-T1-{}",URL_SAFE_NO_PAD.encode(buf))
    }

    #[test]
    fn guest_code_matches_wire_format_and_never_imports_other_fields() {
        let original:Value=serde_json::from_str(include_str!("../../assets/terrain_reference.json")).unwrap();
        let wire="HSL-T1-eyJvIjpbeyJwbGFuZXQiOjE5OCwic291cmNlX3NldHRpbmdzX2hhc2giOjM1NzI2NDI0MywiZXhwZWN0ZWRfc2V0dGluZ3NfaGFzaCI6MjgzMTg2MDM4MH1dfQ-zDs4";
        let mut plan=decode_code(wire,&original).unwrap();
        assert_eq!(plan["syncBiome"],true);
        assert_eq!(encode_code(&plan,&original).unwrap(),wire);
        assert_eq!(biomes()[&357264243],2100206204);
        assert_eq!(biomes().len(),438);
        plan.as_object_mut().unwrap().remove("syncBiome");
        let old_code=encode_code(&plan,&original).unwrap();
        assert_eq!(decode_code(&old_code,&original).unwrap()["syncBiome"],false);
        assert!(decode_code(&wire.replace("Ds4","Ds0"),&original).is_err());
        let row=r#"{"planet":198,"source_settings_hash":357264243,"note":"guest"}"#;
        let bare=code_for(&format!(r#"{{"o":[{row}]}}"#));
        assert_eq!(decode_code(&bare,&original).unwrap()["changes"],plan["changes"]);
        for body in [
            format!(r#"{{"o":[{row},{row}]}}"#),
            format!(r#"{{"o":[{row}],"targets":[]}}"#),
            format!(r#"{{"o":[{row}]}}"#).replace("357264243","1234"),
            format!(r#"{{"o":[{row}]}}"#).replace("357264243","2627332343"),
            format!(r#"{{"o":[{row}]}}"#).replace("198","9999"),
            r#"{"o":[{"planet":198,"source_settings_hash":357264243,"expected_settings_hash":1}]}"#.into(),
        ] { assert!(decode_code(&code_for(&body),&original).is_err()); }
        plan["changes"][0]["sourceSettingsHash"]=json!(2627332343u32);
        let approved=encode_code(&plan,&original).unwrap();
        assert_eq!(decode_code(&approved,&original).unwrap()["changes"],plan["changes"]);
    }
    #[test]
    fn settings_are_bound_to_the_entry_planet_and_catalog() {
        let original: Value =
            serde_json::from_str(include_str!("../../assets/terrain_reference.json")).unwrap();
        let good = json!({"build":27243501, "warId":801, "layoutVersion":731, "changes":[
            {"targetIndex":198, "expectedSettingsHash":2831860380u32, "sourceSettingsHash":357264243}]});
        assert_eq!(hashes().len(), 438);
        assert_eq!(validate(&good, &original).unwrap(), good);
        let mut legacy = good.clone();
        legacy["build"] = json!(26926980);
        assert_eq!(validate(&legacy, &original).unwrap(), good);
        for key in ["build", "warId", "layoutVersion"] {
            let mut bad = good.clone();
            bad[key] = json!(999);
            assert!(validate(&bad, &original).is_err());
        }
        for key in ["targetIndex", "expectedSettingsHash", "sourceSettingsHash"] {
            let mut bad = good.clone();
            bad["changes"][0][key] = json!(9999);
            assert!(validate(&bad, &original).is_err());
        }
        let mut duplicate = good.clone();
        duplicate["changes"]
            .as_array_mut()
            .unwrap()
            .push(good["changes"][0].clone());
        assert!(validate(&duplicate, &original).is_err());
    }
}

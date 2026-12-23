//! Terrain selections never enter the normal planet effects or inventory.
use anyhow::{Context, Result, ensure};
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
    Ok(
        json!({"build": CATALOG["build"], "warId": original["warId"],
        "layoutVersion": original["layoutVersion"], "changes": changes.into_values().collect::<Vec<_>>()}),
    )
}

pub fn request(root: &Path, args: &Value) -> Result<Value> {
    let path = root.join("terrain-plan.json");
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
    Ok(
        json!({"catalog": &*CATALOG, "snapshot": original, "captured": captured,
        "stale": !stored.is_null() && plan.is_none(), "plan": plan}),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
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

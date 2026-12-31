//! Read-only projection of public WarSeason data. Never used as the session allowlist.
use crate::{atomic_write, integer, read_json};
use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    path::Path,
};

const FILE: &str = "official-history.json";
const MAX: i64 = u32::MAX as i64;

#[cfg(test)]
#[path = "official_tests.rs"]
mod tests;

fn list<'a>(doc: &'a Value, key: &str, min: usize, max: usize) -> Result<&'a Vec<Value>> {
    doc[key]
        .as_array()
        .filter(|v| (min..=max).contains(&v.len()))
        .with_context(|| format!("无效的官方数据 / Invalid list: {key}"))
}
fn ids(row: &Value, key: &str, planets: Option<&BTreeSet<i64>>) -> Result<Vec<i64>> {
    let mut values = BTreeSet::new();
    for id in list(row, key, 0, 10001)? {
        let n = integer(id, if planets.is_some() { 0 } else { 1 }, MAX)?;
        ensure!(
            planets.is_none_or(|p| p.contains(&n)),
            "Invalid event planet"
        );
        values.insert(n);
    }
    Ok(values.into_iter().collect())
}
fn number(n: &Value) -> Result<i64> {
    let v = n.as_f64().context("Invalid numeric ID")?;
    ensure!(
        v.fract() == 0. && v >= i32::MIN as f64 && v <= MAX as f64,
        "Invalid numeric ID"
    );
    Ok(v as i64)
}

pub fn project(args: &Value) -> Result<Value> {
    let war = integer(&args["warId"], 1, MAX)?;
    let info = &args["info"];
    let status = &args["status"];
    let layout = integer(&info["layoutVersion"], 0, MAX)?;
    ensure!(
        info["warId"] == war && status["warId"] == war && status["layoutVersion"] == layout,
        "战局或布局不一致 / Mismatched war or layout"
    );
    let clock = integer(&status["time"], 0, i64::MAX)?;
    let mut known = BTreeSet::new();
    let mut planets = BTreeMap::new();
    for p in list(info, "planetInfos", 1, 10001)? {
        let id = integer(&p["index"], 0, 10000)?;
        ensure!(known.insert(id), "Duplicate planet");
        planets.insert(
            id,
            json!({"index":id,"nameHash":number(&p["planetNameId32"])?,
            "settingsHash":integer(&p["settingsHash"],1,MAX)?,"originalEffects":[]}),
        );
    }
    // Project only region definition fields, never Status or user overrides.
    let mut regions = Vec::new();
    if !info["planetRegions"].is_null() {
        let mut seen = BTreeSet::new();
        for r in list(info, "planetRegions", 0, 4096)? {
            let p = integer(&r["planetIndex"], 0, 10000)?;
            let i = integer(&r["regionIndex"], 0, 255)?;
            ensure!(known.contains(&p) && seen.insert((p, i)), "Invalid region slot");
            // A new size or property must not prevent the rest of WarInfo from syncing.
            // Store a safe projection for inspection and flag incompatible rows read-only.
            let hash = integer(&r["settingsHash"], 1, MAX)?;
            let scalar = |name: &str| {
                r[name].as_str().filter(|s| !s.is_empty() && s.len() <= 160)
                    .map(str::to_owned).or_else(|| r[name].as_u64().map(|n| n.to_string()))
            };
            let kind = scalar("regionType").or_else(|| scalar("region_type"));
            let name = scalar("name");
            let keys = ["planetIndex", "regionIndex", "settingsHash", "regionSize", "maxHealth",
                        "flags", "damageMultiplier", "regionType", "region_type", "name"];
            let supported = r.as_object().is_some_and(|obj| obj.keys().all(|k| keys.contains(&k.as_str())))
                && ["regionType", "region_type", "name"].iter().all(|k| r.get(*k).is_none() || scalar(k).is_some())
                && integer(&r["regionSize"], 0, 3).is_ok()
                && integer(&r["maxHealth"], 2, i32::MAX as i64).is_ok()
                && integer(&r["flags"], 0, 255).is_ok()
                && r["damageMultiplier"].as_f64().is_some_and(|f| f > 0. && f <= 100.);
            regions.push(json!({
                "planetIndex":p, "regionIndex":i, "settingsHash":hash,
                "regionSize":r["regionSize"].as_u64(), "maxHealth":r["maxHealth"].as_u64(),
                "flags":r["flags"].as_u64(), "damageMultiplier":r["damageMultiplier"].as_f64(),
                "kind":kind, "name":name, "unsupported":!supported
            }));
        }
        regions.sort_by_key(|r| (r["planetIndex"].as_u64(), r["regionIndex"].as_u64()));
        ensure!(
            seen.iter().all(|&(p, i)| i == 0 || seen.contains(&(p, i - 1))),
            "Incomplete region slots"
        );
    }
    let mut observed = BTreeSet::new();
    for p in list(status, "planetStatus", 1, 10001)? {
        let id = integer(&p["index"], 0, 10000)?;
        ensure!(
            observed.insert(id) && known.contains(&id),
            "Unexpected planet status"
        );
        let row = planets.get_mut(&id).unwrap();
        row["owner"] = json!(integer(&p["owner"], 0, MAX)?);
        row["players"] = json!(integer(&p["players"], 0, MAX)?);
    }
    ensure!(
        known == observed,
        "星球战况不完整 / Incomplete planet status"
    );
    let mut assignments = BTreeSet::new();
    for p in list(status, "planetActiveEffects", 0, 50000)? {
        let id = integer(&p["index"], 0, 10000)?;
        let effect = integer(&p["galacticEffectId"], 1, MAX)?;
        ensure!(known.contains(&id), "Unknown planet");
        assignments.insert((id, effect));
    }
    for (id, effect) in assignments {
        planets.get_mut(&id).unwrap()["originalEffects"]
            .as_array_mut()
            .unwrap()
            .push(json!(effect));
    }
    // Read-only baseline for the editor. Historical rows can omit the rate.
    let mut resources = Vec::new();
    for r in status["globalResources"].as_array().into_iter().flatten().take(16) {
        if r["id32"].as_u64().is_some_and(|id| id > 0 && id <= u32::MAX as u64)
            && r["currentValue"].is_number() && r["maxValue"].is_number()
        {
            resources.push(json!({"id32":r["id32"], "currentValue":r["currentValue"],
                "maxValue":r["maxValue"], "flags":r["flags"].as_u64().unwrap_or(0),
                "changePerSecond":r["changePerSecond"].as_f64().unwrap_or(0.)}));
        }
    }
    let mut events = Vec::new();
    for row in list(status, "globalEvents", 0, 4096)? {
        let mut event = json!({"effectIds":ids(row,"effectIds",None)?,"planetIndices":ids(row,"planetIndices",Some(&known))?});
        for key in ["id32", "eventId", "expireTime"] {
            if let Some(value) = row[key].as_u64().filter(|n| *n <= u32::MAX as u64) {
                event[key] = json!(value);
            }
        }
        events.push(event);
    }
    let mut stations = Vec::new();
    for row in list(status, "spaceStations", 0, 256)? {
        let id = integer(&row["planetIndex"], 0, 10000)?;
        ensure!(known.contains(&id), "Unknown DSS planet");
        stations.push(json!({"planetIndex":id,"activeEffectIds":ids(row,"activeEffectIds",None)?}));
    }
    let mut effects = BTreeMap::new();
    let mut definitions = Vec::new();
    for e in list(args, "effects", 1, 8192)? {
        let id = integer(&e["id"], 1, MAX)?;
        let kind = integer(&e["effectType"], 0, MAX)?;
        let values = list(e, "values", 0, 64)?;
        let types = list(e, "valueTypes", 0, 64)?;
        ensure!(
            types.len() == values.len()
                && types.iter().all(Value::is_u64)
                && values.iter().all(Value::is_number),
            "Invalid effect parameters"
        );
        let mut row = json!({"id":id,"effectType":kind,"nameHash":number(&e["nameHash"])?,
            "descriptionGamePlayShortHash":number(&e["descriptionGamePlayShortHash"])?});
        // Keep only the numeric public definition. No extra API fields or account data
        // can leak into a user-exported local war script.
        let mut def = row.clone();
        for field in [
            "gameplayEffectId32",
            "flags",
            "descriptionFluffHash",
            "descriptionGamePlayLongHash",
        ] {
            if let Some(v) = e.get(field) {
                def[field] = json!(number(v)?);
            }
        }
        if def.as_object().unwrap().len() == 8 {
            def["valueTypes"] = json!(types);
            def["values"] = json!(values);
            definitions.push(def);
        }
        // A signature detects changes even when the title was not updated.
        use sha2::{Digest, Sha256};
        row["signature"] = json!(format!("{:x}", Sha256::digest(serde_json::to_vec(e)?)));
        if kind == 32 && types.first() == Some(&json!(4)) {
            let mix = number(&values[0])?;
            ensure!(mix > 0, "Invalid grant");
            row["stratagemMixId"] = json!(mix);
        }
        // Retain numeric units as well as values. Equal numbers can mean seconds
        // or percentages. A grant's second slot can change without changing the item.
        if let [a, b] = values.as_slice()
            && let (Ok(a), Ok(b)) = (number(a), number(b))
        {
            row["identityTypes"] = json!(types);
            if kind == 32 {
                row["grantParameter"] = json!(b);
            } else {
                row["identityValues"] = json!([a, b]);
            }
        } else {
            row["unreviewedParameters"] = json!(true);
        }
        ensure!(effects.insert(id, row).is_none(), "Duplicate effect ID");
    }
    let mut children = BTreeMap::new();
    let mut permits = BTreeSet::new();
    for row in list(args, "items", 1, 50000)? {
        let c = integer(&row["progressionCategory"], 0, MAX)?;
        if !matches!(c, 10 | 11) {
            continue;
        }
        let mix = integer(&row["mixId"], 1, MAX)?;
        if c == 11 {
            ensure!(permits.insert(mix), "Duplicate permit");
            continue;
        }
        let item = integer(&row["itemId"], 1, MAX)?;
        let parent = if row["parentId"].is_null() {
            None
        } else {
            Some(integer(&row["parentId"], 1, MAX)?)
        };
        ensure!(
            children.insert(mix, (item, parent)).is_none(),
            "Ambiguous child MixID"
        );
    }
    ensure!(
        !permits.is_empty() && !children.is_empty(),
        "Incomplete item catalogue"
    );
    let mut trial_items = vec![];
    let mut links = vec![];
    for (mix, (item, parent)) in children {
        trial_items.push([item, mix]);
        if let Some(p) = parent.filter(|p| permits.contains(p)) {
            links.push([item, mix, p]);
        }
    }
    // Keep only verified item identities for temporary grants, including
    // mission items and direct references to a permit. Never save an inventory.
    let mixes: BTreeSet<_> = effects
        .values()
        .filter_map(|r| r["stratagemMixId"].as_u64())
        .collect();
    let mut grant_items = vec![];
    for r in list(args, "items", 1, 50000)? {
        let (Some(mix), Some(item), Some(cat)) = (
            r["mixId"].as_u64(),
            r["itemId"].as_u64(),
            r["progressionCategory"].as_u64(),
        ) else {
            continue;
        };
        if !mixes.contains(&mix)
            || !matches!(cat, 0 | 10 | 11)
            || !(1..=u32::MAX as u64).contains(&item)
        {
            continue;
        }
        let permit = r["parentId"]
            .as_i64()
            .filter(|p| cat == 10 && permits.contains(p))
            .unwrap_or(0);
        grant_items.push([item, mix, cat, permit as u64]);
    }
    let rows: Vec<_> = effects.into_values().collect();
    let worlds: Vec<_> = planets.into_values().collect();
    Ok(
        json!({"warId":war,"layoutVersion":layout,"time":clock,"effects":rows,"planets":worlds,
        "storyBeatId32":status["storyBeatId32"].as_u64(), "globalResources":resources, "planetRegions":regions,
        "events":events,"stations":stations,"licenseLinks":links,"trialItems":trial_items,
        "definitions":definitions,"grantItems":grant_items}),
    )
}

fn rows<'a>(v: &'a Value, k: &str) -> impl Iterator<Item = &'a Value> {
    v[k].as_array().into_iter().flatten()
}
fn keyed(s: &Value, key: &str, id: &str) -> BTreeMap<i64, Value> {
    rows(s, key)
        .filter_map(|r| Some((r[id].as_i64()?, r.clone())))
        .collect()
}
fn diff(old: &Value, new: &Value) -> Value {
    let a = keyed(old, "effects", "id");
    let b = keyed(new, "effects", "id");
    let added: Vec<_> = b.keys().filter(|k| !a.contains_key(k)).collect();
    let removed: Vec<_> = a.keys().filter(|k| !b.contains_key(k)).collect();
    let changed: Vec<_> = b
        .keys()
        .filter(|k| a.get(k).is_some_and(|v| v != &b[k]))
        .collect();
    let prev = keyed(old, "planets", "index");
    let next = keyed(new, "planets", "index");
    let mut planets = vec![];
    for id in prev.keys().chain(next.keys()).collect::<BTreeSet<_>>() {
        let from = &prev.get(id).unwrap_or(&Value::Null)["originalEffects"];
        let to = &next.get(id).unwrap_or(&Value::Null)["originalEffects"];
        if from != to {
            planets.push(json!({"index":id,"before":from,"after":to}));
        }
    }
    json!({"added":added,"removed":removed,"changed":changed,"planets":planets,
        "events":old["events"]!=new["events"] || old["planetRegions"]!=new["planetRegions"],"stations":old["stations"]!=new["stations"],
        "links":old["licenseLinks"]!=new["licenseLinks"] || old["trialItems"]!=new["trialItems"],
        "layout":old["layoutVersion"]!=new["layoutVersion"] || old["warId"]!=new["warId"]})
}
pub(crate) fn history(profile: &Path) -> Vec<Value> {
    read_json(&profile.join(FILE))
        .ok()
        .and_then(|v| v["snapshots"].as_array().cloned())
        .unwrap_or_default()
        .into_iter()
        .filter(|v| {
            v["updated"].as_f64().is_some()
                && [
                    "effects",
                    "planets",
                    "events",
                    "stations",
                    "licenseLinks",
                    "trialItems",
                ]
                .iter()
                .all(|k| v[*k].is_array())
        })
        .take(12)
        .collect()
}
pub fn current(profile: &Path) -> Option<Value> {
    history(profile).into_iter().next()
}
pub fn prefer(public: &Value, local: &Value) -> bool {
    public["updated"]
        .as_f64()
        .is_some_and(|a| a > local["updated"].as_f64().unwrap_or_default())
}
pub fn save(profile: &Path, args: &Value, now: f64) -> Result<Value> {
    let mut next = project(args)?;
    let mut all = history(profile);
    if let Some(old) = all.first() {
        if old["warId"] == next["warId"] {
            ensure!(
                next["time"].as_i64() >= old["time"].as_i64()
                    && next["layoutVersion"].as_i64() >= old["layoutVersion"].as_i64(),
                "过期的战况 / Stale war status"
            );
            // Carry forward observed hashes, including ones no longer assigned to a planet.
            let mut known = BTreeMap::new();
            for r in rows(old, "regionHistory").chain(rows(old, "planetRegions")) {
                if let Some(h) = r["settingsHash"].as_u64() {
                    known.insert(h, r.clone());
                }
            }
            if next["planetRegions"].as_array().is_some_and(Vec::is_empty) {
                next["planetRegions"] = old["planetRegions"].clone();
            }
            for r in rows(&next, "planetRegions") {
                if let Some(h) = r["settingsHash"].as_u64() {
                    known.remove(&h);
                }
            }
            next["regionHistory"] = json!(known.into_values().take(4096).collect::<Vec<_>>());
        }
        let delta = diff(old, &next);
        let unchanged = ["added", "removed", "changed", "planets"]
            .iter()
            .all(|k| delta[*k] == json!([]))
            && ["events", "stations", "links", "layout"]
                .iter()
                .all(|k| delta[*k] == false);
        if unchanged {
            all.remove(0);
        }
    }
    next["updated"] = json!(now);
    ensure!(
        serde_json::to_vec(&next)?.len() < 2 * 1024 * 1024,
        "Snapshot too large"
    );
    all.insert(0, next);
    all.truncate(12);
    while serde_json::to_vec(&all)?.len() > 7 * 1024 * 1024 {
        all.pop();
    }
    let doc = json!({"schema":1,"snapshots":all});
    atomic_write(&profile.join(FILE), &serde_json::to_vec(&doc)?)?;
    Ok(summary(profile))
}
pub fn summary(profile: &Path) -> Value {
    let all = history(profile);
    let mut summaries = vec![];
    for (i, s) in all.iter().enumerate() {
        let diff = all.get(i + 1).map(|old| diff(old, s));
        let grants: Vec<_> = rows(s, "events")
            .flat_map(|r| rows(r, "effectIds"))
            .collect();
        summaries.push(
            json!({"updated":s["updated"],"warId":s["warId"],"layoutVersion":s["layoutVersion"],
            "effects":rows(s,"effects").count(),"planets":rows(s,"planets").count(),
            "links":rows(s,"licenseLinks").count(),"eventEffects":grants,"delta":diff}),
        );
    }
    let game = read_json(&profile.join("war-proxy/catalog.json")).unwrap_or_default();
    let status = read_json(&profile.join("war-proxy/atlas-events.json")).unwrap_or_default();
    json!({"history":summaries,"gameUpdated":game["updated"],"gameEffects":rows(&game,"effects").count(),
     "gameEventsUpdated":status["updated"],"gameEventEffects":rows(&status,"events").flat_map(|r|rows(r,"effectIds")).collect::<Vec<_>>()})
}
pub fn inspect(profile: &Path, time: &Value) -> Result<Value> {
    history(profile)
        .into_iter()
        .find(|v| {
            v["updated"] == *time
                || (v["updated"].as_f64().unwrap_or_default() - time.as_f64().unwrap_or_default())
                    .abs()
                    < 0.001
        })
        .context("历史已更新，请重新打开 / Snapshot no longer available")
}

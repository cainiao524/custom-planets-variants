use super::*;
use anyhow::Context;

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn region_and_galaxy_values_are_checked() {
        let example = json!({"settingsHash":2340207578u32,"regionSize":3,"maxHealth":500000,"damageMultiplier":1.0,"flags":1,"health":500});
        let planet = json!({"x":-0.3,"y":0.25,"regions":[example.clone()],"blocked":[1217]});
        assert!(world(&planet, 134).is_ok());
        assert!(world(&json!({"regions":[example.clone(),example.clone()]}), 134).is_err());
        let mut bad = example.clone();
        bad["health"] = json!(999999);
        assert!(world(&json!({"regions":[bad]}), 134).is_err());
        assert!(world(&json!({"waypoints":[134]}), 134).is_err());
        assert!(world(&json!({"new":true,"x":0,"y":0,"terrain":897386910}), 134).is_err());
        assert!(world(&json!({"new":true,"x":0,"y":0,"terrain":897386910}), 501).is_ok());
        for bad in [
            json!({"poll":0}),
            json!({"values":{"55":123456}}),
            json!({"blocked":[1],"effects":[1]}),
            json!({"dormant":1}),
        ] {
            assert!(galaxy(&bad).is_err());
        }
        let opts = json!({"poll":15,"dormant":true,"values":{"55":120}});
        assert_eq!(galaxy(&opts).unwrap(), opts);
        let doc = document(
            &json!([{"planet":134,"effects":[9001],"atlas":planet}]),
            &opts,
        );
        assert_eq!(
            crate::import_document(doc.clone()).unwrap()[0]["atlas"],
            planet
        );
        assert_eq!(doc["galaxy"], opts);
    }
    #[test]
    fn trials_and_extended_ids_share_the_same_slot() {
        assert_eq!(occupied_slots(&[json!(9001)], &[json!(125)]), 1);
        assert_eq!(
            occupied_slots(&[json!(1439), json!(9003)], &[json!(156)]),
            1
        );
        assert_eq!(
            occupied_slots(&[json!(1440), json!(9005)], &[json!(46), json!(155)]),
            2
        );
        assert_eq!(
            occupied_slots(&[json!(9001), json!(55)], &[json!(125), json!(20)]),
            3
        );
        assert_eq!(data()["extended"].as_array().unwrap().len(), 100);
        assert_eq!(data()["worlds"].as_object().unwrap().len(), 273);
        assert_eq!(data()["regions"].as_object().unwrap().len(), 368);
        assert_eq!(data()["templates"].as_object().unwrap().len(), 212);
        assert_eq!(data()["templates"]["3216000044"], json!([0, 1000000, 0, 1.5]));
    }
    #[test]
    fn buzzard_uses_only_the_selected_slots() {
        let extras: Vec<Value> = (9001..=9008).map(Value::from).collect();
        let types = json!([20, 46, 79, 109, 115, 125, 140, 156]);
        let trials = types.as_array().unwrap();
        assert_eq!(occupied_slots(&extras, &[]), 8);
        assert_eq!(occupied_slots(&[], trials), 8);
        assert_eq!(occupied_slots(&extras, trials), 8);
        assert_eq!(occupied_slots(&extras, &[json!(155)]), 9);
        let effects: Vec<_> = (1..=24).chain(9001..=9008).collect();
        assert!(galaxy(&json!({"effects":effects})).is_ok());
        assert!(crate::validate_targets(&json!([{"planet":64,"effects":effects}])).is_ok());
    }
}

// The core handles a single profile on its IPC thread. Replace the extra
// IDs on profile load and official sync, never from an imported user plan.
thread_local! {
    static OFFICIAL_REGIONS: std::cell::RefCell<std::collections::BTreeSet<u64>> =
        const { std::cell::RefCell::new(std::collections::BTreeSet::new()) };
}

pub fn set_region_snapshot(snapshot: &Value) {
    OFFICIAL_REGIONS.with(|ids| {
        *ids.borrow_mut() = snapshot["planetRegions"].as_array().into_iter().flatten()
            .chain(snapshot["regionHistory"].as_array().into_iter().flatten())
            .filter_map(|r| r["settingsHash"].as_u64())
            .filter(|h| (1..=u32::MAX as u64).contains(h))
            .collect();
    });
}

pub fn merge_public_regions(view: &mut Value, snapshot: &Value, use_worlds: bool) {
    let Some(rows) = snapshot["planetRegions"].as_array().filter(|rows| !rows.is_empty()) else {
        return;
    };
    if snapshot["warId"] != view["warId"]
        || snapshot["layoutVersion"].as_u64() < view["regionLayout"].as_u64()
    {
        return;
    }
    let mut active = std::collections::BTreeSet::new();
    let mut unsupported = std::collections::BTreeSet::new();
    if use_worlds {
        for p in snapshot["planets"].as_array().into_iter().flatten() {
            if let Some(id) = p["index"].as_u64() {
                view["worlds"][id.to_string()]["regions"] = json!([]);
            }
        }
    }
    let prior = snapshot["regionHistory"].as_array().into_iter().flatten();
    for (current, row) in prior.map(|r| (false, r)).chain(rows.iter().map(|r| (true, r))) {
        let (Some(id), Some(hash)) = (row["planetIndex"].as_u64(), row["settingsHash"].as_u64()) else {
            continue;
        };
        let key = hash.to_string();
        if current {
            active.insert(hash);
        }
        if view["regions"][&key].is_null() {
            let label = row["name"].as_str().map(str::to_owned).unwrap_or_else(|| format!("#{hash}"));
            view["regions"][&key] = json!([label, label, "Unknown"]);
        }
        if let Some(kind) = row["kind"].as_str() {
            view["regions"][&key][2] = json!(kind);
        }
        if row["unsupported"] == true {
            unsupported.insert(hash);
        } else {
            view["templates"][&key] = json!([
                row["regionSize"], row["maxHealth"], row["flags"], row["damageMultiplier"]
            ]);
        }
        if use_worlds && current {
            if let Some(dst) = view["worlds"][id.to_string()]["regions"].as_array_mut() {
                dst.push(json!({
                    "settingsHash":hash, "regionSize":row["regionSize"], "maxHealth":row["maxHealth"],
                    "flags":row["flags"], "damageMultiplier":row["damageMultiplier"]
                }));
            }
        }
    }
    view["unsupportedRegions"] = json!(unsupported);
    view["deployedRegions"] = json!(active);
    view["regionLayout"] = snapshot["layoutVersion"].clone();
}

pub fn data() -> &'static Value {
    static DATA: std::sync::LazyLock<Value> = std::sync::LazyLock::new(|| {
        serde_json::from_str(include_str!("../../assets/atlas.json")).expect("atlas data")
    });
    &DATA
}

fn range(row: &Value, key: &str, low: f64, high: f64, integer: bool) -> Result<()> {
    if let Some(v) = row.get(key) {
        ensure!(
            (!integer || v.is_i64()) && v.as_f64().is_some_and(|x| x >= low && x <= high),
            "星图数值无效 / Invalid atlas value: {key}"
        );
    }
    Ok(())
}
fn ids(row: &Value, key: &str, max: usize, low: i64, high: i64) -> Result<()> {
    if let Some(v) = row.get(key) {
        let items = v.as_array().context("Expected a list of IDs")?;
        let mut seen = std::collections::BTreeSet::new();
        ensure!(
            items.len() <= max
                && items.iter().all(|x| x
                    .as_i64()
                    .is_some_and(|n| (low..=high).contains(&n) && seen.insert(n))),
            "编号重复或超限 / Duplicate or invalid IDs: {key}"
        );
    }
    Ok(())
}
fn fields(v: &Value, keys: &[&str]) -> Result<()> {
    let o = v.as_object().context("Expected an atlas object")?;
    ensure!(
        o.keys().all(|k| keys.contains(&k.as_str())),
        "星图字段无效 / Unknown atlas field"
    );
    Ok(())
}

pub fn world(v: &Value, planet: i64) -> Result<()> {
    fields(
        v,
        &[
            "x",
            "y",
            "health",
            "regen",
            "maxHealth",
            "waypoints",
            "regions",
            "blocked",
            "new",
            "terrain",
            "syncBiome",
            "sector",
            "name",
            "dormant",
        ],
    )?;
    ids(v, "blocked", 64, 1, i32::MAX as i64)?;
    if let Some(flag) = v.get("syncBiome") {
        ensure!(flag.is_boolean() && v["new"] == true, "Invalid custom planet biome switch");
    }
    ids(v, "waypoints", 64, 0, 10000)?;
    ensure!(
        !v["waypoints"]
            .as_array()
            .is_some_and(|a| a.contains(&json!(planet))),
        "星球不能连接自身 / Self link"
    );
    ensure!(
        v.get("x").is_some() == v.get("y").is_some(),
        "需要完整坐标 / Missing coordinate"
    );
    for key in ["x", "y"] {
        range(v, key, -1., 1., false)?;
    }
    range(v, "health", 0., 2147483647., true)?;
    range(v, "maxHealth", 1., 2147483647., true)?;
    range(v, "sector", 0., 10000., true)?;
    range(v, "regen", -1000000., 1000000., false)?;
    if let Some(n) = v.get("name") {
        ensure!(
            n.as_str().is_some_and(|s| s.chars().count() <= 64),
            "Invalid label"
        );
    }
    if let Some(n) = v.get("dormant") {
        ensure!(n.is_boolean(), "Invalid dormant switch");
    }
    if let Some(n) = v.get("new") {
        ensure!(n.is_boolean(), "Invalid planet switch");
    }
    if v["new"] == true {
        ensure!(
            v.get("terrain").is_some()
                && v.get("x").is_some()
                && data()["worlds"].get(planet.to_string()).is_none(),
            "请用空闲编号、地形和坐标新建 / New planet requires unused ID, terrain and coordinates"
        );
    }
    if let Some(n) = v.get("terrain") {
        ensure!(
            data()["terrains"]
                .as_array()
                .unwrap()
                .iter()
                .any(|r| &r[0] == n),
            "地形未收录 / Unknown terrain"
        );
    }
    if let Some(list) = v.get("regions") {
        let rows = list.as_array().context("Invalid regions")?;
        ensure!(rows.len() <= 256, "分区索引超限 / Too many regions");
        let mut seen = std::collections::BTreeSet::new();
        for r in rows {
            fields(
                r,
                &[
                    "settingsHash",
                    "regionSize",
                    "maxHealth",
                    "flags",
                    "damageMultiplier",
                    "owner",
                    "health",
                    "regen",
                    "isAvailable",
                    "availabilityFactor",
                    "label",
                ],
            )?;
            let h = r["settingsHash"]
                .as_u64()
                .context("Missing region template")?;
            ensure!(
                seen.insert(h) && (data()["regions"].get(h.to_string()).is_some()
                    || OFFICIAL_REGIONS.with(|ids| ids.borrow().contains(&h))),
                "分区模板重复或未收录 / Duplicate or unknown region"
            );
            for key in ["regionSize", "maxHealth", "flags", "damageMultiplier"] {
                ensure!(r.get(key).is_some(), "Missing {key}");
            }
            range(r, "regionSize", 0., 3., true)?;
            range(r, "maxHealth", 1., 2147483647., true)?;
            range(r, "flags", 0., 255., true)?;
            range(r, "damageMultiplier", 0., 1000., false)?;
            range(r, "owner", 0., 4., true)?;
            range(r, "health", 0., r["maxHealth"].as_f64().unwrap(), true)?;
            range(r, "regen", -1000000., 1000000., false)?;
            range(r, "availabilityFactor", 0., 1., false)?;
            if let Some(a) = r.get("isAvailable") {
                ensure!(a.is_boolean(), "Invalid availability");
            }
            if let Some(n) = r.get("label") {
                ensure!(
                    n.as_str().is_some_and(|s| s.chars().count() <= 64),
                    "Invalid label"
                );
            }
        }
    }
    Ok(())
}

pub fn trial_catalog() -> &'static [Value] {
    static TABLE: std::sync::LazyLock<Value> = std::sync::LazyLock::new(|| {
        serde_json::from_str(include_str!("../../assets/stratagem_trials.json"))
            .expect("trial catalog")
    });
    TABLE["entries"].as_array().unwrap()
}

pub fn occupied_slots(effects: &[Value], trial: &[Value]) -> usize {
    let mut ids: std::collections::BTreeSet<u64> = trial.iter().filter_map(Value::as_u64).collect();
    let mut count = 0;
    for e in effects {
        if let Some(r) = trial_catalog().iter().find(|r| {
            (r["extendedId"].is_number() && &r["extendedId"] == e)
                || r["effectIds"]
                    .as_array()
                    .is_some_and(|list| list.contains(e))
        }) {
            ids.insert(r["stratagemTypeId"].as_u64().unwrap());
        } else {
            count += 1;
        }
    }
    for t in trial.iter().filter_map(Value::as_u64) {
        if let Some(row) = trial_catalog().iter().find(|r| r["stratagemTypeId"] == t) {
            // The game supplies Buzzard Rearm. Only an explicit #155 uses a CPV slot.
            if let Some(extra) = row["extraStratagemId"]
                .as_u64()
                .filter(|n| *n > 0 && *n != 155)
            {
                ids.insert(extra);
            }
        }
    }
    count + ids.len()
}

pub fn import_options(doc: &Value) -> Result<Value> {
    if let Some(v) = doc.get("galaxy") {
        return galaxy(v);
    }
    let mut opts = json!({});
    for (src, dst) in [
        ("global_effects", "effects"),
        ("disabled_global_effects", "blocked"),
        ("effect_value_overrides", "values"),
    ] {
        if let Some(data) = doc.get(src).filter(|d| !d.is_null()) {
            opts[dst] = data.clone();
        }
    }
    if let Some(auto) = doc["options"].get("openDormantPlanets") {
        opts["dormant"] = auto.clone();
        if let Some(r) = doc["options"].get("dormantRace") {
            opts["race"] = r.clone();
        }
    }
    galaxy(&opts)
}

pub fn resource_event(link: &Value) -> Result<()> {
    fields(link, &["eventType", "globalResourceId", "potentialBuildUp"])?;
    integer(&link["eventType"], 2, 3)?;
    integer(&link["globalResourceId"], 1, u32::MAX as i64)?;
    range(link, "potentialBuildUp", 0., i32::MAX as f64, false)
}

fn war_meters(v: &Value) -> Result<()> {
    if let Some(beat) = v.get("storyBeatId32") {
        ensure!(
            matches!(beat.as_i64(), Some(0 | 961985913 | 1569400648)),
            "剧情进度标题无效 / Invalid story beat"
        );
    }
    if let Some(value) = v.get("globalResources") {
        let rows = value.as_array().context("Expected global resources")?;
        let mut seen = std::collections::BTreeSet::new();
        ensure!(rows.len() <= 16, "全局资源最多 16 条 / Maximum 16 resources");
        for r in rows {
            fields(r, &["id32", "currentValue", "maxValue", "flags", "changePerSecond"])?;
            let id = integer(&r["id32"], 1, u32::MAX as i64)?;
            ensure!(seen.insert(id), "全局资源重复 / Duplicate resource #{id}");
            let cap = integer(&r["maxValue"], 1, i32::MAX as i64)?;
            integer(&r["currentValue"], 0, cap)?;
            integer(&r["flags"], 0, u32::MAX as i64)?;
            ensure!(r["changePerSecond"].is_number(), "Missing resource rate");
            range(r, "changePerSecond", -(i32::MAX as f64), i32::MAX as f64, false)?;
        }
    }
    Ok(())
}

pub fn galaxy(v: &Value) -> Result<Value> {
    fields(
        v,
        &[
            "effects",
            "blocked",
            "values",
            "poll",
            "dormant",
            "race",
            "stationOff",
            "autoPairs",
            "preRegister",
            "allowUnlisted",
            "storyBeatId32",
            "globalResources",
            "shipDecor",
            "earthFireworks",
        ],
    )?;
    war_meters(v)?;
    if let Some(mode) = v.get("shipDecor") {
        ensure!(
            matches!(mode.as_str(), Some("liberty_day" | "festival_of_reckoning" | "both" | "off")),
            "飞船装饰选项无效 / Invalid ship decoration mode"
        );
    }
    if let Some(toggle) = v.get("earthFireworks") {
        ensure!(toggle.is_boolean(), "超级地球烟火开关无效 / Invalid Super Earth fireworks option");
    }
    ids(v, "effects", 32, 1, i32::MAX as i64)?;
    ids(v, "blocked", 64, 1, i32::MAX as i64)?;
    if let Some(a) = v["effects"].as_array() {
        ensure!(
            !v["blocked"]
                .as_array()
                .is_some_and(|b| a.iter().any(|x| b.contains(x))),
            "全局添加与取消冲突 / Conflicting global effects"
        );
    }
    for key in [
        "dormant",
        "stationOff",
        "autoPairs",
        "preRegister",
        "allowUnlisted",
    ] {
        if let Some(x) = v.get(key) {
            ensure!(x.is_boolean(), "Invalid switch");
        }
    }
    if let Some(x) = v.get("poll") {
        ensure!(
            matches!(x.as_i64(), Some(15 | 30 | 60 | 300)),
            "Invalid interval"
        );
    }
    range(v, "race", 2., 4., true)?;
    if let Some(overrides) = v.get("values") {
        for (key, n) in overrides.as_object().context("Invalid values")? {
            let rule = &data()["values"][key];
            ensure!(
                n.as_i64()
                    .is_some_and(|x| rule[3].as_i64().is_some_and(|lo| x >= lo)
                        && rule[4].as_i64().is_some_and(|hi| x <= hi)),
                "词条数值无效 / Invalid numeric effect #{key}"
            );
        }
    }
    // The first ship-decor preview stored a separate fireworks switch.
    // Discard it on read so it cannot silently override planet effect #1330.
    let mut options = v.clone();
    if let Some(map) = options.as_object_mut() {
        map.remove("earthFireworks");
    }
    Ok(options)
}

pub fn document(rows: &Value, opts: &Value) -> Value {
    let mut doc = json!({"schema":2,"targets":rows});
    if opts.as_object().is_some_and(|v| !v.is_empty()) {
        doc["galaxy"] = opts.clone();
    }
    doc
}

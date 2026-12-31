use anyhow::{Result, bail, ensure};
use serde_json::{Value, json};
use std::{collections::BTreeSet, fs, io::Write, path::Path};

pub mod atlas;
pub mod effect_texts;
pub mod grant_archive;
mod grant_names;
pub mod official;
pub const CATALOG: &str = include_str!("../../assets/war_catalog.json");
const HOSTOPS_EFFECTS: &str = include_str!("../../assets/hostops_planet_effects.json");
pub const EFFECT_OVERRIDES: &str = include_str!("../../assets/effect_overrides.json");

/// Planet ids from the packaged catalog; seeds the proxy so dormant planets can
/// open before the game sends its own WarInfo response.
pub fn planet_fallback() -> Vec<Value> {
    serde_json::from_str::<Value>(CATALOG)
        .ok()
        .and_then(|document| document["planets"].as_array().cloned())
        .unwrap_or_default()
        .iter()
        .filter_map(|row| row["id"].as_i64().filter(|id| *id >= 0))
        .map(|id| json!(id))
        .collect()
}

/// Captured item id to progression category map, used to pick a catalog
/// template of the same kind when a warbond entry has no client row yet.
pub fn item_categories() -> Value {
    serde_json::from_str::<Value>(include_str!("../../assets/item_directory.json"))
        .ok()
        .and_then(|document| document["categories"].as_object().cloned())
        .map(Value::Object)
        .unwrap_or_else(|| json!({}))
}

/// Warbond entries captured from a real session; the proxy unions them with
/// whatever the running game reports so claiming works before the first capture.
pub fn warbond_fallback() -> Vec<Value> {
    serde_json::from_str::<Value>(include_str!("../../assets/warbond_fallback.json"))
        .ok()
        .and_then(|document| document["itemIds"].as_array().cloned())
        .unwrap_or_default()
}
pub const ADDON_SHA256: &str = env!("CPV_ADDON_SHA256");

// Only group keys are persisted. Resolve them against the embedded catalog,
// never against names, aliases or an imported plan's own definitions.
pub fn variant_definitions() -> &'static Value {
    static DEFINITIONS: std::sync::LazyLock<Value> =
        std::sync::LazyLock::new(|| {
            let groups: Value = serde_json::from_str(HOSTOPS_EFFECTS).unwrap();
            let catalog: Value = serde_json::from_str(CATALOG).unwrap();
            let effects = catalog["effects"].as_array().unwrap();
            let mut definitions = json!({});
            for group in groups["variantGroups"].as_array().unwrap() {
                let members: Vec<_> = group["effectIds"].as_array().unwrap().iter().map(|id| {
                let row = effects.iter().find(|e| &e["id"] == id).unwrap();
                json!({"id": id, "effectType": row["effectType"], "nameHash": row["nameHash"]})
            }).collect();
                definitions[group["key"].as_str().unwrap()] = json!(members);
            }
            definitions
        });
    &DEFINITIONS
}

// Older CPV saves used the icon alone for these group keys.
fn surge_pairs() -> &'static [(String, i64, i64)] {
    static PAIRS: std::sync::LazyLock<Vec<(String, i64, i64)>> =
        std::sync::LazyLock::new(|| {
            let catalog: Value = serde_json::from_str(HOSTOPS_EFFECTS).unwrap();
            catalog["variantGroups"].as_array().unwrap().iter().filter_map(|g| {
                let marker = g["legacyMarkerId"].as_i64()?;
                let modifier = g["effectIds"].as_array()?.iter()
                    .filter_map(Value::as_i64).find(|&id| id != marker)?;
                Some((g["key"].as_str()?.to_owned(), marker, modifier))
            }).collect()
        });
    &PAIRS
}

pub fn verified_addon(path: &Path) -> Result<Vec<u8>> {
    use sha2::{Digest, Sha256};
    ensure!(
        fs::metadata(path)?.len() <= 512 * 1024,
        "代理脚本过大 / Proxy script too large"
    );
    let bytes = fs::read(path)?;
    ensure!(
        format!("{:x}", Sha256::digest(&bytes)) == ADDON_SHA256,
        "代理资源与核心版本不匹配或已被改动 / Proxy resource does not match this core"
    );
    Ok(bytes)
}

pub fn integer(v: &Value, low: i64, high: i64) -> Result<i64> {
    let n = v
        .as_i64()
        .ok_or_else(|| anyhow::anyhow!("需要整数 / Integer required"))?;
    ensure!(
        (low..=high).contains(&n),
        "数值超出范围 / Value out of range"
    );
    Ok(n)
}

pub fn validate_targets(input: &Value) -> Result<Value> {
    let rows = input
        .as_array()
        .ok_or_else(|| anyhow::anyhow!("方案必须是列表 / Expected a plan list"))?;
    ensure!(rows.len() <= 64, "最多 64 颗星球 / Maximum 64 planets");
    let mut planets = BTreeSet::new();
    let mut output = Vec::new();
    for row in rows {
        ensure!(row.is_object(), "星球方案必须是对象 / Invalid planet plan");
        let planet = integer(&row["planet"], 0, 10000)?;
        ensure!(
            planets.insert(planet),
            "同一星球不能重复 / Duplicate planet"
        );
        let ids = row["effects"]
            .as_array()
            .ok_or_else(|| anyhow::anyhow!("缺少效果列表 / Missing effects"))?;
        let mut effects = Vec::new();
        for id in ids {
            let id = integer(id, 1, i32::MAX as i64)?;
            if !effects.contains(&id) {
                ensure!(
                    effects.len() < 32,
                    "每颗星球最多 32 个效果 / Maximum 32 effects per planet"
                );
                effects.push(id);
            }
        }
        let mut t = json!({"planet": planet, "effects": effects});
        // Dormant planets: the star map only draws a node when planetStatus
        // carries it, so a dormant target has to inject the node itself.
        let dormant = row.get("dormant").cloned().unwrap_or(json!(false));
        ensure!(dormant.is_boolean(), "Invalid dormant switch");
        if dormant == true {
            let position = row.get("position").ok_or_else(|| {
                anyhow::anyhow!("休眠星需要坐标 / Dormant planet needs a position")
            })?;
            for axis in ["x", "y"] {
                let value = position[axis]
                    .as_f64()
                    .ok_or_else(|| anyhow::anyhow!("坐标必须为数字 / Invalid position"))?;
                ensure!(
                    (-2.0..=2.0).contains(&value),
                    "坐标超出范围 / Position out of range"
                );
            }
            t["dormant"] = json!(true);
            t["position"] = json!({"x": position["x"], "y": position["y"]});
        }
        if let Some(world) = row.get("atlas") {
            atlas::world(world, planet)?;
            t["atlas"] = world.clone();
        }
        if let Some(mode) = row.get("effect_mode") {
            ensure!(
                matches!(mode.as_str(), Some("append" | "replace")),
                "词条保存方式无效 / Invalid effect mode"
            );
            t["effect_mode"] = mode.clone();
        }
        // Older exports may contain an exclusion list instead of a mode.
        if let Some(value) = row.get("exclude_effects") {
            let list = value.as_array().ok_or_else(|| {
                anyhow::anyhow!("原生词条排除列表无效 / Invalid native effect exclusions")
            })?;
            let mut excluded = BTreeSet::new();
            for id in list {
                let id = integer(id, 1, i32::MAX as i64)?;
                ensure!(
                    !effects.contains(&id),
                    "同一词条不能同时添加和排除 / Cannot add and exclude #{id}"
                );
                excluded.insert(id);
            }
            if !excluded.is_empty() {
                ensure!(
                    row.get("effect_mode").is_none(),
                    "不能混用旧版排除列表和词条保存方式 / Conflicting effect settings"
                );
                t["exclude_effects"] = json!(excluded);
            }
        }
        if let Some(explicit) = row.get("explicit_effects") {
            ensure!(
                explicit.is_boolean(),
                "词条选择模式必须是布尔值 / Invalid explicit effect selection"
            );
            t["explicit_effects"] = explicit.clone();
        }
        {
            let mut keys = row.get("variant_groups")
                .map(|v| v.as_array().cloned().ok_or_else(|| anyhow::anyhow!("Invalid variant groups")))
                .transpose()?.unwrap_or_default();
            ensure!(keys.len() <= 32, "变种组合无效 / Invalid variant groups");
            for (key, marker, modifier) in surge_pairs() {
                if !effects.contains(marker) {
                    continue;
                }
                let linked = keys.iter().any(|v| v == key.as_str());
                if linked && !effects.contains(modifier) {
                    // An explicitly excluded modifier or a full legacy plan must
                    // not invalidate every saved planet on startup.
                    if effects.len() >= 32 || t["exclude_effects"].as_array()
                        .is_some_and(|list| list.iter().any(|v| v.as_i64() == Some(*modifier))) {
                        keys.retain(|v| v != key.as_str());
                        continue;
                    }
                    effects.push(*modifier);
                    t["effects"] = json!(effects);
                } else if !linked && effects.contains(modifier)
                    && (row["explicit_effects"] == true || row.get("effect_mode").is_some() || !keys.is_empty()) {
                    keys.push(json!(key));
                }
            }
            let mut selected = Vec::new();
            for key in &keys {
                let members = key
                    .as_str()
                    .and_then(|k| variant_definitions()[k].as_array())
                    .ok_or_else(|| anyhow::anyhow!("未知变种组合 / Unknown variant group"))?;
                ensure!(
                    members
                        .iter()
                        .all(|m| effects.contains(&m["id"].as_i64().unwrap())),
                    "变种组合缺少成员 / Incomplete variant group"
                );
                if !selected.contains(key) {
                    selected.push(key.clone());
                }
            }
            if !selected.is_empty() {
                t["variant_groups"] = json!(selected);
                t["explicit_effects"] = json!(true);
            }
        }
        for (key, default) in [
            ("enabled", true),
            ("campaign", false),
            ("force_open", false),
            ("open_regions", false),
            ("initialize_regions", false),
        ] {
            let value = row.get(key).cloned().unwrap_or(json!(default));
            ensure!(
                value.is_boolean(),
                "开关必须为布尔值 / Invalid switch: {key}"
            );
            t[key] = value;
        }
        for (key, default, low, high) in [
            ("owner", 0, 0, 4),
            ("campaign_type", 0, 0, 4),
            ("campaign_race", 0, 0, 4),
            ("defense_source", -1, -1, 10000),
            ("defense_level", 20, 1, 1000),
            ("defense_hours", 48, 1, 168),
            ("defense_count", 38, 1, 1000),
            ("campaign_count", 20, 1, 1000),
        ] {
            let value = row.get(key).cloned().unwrap_or(json!(default));
            integer(&value, low, high)?;
            t[key] = value;
        }
        ensure!(
            !t["initialize_regions"].as_bool().unwrap()
                || ((t["campaign"] == true || t["force_open"] == true)
                    && t["campaign_race"].as_i64().unwrap() >= 2),
            "初始化分区需开启战役并选择敌人 / Select a campaign and enemy before initializing regions"
        );
        if let Some(link) = row.get("resource_event") {
            ensure!(
                (t["campaign"] == true || t["force_open"] == true) && t["campaign_type"] != 4,
                "资源事件需要非防守战役 / Select a non-defense campaign"
            );
            atlas::resource_event(link)?;
            t["resource_event"] = link.clone();
        }
        if t["campaign_type"] == 4 {
            ensure!(
                (t["campaign"] == true || t["force_open"] == true)
                    && t["owner"] == 1
                    && t["campaign_race"].as_i64().unwrap() >= 2,
                "防守需开启战役、超级地球归属与敌人 / Invalid defense campaign"
            );
            ensure!(
                t["defense_source"].as_i64().unwrap() >= 0 && t["defense_source"] != planet,
                "请选择另一颗进攻来源星球 / Select another source planet"
            );
        }
        output.push(t);
    }
    Ok(json!(output))
}

pub fn read_json(path: &Path) -> Result<Value> {
    ensure!(
        fs::metadata(path)?.len() <= 8 * 1024 * 1024,
        "配置文件过大 / Configuration too large"
    );
    Ok(serde_json::from_slice(&fs::read(path)?)?)
}

/// Write a complete sibling file, then atomically replace the destination.
/// No delete-before-rename window; a failed write preserves the old document.
pub fn atomic_write(path: &Path, data: &[u8]) -> Result<()> {
    fs::create_dir_all(
        path.parent()
            .ok_or_else(|| anyhow::anyhow!("Invalid path"))?,
    )?;
    let temp = path.with_extension(format!("cpv-{}.tmp", std::process::id()));
    let result = (|| -> Result<()> {
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&temp)?;
        file.write_all(data)?;
        file.sync_all()?;
        drop(file);
        #[cfg(windows)]
        {
            use std::os::windows::ffi::OsStrExt;
            unsafe extern "system" {
                fn MoveFileExW(from: *const u16, to: *const u16, flags: u32) -> i32;
            }
            let from: Vec<u16> = temp.as_os_str().encode_wide().chain(Some(0)).collect();
            let to: Vec<u16> = path.as_os_str().encode_wide().chain(Some(0)).collect();
            if unsafe { MoveFileExW(from.as_ptr(), to.as_ptr(), 1 | 8) } == 0 {
                return Err(std::io::Error::last_os_error().into());
            }
        }
        #[cfg(not(windows))]
        fs::rename(&temp, path)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temp);
    }
    result
}
pub fn write_json(path: &Path, data: &Value) -> Result<()> {
    atomic_write(path, &serde_json::to_vec_pretty(data)?)
}

pub fn import_document(value: Value) -> Result<Value> {
    if let Some(schema) = value.get("schema") {
        ensure!(schema == 2, "不支持的方案版本 / Unsupported schema");
    }
    let mut targets = value["targets"].clone();
    let rows = targets
        .as_array_mut()
        .ok_or_else(|| anyhow::anyhow!("缺少方案列表 / Missing targets"))?;
    for t in rows {
        ensure!(t.is_object(), "Invalid planet");
        if t.get("atlas").is_none() {
            let mut map = json!({});
            if let Some(ids) = t.get("disabled_native_effects").filter(|v| !v.is_null()) {
                map["blocked"] = ids.clone();
            }
            if t["dormant"] == true {
                map["dormant"] = json!(true);
                if let Some(pos) = t["position"].as_object() {
                    for k in ["x", "y"] {
                        if let Some(v) = pos.get(k) {
                            map[k] = v.clone();
                        }
                    }
                }
            }
            if map.as_object().is_some_and(|m| !m.is_empty()) {
                t["atlas"] = map;
            }
        }
        if t.get("effects").is_none() {
            t["effects"] = value["variants"][t["variant"].as_str().unwrap_or("")].clone();
        }
    }
    validate_targets(&targets)
}

/// Armory list for the UI: the packaged catalog plus every id the game itself
/// reported through the proxy, so new weapons and stratagems need no edit here.
pub fn armory_catalog(profile: &Path) -> Result<Value> {
    let mut catalog: Value =
        serde_json::from_str(include_str!("../../ui/assets/armory_catalog.json"))?;
    let Ok(live) = read_json(&profile.join("war-proxy/item-catalog.json")) else {
        return Ok(catalog);
    };
    let mut added = (0u32, 0u32);
    for (section, live_key) in [("weapons", "weapons"), ("stratagems", "stratagems")] {
        let Some(rows) = catalog[section].as_array_mut() else {
            continue;
        };
        let mut known: BTreeSet<i64> = rows.iter().filter_map(|row| row["id"].as_i64()).collect();
        let Some(ids) = live[live_key].as_array() else {
            continue;
        };
        for id in ids.iter().filter_map(Value::as_i64) {
            if id <= 0 || !known.insert(id) {
                continue;
            }
            let label = if section == "weapons" {
                "武器"
            } else {
                "战备"
            };
            rows.push(json!({
                "id": id,
                "kind": "primary",
                "code": "",
                "name": format!("{label} #{id}"),
                "zh": null,
                "live": true,
            }));
            if section == "weapons" {
                added.0 += 1;
            } else {
                added.1 += 1;
            }
        }
    }
    catalog["live_added"] = json!({"weapons": added.0, "stratagems": added.1});
    Ok(catalog)
}

// Older game caches contain only the two text IDs. Compare every additional
// field available in the selected source, never mix different snapshots.
fn same_effect(guide: &Value, live: &Value, definition: &Value) -> bool {
    if live["unreviewedParameters"] == true || guide["effectType"] != live["effectType"]
        || guide["nameHash"] != live["nameHash"]
    {
        return false;
    }
    for key in ["descriptionGamePlayShortHash", "descriptionGamePlayLongHash",
                "descriptionFluffHash", "flags", "gameplayEffectId32"] {
        if live.get(key).or_else(|| definition.get(key)).is_some_and(|v| *v != guide[key]) {
            return false;
        }
    }
    let types = live.get("identityTypes").or_else(|| definition.get("valueTypes"));
    let values = live.get("identityValues").or_else(|| definition.get("values"));
    if guide["effectType"] == 32 {
        // Only the first slot identifies a grant. The second is shown separately.
        return types.is_none_or(|v| v[0] == 4)
            && live.get("stratagemMixId").or_else(|| values.map(|v| &v[0]))
                .is_none_or(|v| *v == guide["mixId"]);
    }
    types.is_none_or(|v| *v == guide["valueTypes"])
        && values.is_none_or(|v| *v == guide["values"])
}

// A fallback for newly observed text. Never display game formatting or
// substitute a number when we cannot identify the unit or the item.
fn plain_effect_text(raw: &str) -> Option<String> {
    let text = raw.replace("<i=1>", "").replace("</i>", "");
    let text = text.trim();
    (!text.is_empty() && !text.contains(['<', '>'])
        && !text.as_bytes().windows(2).any(|w| w[0] == b'#' && w[1].is_ascii_alphabetic()))
        .then(|| text.to_string())
}

pub fn catalog(profile: &Path) -> Result<Value> {
    let mut meta: Value = serde_json::from_str(CATALOG)?;
    let hostops: Value = serde_json::from_str(HOSTOPS_EFFECTS)?;
    for row in meta["effects"].as_array_mut().unwrap() {
        let Some(fields) = hostops["effectMetadata"][row["id"].to_string()].as_object() else {
            continue;
        };
        for (key, value) in fields {
            if key == "aliases" {
                let mut aliases = row[key].as_array().cloned().unwrap_or_default();
                for alias in value.as_array().unwrap() {
                    if !aliases.contains(alias) {
                        aliases.push(alias.clone());
                    }
                }
                row[key] = json!(aliases);
            } else if row.get(key).is_none() {
                row[key] = value.clone();
            }
        }
    }
    let public = official::current(profile).unwrap_or_default();
    let game = read_json(&profile.join("war-proxy/catalog.json")).unwrap_or_default();
    let use_public = official::prefer(&public, &game);
    let grants = grant_names::GrantNames::new(&mut meta, profile, use_public.then_some(&public));
    let mut reference_effects = Vec::new();
    {
        let live = if use_public { &public } else { &game };
        let definitions: std::collections::BTreeMap<_, _> = live["definitions"]
            .as_array().into_iter().flatten()
            .filter_map(|d| Some((d["id"].as_i64()?, d))).collect();
        if let Some(rows) = live["effects"].as_array().filter(|rows| !rows.is_empty()) {
            let mut merged = Vec::new();
            let mut seen = BTreeSet::new();
            for row in rows {
                let Some(id) = row["id"].as_i64().filter(|id| *id > 0) else {
                    continue;
                };
                if !seen.insert(id) {
                    bail!("在线目录含重复 ID / Duplicate live effect ID");
                }
                let definition = definitions.get(&id).copied().unwrap_or(&Value::Null);
                let cached = meta["effects"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .find(|e| e["id"] == id);
                let matched = cached.filter(|e| same_effect(e, row, definition));
                let mut e = matched.cloned().unwrap_or(json!({"id":id,"name":format!("未确认效果 #{id}"),"englishName":format!("Unresolved effect #{id}"),"experimental":true,"groupKey":"unknown","groupLabel":"未解效果"}));
                for (key, value) in row
                    .as_object()
                    .ok_or_else(|| anyhow::anyhow!("Invalid live row"))?
                {
                    e[key] = value.clone();
                }
                // Do not reuse a stale translation when an ID changes meaning.
                if matched.is_none() {
                    if cached.is_some() {
                        e["identityChanged"] = json!(true);
                    }
                    e["experimental"] = json!(true);
                    let (key, label) = match row["effectType"].as_i64() {
                        Some(71) => ("enemies", "敌情与变种"),
                        Some(40) => ("tags", "配套星图词条"),
                        Some(32) => ("stratagems", "临时配发战备"),
                        Some(36) => ("equipment", "临时装备"),
                        Some(94) => ("variants", "实验性战备变体"),
                        Some(87 | 88 | 89) => ("tactical", "空间站与战术行动"),
                        Some(25 | 56 | 61 | 63) => ("supplies", "弹药与补给"),
                        Some(54 | 55) => ("intel", "情报与侦察"),
                        Some(1 | 21 | 47 | 48 | 49 | 51) => ("combat", "作战增减益"),
                        _ => ("unknown", "未解效果"),
                    };
                    e["groupKey"] = json!(key);
                    e["groupLabel"] = json!(label);
                    if let Some(hash) = row["nameHash"].as_i64() {
                        if let Some(name) = meta["strings"][(hash as u32).to_string()].as_str() {
                            e["name"] = json!(name);
                            e["translation_source"] = json!("游戏文本");
                        }
                    }
                }
                if matched.is_some() && row["effectType"] == 32 {
                    if let Some(param) = row.get("grantParameter").or_else(|| definition["values"].get(1)) {
                        e["values"][1] = param.clone();
                    }
                    if let Some(types) = row.get("identityTypes").or_else(|| definition.get("valueTypes")) {
                        e["valueTypes"] = types.clone();
                    }
                }
                if cached.is_none() && row["effectType"] != 32
                    && let Some(hash) = row["descriptionGamePlayShortHash"].as_i64()
                    && let Some(text) = meta["strings"][(hash as u32).to_string()].as_str()
                    && let Some(description) = plain_effect_text(text)
                {
                    e["description"] = json!(description);
                }
                if matched.is_none() && row["effectType"] == 32 {
                    grants.resolve(&mut e);
                }
                if use_public {
                    e["publicSnapshot"] = json!(true);
                }
                e["cached"] = json!(false);
                merged.push(e);
            }
            if !merged.is_empty() {
                reference_effects.extend(meta["effects"].as_array().unwrap().iter().filter_map(
                    |e| {
                        if seen.contains(&e["id"].as_i64().unwrap()) {
                            return None;
                        }
                        let mut e = e.clone();
                        e["catalogMissing"] = json!(true);
                        Some(e)
                    },
                ));
                meta["effects"] = json!(merged);
            }
        }
    }
    // Community records are searchable references, never authoritative definitions.
    let listed = meta["effects"].as_array().unwrap();
    for id in [1184, 1185] {
        if listed.iter().any(|row| row["id"] == id) {
            continue;
        }
        let mut row = hostops["effectMetadata"][id.to_string()].clone();
        row["id"] = json!(id);
        row["experimental"] = json!(true);
        row["catalogMissing"] = json!(true);
        row["communityReference"] = json!(true);
        reference_effects.push(row);
    }
    let extras: Value = serde_json::from_str(EFFECT_OVERRIDES)?;
    let mut documented = Vec::new();
    for (key, patch) in extras.as_object().unwrap() {
        let id = key.parse::<i64>()?;
        if let Some(row) = meta["effects"]
            .as_array_mut()
            .unwrap()
            .iter_mut()
            .find(|r| r["id"] == id)
        {
            if row["identityChanged"] == true || row["effectType"] == 32 {
                continue;
            }
            for field in ["description", "englishDescription"] {
                if row.get(field).is_none() && let Some(value) = patch.get(field) {
                    row[field] = value.clone();
                }
            }
        } else if !reference_effects.iter().any(|r| r["id"] == id) {
            let mut row = patch.clone();
            row["id"] = json!(id);
            row["catalogMissing"] = json!(true);
            row["experimental"] = json!(true);
            documented.push(row);
        }
    }
    // Offline hints never replace an observed list, including an empty one.
    let snapshot: Value = serde_json::from_str(include_str!("../../assets/native_effects.json"))?;
    for planet in meta["planets"].as_array_mut().unwrap() {
        if let Some(ids) = snapshot["byPlanet"].get(planet["id"].to_string()) {
            planet["snapshotEffects"] = ids.clone();
            planet["snapshotDate"] = snapshot["captured"].clone();
        }
    }
    for path in ["planet-catalog.json", "war-proxy/planets.json"] {
        let local = read_json(&profile.join(path)).unwrap_or_default();
        let use_public_planets =
            path == "war-proxy/planets.json" && official::prefer(&public, &local);
        let live = if use_public_planets { &public } else { &local };
        let Some(rows) = live["planets"].as_array() else {
            continue;
        };
        for row in rows {
            let Some(id) = row["index"].as_i64().filter(|n| (0..=10000).contains(n)) else {
                continue;
            };
            let name = row["nameHash"]
                .as_i64()
                .filter(|&n| n != 0)
                .and_then(|hash| meta["strings"][(hash as u32).to_string()].as_str())
                .map(str::to_owned);
            let planets = meta["planets"].as_array_mut().unwrap();
            let position = match planets.iter().position(|p| p["id"] == id) {
                Some(position) => position,
                None => {
                    planets.push(json!({"id":id,"name":name.unwrap_or_else(|| format!("星球 #{id}")),"englishName":format!("Planet #{id}")}));
                    planets.len() - 1
                }
            };
            for key in ["owner", "players"] {
                if let Some(value) = row.get(key) {
                    planets[position][key] = value.clone();
                }
            }
            if path == "war-proxy/planets.json" {
                if let Some(ids) = row["originalEffects"].as_array() {
                    if use_public_planets {
                        planets[position]["publicUpdated"] = public["updated"].clone();
                    }
                    planets[position]["originalEffects"] = json!(
                        ids.iter()
                            .filter_map(Value::as_i64)
                            .filter(|id| *id > 0)
                            .collect::<BTreeSet<_>>()
                    );
                }
            }
        }
    }
    let active = if use_public { &public } else { &game };
    let text_sync = effect_texts::apply(profile, &mut meta["effects"], active);
    // Large game string dictionary stays inside the core; UI only receives display records.
    Ok(json!({
        "effectTexts":text_sync,
        "effects":meta["effects"],"referenceEffects":reference_effects,"documented":documented,
        "publicSource":use_public,"variantGroups":hostops["variantGroups"],
        "planets":meta["planets"],"revision":meta["catalog_revision"]
    }))
}

pub fn save_planet_catalog(profile: &Path, document: &Value) -> Result<()> {
    let war_id = integer(&document["warId"], 1, i64::from(u32::MAX))?;
    let rows = document["planets"]
        .as_array()
        .filter(|rows| !rows.is_empty() && rows.len() <= 10001)
        .ok_or_else(|| anyhow::anyhow!("无效的星球目录 / Invalid planet catalog"))?;
    let mut seen = BTreeSet::new();
    let mut planets = Vec::with_capacity(rows.len());
    for row in rows {
        let index = integer(&row["index"], 0, 10000)?;
        ensure!(seen.insert(index), "星球编号重复 / Duplicate planet ID");
        let hash = row["nameHash"]
            .as_i64()
            .filter(|n| (i64::from(i32::MIN)..=i64::from(u32::MAX)).contains(n));
        planets.push(json!({"index": index, "nameHash": hash}));
    }
    write_json(
        &profile.join("planet-catalog.json"),
        &json!({"warId": war_id, "planets": planets}),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn story_meters_and_links_survive_plan_validation() {
        let meter = json!({"id32":194773219,"currentValue":20,"maxValue":99,
                           "flags":0,"changePerSecond":-0.25});
        for beat in [0, 961985913, 1569400648] {
            let galaxy = json!({"storyBeatId32":beat,"globalResources":[meter]});
            assert_eq!(
                atlas::import_options(&json!({"galaxy":galaxy})).unwrap(),
                galaxy
            );
        }
        assert!(atlas::galaxy(&json!({"storyBeatId32":1})).is_err());
        assert!(atlas::galaxy(&json!({"globalResources":[meter, meter]})).is_err());
        let link = json!({"eventType":2,"globalResourceId":194773219,"potentialBuildUp":12});
        let mut planets = json!([{"planet":97,"effects":[],"campaign":true,
                                  "campaign_type":2,"resource_event":link}]);
        let validated = validate_targets(&planets).unwrap();
        assert_eq!(validated[0]["resource_event"], link);
        planets[0]["campaign"] = json!(false);
        assert!(validate_targets(&planets).is_err());
        planets[0]["force_open"] = json!(true);
        assert!(validate_targets(&planets).is_ok());
        planets[0]["resource_event"]["eventType"] = json!(1);
        assert!(validate_targets(&planets).is_err());
    }

    #[test]
    fn proxy_resource_is_verified_before_loading() {
        let original = Path::new(env!("CARGO_MANIFEST_DIR")).join("../proxy/war_status_addon.py");
        let mut bytes = verified_addon(&original).unwrap();
        bytes.extend_from_slice(b"\n# changed\n");
        let path = std::env::temp_dir().join(format!("cpv-addon-check-{}.py", std::process::id()));
        fs::write(&path, bytes).unwrap();
        assert!(verified_addon(&path).is_err());
        fs::remove_file(path).unwrap();
    }
    #[test]
    fn effect_overrides_cover_new_terms() {
        let table: Value = serde_json::from_str(EFFECT_OVERRIDES).unwrap();
        assert_eq!(table["1435"]["name"], json!("机器人网络中队"));
        assert!(
            table["1436"]["name"]
                .as_str()
                .is_some_and(|name| !name.is_empty())
        );
    }

    #[test]
    fn normalize_and_reject() {
        let t = validate_targets(&json!([{"planet":1,"effects":[1346,1346,1431]}])).unwrap();
        assert_eq!(t[0]["effects"], json!([1346, 1431]));
        assert_eq!(t[0]["defense_hours"], 48);
        assert_eq!(t[0]["campaign_count"], 20);
        let old =
            validate_targets(&json!([{"planet":1,"effects":[1129,1143],"max_temp_stratagems":1}]))
                .unwrap();
        assert_eq!(old[0]["effects"], json!([1129, 1143]));
        assert!(old[0].get("max_temp_stratagems").is_none());
        for bad in [
            json!([{"planet":1.5,"effects":[]}]),
            json!([{"planet":1,"effects":[true]}]),
            json!([{"planet":1,"effects":[],"enabled":1}]),
            json!([{"planet":1,"effects":[],"initialize_regions":true}]),
            json!([{"planet":1,"effects":[]},{"planet":1,"effects":[]}]),
            json!([{"planet":1,"effects":[],"campaign_count":0}]),
        ] {
            assert!(validate_targets(&bad).is_err());
        }
    }
    #[test]
    fn defense_constraints() {
        assert!(validate_targets(&json!([{"planet":1,"effects":[],"campaign_type":4}])).is_err());
        assert!(validate_targets(&json!([{"planet":1,"effects":[],"campaign":true,"owner":1,"campaign_race":3,"campaign_type":4,"defense_source":2}])).is_ok());
    }
    #[test]
    fn legacy_import() {
        assert!(
            import_document(
                json!({"targets":[{"planet":3,"variant":"a"}],"variants":{"a":[1346]}})
            )
            .is_ok()
        );
    }
    #[test]
    fn effect_modes_round_trip_independently_and_legacy_plans_remain_compatible() {
        let input = json!({"schema":2,"targets":[
            {"planet":7,"effects":[42,42],"effect_mode":"append"},
            {"planet":16,"effects":[],"effect_mode":"replace"},
            {"planet":64,"effects":[44]}
        ]});
        let saved = import_document(input).unwrap();
        assert_eq!(saved[0]["effects"], json!([42]));
        assert_eq!(saved[0]["effect_mode"], "append");
        assert_eq!(saved[1]["effect_mode"], "replace");
        assert!(saved[2].get("effect_mode").is_none());
        assert_eq!(
            import_document(json!({"schema":2,"targets":saved})).unwrap(),
            saved
        );
        for invalid in [json!(null), json!(true), json!("overwrite"), json!(1)] {
            assert!(
                validate_targets(&json!([{
                    "planet":7,"effects":[],"effect_mode":invalid
                }]))
                .is_err()
            );
        }
        assert!(
            validate_targets(&json!([{
                "planet":7,"effects":[],"effect_mode":"append","exclude_effects":[123]
            }]))
            .is_err()
        );
    }
    #[test]
    fn native_effect_exclusions_are_separate_from_added_effects() {
        let saved = import_document(json!({"schema":2,"targets":[{
            "planet":127,"effects":[1386],"exclude_effects":[1241,1241],"enabled":false
        }]}))
        .unwrap();
        assert_eq!(saved[0]["exclude_effects"], json!([1241]));
        assert_eq!(saved[0]["enabled"], false);
        assert_eq!(validate_targets(&saved).unwrap(), saved);
        for invalid in [
            json!(true),
            json!([false]),
            json!([0]),
            json!([1386]),
            json!([2147483648_i64]),
        ] {
            assert!(
                validate_targets(&json!([{
                    "planet":127,"effects":[1386],"exclude_effects":invalid
                }]))
                .is_err()
            );
        }
    }
    #[test]
    fn manual_effect_ids_survive_import_and_validation() {
        let imported = import_document(json!({
            "schema": 2,
            "targets": [{"planet": 182, "effects": [1431, 987654, i32::MAX, 987654]}],
        }))
        .unwrap();
        assert_eq!(imported[0]["effects"], json!([1431, 987654, i32::MAX]));
        let exported = json!({"schema": 2, "targets": imported});
        assert_eq!(
            import_document(exported.clone()).unwrap(),
            exported["targets"]
        );
        for invalid in [0, i64::from(i32::MAX) + 1] {
            assert!(
                validate_targets(&json!([{"planet": 182, "effects": [1431, invalid]}])).is_err()
            );
        }
        let too_many: Vec<_> = (1..=33).collect();
        assert!(validate_targets(&json!([{"planet": 182, "effects": too_many}])).is_err());
    }
    #[test]
    fn surge_groups_upgrade_old_keys_and_recognize_saved_pairs_without_forcing_single_ids() {
        for (modifier, marker) in [(1354,1355), (1356,1357), (1358,1359)] {
            let key = format!("variant-{marker}");
            let members = &variant_definitions()[&key];
            assert_eq!(members[0]["id"],modifier);
            assert_eq!(members[0]["effectType"],72);
            assert_eq!(members[1]["id"],marker);
            assert_eq!(members[1]["effectType"],71);
            let old = json!([{"planet":156,"effects":[marker],"variant_groups":[key]}]);
            let next = validate_targets(&old).unwrap();
            assert_eq!(next[0]["effects"],json!([marker,modifier]));
            assert_eq!(next[0]["variant_groups"],json!([key]));
            assert_eq!(validate_targets(&next).unwrap(),next);
            let both = json!([{"planet":245,"effects":[modifier,marker,marker],"effect_mode":"append"}]);
            assert_eq!(validate_targets(&both).unwrap()[0]["variant_groups"],json!([key]));
            for one in [modifier,marker] {
                let single = validate_targets(&json!([{"planet":245,"effects":[one],"effect_mode":"append"}])).unwrap();
                assert_eq!(single[0]["effects"],json!([one]));
                assert!(single[0].get("variant_groups").is_none());
            }
            let blocked = validate_targets(&json!([{"planet":245,"effects":[marker],
                "variant_groups":[key],"exclude_effects":[modifier]}])).unwrap();
            assert_eq!(blocked[0]["effects"],json!([marker]));
            assert!(blocked[0].get("variant_groups").is_none());
            let mut full: Vec<i32> = (1..=31).collect();
            full.push(marker);
            let kept=validate_targets(&json!([{"planet":156,"effects":full,"variant_groups":[key]}])).unwrap();
            assert_eq!(kept[0]["effects"],json!(full));
            assert!(kept[0].get("variant_groups").is_none());
        }
    }
    #[test]
    fn complete_catalog() {
        let v: Value = serde_json::from_str(CATALOG).unwrap();
        assert_eq!(v["effects"].as_array().unwrap().len(), 322);
        assert!(v["planets"].as_array().unwrap().len() >= 273);
        for row in v["effects"].as_array().unwrap() {
            assert!(row["groupKey"].is_string());
            assert!(row["englishName"].is_string());
        }
    }
    #[test]
    fn hostops_catalog_groups_reference_verified_ids_without_granting_definitions() {
        let root = std::env::temp_dir().join(format!("cpv-hostops-catalog-{}", std::process::id()));
        let cached = catalog(&root).unwrap();
        let effects = cached["effects"].as_array().unwrap();
        let groups = cached["variantGroups"].as_array().unwrap();
        assert_eq!(effects.len(), 322);
        assert_eq!(groups.len(), 19);
        assert_eq!(
            groups
                .iter()
                .filter(|g| g["basis"] == "hostops-menu")
                .count(),
            18
        );
        assert!(groups.iter().all(|g| {
            let ids = g["effectIds"].as_array().unwrap();
            !ids.is_empty() && ids.iter().all(|id| effects.iter().any(|e| &e["id"] == id))
        }));
        for (key, ids) in [
            ("variant-1244", json!([1244, 1386])),
            ("variant-1433", json!([1433, 1434])),
            ("variant-1413", json!([1413])),
            ("variant-1435", json!([1435, 1436])),
        ] {
            assert_eq!(
                groups.iter().find(|g| g["key"] == key).unwrap()["effectIds"],
                ids
            );
        }
        assert_eq!(cached["referenceEffects"][0]["id"], 1184);
        assert_eq!(cached["referenceEffects"][1]["id"], 1185);
        for row in cached["referenceEffects"].as_array().unwrap() {
            assert_eq!(row["catalogMissing"], true);
            assert!(row.get("effectType").is_none());
        }
    }
    #[test]
    fn explicit_effect_selection_round_trips_and_legacy_plans_stay_legacy() {
        let targets = json!([
            {"planet": 182, "effects": [1413, 1413], "explicit_effects": true},
            {"planet": 183, "effects": [1414]},
        ]);
        let imported = import_document(json!({"schema": 2, "targets": targets})).unwrap();
        assert_eq!(imported[0]["explicit_effects"], true);
        assert_eq!(imported[0]["effects"], json!([1413]));
        assert!(imported[1].get("explicit_effects").is_none());
        assert!(
            validate_targets(&json!([
                {"planet": 182, "effects": [1413], "explicit_effects": 1}
            ]))
            .is_err()
        );
    }
    #[test]
    fn void_label_survives_live_refresh_and_rejects_reused_id() {
        let root = std::env::temp_dir().join(format!("cpv-void-label-{}", std::process::id()));
        let path = root.join("war-proxy/catalog.json");
        let offline = catalog(&root).unwrap();
        let row = offline["effects"]
            .as_array()
            .unwrap()
            .iter()
            .find(|r| r["id"] == 1406)
            .unwrap();
        assert_eq!(row["name"], "寂域内部星球");
        write_json(
            &path,
            &json!({"effects":[{"id":1406,"effectType":97,"nameHash":780726415,
                "descriptionGamePlayShortHash":3444916231u32}]}),
        )
        .unwrap();
        let live = catalog(&root).unwrap();
        assert_eq!(live["effects"][0]["name"], "寂域内部星球");
        assert_eq!(live["effects"][0]["groupKey"], "world");
        for (identity, desc) in [(1, 3444916231u32), (1650892739, 1u32)] {
            write_json(
                &path,
                &json!({"effects":[{"id":1406,"effectType":97,
                "nameHash":780726415, "descriptionGamePlayShortHash":desc,
                "identityValues":[identity,0]}]}),
            )
            .unwrap();
            assert_ne!(
                catalog(&root).unwrap()["effects"][0]["name"],
                "寂域内部星球"
            );
        }
        write_json(
            &path,
            &json!({"effects":[{"id":1406,"effectType":97,"nameHash":1}]}),
        )
        .unwrap();
        assert_ne!(
            catalog(&root).unwrap()["effects"][0]["name"],
            "寂域内部星球"
        );
        fs::remove_file(path).unwrap();
        fs::remove_dir(root.join("war-proxy")).unwrap();
        fs::remove_dir(root).unwrap();
    }
    #[test]
    fn trial_effects_use_item_identity_even_with_a_shared_title() {
        let root = std::env::temp_dir().join(format!("cpv-trial-label-{}", std::process::id()));
        let path = root.join("war-proxy/catalog.json");
        let mut rows = json!([
            {"id":1437,"effectType":32,"nameHash":1181673243,"descriptionGamePlayShortHash":2151089975u32,"stratagemMixId":1427614189},
            {"id":1438,"effectType":32,"nameHash":1181673243},
            {"id":50001,"effectType":32,"nameHash":1181673243,"stratagemMixId":4252990341u32},
            {"id":50002,"effectType":32,"nameHash":1181673243,"stratagemMixId":1},
        ]);
        write_json(&path, &json!({"effects":rows})).unwrap();
        let live = catalog(&root).unwrap();
        let effects = &live["effects"];
        assert_eq!(
            effects[0]["englishName"],
            "Temporary stratagem: Eagle Napalm Airstrike"
        );
        assert_eq!(effects[1]["englishName"], "Temporary stratagem: Hot Dog");
        assert_eq!(effects[2]["englishName"], effects[1]["englishName"]);
        assert_ne!(effects[3]["englishName"], effects[1]["englishName"]);
        rows[0]["stratagemMixId"] = json!(4252990341u32);
        write_json(&path, &json!({"effects":rows})).unwrap();
        let changed = catalog(&root).unwrap();
        assert_eq!(changed["effects"][0]["identityChanged"], true);
        assert_eq!(
            changed["effects"][0]["englishName"],
            effects[1]["englishName"]
        );
        fs::remove_file(path).unwrap();
        fs::remove_dir(root.join("war-proxy")).unwrap();
        fs::remove_dir(root).unwrap();
    }
    #[test]
    fn future_grants_match_mix_then_unambiguous_live_item_without_copying_parameters() {
        let root = std::env::temp_dir().join(format!("cpv-grant-names-{}", std::process::id()));
        let proxy = root.join("war-proxy");
        let path = proxy.join("catalog.json");
        let items = proxy.join("item-catalog.json");
        let live = json!({"effects":[
            {"id":50101,"effectType":32,"stratagemMixId":201738752},
            {"id":50102,"effectType":32,"stratagemMixId":1595311067},
            {"id":50103,"effectType":32,"stratagemMixId":4000000123u32},
            {"id":50104,"effectType":71,"stratagemMixId":2381989410u32},
            {"id":1127,"effectType":32,"nameHash":464704550,"stratagemMixId":376245393},
            {"id":50105,"effectType":32,"stratagemMixId":2381989410u32}
        ]});
        write_json(&path, &live).unwrap();
        let catalog1 = catalog(&root).unwrap();
        let effects = &catalog1["effects"];
        assert!(effects[0]["name"].as_str().unwrap().contains("许可证引用"));
        assert_eq!(effects[1]["translation_source"], "战备 MixID");
        assert_eq!(effects[2]["mixId"], 4000000123u32);
        assert!(effects[2]["name"].as_str().unwrap().contains("待识别"));
        assert!(effects[3].get("autoNamed").is_none());
        assert_eq!(effects[4]["name"], "临时配发：轨道彩纸秀");
        assert_eq!(effects[4]["identityChanged"], true);
        assert_eq!(effects[5]["name"], "临时配发：飞鹰掠过");
        assert!(
            effects[5]["aliases"]
                .as_array()
                .unwrap()
                .contains(&json!("0x8DFA4622"))
        );
        assert!(effects[5].get("values").is_none());
        assert_eq!(effects[5]["id"], 50105);
        write_json(&items, &json!({"trialItems":[[71548051,4000000123u32]]})).unwrap();
        let late = catalog(&root).unwrap();
        let resolved = &late["effects"][2];
        assert_eq!(resolved["name"], "临时配发：飞鹰掠过");
        assert_eq!(resolved["autoNamed"], true);
        assert_eq!(resolved["mixId"], 4000000123u32);
        write_json(
            &items,
            &json!({"trialItems":[[71548051,4000000123u32],[1,4000000123u32]]}),
        )
        .unwrap();
        assert!(
            catalog(&root).unwrap()["effects"][2]
                .get("autoNamed")
                .is_none()
        );
        fs::remove_file(items).unwrap();
        fs::remove_file(path).unwrap();
        fs::remove_dir(proxy).unwrap();
        fs::remove_dir(root).unwrap();
    }
    #[test]
    fn live_catalog_drops_stale_ids_and_does_not_reuse_changed_names() {
        let root = std::env::temp_dir().join(format!("cpv-live-catalog-{}", std::process::id()));
        fs::create_dir_all(root.join("war-proxy")).unwrap();
        let path = root.join("war-proxy/catalog.json");
        let planets = root.join("war-proxy/planets.json");
        write_json(
            &planets,
            &json!({"planets":[{"index":64, "originalEffects":[1386, 1244, 1386]},
                               {"index":127,"originalEffects":[]}]}),
        )
        .unwrap();
        write_json(
            &path,
            &json!({"effects":[{"id":1431,"effectType":94,"nameHash":0}]}),
        )
        .unwrap();
        let live = catalog(&root).unwrap();
        assert_eq!(live["effects"].as_array().unwrap().len(), 1);
        assert!(
            live["referenceEffects"]
                .as_array()
                .unwrap()
                .iter()
                .any(|e| e["id"] == 1430 && e["catalogMissing"] == true)
        );
        assert!(
            !live["referenceEffects"]
                .as_array()
                .unwrap()
                .iter()
                .any(|e| e["id"] == 1431)
        );
        assert_eq!(live["effects"][0]["groupKey"], "variants");
        assert_eq!(live["effects"][0]["identityChanged"], true);
        let planet = live["planets"]
            .as_array()
            .unwrap()
            .iter()
            .find(|p| p["id"] == 64)
            .unwrap();
        assert_eq!(planet["originalEffects"], json!([1244, 1386]));
        let angel = live["planets"]
            .as_array()
            .unwrap()
            .iter()
            .find(|p| p["id"] == 127)
            .unwrap();
        assert_eq!(angel["originalEffects"], json!([]));
        assert_eq!(angel["snapshotEffects"], json!([1241]));
        assert_eq!(angel["snapshotDate"], "2026-12-23");
        fs::remove_file(planets).unwrap();
        assert_eq!(live["effects"][0]["experimental"], true);
        assert_ne!(live["effects"][0]["name"], "强酸变种（暂译）");
        write_json(
            &path,
            &json!({"effects":[
                {"id":1435,"effectType":40,"nameHash":423198774},
                {"id":1436,"effectType":71,"nameHash":2_799_113_685u32},
                {"id":1432,"effectType":71,"nameHash":0}
            ]}),
        )
        .unwrap();
        let live = catalog(&root).unwrap();
        assert_eq!(live["effects"][0]["groupKey"], "tags");
        assert_eq!(live["effects"][1]["native"], "bots_armadas");
        assert_eq!(live["effects"][1]["englishName"], "Botnet Squadron");
        assert_eq!(live["effects"][2]["name"], "未确认效果 #1432");
        assert!(live["effects"][2].get("native").is_none());
        write_json(&path, &json!({"effects":[{"id":1},{"id":1}]})).unwrap();
        assert!(catalog(&root).is_err());
        fs::remove_file(path).unwrap();
        fs::remove_dir(root.join("war-proxy")).unwrap();
        fs::remove_dir(root).unwrap();
    }
    #[test]
    fn atomic_replace_and_backup_data() {
        let root = std::env::temp_dir().join(format!("cpv-test-{}", std::process::id()));
        fs::create_dir_all(&root).unwrap();
        let p = root.join("plan.json");
        write_json(&p, &json!({"n":1})).unwrap();
        write_json(&p, &json!({"n":2})).unwrap();
        assert_eq!(read_json(&p).unwrap()["n"], 2);
        fs::remove_file(p).unwrap();
        fs::remove_dir(root).unwrap();
    }
}

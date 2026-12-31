#![cfg_attr(all(windows, not(test)), windows_subsystem = "windows")]
mod diagnostics;
mod local_permits;
mod plan_transfer;
mod platform;
mod terrain;
mod upstream;
use anyhow::{Context, Result, bail, ensure};
use cpv_core::*;
use serde_json::{Value, json};
use std::{
    fs,
    io::{self, BufRead, Write},
    net::TcpListener,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

fn now() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs_f64()
}

fn buzzard_options() -> &'static [Value] {
    static OPTIONS: std::sync::LazyLock<Vec<Value>> = std::sync::LazyLock::new(|| {
        let data: Value = serde_json::from_str(include_str!("../../ui/assets/armory_catalog.json"))
            .expect("embedded armory catalog");
        data["hiddenStratagems"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|r| {
                r["key"].as_str().is_some_and(|k| k.starts_with("buzzard-"))
                    && r["extraStratagemId"] == 155
            })
            .cloned()
            .collect()
    });
    &OPTIONS
}

// This is client-local state. Never import or export it with shared planet plans.
fn buzzard_trial(root: &Path, args: Value) -> Result<Value> {
    let path = root.join("buzzard-trial.json");
    let stored = if path.exists() {
        read_json(&path)?
    } else {
        json!({"enabled": false, "planet": null, "types": []})
    };
    let saving = args.get("enabled").is_some();
    // The top row is the last planet viewed by the trial editor. A single
    // planet stays byte-compatible with the original local trial format.
    let mut clean = validate_trial(if saving { &args } else { &stored })?;
    let mut others = std::collections::BTreeMap::new();
    let existing = stored
        .get("others")
        .map(|rows| rows.as_array().context("Invalid trials"))
        .transpose()?
        .into_iter()
        .flatten();
    for row in existing.chain(saving.then_some(&stored)) {
        let row = validate_trial(row)?;
        if row["enabled"] == true && row["planet"] != clean["planet"] && !clean["planet"].is_null()
        {
            let index = integer(&row["planet"], 0, 10000)?;
            ensure!(
                others.insert(index, row).is_none(),
                "Duplicate trial planet"
            );
        }
    }
    if !others.is_empty() {
        clean["others"] = Value::Array(others.into_values().collect());
    }
    if saving {
        write_json(&path, &clean)?;
    }
    Ok(clean)
}

fn validate_trial(plan: &Value) -> Result<Value> {
    let enabled = plan["enabled"].as_bool().context("Invalid trial switch")?;
    let planet = if !enabled && plan["planet"].is_null() {
        None
    } else {
        Some(integer(&plan["planet"], 0, 10000)?)
    };
    let choices = plan["types"]
        .as_array()
        .context("Missing trial selection")?;
    let mut types = std::collections::BTreeSet::new();
    for value in choices {
        let id = integer(value, 1, 255)?;
        ensure!(
            atlas::trial_catalog()
                .iter()
                .any(|r| r["stratagemTypeId"] == id),
            "未知战备编号 / Unknown stratagem type #{id}"
        );
        types.insert(id);
    }
    let mut manual = std::collections::BTreeSet::new();
    if let Some(values) = plan.get("itemIds") {
        for v in values.as_array().context("Invalid trial item IDs")? {
            let id = integer(v, 1, u32::MAX as i64)?;
            let known = atlas::trial_catalog().iter().find(|r| {
                r["itemId"] == id
                    || r["mixId"] == id
                    || r["licenseMixId"] == id
                    || r["aliases"].as_array().is_some_and(|a| a.contains(v))
            });
            if let Some(row) = known {
                types.insert(row["stratagemTypeId"].as_i64().unwrap());
            } else {
                manual.insert(id);
            }
        }
    }
    ensure!(
        !enabled || !types.is_empty() || !manual.is_empty(),
        "请选择战备 / Select a stratagem"
    );
    let mut row = json!({"enabled":enabled,"planet":planet,"types":types});
    if !manual.is_empty() {
        row["itemIds"] = json!(manual);
    }
    ensure_trial_capacity(&json!({"effects":[]}), &row)?;
    Ok(row)
}

fn ensure_trial_capacity(target: &Value, trial: &Value) -> Result<()> {
    let manual = trial["itemIds"].as_array().map_or(0, Vec::len);
    let effects = if target["enabled"] == false {
        &[][..]
    } else {
        target["effects"]
            .as_array()
            .context("Missing effects")?
            .as_slice()
    };
    ensure!(
        atlas::occupied_slots(effects, trial["types"].as_array().unwrap()) + manual <= 32,
        "星球效果与试验战备合计最多 32 项 / Maximum 32 effects including trial grants"
    );
    Ok(())
}

fn migrate_attachment_ids(plan: &mut Value) {
    // Stable item IDs for the replaced ION sight. Never translate progression mix IDs.
    fn migrate(id: &mut Value) {
        if *id == 1531812051u32 {
            *id = json!(3001259111u32);
        }
    }
    if let Some(rows) = plan.get_mut("customization").and_then(Value::as_array_mut) {
        for row in rows {
            if let Some(slots) = row.get_mut("slots").and_then(Value::as_array_mut) {
                for slot in slots {
                    migrate(slot);
                }
            }
        }
    }
    if let Some(rows) = plan
        .get_mut("attachmentChanges")
        .and_then(Value::as_array_mut)
    {
        for row in rows.iter_mut() {
            for key in ["from", "to"] {
                if let Some(id) = row.get_mut(key) {
                    migrate(id);
                }
            }
        }
    }
}

fn validate_inventory_preview(plan: &Value) -> Result<()> {
    local_permits::validate(plan)?;
    ensure!(
        serde_json::to_vec_pretty(plan)?.len() <= 65536,
        "Inventory plan exceeds 64 KiB"
    );
    fn records<'a>(value: &'a Value, name: &str) -> Result<&'a Vec<Value>> {
        value
            .as_array()
            .filter(|rows| rows.len() <= 128)
            .with_context(|| format!("无效或过多的条目 / Invalid or excessive entries: {name}"))
    }
    fn id(value: &Value) -> Result<u32> {
        value
            .as_u64()
            .and_then(|n| u32::try_from(n).ok())
            .context("Invalid mix ID")
    }
    ensure!(plan["enabled"].is_boolean(), "Invalid inventory switch");
    if let Some(value) = plan.get("unlockAllWeapons") {
        ensure!(value.is_boolean(), "Invalid unlock-all-weapons switch");
    }
    if let Some(value) = plan.get("unlockAllStratagems") {
        ensure!(value.is_boolean(), "Invalid unlock-all-stratagems switch");
    }
    if let Some(value) = plan.get("unlockEverything") {
        ensure!(value.is_boolean(), "Invalid unlock-everything switch");
    }
    if let Some(categories) = plan.get("previewCategories") {
        let rows = records(categories, "previewCategories")?;
        ensure!(
            rows.len() <= 9
                && rows
                    .iter()
                    .all(|row| matches!(row.as_u64(), Some(0 | 2 | 3 | 4 | 5 | 7 | 8 | 9 | 23))),
            "Invalid armory preview category"
        );
    }
    if let Some(weapons) = plan.get("attachmentUnlockWeapons") {
        for weapon in records(weapons, "attachmentUnlockWeapons")? {
            ensure!(id(weapon)? != 0, "Invalid attachment weapon mix ID");
        }
    }
    for row in records(&plan["items"], "items")? {
        ensure!(id(&row["mixId"])? != 0, "Invalid item mix ID");
        ensure!(
            row["amount"] == 1 && row["isDiscovered"].is_boolean(),
            "Invalid item preview"
        );
    }
    for row in records(&plan["customization"], "customization")? {
        ensure!(id(&row["mixId32"])? != 0, "Invalid customization mix ID");
        id(&row["index"])?;
        id(&row["activeIndex"])?;
        for (key, count) in [("slots", 8), ("modes", 4)] {
            let values = records(&row[key], key)?;
            ensure!(values.len() == count, "Invalid customization array: {key}");
            for value in values {
                id(value)?;
            }
        }
    }
    if let Some(changes) = plan.get("attachmentChanges") {
        for row in records(changes, "attachmentChanges")? {
            ensure!(id(&row["weapon"])? != 0, "Invalid weapon mix ID");
            let from = id(&row["from"])?;
            let to = id(&row["to"])?;
            ensure!(
                from != 0 && to != 0 && from != to,
                "Invalid attachment replacement"
            );
        }
    }
    Ok(())
}

fn armory_weapon_catalog(catalog: &Value) -> Result<Vec<(u32, String, String)>> {
    let rows = catalog["weapons"]
        .as_array()
        .context("Missing weapon catalog")?;
    Ok(rows
        .iter()
        .filter_map(|row| {
            let kind = row["kind"].as_str()?;
            let id = u32::try_from(row["id"].as_u64()?).ok()?;
            if id == 0 || !matches!(kind, "primary" | "secondary" | "throwable") {
                return None;
            }
            let model = row["code"]
                .as_str()
                .filter(|code| !code.is_empty())
                .or_else(|| row["name"].as_str())
                .unwrap_or_default();
            Some((id, kind.to_owned(), model.to_owned()))
        })
        .collect())
}

fn steam_option_path(path: &Path) -> String {
    // Steam 不解析 `\\?\` verbatim 前缀：带前缀的启动项会被它当成非路径参数。
    // 配置目录以 verbatim 形式传入时就会生成这种启动项（issue #1）。
    let text = path.to_string_lossy().into_owned();
    let plain = match text.strip_prefix("\\\\?\\") {
        Some(rest) if rest.as_bytes().get(1) == Some(&b':') => rest,
        _ => return text,
    };
    // 只剥离普通盘符短路径；长路径仍需要 verbatim 前缀才能打开文件。
    if plain.len() < 200 {
        plain.to_string()
    } else {
        text
    }
}
fn validate_appearance_setting(key: &str, value: &Value) -> Result<()> {
    let valid = match key {
        "colorSource" => matches!(value.as_str(), Some("preset" | "custom" | "wallpaper")),
        "palette" => matches!(
            value.as_str(),
            Some("expressive" | "tonalSpot" | "vibrant" | "fidelity" | "monochrome")
        ),
        "customColor" => value.as_str().is_some_and(|hex| {
            hex.len() == 7
                && hex.starts_with('#')
                && hex[1..].bytes().all(|byte| byte.is_ascii_hexdigit())
        }),
        "wallpaperOpacity" | "customColorOpacity" => {
            value.as_f64().is_some_and(|n| (0.0..=1.0).contains(&n))
        }
        "backgroundBrightness" => value.as_f64().is_some_and(|n| (0.3..=1.5).contains(&n)),
        "backgroundBlur" => value.as_f64().is_some_and(|n| (0.0..=30.0).contains(&n)),
        "backgroundOverlay" => value.as_f64().is_some_and(|n| (0.0..=0.8).contains(&n)),
        "backgroundX" | "backgroundY" => value.as_f64().is_some_and(|n| (-1.0..=1.0).contains(&n)),
        "textScale" => value.as_f64().is_some_and(|n| (0.85..=1.3).contains(&n)),
        "backgroundFit" => matches!(value.as_str(), Some("cover" | "contain" | "fill")),
        "backgroundOverlayColor" => value.as_str().is_some_and(|s| {
            s.len() == 7 && s.starts_with('#') && s[1..].bytes().all(|b| b.is_ascii_hexdigit())
        }),
        "density" => matches!(value.as_str(), Some("compact" | "normal" | "comfortable")),
        "animations"
        | "pauseVideoMinimized"
        | "pauseVideoGame"
        | "scheduledTheme"
        | "sidebarCollapsed" => value.is_boolean(),
        "dayHour" | "nightHour" => value.as_u64().is_some_and(|n| n <= 23),
        "themePresets" => value.as_array().is_some_and(|v| {
            v.len() <= 24
                && v.iter().all(|p| {
                    p["name"]
                        .as_str()
                        .is_some_and(|s| !s.trim().is_empty() && s.chars().count() <= 40)
                        && p["appearance"].as_object().is_some_and(|a| {
                            a.len() <= 30
                                && a.iter().all(|(k, v)| match k.as_str() {
                                    "theme" => {
                                        matches!(v.as_str(), Some("light" | "dark" | "system"))
                                    }
                                    "accent" => v.as_u64().is_some_and(|n| n <= 3),
                                    "material" => matches!(v.as_str(), Some("solid" | "frosted")),
                                    "opacity" => {
                                        v.as_f64().is_some_and(|n| (0.2..=1.0).contains(&n))
                                    }
                                    "backgroundImage"
                                    | "backgroundVideo"
                                    | "backgroundVideoPreview" => {
                                        v.is_null() || v.as_str().is_some_and(|s| s.len() <= 32768)
                                    }
                                    "themePresets" => false,
                                    _ => validate_appearance_setting(k, v).is_ok(),
                                })
                        })
                })
        }),
        "cardImages" => value.as_object().is_some_and(|images| {
            images.iter().all(|(id, image)| {
                id.parse::<u32>().is_ok()
                    && image
                        .as_str()
                        .is_some_and(|path| !path.is_empty() && path.len() <= 32768)
            })
        }),
        _ => false,
    };
    ensure!(valid, "Invalid appearance setting: {key}");
    Ok(())
}

struct Host {
    profile: PathBuf,
    _profile_lock: fs::File,
    settings: Value,
    targets: Value,
    galaxy: Value,
    child: Option<Child>,
    job: Option<platform::Job>,
    upstream: Option<String>,
    session: f64,
    preparing: bool,
    status: String,
    catalog: Value,
    archive: grant_archive::Archive,
    catalog_stamp: Option<SystemTime>,
    item_stamp: Option<SystemTime>,
    planet_stamp: Option<SystemTime>,
}
impl Host {
    fn new(profile: PathBuf) -> Result<Self> {
        fs::create_dir_all(&profile)?;
        let mut options = fs::OpenOptions::new();
        options.read(true).write(true).create(true);
        #[cfg(windows)]
        {
            use std::os::windows::fs::OpenOptionsExt;
            options.share_mode(0);
        }
        let profile_lock = options.open(profile.join("cpv-core.lock")).map_err(|e| {
            anyhow::anyhow!("配置目录已被使用或不可写 / Profile in use or not writable: {e}")
        })?;
        let settings_path = profile.join("cpv-settings.json");
        let mut settings = if settings_path.exists() {
            read_json(&settings_path)?
        } else {
            json!({"language":"zh","theme":"light","material":"frosted","opacity":0.76,"accent":3,"palette":"tonalSpot","useSystemProxy":false})
        };
        if settings.is_object() && std::env::var("CPV_DIAGNOSTICS").ok().as_deref() == Some("1") {
            settings["diagnostics"] = json!(true);
        }
        ensure!(
            settings.is_object(),
            "设置文件无效，原文件已保留 / Invalid settings document; original file retained"
        );
        if let Some(v) = settings.get("language") {
            ensure!(
                v == "zh" || v == "en" || v == "system",
                "Invalid language setting"
            );
        }
        if let Some(v) = settings.get("theme") {
            ensure!(
                v == "light" || v == "dark" || v == "system",
                "Invalid theme setting"
            );
        }
        if let Some(v) = settings.get("material") {
            ensure!(
                v == "solid" || v == "frosted" || v == "liquid",
                "Invalid material setting"
            );
        }
        if settings["material"] == "liquid" {
            settings["material"] = json!("frosted");
        }
        if let Some(v) = settings.get("opacity") {
            ensure!(
                v.as_f64().is_some_and(|n| (0.2..=1.).contains(&n)),
                "Invalid opacity setting"
            );
        }
        if let Some(v) = settings.get("accent") {
            integer(v, 0, 3)?;
        }
        if let Some(v) = settings.get("useSystemProxy") {
            ensure!(v.is_boolean(), "Invalid proxy setting");
        }
        upstream::validate(&settings)?;
        if let Some(v) = settings.get("runtime") {
            ensure!(v.is_string(), "Invalid runtime setting");
        }
        if let Some(v) = settings.get("diagnostics") {
            ensure!(v.is_boolean(), "Invalid diagnostics setting");
        }
        for key in [
            "backgroundImage",
            "backgroundVideo",
            "backgroundVideoPreview",
        ] {
            if let Some(v) = settings.get(key) {
                ensure!(v.is_null() || v.is_string(), "Invalid background path");
            }
        }
        for key in [
            "colorSource",
            "palette",
            "customColor",
            "cardImages",
            "wallpaperOpacity",
            "customColorOpacity",
            "backgroundBrightness",
            "backgroundBlur",
            "backgroundOverlay",
            "backgroundX",
            "backgroundY",
            "backgroundFit",
            "backgroundOverlayColor",
            "textScale",
            "density",
            "animations",
            "pauseVideoMinimized",
            "pauseVideoGame",
            "scheduledTheme",
            "sidebarCollapsed",
            "dayHour",
            "nightHour",
            "themePresets",
        ] {
            if let Some(value) = settings.get(key) {
                validate_appearance_setting(key, value)?;
            }
        }
        let path = profile.join("war-targets.json");
        let saved = if path.exists() {
            read_json(&path)?
        } else {
            json!({"schema":2,"targets":[]})
        };
        atlas::set_region_snapshot(&official::current(&profile).unwrap_or_default());
        let galaxy = atlas::import_options(&saved)?;
        let targets = import_document(saved)?;
        let catalog = catalog(&profile)?;
        let archive = grant_archive::Archive::open(&profile)?;
        Ok(Self {
            archive,
            profile,
            _profile_lock: profile_lock,
            galaxy,
            settings,
            targets,
            child: None,
            job: None,
            upstream: None,
            session: 0.,
            preparing: false,
            status: "就绪 / Ready".into(),
            catalog,
            catalog_stamp: None,
            item_stamp: None,
            planet_stamp: None,
        })
    }
    fn root(&self) -> PathBuf {
        self.profile.join("war-proxy")
    }
    fn cert(&self) -> PathBuf {
        self.root().join("ca/mitmproxy-ca-cert.cer")
    }
    fn persist(&mut self, targets: Value) -> Result<Value> {
        let validated = validate_targets(&targets)?;
        self.persist_validated(validated)
    }
    fn persist_validated(&mut self, validated: Value) -> Result<Value> {
        let path = self.profile.join("war-targets.json");
        if path.exists() {
            atomic_write(
                &self.profile.join("war-targets.backup.json"),
                &fs::read(&path)?,
            )?;
        }
        write_json(&path, &atlas::document(&validated, &self.galaxy))?;
        self.targets = validated;
        if self.child.is_some() && !self.preparing {
            self.plan(false)?;
        }
        self.status =
            "方案已保存，等待游戏刷新战况 / Saved; waiting for game status refresh".into();
        Ok(self.targets.clone())
    }
    fn apply_document(&mut self, doc: Value) -> Result<Value> {
        let options = atlas::import_options(&doc)?;
        let rows = import_document(doc)?;
        let old = std::mem::replace(&mut self.galaxy, options);
        let result = self.persist_validated(rows);
        if result.is_err() {
            self.galaxy = old;
        }
        result
    }
    fn draft_ids(&self) -> Vec<u32> {
        let mut ids = Vec::new();
        if let Ok(entries) = fs::read_dir(self.profile.join("editor-drafts")) {
            for entry in entries.flatten() {
                if !entry.file_type().is_ok_and(|ty| ty.is_file()) {
                    continue;
                }
                let name = entry.file_name();
                let Some(stem) = name.to_str().and_then(|s| s.strip_suffix(".json")) else {
                    continue;
                };
                if let Ok(id @ 0..=10000) = stem.parse::<u32>() {
                    if id.to_string() == stem {
                        ids.push(id);
                    }
                }
            }
        }
        ids.sort_unstable();
        ids
    }
    fn atlas_view(&self) -> Value {
        let mut view = atlas::data().clone();
        view["grantArchive"] = self.archive.view(&self.catalog, &self.profile);
        view["warId"] = json!(801);
        view["eventSource"] = json!("sample");
        if let Ok(latest) = read_json(&self.root().join("atlas-live.json")) {
            if let Some(worlds) = latest["worlds"].as_object() {
                for (id, row) in worlds {
                    view["worlds"][id] = row.clone();
                }
                view["live"] = json!(true);
            }
        }
        {
            let local = read_json(&self.root().join("atlas-events.json")).unwrap_or_default();
            let public = official::current(&self.profile).unwrap_or_default();
            let use_public = official::prefer(&public, &local);
            let use_regions = use_public || view["live"] != true;
            atlas::merge_public_regions(&mut view, &public, use_regions);
            let events = if use_public { &public } else { &local };
            let valid_ids = |value: &Value| {
                value.is_null()
                    || value.as_array().is_some_and(|ids| {
                        ids.iter()
                            .all(|id| id.as_u64().is_some_and(|v| v <= u32::MAX as u64))
                    })
            };
            if events["events"].as_array().is_some_and(|rows| {
                rows.iter().all(|row| {
                    row.is_object()
                        && valid_ids(&row["effectIds"])
                        && valid_ids(&row["planetIndices"])
                })
            }) && events["stations"].as_array().is_some_and(|rows| {
                rows.iter()
                    .all(|row| row["planetIndex"].is_u64() && valid_ids(&row["activeEffectIds"]))
            }) {
                for k in ["events", "stations", "storyBeatId32", "globalResources"] {
                    view[k] = events[k].clone();
                }
                view["eventSource"] = json!(if use_public { "public" } else { "snapshot" });
                if use_public {
                    view["layoutVersion"] = events["layoutVersion"].clone();
                }
                if events["warId"].is_u64() {
                    view["warId"] = events["warId"].clone();
                }
                let updated = events["updated"].as_f64().or_else(|| {
                    fs::metadata(self.root().join("atlas-events.json"))
                        .ok()?
                        .modified()
                        .ok()?
                        .duration_since(UNIX_EPOCH)
                        .ok()
                        .map(|value| value.as_secs_f64())
                });
                view["eventsUpdated"] = json!(updated);
            }
        }
        view
    }
    fn plan(&self, prepare: bool) -> Result<()> {
        write_json(
            &self.root().join("plan.json"),
            &json!({
                "schema": 2,
                "targets": if prepare {json!([])} else {self.targets.clone()},
                "galaxy":if prepare {json!({})}else{self.galaxy.clone()},
                "preRegister": !prepare && self.galaxy["preRegister"] != false,
                "archivedGrants":if prepare {json!([])} else {self.archive.plan()},
                "variant_definitions": variant_definitions(),
                "options":{
                    "openDormantPlanets":self.settings["openDormantPlanets"].as_bool().unwrap_or(false),
                    "dormantOwner":self.settings["dormantOwner"].as_i64().unwrap_or(1),
                    "dormantRace":self.settings["dormantRace"].as_i64().unwrap_or(3),
                },
                "health_path": self.root().join("health.json")
            }),
        )
    }
    fn runtime(&self) -> Result<PathBuf> {
        let bin = std::env::current_exe()?
            .parent()
            .unwrap()
            .join("mitmproxy/python.exe");
        let p = self.settings["runtime"]
            .as_str()
            .map(PathBuf::from)
            .unwrap_or(bin);
        ensure!(
            p.is_file() && p.with_file_name("proxy_main.py").is_file(),
            "代理运行时不完整，请选择配套 python.exe / Proxy runtime missing"
        );
        Ok(p)
    }
    fn start(&mut self, prepare: bool) -> Result<Value> {
        self.poll()?;
        ensure!(
            self.child.is_none(),
            "请先停止当前代理 / Stop the active proxy first"
        );
        let runtime = self.runtime()?;
        let root = self.root();
        fs::create_dir_all(root.join("tmp"))?;
        fs::create_dir_all(root.join("ca"))?;
        // An exclusive file handle prevents independent frontends from sharing a live profile.
        let probe = TcpListener::bind(("127.0.0.1", 0))?;
        let port = probe.local_addr()?.port();
        drop(probe);
        let addon = std::env::var_os("CPV_ADDON_FILE")
            .map(PathBuf::from)
            .unwrap_or(
                std::env::current_exe()?
                    .parent()
                    .context("Missing application directory")?
                    .join("proxy/war_status_addon.py"),
            );
        let addon = verified_addon(&addon)?;
        atomic_write(&root.join("addon.py"), &addon)?;
        self.plan(prepare)?;
        for name in ["health.json", "stop.request", "steam-proxy.ini"] {
            let _ = fs::remove_file(root.join(name));
        }
        let route = if prepare {
            None
        } else {
            upstream::resolve(&self.settings, port)?
        };
        let playfab = upstream::playfab(route.as_deref());
        if playfab.is_some() && root.join("steam-bridge.exe").exists() {
            self.bridge()?;
        }
        let mode = route
            .as_ref()
            .map(|p| format!("upstream:{p}@127.0.0.1:{port}"))
            .unwrap_or_else(|| format!("regular@127.0.0.1:{port}"));
        let mut c = Command::new(&runtime);
        c.env_remove("CPV_PLAYFAB_UPSTREAM");
        if let Some(local) = playfab {
            c.env("CPV_PLAYFAB_UPSTREAM", local.to_string());
        }
        c.args(["-I"])
            .arg(runtime.with_file_name("proxy_main.py"))
            .args([
                "--mode",
                &mode,
                "--allow-hosts",
                r"^api\.live\.prod\.thehelldiversgame\.com(:443)?$",
                "--set",
            ])
            .arg(format!("confdir={}", root.join("ca").display()))
            .args([
                "--set",
                "flow_detail=0",
                "--set",
                "connection_strategy=lazy",
                "--set",
                "upstream_cert=false",
                "--set",
                "http2=false",
                "--quiet",
                "-s",
            ])
            .arg(root.join("addon.py"));
        c.current_dir(&root)
            .env("CPV_WAR_PLAN", root.join("plan.json"))
            .env(
                "CPV_TERRAIN_HASHES",
                serde_json::to_string(&terrain::biomes())?,
            )
            .env("CPV_PREPARE_CA", if prepare { "1" } else { "0" })
            .env("TEMP", root.join("tmp"))
            .env("TMP", root.join("tmp"))
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        if !prepare {
            let catalog: Value =
                serde_json::from_str(include_str!("../../ui/assets/armory_catalog.json"))?;
            let licenses = catalog["stratagemLicenses"]
                .as_array()
                .context("Missing stratagem licenses")?;
            // Released stratagem ids are unlocked even when the item catalog
            // has no licence row for them (e.g. the Vulture series).
            let stratagems: Vec<Value> = catalog["stratagemReference"]["live"]
                .as_array()
                .context("Missing stratagem reference")?
                .iter()
                .filter_map(|row| row["id"].as_u64().filter(|id| *id > 0).map(|id| json!(id)))
                .collect();
            let mut item_ids = catalog["progressionItemIds"]
                .as_object()
                .context("Missing progression catalog")?
                .clone();
            item_ids.insert("11".into(), json!(licenses));
            let attachments = catalog["attachmentUnlockIds"]
                .as_object()
                .context("Missing attachment unlock catalog")?;
            c.env("CPV_WAR_MITM_PORT", port.to_string())
                .env(
                    "CPV_ARMORY_WEAPON_CATALOG",
                    serde_json::to_string(&armory_weapon_catalog(&catalog)?)?,
                )
                .env("CPV_ARMORY_ITEM_IDS", serde_json::to_string(&item_ids)?)
                .env("CPV_ARMORY_STRATAGEMS", serde_json::to_string(&stratagems)?)
                .env(
                    "CPV_WARBOND_FALLBACK",
                    serde_json::to_string(&warbond_fallback())?,
                )
                .env(
                    "CPV_ITEM_CATEGORIES",
                    serde_json::to_string(&item_categories())?,
                )
                .env(
                    "CPV_PLANET_FALLBACK",
                    serde_json::to_string(&planet_fallback())?,
                )
                .env(
                    "CPV_ARMORY_ATTACHMENT_IDS",
                    serde_json::to_string(attachments)?,
                );
        }
        let mut child = platform::hidden(&mut c).spawn()?;
        let job = match platform::Job::new(&child) {
            Ok(j) => j,
            Err(e) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(e);
            }
        };
        self.child = Some(child);
        self.job = Some(job);
        self.upstream = route;
        self.session = now();
        self.preparing = prepare;
        self.status = "正在启动 / Starting".into();
        self.poll()
    }
    fn stop(&mut self) {
        let _ = fs::remove_file(self.root().join("steam-proxy.ini"));
        let _ = atomic_write(&self.root().join("stop.request"), b"stop");
        if let Some(mut child) = self.child.take() {
            for _ in 0..25 {
                if matches!(child.try_wait(), Ok(Some(_))) {
                    break;
                }
                std::thread::sleep(Duration::from_millis(100));
            }
            if matches!(child.try_wait(), Ok(None)) {
                let _ = child.kill();
            }
            let _ = child.wait();
        }
        self.job = None;
        self.upstream = None;
        self.preparing = false;
        self.status = "代理已停止，请重启游戏 / Proxy stopped; restart the game".into();
    }
    fn poll(&mut self) -> Result<Value> {
        let exited = if let Some(c) = self.child.as_mut() {
            c.try_wait()?.is_some()
        } else {
            false
        };
        if exited {
            self.child = None;
            self.job = None;
            self.upstream = None;
            let _ = fs::remove_file(self.root().join("steam-proxy.ini"));
            self.status = if self.preparing && self.cert().exists() {
                "隔离证书已生成，尚未安装信任 / Certificate generated, not trusted"
            } else {
                "代理已退出 / Proxy exited"
            }
            .into();
            self.preparing = false;
        }
        let mut health = read_json(&self.root().join("health.json")).unwrap_or(json!({}));
        let fresh = self.child.is_some()
            && health["updated"]
                .as_f64()
                .is_some_and(|n| n >= self.session && n <= now() + 5. && now() - n <= 15.);
        let ready = fresh && health["ready"] == true && !self.preparing;
        let applied = ready
            && health["applied_plan_digest"]
                .as_str()
                .is_some_and(|digest| {
                    use sha2::{Digest, Sha256};
                    fs::read(self.root().join("plan.json"))
                        .is_ok_and(|bytes| format!("{:x}", Sha256::digest(bytes)) == digest)
                });
        if ready {
            self.status = if applied {
                "当前星球方案已送达战况响应 / Current plan sent in the status response"
            } else {
                "代理就绪，等待游戏拉取最新战况 / Proxy ready, awaiting the next status request"
            }
            .into();
        }
        if !fresh {
            health = json!({});
        }
        let trusted = platform::trusted(&self.cert());
        if ready && trusted {
            if let Some(port) = health["router_port"]
                .as_u64()
                .filter(|p| *p > 0 && *p < 65536)
            {
                let child = self.child.as_ref().unwrap();
                let pid = child.id();
                let started = platform::process_started(pid)?;
                let relay = u8::from(upstream::playfab(self.upstream.as_deref()).is_some());
                let data = format!(
                    "[proxy]\r\nport={port}\r\npid={pid}\r\nstarted={started}\r\nplayfab={relay}\r\n"
                );
                let path = self.root().join("steam-proxy.ini");
                if fs::read(&path).unwrap_or_default() != data.as_bytes() {
                    atomic_write(&path, data.as_bytes())?;
                }
            }
        } else {
            let _ = fs::remove_file(self.root().join("steam-proxy.ini"));
        }
        if self.child.is_some() && !self.preparing && !ready && now() - self.session > 45. {
            self.stop();
            self.status = "代理状态超时，已停止 / Proxy health timed out; stopped".into();
        }
        let stamp = fs::metadata(self.root().join("catalog.json"))
            .and_then(|m| m.modified())
            .ok();
        let planet_stamp = fs::metadata(self.root().join("planets.json"))
            .and_then(|m| m.modified())
            .ok();
        let item_stamp = fs::metadata(self.root().join("item-catalog.json"))
            .and_then(|m| m.modified())
            .ok();
        if stamp != self.catalog_stamp
            || planet_stamp != self.planet_stamp
            || item_stamp != self.item_stamp
        {
            self.catalog = catalog(&self.profile)?;
            self.catalog_stamp = stamp;
            self.item_stamp = item_stamp;
            self.planet_stamp = planet_stamp;
        }
        let catalog_updated = stamp
            .and_then(|s| s.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_millis());
        let items_updated = item_stamp
            .and_then(|s| s.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_millis());
        let planets_updated = planet_stamp
            .and_then(|s| s.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_millis());
        Ok(
            json!({"active":self.child.is_some()&&!self.preparing,"preparing":self.preparing,"ready":ready,"trusted":trusted,"certificateExists":self.cert().exists(),"health":health,"status":self.status,"catalogUpdated":catalog_updated,"itemsUpdated":items_updated,"planetsUpdated":planets_updated,
                  "upstream":self.upstream,"playfabRelay":upstream::playfab(self.upstream.as_deref()).is_some(),"planApplied":applied}),
        )
    }
    fn bridge(&self) -> Result<String> {
        let src = std::env::current_exe()?.with_file_name("cpv-steam-bridge.exe");
        let dst = self.root().join("steam-bridge.exe");
        let bytes = fs::read(src)?;
        if fs::read(&dst).unwrap_or_default() != bytes {
            atomic_write(&dst, &bytes)?;
        }
        Ok(format!("\"{}\" %command%", steam_option_path(&dst)))
    }
    fn request(&mut self, method: &str, args: Value) -> Result<Value> {
        match method {
            // Incomplete editor state lives outside both war-targets and war-proxy.
            // Only save_target may validate and publish a restored plan.
            "editor_drafts" => Ok(json!(self.draft_ids())),
            "editor_draft" => {
                let planet = integer(&args["planet"], 0, 10000)?;
                let path = self
                    .profile
                    .join("editor-drafts")
                    .join(format!("{planet}.json"));
                match args.get("draft") {
                    None if !path.try_exists()? => Ok(Value::Null),
                    None => read_json(&path),
                    Some(Value::Null) => {
                        if path.try_exists()? {
                            fs::remove_file(path)?;
                        }
                        Ok(Value::Null)
                    }
                    Some(draft) => {
                        ensure!(
                            draft["schema"] == 1
                                && draft["target"]["planet"] == planet
                                && draft["target"]["effects"].is_array()
                                && draft["trialTypes"].is_array(),
                            "Invalid planet draft"
                        );
                        let bytes = serde_json::to_vec(draft)?;
                        ensure!(bytes.len() <= 256 * 1024, "Planet draft is too large");
                        atomic_write(&path, &bytes)?;
                        Ok(json!(true))
                    }
                }
            }
            "bootstrap" => Ok(json!({
                "settings": self.settings, "targets": self.targets, "catalog": self.catalog,
                "state": self.poll()?, "version": diagnostics::VERSION,
                "diagnostics_directory": diagnostics::directory(&self.profile),
                "atlas":self.atlas_view(),"galaxy":self.galaxy,"draftIds":self.draft_ids(),
                "buzzardOptions": buzzard_options(),
                "trialOptions":atlas::trial_catalog(),
                "buzzardTrial": buzzard_trial(&self.root(), json!({})).ok(),
            })),
            "state" => self.poll(),
            "sync_effect_texts" => {
                let changed = cpv_core::effect_texts::save(&self.profile, &args, now())?;
                self.catalog = catalog(&self.profile)?;
                Ok(json!({"changed":changed,"catalog":self.catalog}))
            }
            "official_sync" => {
                let report = official::save(&self.profile, &args, now())?;
                let snapshot = official::current(&self.profile).context("No public snapshot")?;
                atlas::set_region_snapshot(&snapshot);
                if self.archive.record(&self.profile, &snapshot)?
                    && self.child.is_some()
                    && !self.preparing
                {
                    self.plan(false)?;
                }
                self.catalog = catalog(&self.profile)?;
                Ok(json!({"report":report,"catalog":self.catalog,"atlas":self.atlas_view()}))
            }
            "merge_grant_archive" => {
                let remote = args["remote"].as_str().context("Missing public archive")?;
                let changed = self.archive.merge(&self.profile, remote)?;
                if changed && self.child.is_some() && !self.preparing {
                    self.plan(false)?;
                }
                Ok(
                    json!({"changed":changed, "view":self.archive.view(&self.catalog,&self.profile)}),
                )
            }
            "official_history" => Ok(official::summary(&self.profile)),
            "official_snapshot" => official::inspect(&self.profile, &args["updated"]),
            "registration_index" => {
                let public = official::current(&self.profile).unwrap_or_default();
                let live = read_json(&self.root().join("item-catalog.json")).unwrap_or_default();
                let history: Value =
                    serde_json::from_str(include_str!("../../assets/registration_history.json"))?;
                Ok(
                    json!({"history":history,"publicLinks":local_permits::links(&public),"gameLinks":local_permits::links(&live),
                  "localPermitOptions":local_permits::options(&public,&live),
                  "publicUpdated":public["updated"],"gameUpdated":live["updated"],"entries":atlas::trial_catalog()}),
                )
            }
            "resolve_upstream" => {
                ensure!(self.child.is_none(), "请先停止代理 / Stop the proxy first");
                Ok(json!({"address": upstream::resolve(&self.settings, 0)?}))
            }
            "trial_catalog" => {
                let live = read_json(&self.root().join("item-catalog.json")).unwrap_or_default();
                Ok(json!({"entries":atlas::trial_catalog(),
                    "live":live.get("trialItems").cloned().unwrap_or(json!([]))}))
            }
            "armory_catalog" => armory_catalog(&self.profile),
            "atlas" => Ok(self.atlas_view()),
            "galaxy" => {
                if let Some(opts) = args.get("options") {
                    self.apply_document(atlas::document(&self.targets, &atlas::galaxy(opts)?))?;
                }
                Ok(self.galaxy.clone())
            }
            "save_many" => {
                let validated = validate_targets(&args["targets"])?;
                let mut rows = self.targets.as_array().unwrap().clone();
                for row in validated.as_array().unwrap() {
                    if let Some(cur) = rows.iter_mut().find(|r| r["planet"] == row["planet"]) {
                        *cur = row.clone();
                    } else {
                        rows.push(row.clone());
                    }
                }
                self.persist(json!(rows))
            }
            "terrain" => terrain::request(&self.root(), &args),
            "catalog" => {
                self.poll()?;
                Ok(self.catalog.clone())
            }
            "save_planet_catalog" => {
                save_planet_catalog(&self.profile, &args)?;
                terrain::cache_catalog(&self.root(), &args)?;
                self.catalog = catalog(&self.profile)?;
                Ok(self.catalog["planets"].clone())
            }
            "save_target" => {
                let target = &args["target"];
                let mut rows = self.targets.as_array().unwrap().clone();
                if let Some(i) = rows.iter().position(|t| t["planet"] == target["planet"]) {
                    rows[i] = target.clone();
                } else {
                    rows.push(target.clone());
                }
                let targets = Value::Array(rows);
                let Some(types) = args.get("trialTypes") else {
                    let saved = buzzard_trial(&self.root(), json!({}))?;
                    if let Some(trial) = std::iter::once(&saved)
                        .chain(saved["others"].as_array().into_iter().flatten())
                        .find(|r| r["enabled"] == true && r["planet"] == target["planet"])
                    {
                        let validated = validate_targets(&targets)?;
                        ensure_trial_capacity(
                            validated
                                .as_array()
                                .unwrap()
                                .iter()
                                .find(|r| r["planet"] == target["planet"])
                                .unwrap(),
                            trial,
                        )?;
                    }
                    return self.persist(targets);
                };
                // The editor sends local choices separately from the exportable target.
                // Validate both before changing either file, including duplicate IDs.
                let valid = validate_targets(&targets)?;
                let local = types.as_array().context("Invalid trial selection")?;
                let planet = integer(&target["planet"], 0, 10000)?;
                let selected = valid
                    .as_array()
                    .unwrap()
                    .iter()
                    .find(|r| r["planet"] == planet)
                    .context("Missing planet")?;
                let root = self.root();
                let previous = buzzard_trial(&root, json!({}))?;
                let prior = std::iter::once(&previous)
                    .chain(previous["others"].as_array().into_iter().flatten())
                    .find(|r| r["planet"] == planet && r["enabled"] == true);
                let item_ids = prior
                    .and_then(|p| p["itemIds"].as_array())
                    .cloned()
                    .unwrap_or_default();
                let trial = validate_trial(&json!({
                    "enabled": !local.is_empty() || !item_ids.is_empty(), "planet": planet, "types": local, "itemIds": item_ids
                }))?;
                ensure_trial_capacity(selected, &trial)?;
                let active_here = previous["planet"] == planet
                    || previous["others"]
                        .as_array()
                        .is_some_and(|rows| rows.iter().any(|r| r["planet"] == planet));
                ensure!(
                    !local.is_empty() || active_here,
                    "不能关闭其他星球的试验 / Cannot disable another planet's trial"
                );
                buzzard_trial(&root, trial)?;
                match self.persist_validated(valid) {
                    Ok(saved) => Ok(saved),
                    Err(error) => {
                        write_json(&root.join("buzzard-trial.json"), &previous)
                            .context("Could not restore local trials")?;
                        Err(error)
                    }
                }
            }
            "remove_target" => {
                let rows: Vec<_> = self
                    .targets
                    .as_array()
                    .unwrap()
                    .iter()
                    .filter(|t| t["planet"] != args["planet"])
                    .cloned()
                    .collect();
                self.persist(json!(rows))
            }
            "preview_import" | "preview_export" | "import" | "export" | "undo_import" => {
                self.transfer(method, &args)
            }
            "restore_backup" => {
                let v = read_json(&self.profile.join("war-targets.backup.json"))?;
                self.apply_document(v)
            }
            "buzzard_trial" => {
                if args["enabled"] == true {
                    let trial = validate_trial(&args)?;
                    if let Some(target) = self
                        .targets
                        .as_array()
                        .unwrap()
                        .iter()
                        .find(|t| t["planet"] == trial["planet"])
                    {
                        ensure_trial_capacity(target, &trial)?;
                    }
                }
                buzzard_trial(&self.root(), args)
            }
            "inventory_preview" => {
                let path = self.root().join("inventory-preview.json");
                let saving = args.get("enabled").is_some();
                let mut plan = if saving {
                    args
                } else if path.exists() {
                    read_json(&path)?
                } else {
                    json!({"enabled":true,"items":[],"customization":[]})
                };
                if let Some(fields) = plan.as_object_mut() {
                    fields.remove("remove");
                }
                migrate_attachment_ids(&mut plan);
                validate_inventory_preview(&plan)?;
                if saving {
                    if plan.get("localPermits").is_some() {
                        local_permits::validate_new(
                            &plan,
                            &read_json(&path).unwrap_or_default(),
                            &official::current(&self.profile).unwrap_or_default(),
                            &read_json(&self.root().join("item-catalog.json")).unwrap_or_default(),
                        )?;
                    }
                    write_json(&path, &plan)?;
                }
                Ok(plan)
            }
            "special" => {
                // Hidden feature: one command file goes to the running proxy, the
                // proxy signs and sends the request, the result file comes back.
                let action = args["action"].as_str().context("Missing special action")?;
                ensure!(
                    matches!(action, "status" | "coin" | "settle" | "identity"),
                    "Unknown special action"
                );
                let params = args.get("params").cloned().unwrap_or_else(|| json!({}));
                ensure!(params.is_object(), "Invalid special parameters");
                ensure!(
                    serde_json::to_vec(&params)?.len() <= 4096,
                    "Special parameters too large"
                );
                let id = format!("{:.0}-{}", now() * 1000., action);
                let command = json!({"id": id.clone(), "action": action, "params": params});
                let result = self.root().join("special-result.json");
                let _ = fs::remove_file(&result);
                write_json(&self.root().join("special-command.json"), &command)?;
                let deadline = std::time::Instant::now() + Duration::from_secs(8);
                while std::time::Instant::now() < deadline {
                    if let Ok(report) = read_json(&result) {
                        if report["id"] == json!(id) {
                            return Ok(report);
                        }
                    }
                    std::thread::sleep(Duration::from_millis(150));
                }
                Ok(json!({"id": id, "pending": true}))
            }
            "special_result" => {
                let path = self.root().join("special-result.json");
                if path.exists() {
                    Ok(read_json(&path)?)
                } else {
                    Ok(json!({}))
                }
            }
            "special_log" => {
                let path = self.root().join("special-log.json");
                let entries = if path.exists() {
                    read_json(&path)?
                        .get("entries")
                        .cloned()
                        .unwrap_or_else(|| json!([]))
                } else {
                    json!([])
                };
                Ok(json!({"entries": entries}))
            }
            "settings" => {
                ensure!(args.is_object(), "Invalid settings");
                let mut next = self.settings.clone();
                for (key, value) in args.as_object().unwrap() {
                    match key.as_str() {
                        "language" => ensure!(
                            value == "zh" || value == "en" || value == "system",
                            "Invalid language"
                        ),
                        "uiMotion" => {
                            ensure!(value == "on" || value == "off", "Invalid interface motion")
                        }
                        "theme" => ensure!(
                            value == "light" || value == "dark" || value == "system",
                            "Invalid theme"
                        ),
                        "material" => {
                            ensure!(value == "frosted" || value == "solid", "Invalid material")
                        }
                        "opacity" => ensure!(
                            value.as_f64().is_some_and(|n| n >= 0.2 && n <= 1.),
                            "Invalid opacity"
                        ),
                        "accent" => {
                            integer(value, 0, 3)?;
                        }
                        "useSystemProxy" | "upstreamMode" | "upstreamAddress" => {
                            if key == "useSystemProxy" {
                                ensure!(value.is_boolean(), "Invalid proxy switch");
                            }
                            ensure!(
                                self.child.is_none() || self.settings[key.as_str()] == *value,
                                "停止代理后再修改连接路线 / Stop proxy before changing route"
                            );
                        }
                        "runtime" => ensure!(value.is_string(), "Invalid runtime"),
                        "officialMinutes" => ensure!(
                            matches!(value.as_i64(), Some(0 | 10 | 30 | 60 | 120)),
                            "Invalid sync interval"
                        ),
                        "diagnostics" => ensure!(value.is_boolean(), "Invalid diagnostics switch"),
                        "backgroundImage" | "backgroundVideo" | "backgroundVideoPreview" => {
                            ensure!(
                                value.is_null()
                                    || value.as_str().is_some_and(|path| path.len() <= 32768),
                                "Invalid background path"
                            )
                        }
                        "colorSource"
                        | "palette"
                        | "customColor"
                        | "cardImages"
                        | "wallpaperOpacity"
                        | "customColorOpacity"
                        | "backgroundBrightness"
                        | "backgroundBlur"
                        | "backgroundOverlay"
                        | "backgroundX"
                        | "backgroundY"
                        | "backgroundFit"
                        | "backgroundOverlayColor"
                        | "textScale"
                        | "density"
                        | "animations"
                        | "pauseVideoMinimized"
                        | "pauseVideoGame"
                        | "scheduledTheme"
                        | "sidebarCollapsed"
                        | "dayHour"
                        | "nightHour"
                        | "themePresets" => {
                            validate_appearance_setting(key, value)?;
                        }
                        "specialUnlocked" => ensure!(value.is_boolean(), "Invalid hidden switch"),
                        "openDormantPlanets" => {
                            ensure!(value.is_boolean(), "Invalid dormant switch")
                        }
                        "dormantOwner" => {
                            integer(value, 0, 4)?;
                        }
                        "dormantRace" => {
                            integer(value, 2, 4)?;
                        }
                        _ => bail!("Unknown setting: {key}"),
                    };
                    next[key] = value.clone();
                }
                upstream::validate(&next)?;
                write_json(&self.profile.join("cpv-settings.json"), &next)?;
                self.settings = next;
                if self.child.is_some() && !self.preparing {
                    // The proxy re-reads the plan every tick, so refreshed
                    // options take effect without restarting the session.
                    self.plan(false)?;
                }
                Ok(self.settings.clone())
            }
            "start" => self.start(false),
            "diagnose" => {
                let state = self.poll()?;
                diagnostics::diagnose(&self.profile, &state)
            }
            "export_diagnostics" => {
                let path = args["path"]
                    .as_str()
                    .context("Missing diagnostic export path")?;
                let state = self.poll()?;
                let report = diagnostics::diagnose(&self.profile, &state)?;
                diagnostics::export(&self.profile, Path::new(path), report, &args["client"])?;
                Ok(json!(true))
            }
            "prepare_certificate" => self.start(true),
            "stop" => {
                self.stop();
                self.poll()
            }
            "install_certificate" => {
                ensure!(
                    self.cert().is_file(),
                    "请先生成证书 / Generate certificate first"
                );
                let thumb = platform::thumbprint(&self.cert())?;
                platform::install_certificate_elevated(&self.cert())?;
                self.settings["installedCa"] = json!(thumb);
                write_json(&self.profile.join("cpv-settings.json"), &self.settings)?;
                self.poll()
            }
            "remove_certificate" => {
                let thumb = self.settings["installedCa"]
                    .as_str()
                    .ok_or_else(|| anyhow::anyhow!("没有本程序安装记录 / No owned certificate"))?
                    .to_string();
                ensure!(
                    thumb.len() == 40 && thumb.chars().all(|c| c.is_ascii_hexdigit()),
                    "Invalid thumbprint"
                );
                platform::remove_certificate(&thumb)?;
                self.settings.as_object_mut().unwrap().remove("installedCa");
                write_json(&self.profile.join("cpv-settings.json"), &self.settings)?;
                self.poll()
            }
            "steam_options" => Ok(json!(self.bridge()?)),
            "launch_game" => {
                let state = self.poll()?;
                ensure!(
                    state["ready"] == true && state["trusted"] == true,
                    "请先开启代理并信任证书 / Start proxy and trust certificate first"
                );
                ensure!(
                    self.root().join("steam-bridge.exe").exists(),
                    "请先配置 Steam 启动选项 / Configure Steam launch options first"
                );
                platform::open_steam()?;
                Ok(json!(true))
            }
            "shutdown" => {
                self.stop();
                Ok(json!(true))
            }
            _ => bail!("Unknown method: {method}"),
        }
    }
}
impl Drop for Host {
    fn drop(&mut self) {
        if self.child.is_some() {
            self.stop();
        }
    }
}
fn default_profile() -> Result<PathBuf> {
    if let Some(path) = std::env::var_os("CPV_PROFILE") {
        return Ok(PathBuf::from(path));
    }
    let mut candidates = Vec::new();
    if let Some(path) = std::env::var_os("LOCALAPPDATA") {
        candidates.push(PathBuf::from(path).join("CPV/RustProfile"));
    }
    if let Ok(path) = std::env::current_exe() {
        if let Some(dir) = path.parent() {
            candidates.push(dir.join(".CPV/Profile"));
        }
    }
    if let Some(path) = std::env::var_os("APPDATA") {
        candidates.push(PathBuf::from(path).join("CPV/RustProfile"));
    }
    for path in candidates {
        if fs::create_dir_all(&path).is_err() {
            continue;
        }
        let probe = path.join(format!(".cpv-write-check-{}", std::process::id()));
        if let Ok(file) = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&probe)
        {
            drop(file);
            let _ = fs::remove_file(probe);
            return Ok(path);
        }
    }
    bail!(
        "没有可写的配置目录，请设置 CPV_PROFILE / No writable configuration directory; set CPV_PROFILE"
    )
}
fn main() {
    #[cfg(windows)]
    {
        let args: Vec<_> = std::env::args_os().skip(1).collect();
        if args
            .first()
            .is_some_and(|arg| arg == "--install-certificate")
        {
            let code = if args.len() == 4 {
                platform::elevated_certificate_helper(
                    Path::new(&args[1]),
                    &args[2].to_string_lossy(),
                    &args[3].to_string_lossy(),
                )
            } else {
                87
            };
            std::process::exit(code as i32);
        }
    }

    let profile = match default_profile() {
        Ok(p) => p,
        Err(e) => {
            eprintln!("CPV startup: {e:#}");
            return;
        }
    };
    let diagnostic_dir = diagnostics::directory(&profile);
    diagnostics::record(
        &diagnostic_dir,
        "core.jsonl",
        "startup",
        json!({"version":diagnostics::VERSION,"os":std::env::consts::OS,"architecture":std::env::consts::ARCH}),
    );
    let mut host = match Host::new(profile) {
        Ok(h) => h,
        Err(e) => {
            diagnostics::record(
                &diagnostic_dir,
                "core.jsonl",
                "startup_error",
                json!({"error":diagnostics::safe(&format!("{e:#}"))}),
            );
            eprintln!("CPV startup: {e:#}");
            return;
        }
    };
    let input = io::stdin();
    let mut output = io::BufWriter::new(io::stdout().lock());
    for line in input.lock().lines() {
        let Ok(line) = line else { break };
        if line.len() > 8 * 1024 * 1024 {
            break;
        }
        let request: Value = match serde_json::from_str(&line) {
            Ok(v) => v,
            Err(_) => continue,
        };
        let method = request["method"].as_str().unwrap_or("");
        let started = std::time::Instant::now();
        let response = match host.request(method, request["args"].clone()) {
            Ok(v) => json!({"id":request["id"],"result":v}),
            Err(e) => json!({"id":request["id"],"error":format!("{e:#}")}),
        };
        if response.get("error").is_some()
            || (host.settings["diagnostics"] == true && !["state", "catalog"].contains(&method))
        {
            diagnostics::record(
                &diagnostic_dir,
                "core.jsonl",
                "request",
                json!({"method":method,"ok":response.get("error").is_none(),"elapsed_ms":started.elapsed().as_millis(),"error":response.get("error").and_then(Value::as_str).map(diagnostics::safe)}),
            );
        }
        if serde_json::to_writer(&mut output, &response).is_err()
            || writeln!(output).is_err()
            || output.flush().is_err()
        {
            break;
        }
        if method == "shutdown" {
            break;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn theme_settings_validate_nested_presets() {
        let valid = json!([{"name":"夜间","appearance":{
            "theme":"dark", "accent":0, "backgroundFit":"contain",
            "backgroundOverlayColor":"#123456", "backgroundBlur":12.0,
            "scheduledTheme":true, "dayHour":7, "nightHour":19,
            "backgroundVideo":null, "backgroundVideoPreview":null
        }}]);
        assert!(validate_appearance_setting("themePresets", &valid).is_ok());
        let invalid = json!([{"name":"bad","appearance":{"backgroundBlur":100}}]);
        assert!(validate_appearance_setting("themePresets", &invalid).is_err());
        assert!(validate_appearance_setting("dayHour", &json!(24)).is_err());
    }
    fn profile(label: &str) -> PathBuf {
        let p = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../build/rust-tests")
            .join(format!(
                "{label}-{}-{}",
                std::process::id(),
                (now() * 1000000.) as u64
            ));
        fs::create_dir_all(&p).unwrap();
        p.canonicalize().unwrap()
    }
    #[test]
    fn atlas_distinguishes_samples_empty_live_events_and_invalid_snapshots() {
        let p = profile("event-source");
        let host = Host::new(p).unwrap();
        assert_eq!(host.atlas_view()["eventSource"], "sample");
        let file = host.root().join("atlas-events.json");
        write_json(
            &file,
            &json!({"events":[],"stations":[], "warId":802, "updated":1700000000,
                    "storyBeatId32":961985913, "globalResources":[{"id32":194773219, "currentValue":30}]}),
        )
        .unwrap();
        let live = host.atlas_view();
        assert_eq!(live["eventSource"], "snapshot");
        assert_eq!(live["storyBeatId32"], 961985913);
        assert_eq!(live["globalResources"][0]["currentValue"], 30);
        assert_eq!(live["events"], json!([]));
        assert_eq!(live["warId"], 802);
        assert_eq!(live["eventsUpdated"].as_f64(), Some(1700000000.0));
        write_json(
            &file,
            &json!({"events":[{"effectIds":["bad id"]}], "stations":[]}),
        )
        .unwrap();
        let fallback = host.atlas_view();
        assert_eq!(fallback["eventSource"], "sample");
        assert!(fallback.get("eventsUpdated").is_none());
    }
    #[test]
    fn editor_drafts_are_private_per_planet_and_never_publish() {
        let p = profile("editor-drafts");
        let mut host = Host::new(p.clone()).unwrap();
        let original = host.targets.clone();
        let draft = json!({"schema":1,"target":{"planet":2,"effects":[9001],"campaign_type":4},"trialTypes":[156]});
        host.request("editor_draft", json!({"planet":2,"draft":draft}))
            .unwrap();
        assert_eq!(
            host.request("editor_draft", json!({"planet":2})).unwrap(),
            draft
        );
        assert_eq!(
            host.request("editor_drafts", json!({})).unwrap(),
            json!([2])
        );
        assert_eq!(
            host.request("bootstrap", json!({})).unwrap()["draftIds"],
            json!([2])
        );
        assert!(
            host.request("editor_draft", json!({"planet":64}))
                .unwrap()
                .is_null()
        );
        assert!(
            host.request("editor_draft", json!({"planet":64,"draft":draft}))
                .is_err()
        );
        assert!(
            host.request("editor_draft", json!({"planet":"../settings"}))
                .is_err()
        );
        assert_eq!(host.targets, original);
        assert!(!p.join("war-targets.json").exists());
        assert!(!p.join("war-proxy/plan.json").exists());
        assert!(!p.join("war-proxy/buzzard-trial.json").exists());
        host.request("editor_draft", json!({"planet":2,"draft":null}))
            .unwrap();
        assert!(!p.join("editor-drafts/2.json").exists());
        assert!(host.draft_ids().is_empty());
    }
    #[test]
    fn plan_transfer_roundtrip_preview_merge_replace_and_undo() {
        let p = profile("share");
        let mut host = Host::new(p.clone()).unwrap();
        let path = p.join("share.json");
        let terrain = json!({"build":27243501,"warId":801,"layoutVersion":731,"changes":[
            {"targetIndex":1,"expectedSettingsHash":3621417917u32,"sourceSettingsHash":1797727633}
        ]});
        host.request("terrain", json!({"plan":terrain})).unwrap();
        host.request(
            "save_target",
            json!({"target":{"planet":1,"effects":[1437]}}),
        )
        .unwrap();
        host.request("galaxy", json!({"options":{"poll":15}}))
            .unwrap();
        host.request("export", json!({"path":path})).unwrap();
        let file = read_json(&path).unwrap();
        assert_eq!(file["terrain"], terrain);
        assert_eq!(file["galaxy"]["poll"], 15);
        let before = host
            .request("preview_import", json!({"path":path}))
            .unwrap()["current"]
            .clone();
        let newer = json!({"schema":2,"targets":[{"planet":2,"effects":[1438]}]});
        let merged = host
            .request(
                "import",
                json!({"document":newer,"mode":"merge","expected":before}),
            )
            .unwrap();
        assert_eq!(merged.as_array().unwrap().len(), 2);
        assert_eq!(host.request("terrain", json!({})).unwrap()["plan"], terrain);
        assert_eq!(host.galaxy["poll"], 15);
        assert!(
            host.request("import", json!({"document":newer,"expected":before}))
                .is_err()
        );
        assert_eq!(
            host.request("undo_import", json!({})).unwrap(),
            before["targets"]
        );
        let replaced = host
            .request("import", json!({"document":newer,"mode":"replace"}))
            .unwrap();
        assert_eq!(replaced.as_array().unwrap().len(), 1);
        assert_eq!(replaced[0]["planet"], 2);
        let mut bad = file.clone();
        bad["terrain"]["warId"] = json!(99);
        assert!(host.request("import", json!({"document":bad})).is_err());
        assert_eq!(host.targets, replaced);
        assert_eq!(host.request("terrain", json!({})).unwrap()["plan"], terrain);
        host.request("terrain", json!({"plan":null})).unwrap();
        assert!(host.request("undo_import", json!({})).is_err());
        host.request("import", json!({"document":terrain,"mode":"merge"}))
            .unwrap();
        assert_eq!(host.targets, replaced);
        assert_eq!(host.request("terrain", json!({})).unwrap()["plan"], terrain);
        host.request("undo_import", json!({})).unwrap();
        assert!(host.request("terrain", json!({})).unwrap()["plan"].is_null());
    }
    #[test]
    fn cached_terrain_is_native_and_invalid_changes_do_not_overwrite_a_plan() {
        let mut host = Host::new(profile("terrain")).unwrap();
        let original = json!({"warId": 800, "layoutVersion": 759, "planets": [
            {"index":41, "nameHash": 123, "settingsHash": 357264243}]});
        host.request("save_planet_catalog", original).unwrap();
        let state = host.request("terrain", json!({})).unwrap();
        assert_eq!(state["captured"], true);
        assert_eq!(
            state["snapshot"]["planetInfos"][0],
            json!({"index":41, "settingsHash":357264243})
        );
        let good = json!({"build":27243501, "warId":800, "layoutVersion":759, "changes":[
            {"targetIndex":41, "expectedSettingsHash":357264243, "sourceSettingsHash":499915819}]});
        host.request("terrain", json!({"plan":good})).unwrap();
        assert!(
            host.request("terrain", json!({"plan":{"changes":[]}}))
                .is_err()
        );
        assert_eq!(host.request("terrain", json!({})).unwrap()["plan"], good);
        host.request("terrain", json!({"plan":null})).unwrap();
        assert!(host.request("terrain", json!({})).unwrap()["plan"].is_null());
    }
    #[test]
    fn migrate_only_customization_ids() {
        let mut v = json!({"items":[{"mixId":1531812051}],"customization":[{"slots":[1531812051,0]}],
                         "attachmentChanges":[{"weapon":1531812051,"from":1531812051,"to":32}]});
        migrate_attachment_ids(&mut v);
        assert_eq!(v["items"][0]["mixId"], 1531812051);
        assert_eq!(v["attachmentChanges"][0]["weapon"], 1531812051);
        assert_eq!(v["attachmentChanges"][0]["from"], 3001259111u32);
        assert_eq!(v["customization"][0]["slots"], json!([3001259111u32, 0]));
    }

    #[test]
    fn independent_planets_keep_selections_across_both_editors() {
        let p = profile("multi-buzzard");
        let mut host = Host::new(p.clone()).unwrap();
        let a = json!({"enabled":true,"planet":64,"types":[20]});
        let b = json!({"enabled":true,"planet":198,"types":[20,156]});
        host.request("buzzard_trial", a.clone()).unwrap();
        host.request(
            "save_target",
            json!({"target":{"planet":198,"effects":[1413]}, "trialTypes":[20,156]}),
        )
        .unwrap();
        drop(host);
        let mut host = Host::new(p).unwrap();
        let saved = host.request("buzzard_trial", json!({})).unwrap();
        assert_eq!(saved["others"], json!([a]));
        assert_eq!(saved["types"], b["types"]);
        host.request(
            "save_target",
            json!({"target":{"planet":64,"effects":[]}, "trialTypes":[]}),
        )
        .unwrap();
        let active = host.request("buzzard_trial", json!({})).unwrap();
        assert_eq!(active["enabled"], false);
        assert_eq!(active["others"], json!([b]));
        assert_eq!(host.request("buzzard_trial", b.clone()).unwrap(), b);
    }
    #[test]
    fn temporary_buzzard_choices_round_trip_without_becoming_effect_ids() {
        let p = profile("buzzard-editor");
        let mut host = Host::new(p.clone()).unwrap();
        let boot = host.request("bootstrap", json!({})).unwrap();
        assert_eq!(boot["buzzardOptions"].as_array().unwrap().len(), 8);
        let target = json!({"planet":64, "effects":[1413,1413], "explicit_effects":true});
        let saved = host
            .request(
                "save_target",
                json!({
                    "target": target, "trialTypes":[156,20,156]
                }),
            )
            .unwrap();
        assert_eq!(saved[0]["effects"], json!([1413]));
        assert!(saved[0].get("trialTypes").is_none());
        let expected = json!({"enabled":true,"planet":64,"types":[20,156]});
        assert_eq!(host.request("buzzard_trial", json!({})).unwrap(), expected);
        for bad in [
            json!({"target":target, "trialTypes":[168]}),
            json!({"target":{"planet":198, "effects":[]}, "trialTypes":[]}),
            json!({"target":{"planet":64, "effects":(1..=31).collect::<Vec<_>>()}, "trialTypes":[20,155]}),
            json!({"target":{"planet":64, "effects":(1..=32).collect::<Vec<_>>()}, "trialTypes":[20]}),
        ] {
            assert!(host.request("save_target", bad).is_err());
        }
        assert_eq!(host.targets, saved);
        drop(host);
        let mut host = Host::new(p.clone()).unwrap();
        assert_eq!(
            host.request("bootstrap", json!({})).unwrap()["buzzardTrial"],
            expected
        );
        host.request("export", json!({"path":p.join("plan.json")}))
            .unwrap();
        assert_eq!(
            read_json(&p.join("plan.json")).unwrap(),
            json!({"schema":2, "targets":saved})
        );
        host.request("save_target", json!({"target":target, "trialTypes":[]}))
            .unwrap();
        assert_eq!(
            host.request("buzzard_trial", json!({})).unwrap()["enabled"],
            false
        );
    }
    #[test]
    fn buzzard_fits_last_slot_and_explicit_rearm_still_counts() {
        let mut h = Host::new(profile("buzzard-last-slot")).unwrap();
        let target = json!({"planet":64,"effects":(1..=31).collect::<Vec<_>>()});
        h.request("save_target", json!({"target":target,"trialTypes":[20]}))
            .unwrap();
        let trial = json!({"planet":64,"enabled":true,"types":[],"itemIds":[3281702796_u32]});
        let saved = h.request("buzzard_trial", trial).unwrap();
        assert_eq!(saved["types"], json!([20]));
        for types in [json!([20, 155]), json!([3])] {
            assert!(
                h.request(
                    "buzzard_trial",
                    json!({"planet":64,"enabled":true,"types":types})
                )
                .is_err()
            );
        }
        assert_eq!(h.request("buzzard_trial", json!({})).unwrap(), saved);
    }
    #[test]
    fn catalogue_wide_trial_keeps_user_items_and_automatic_companions() {
        let p = profile("trial-entire-table");
        let mut h = Host::new(p.clone()).unwrap();
        let table = h.request("trial_catalog", json!({})).unwrap();
        assert_eq!(table["entries"].as_array().unwrap().len(), 167);
        let saved = h
            .request(
                "buzzard_trial",
                json!({
                    "planet":64,"enabled":true,"types":[1,3,20,54,155,167],
                    "itemIds":[3281702796_i64,1982351727,4294967295_i64,4294967295_i64]
                }),
            )
            .unwrap();
        assert_eq!(saved["types"], json!([1, 3, 20, 54, 155, 167]));
        assert_eq!(saved["itemIds"], json!([4294967295_i64]));
        assert_eq!(
            atlas::occupied_slots(
                &[json!(9014), json!(9008)],
                saved["types"].as_array().unwrap()
            ),
            6
        );
        assert_eq!(
            atlas::occupied_slots(&[], &[json!(3), json!(19), json!(20)]),
            4
        );
        h.request(
            "save_target",
            json!({"target":{"planet":64,"effects":[]},"trialTypes":[1,167]}),
        )
        .unwrap();
        let updated = h.request("buzzard_trial", json!({})).unwrap();
        assert_eq!(updated["itemIds"], json!([4294967295_i64]));
        let invalid = json!({"planet":64,"enabled":true,"types":(1..=32).collect::<Vec<_>>()});
        assert!(h.request("buzzard_trial", invalid).is_err());
        assert_eq!(h.request("buzzard_trial", json!({})).unwrap(), updated);
        drop(h);
        let mut h = Host::new(p.clone()).unwrap();
        assert_eq!(h.request("buzzard_trial", json!({})).unwrap(), updated);
        h.request("export", json!({"path":p.join("export.json")}))
            .unwrap();
        assert!(
            !read_json(&p.join("export.json"))
                .unwrap()
                .to_string()
                .contains("itemIds")
        );
        drop(h);
        // The test harness owns this disposable profile.
    }
    #[test]
    fn local_trial_is_independent_of_plan_backups_and_inventory() {
        let p = profile("buzzard");
        let mut h = Host::new(p.clone()).unwrap();
        let initial = h.request("buzzard_trial", json!({})).unwrap();
        assert_eq!(
            initial,
            json!({"enabled": false, "planet": null, "types": []})
        );
        let active = json!({"enabled": true, "planet": 198, "types": [20, 156]});
        let saved = h
            .request(
                "buzzard_trial",
                json!({
                    "enabled": true, "planet": 198, "types": [156, 20, 156], "effects": [123]
                }),
            )
            .unwrap();
        assert_eq!(saved, active);
        for bad in [json!([]), json!([168]), json!([999]), json!(["156"])] {
            let mut invalid = active.clone();
            invalid["types"] = bad;
            assert!(h.request("buzzard_trial", invalid).is_err());
        }
        assert!(
            h.request("buzzard_trial", json!({"enabled":true,"types":[20]}))
                .is_err()
        );
        assert!(!h.root().join("inventory-preview.json").exists());
        assert!(!p.join("war-targets.json").exists());
        h.persist(json!([{"planet":198, "effects":[1413]}]))
            .unwrap();
        h.plan(false).unwrap();
        let plan = read_json(&h.root().join("plan.json")).unwrap();
        assert_eq!(plan["targets"][0]["effects"], json!([1413]));
        assert!(plan.get("buzzard_trial").is_none());
        drop(h);
        let mut h = Host::new(p).unwrap();
        assert_eq!(h.request("buzzard_trial", json!({})).unwrap(), active);
        h.request("buzzard_trial", initial.clone()).unwrap();
        assert_eq!(h.request("buzzard_trial", json!({})).unwrap(), initial);
    }
    #[test]
    fn variant_plan_keeps_keys_and_uses_embedded_member_definitions() {
        let p = profile("variant");
        let mut h = Host::new(p.clone()).unwrap();
        let mut ids = vec![1244, 1386, 1244];
        ids.extend(1..=30);
        let saved = h
            .persist(json!([{
                "planet": 64, "effects": ids,
                "variant_groups": ["variant-1244", "variant-1244"],
                "variant_definitions": {"variant-1244": []}
            }]))
            .unwrap();
        assert_eq!(saved[0]["effects"].as_array().unwrap().len(), 32);
        assert_eq!(saved[0]["variant_groups"], json!(["variant-1244"]));
        assert_eq!(saved[0]["explicit_effects"], true);
        assert!(saved[0].get("variant_definitions").is_none());
        for key in ["variant-1244", "unknown"] {
            assert!(
                h.persist(json!([{
                    "planet": 64, "effects": [1244], "variant_groups": [key]
                }]))
                .is_err()
            );
        }
        h.plan(false).unwrap();
        let plan = read_json(&h.root().join("plan.json")).unwrap();
        assert_eq!(plan["targets"], saved);
        assert_eq!(
            plan["variant_definitions"]["variant-1244"],
            json!([
                {"id":1244, "effectType":40, "nameHash":1933807093},
                {"id":1386, "effectType":71, "nameHash":605870314}
            ])
        );
        drop(h);
        assert_eq!(Host::new(p).unwrap().targets, saved);
    }
    #[test]
    fn saved_state_survives_restart_without_starting_proxy() {
        let p = profile("persist");
        {
            let mut h = Host::new(p.clone()).unwrap();
            assert_eq!(h.poll().unwrap()["active"], false);
            h.persist(json!([{"planet":64,"effects":[1346,1431]}]))
                .unwrap();
            h.request(
                "settings",
                json!({
                    "language":"en","theme":"dark","material":"frosted",
                    "colorSource":"custom","palette":"vibrant","customColor":"#1778FF",
                    "customColorOpacity":0.8,"wallpaperOpacity":0.5,
                    "cardImages":{"64":"cover.png"}
                }),
            )
            .unwrap();
            assert!(h.request("settings", json!({"opacity":2})).is_err());
            assert!(h.request("settings", json!({"customColor":"#12"})).is_err());
            assert!(
                h.request("settings", json!({"cardImages":{"bad":"cover.png"}}))
                    .is_err()
            );
        }
        let mut h = Host::new(p.clone()).unwrap();
        assert_eq!(h.targets[0]["effects"], json!([1346, 1431]));
        assert_eq!(h.settings["language"], "en");
        assert_eq!(h.settings["customColor"], "#1778FF");
        assert_eq!(h.settings["customColorOpacity"], 0.8);
        assert_eq!(h.settings["cardImages"]["64"], "cover.png");
        assert_eq!(h.poll().unwrap()["active"], false);
        drop(h);
        let settings_path = p.join("cpv-settings.json");
        let mut old_settings = read_json(&settings_path).unwrap();
        old_settings["material"] = json!("liquid");
        write_json(&settings_path, &old_settings).unwrap();
        let h = Host::new(p.clone()).unwrap();
        assert_eq!(h.settings["material"], "frosted");
        assert_eq!(h.settings["cardImages"]["64"], "cover.png");
        assert!(!p.join("war-proxy/steam-proxy.ini").exists());
        assert!(!h.cert().exists());
    }
    #[test]
    fn invalid_plan_preserves_saved_document() {
        let p = profile("invalid");
        let mut h = Host::new(p.clone()).unwrap();
        h.persist(json!([{"planet":1,"effects":[]}])).unwrap();
        let before = fs::read(p.join("war-targets.json")).unwrap();
        assert!(h.persist(json!([{"planet":-1,"effects":[]}])).is_err());
        assert_eq!(fs::read(p.join("war-targets.json")).unwrap(), before);
    }
    #[test]
    fn steam_option_never_uses_verbatim_prefix() {
        assert_eq!(
            steam_option_path(Path::new(r"\\?\C:\CPV\war-proxy\steam-bridge.exe")),
            r"C:\CPV\war-proxy\steam-bridge.exe"
        );
        assert_eq!(
            steam_option_path(Path::new(r"C:\CPV\steam-bridge.exe")),
            r"C:\CPV\steam-bridge.exe"
        );
        assert_eq!(
            steam_option_path(Path::new(r"\\server\share\steam-bridge.exe")),
            r"\\server\share\steam-bridge.exe"
        );
        let long = format!("C:\\{}\\steam-bridge.exe", "a".repeat(240));
        assert_eq!(
            steam_option_path(Path::new(&format!(r"\\?\{long}"))),
            format!(r"\\?\{long}")
        );
    }
    #[cfg(windows)]
    #[test]
    fn profile_exclusive_lock() {
        let p = profile("lock");
        let h = Host::new(p.clone()).unwrap();
        assert!(Host::new(p.clone()).is_err());
        drop(h);
        assert!(Host::new(p).is_ok());
    }
    #[test]
    fn corrupt_preferences_are_not_overwritten() {
        let p = profile("bad-settings");
        write_json(&p.join("cpv-settings.json"), &json!({"accent":99})).unwrap();
        assert!(Host::new(p.clone()).is_err());
        assert_eq!(
            read_json(&p.join("cpv-settings.json")).unwrap()["accent"],
            99
        );
    }
}

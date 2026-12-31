//! Share planet, galaxy and terrain settings, keeping personal data out of files.
use super::*;

fn merge_rows(old: &Value, new: &Value, key: &str) -> Value {
    let mut rows = old.as_array().cloned().unwrap_or_default();
    for row in new.as_array().into_iter().flatten() {
        if let Some(existing) = rows.iter_mut().find(|r| r[key] == row[key]) {
            *existing = row.clone();
        } else {
            rows.push(row.clone());
        }
    }
    Value::Array(rows)
}

fn file_arg(args: &Value) -> Result<&Path> {
    Ok(Path::new(args["path"].as_str().context("Missing path")?))
}

impl Host {
    fn transfer_snapshot(&self) -> Result<Value> {
        let mut doc = atlas::document(&self.targets, &self.galaxy);
        let path = self.root().join("terrain-plan.json");
        if path.exists() {
            let plan = read_json(&path)?;
            if !plan.is_null() {
                doc["terrain"] = plan;
            }
        }
        Ok(doc)
    }

    fn transfer_clean(&self, input: &Value) -> Result<Value> {
        ensure!(input.is_object(), "无效方案 / Invalid plan");
        if let Some(version) = input.get("schema") {
            ensure!(version == 2, "不支持的方案版本 / Unsupported schema");
        }
        let mut doc = json!({"schema":2});
        if input.get("targets").is_some() {
            doc["targets"] = import_document(input.clone())?;
        }
        if [
            "galaxy",
            "global_effects",
            "disabled_global_effects",
            "effect_value_overrides",
        ]
        .iter()
        .any(|k| input.get(k).is_some())
            || input["options"].get("openDormantPlanets").is_some()
        {
            doc["galaxy"] = atlas::import_options(input)?;
        }
        // Standalone terrain JSON from the existing offline preview.
        let terrain = input
            .get("terrain")
            .or_else(|| input.get("changes").map(|_| input));
        if let Some(plan) = terrain {
            let (reference, _) = terrain::reference(&self.root())?;
            doc["terrain"] = terrain::validate(plan, &reference)?;
        }
        ensure!(
            doc.as_object().unwrap().len() > 1,
            "文件不含星球、地形或全星系设置 / No plan sections"
        );
        Ok(doc)
    }

    fn transfer_install(&mut self, next: &Value, old: &Value) -> Result<Value> {
        let path = self.root().join("terrain-plan.json");
        let change_terrain = next["terrain"] != old["terrain"];
        let change_plan = next["targets"] != old["targets"] || next["galaxy"] != old["galaxy"];
        if change_terrain {
            write_json(&path, &next["terrain"])?;
        }
        if change_plan {
            if let Err(err) = self.apply_document(next.clone()) {
                // persist_validated can fail after the main file was replaced.
                self.targets = old["targets"].clone();
                self.galaxy = atlas::import_options(old)?;
                if change_terrain {
                    write_json(&path, &old["terrain"])?;
                }
                let saved = self.profile.join("war-targets.json");
                write_json(&saved, &atlas::document(&self.targets, &self.galaxy))?;
                if self.child.is_some() && !self.preparing {
                    self.plan(false)?;
                }
                return Err(err);
            }
        }
        Ok(self.targets.clone())
    }

    pub(super) fn transfer(&mut self, method: &str, args: &Value) -> Result<Value> {
        let current = self.transfer_snapshot()?;
        let backup = self.profile.join("last-plan-import.json");
        if method == "undo_import" {
            let record = read_json(&backup)?;
            ensure!(
                record["after"] == current,
                "导入后方案已更改，未撤销 / Settings changed after import"
            );
            let before = self.transfer_clean(&record["before"])?;
            ensure!(before["targets"].is_array(), "Invalid import backup");
            return self.transfer_install(&before, &current);
        }
        let raw = match args.get("document") {
            Some(doc) => doc.clone(),
            None if matches!(method, "export" | "preview_export") => current.clone(),
            None => read_json(file_arg(args)?)?,
        };
        if method.starts_with("preview_") {
            let mut source = raw;
            let mut warning = None;
            if let Some(plan) = source.get("terrain") {
                if let Err(err) = terrain::validate(plan, &terrain::reference(&self.root())?.0) {
                    warning = Some(err.to_string());
                    source.as_object_mut().unwrap().remove("terrain");
                }
            }
            let doc = self.transfer_clean(&source)?;
            return Ok(json!({"document":doc, "current":current, "warning":warning}));
        }
        let doc = self.transfer_clean(&raw)?;
        if method == "export" {
            let path = file_arg(args)?;
            if let Ok(dest) = path.canonicalize() {
                let profile = self.profile.canonicalize()?;
                ensure!(
                    !dest.starts_with(profile.join("war-proxy"))
                        && ![
                            "war-targets.json",
                            "war-targets.backup.json",
                            "last-plan-import.json",
                            "cpv-settings.json"
                        ]
                        .iter()
                        .any(|p| dest == profile.join(p)),
                    "请勿覆盖运行配置 / Choose a different export file"
                );
            }
            write_json(path, &doc)?;
            return Ok(json!(true));
        }
        let mode = args
            .get("mode")
            .and_then(Value::as_str)
            .unwrap_or("replace");
        ensure!(matches!(mode, "merge" | "replace"), "Invalid import mode");
        let merge = mode == "merge";
        let mut next = current.clone();
        if let Some(rows) = doc.get("targets") {
            next["targets"] = if merge {
                validate_targets(&merge_rows(&current["targets"], rows, "planet"))?
            } else {
                rows.clone()
            };
            let trials = buzzard_trial(&self.root(), json!({}))?;
            for trial in
                std::iter::once(&trials).chain(trials["others"].as_array().into_iter().flatten())
            {
                if trial["enabled"] == true {
                    if let Some(row) = rows
                        .as_array()
                        .unwrap()
                        .iter()
                        .find(|r| r["planet"] == trial["planet"])
                    {
                        ensure_trial_capacity(row, trial)?;
                    }
                }
            }
        }
        if let Some(opts) = doc.get("galaxy") {
            next["galaxy"] = opts.clone();
        }
        if let Some(plan) = doc.get("terrain") {
            let mut plan = plan.clone();
            if merge && !current["terrain"].is_null() {
                let reference = terrain::reference(&self.root())?.0;
                let local = terrain::validate(&current["terrain"], &reference)
                    .context("本机地形已失效，请先清除或选择替换 / Stale local terrain")?;
                ensure!((local["syncBiome"] == true) == (plan["syncBiome"] == true)
                    || local["changes"].as_array().unwrap().iter().all(|r|
                        plan["changes"].as_array().unwrap().iter().any(|n| n["targetIndex"] == r["targetIndex"])),
                    "群系同步选项不同，请使用替换 / Biome options differ. Replace terrain instead.");
                plan["changes"] = merge_rows(&local["changes"], &plan["changes"], "targetIndex");
                plan = terrain::validate(&plan, &reference)?;
            }
            next["terrain"] = plan;
        }
        if next["galaxy"] == json!({}) {
            next.as_object_mut().unwrap().remove("galaxy");
        }
        if let Some(preview) = args.get("expected") {
            ensure!(
                preview == &current,
                "方案已变化，请重新预览 / Plans changed, preview again"
            );
        }
        write_json(&backup, &json!({"before":current, "after":next}))?;
        self.transfer_install(&next, &current)
    }
}

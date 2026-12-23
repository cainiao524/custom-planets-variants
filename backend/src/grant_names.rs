//! Display-only index. Never change the IDs or parameters sent to the game.
use crate::{atlas, read_json};
use serde_json::{Value, json};
use std::{collections::BTreeMap, path::Path};

pub(super) struct GrantNames {
    official: BTreeMap<u32, Value>,
    trials: BTreeMap<u32, &'static Value>,
    observed: BTreeMap<u32, u32>,
}

fn id(value: &Value) -> Option<u32> {
    u32::try_from(value.as_u64()?).ok().filter(|x| *x != 0)
}

fn searchable(row: &mut Value, mix: u32, trial: Option<&Value>) {
    row["mixId"] = json!(mix);
    let mut aliases = row["aliases"].as_array().cloned().unwrap_or_default();
    let mut names = vec![json!(mix.to_string()), json!(format!("0x{mix:08X}"))];
    if let Some(item) = trial {
        for key in ["rawName", "zh", "name"] {
            names.push(item[key].clone());
        }
    }
    for name in names {
        if name.as_str().is_some_and(|s| !s.is_empty()) && !aliases.contains(&name) {
            aliases.push(name);
        }
    }
    row["aliases"] = Value::Array(aliases);
}

impl GrantNames {
    pub fn new(meta: &mut Value, profile: &Path, public: Option<&Value>) -> Self {
        let mut trials = BTreeMap::new();
        let mut items = BTreeMap::new();
        for item in atlas::trial_catalog() {
            if let Some(mix) = id(&item["mixId"]) {
                trials.insert(mix, item);
                if let Some(item_id) = id(&item["itemId"]) {
                    items.insert(item_id, mix);
                }
            }
        }
        let mut official = BTreeMap::new();
        for row in meta["effects"].as_array_mut().unwrap() {
            if row["effectType"] != 32 {
                continue;
            }
            let Some(mix) = id(&row["mixId"]) else {
                continue;
            };
            searchable(row, mix, trials.get(&mix).copied());
            // Preserve the first title for shared grants, not a numbered variant.
            official.entry(mix).or_insert_with(|| row.clone());
        }
        // A later build can assign a new MixID to a known category-10 item.
        // Never infer a name when multiple live items share that MixID.
        let mut observed = BTreeMap::new();
        {
            let game = read_json(&profile.join("war-proxy/item-catalog.json")).unwrap_or_default();
            let catalog = public.unwrap_or(&game);
            for pair in catalog["trialItems"].as_array().into_iter().flatten() {
                let (Some(item), Some(mix)) = (id(&pair[0]), id(&pair[1])) else {
                    continue;
                };
                observed
                    .entry(mix)
                    .and_modify(|old| {
                        if *old != item {
                            *old = 0;
                        }
                    })
                    .or_insert(item);
            }
        }
        observed.retain(|_, item| {
            if let Some(mix) = items.get(item) {
                *item = *mix;
                true
            } else {
                false
            }
        });
        Self {
            official,
            trials,
            observed,
        }
    }

    pub fn resolve(&self, row: &mut Value) {
        let effect = row["id"].clone();
        // The common WEAPONS EXPERIMENTATION title cannot identify a grant.
        row["name"] = json!(format!("临时配发 #{effect}（战备待识别）"));
        row["englishName"] = json!(format!("Temporary stratagem #{effect} (unidentified)"));
        row.as_object_mut().unwrap().remove("translation_source");
        let Some(mix) = id(&row["stratagemMixId"]) else {
            return;
        };
        let direct = self.trials.get(&mix);
        let trial = direct
            .or_else(|| self.observed.get(&mix).and_then(|m| self.trials.get(m)))
            .copied();
        searchable(row, mix, trial);
        if let Some(template) = self.official.get(&mix) {
            // Copy display fields only. Old effect IDs, values, flags and use counts
            // must never follow the name into an unrelated live definition.
            for key in ["name", "englishName", "aliases"] {
                row[key] = template[key].clone();
            }
            row["translation_source"] = json!("官方配发 MixID");
        } else if let Some(item) = trial {
            let zh = item["zh"].as_str().unwrap();
            let en = item["name"].as_str().unwrap();
            row["name"] = json!(format!("临时配发：{zh}"));
            row["englishName"] = json!(format!("Temporary stratagem: {en}"));
            row["translation_source"] = if direct.is_some() {
                json!("战备 MixID")
            } else {
                json!("实时物品目录 ItemID")
            };
        } else {
            return;
        }
        row["autoNamed"] = json!(true);
        row.as_object_mut().unwrap().remove("description");
    }
}

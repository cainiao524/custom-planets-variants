//! Only structured numeric grant definitions cross the archive
//! boundary. Neither exported plans nor the game proxy are archive sources.
use crate::{atlas, atomic_write, grant_names::GrantNames, official, read_json};
use anyhow::{Context, Result, ensure};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::Path,
};

#[cfg(test)]
#[path = "grant_archive_tests.rs"]
mod tests;

const BASE: u32 = 1_000_000;
const SPAN: u32 = 1_000_000;
const FILE: &str = "grant-archive.json";
const BACKUP: &str = "grant-archive.backup.json";
const SEED: &str = include_str!("../../assets/grant_archive.json");

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Definition {
    id: u32,
    effect_type: u32,
    gameplay_effect_id32: u32,
    flags: u32,
    name_hash: u32,
    description_fluff_hash: u32,
    #[serde(rename = "descriptionGamePlayLongHash")]
    long_hash: u32,
    #[serde(rename = "descriptionGamePlayShortHash")]
    short_hash: u32,
    value_types: [u32; 2],
    values: [u32; 2],
}
impl Definition {
    fn valid(&self) -> bool {
        self.id > 0
            && self.id <= i32::MAX as u32
            && self.effect_type == 32
            && matches!(self.value_types, [4, 1] | [4, 0])
            && self.values[0] > 0
            && self.values[1] <= 65535
            && (self.value_types[1] != 0 || self.values[1] == 0)
    }
    fn from_public(raw: &Value) -> Option<Self> {
        if raw["effectType"] != 32 {
            return None;
        }
        let mut value = raw.clone();
        for (target, n) in value
            .get_mut("values")?
            .as_array_mut()?
            .iter_mut()
            .zip(raw["values"].as_array()?)
        {
            let x = n.as_f64()?;
            if x.fract() != 0. || x < 0. || x > u32::MAX as f64 {
                return None;
            }
            *target = json!(x as u32);
        }
        for field in [
            "gameplayEffectId32",
            "nameHash",
            "descriptionFluffHash",
            "descriptionGamePlayLongHash",
            "descriptionGamePlayShortHash",
        ] {
            if let Some(x) = value[field]
                .as_i64()
                .filter(|x| (i32::MIN as i64..0).contains(x))
            {
                value[field] = json!(x as u32);
            }
        }
        serde_json::from_value::<Self>(value)
            .ok()
            .filter(Self::valid)
    }
}

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Item {
    item_id: u32,
    category: u32,
    permit_mix_id: u32,
}
impl Item {
    fn valid(&self) -> bool {
        self.item_id > 0
            && matches!(self.category, 0 | 10 | 11)
            && (self.category == 10 || self.permit_mix_id == 0)
    }
}
#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Entry {
    extension_id: u32,
    mix_id: u32,
    uses: u32,
    item: Option<Item>,
    definitions: BTreeSet<Definition>,
}
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Archive(BTreeMap<(u32, u32), Entry>);
#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Document {
    schema: u32,
    entries: Vec<Entry>,
}

fn fixed(mix: u32, uses: u32) -> Option<u32> {
    atlas::data()["extended"]
        .as_array()?
        .iter()
        .find(|v| v[2] == mix && v[3] == uses)
        .and_then(|v| v[0].as_u64())
        .map(|v| v as u32)
}
// Assign by gameplay identity. An event reusing an old ID or changing its
// allowance cannot silently change a previously selected local grant.
fn slot(mix: u32, uses: u32, probe: u32) -> u32 {
    BASE + ((mix as u64 * 37 + uses as u64 * 7919 + probe as u64) % SPAN as u64) as u32
}
fn rows<'a>(v: &'a Value, key: &str) -> impl Iterator<Item = &'a Value> {
    v[key].as_array().into_iter().flatten()
}

impl Archive {
    fn validate(doc: Document) -> Result<Self> {
        ensure!(
            doc.schema == 1 && !doc.entries.is_empty() && doc.entries.len() <= 8192,
            "Invalid archive schema"
        );
        let mut index = Self::default();
        let mut taken = BTreeSet::new();
        let mut count = 0;
        for e in doc.entries {
            let key = (e.mix_id, e.uses);
            let allowed = match fixed(key.0, key.1) {
                Some(id) => e.extension_id == id,
                None => (0..=8192).any(|p| slot(key.0, key.1, p) == e.extension_id),
            };
            ensure!(
                allowed && taken.insert(e.extension_id) && !index.0.contains_key(&key),
                "Invalid or duplicated extension"
            );
            count += e.definitions.len();
            ensure!(
                !e.definitions.is_empty()
                    && count <= 16384
                    && e.definitions
                        .iter()
                        .all(|d| d.valid() && d.values == [key.0, key.1])
                    && e.item.as_ref().is_none_or(Item::valid),
                "Invalid grant"
            );
            index.0.insert(key, e);
        }
        // A claimed displaced slot must really follow a collision.
        for (&(m, u), e) in &index.0 {
            if e.extension_id < BASE {
                continue;
            }
            let expected = (0..=8192)
                .map(|p| slot(m, u, p))
                .find(|id| *id == e.extension_id || !taken.contains(id));
            ensure!(
                expected == Some(e.extension_id),
                "Invalid extension allocation"
            );
        }
        Ok(index)
    }
    fn public_items(snapshot: &Value) -> BTreeMap<u32, Item> {
        let mut index = BTreeMap::new();
        let mut ambiguous = BTreeSet::new();
        for r in rows(snapshot, "grantItems") {
            if let Ok([item_id, mix, category, permit_mix_id]) =
                serde_json::from_value::<[u32; 4]>(r.clone())
            {
                let item = Item {
                    item_id,
                    category,
                    permit_mix_id,
                };
                if item.valid() && index.insert(mix, item).is_some() {
                    ambiguous.insert(mix);
                }
            }
        }
        // Accept pre-2.4 snapshots only for unambiguous category-10 children.
        if snapshot.get("grantItems").is_none() {
            for r in rows(snapshot, "trialItems") {
                if let Ok([item_id, mix]) = serde_json::from_value::<[u32; 2]>(r.clone()) {
                    if item_id > 0
                        && index
                            .insert(
                                mix,
                                Item {
                                    item_id,
                                    category: 10,
                                    permit_mix_id: 0,
                                },
                            )
                            .is_some()
                    {
                        ambiguous.insert(mix);
                    }
                }
            }
            for r in rows(snapshot, "licenseLinks") {
                if let Ok([item, mix, permit]) = serde_json::from_value::<[u32; 3]>(r.clone()) {
                    if let Some(rec) = index.get_mut(&mix).filter(|i| i.item_id == item) {
                        rec.permit_mix_id = permit;
                    }
                }
            }
        }
        index.retain(|m, _| !ambiguous.contains(m));
        index
    }
    fn observe(&mut self, snapshot: &Value) -> Result<()> {
        let items = Self::public_items(snapshot);
        let mut used: BTreeSet<u32> = self.0.values().map(|e| e.extension_id).collect();
        for d in rows(snapshot, "definitions").filter_map(Definition::from_public) {
            let [mix, uses] = d.values;
            if !self.0.contains_key(&(mix, uses)) {
                let extension_id = fixed(mix, uses)
                    .or_else(|| {
                        (0..=8192)
                            .map(|p| slot(mix, uses, p))
                            .find(|id| !used.contains(id))
                    })
                    .context("No available grant ID")?;
                ensure!(used.insert(extension_id), "Extension conflict");
                self.0.insert(
                    (mix, uses),
                    Entry {
                        extension_id,
                        mix_id: mix,
                        uses,
                        item: None,
                        definitions: BTreeSet::new(),
                    },
                );
            }
            let e = self.0.get_mut(&(mix, uses)).unwrap();
            e.definitions.insert(d);
            if let Some(item) = items.get(&mix) {
                Self::improve_item(e, item);
            }
        }
        Ok(())
    }

    fn improve_item(e: &mut Entry, new: &Item) {
        match &mut e.item {
            None => e.item = Some(new.clone()),
            Some(old)
                if old.item_id == new.item_id
                    && old.category == new.category
                    && old.permit_mix_id == 0 =>
            {
                old.permit_mix_id = new.permit_mix_id
            }
            _ => {} // Never substitute a different item under an existing alias.
        }
    }

    fn document(&self) -> Document {
        let mut entries: Vec<_> = self.0.values().cloned().collect();
        entries.sort_by_key(|e| e.extension_id);
        Document { schema: 1, entries }
    }
    pub fn export(&self) -> Result<String> {
        let doc = self.document();
        Self::validate(doc.clone())?;
        let lines = doc
            .entries
            .iter()
            .map(serde_json::to_string)
            .collect::<Result<Vec<_>, _>>()?;
        let data = format!(
            "{{\n  \"schema\": 1,\n  \"entries\": [\n    {}\n  ]\n}}\n",
            lines.join(",\n    ")
        );
        ensure!(data.len() <= 7 * 1024 * 1024, "Archive too large");
        Ok(data)
    }
    fn load(path: &Path) -> Result<Self> {
        Self::validate(serde_json::from_value(read_json(path)?)?)
    }
    fn save(&self, profile: &Path) -> Result<()> {
        let data = self.export()?;
        let path = profile.join(FILE);
        let backup = profile.join(BACKUP);
        if let Ok(previous) = Self::load(&path) {
            if previous == *self && Self::load(&backup).is_ok() {
                return Ok(());
            }
            atomic_write(&backup, previous.export()?.as_bytes())?;
        } else if Self::load(&backup).is_err() {
            atomic_write(&backup, data.as_bytes())?;
        }
        atomic_write(&path, data.as_bytes())
    }
    pub fn open(profile: &Path) -> Result<Self> {
        let path = profile.join(FILE);
        let mut archive = match Self::load(&path) {
            Ok(local) => local,
            Err(_) => {
                if path.try_exists()? {
                    // Keep the damaged bytes for recovery. No automatic deletion.
                    let mut n = 0;
                    loop {
                        let invalid = profile.join(format!("grant-archive.invalid-{n}.json"));
                        if !invalid.try_exists()? {
                            fs::copy(&path, invalid)?;
                            break;
                        }
                        n += 1;
                    }
                }
                Self::load(&profile.join(BACKUP)).unwrap_or_default()
            }
        };
        archive = archive.combined(SEED)?;
        for snapshot in official::history(profile).iter().rev() {
            archive.observe(snapshot)?;
        }
        archive.save(profile)?;
        Ok(archive)
    }
    pub fn record(&mut self, profile: &Path, snapshot: &Value) -> Result<bool> {
        let mut candidate = self.clone();
        candidate.observe(snapshot)?;
        self.commit(profile, candidate)
    }
    fn commit(&mut self, profile: &Path, candidate: Self) -> Result<bool> {
        if candidate == *self {
            return Ok(false);
        }
        candidate.save(profile)?;
        *self = candidate;
        Ok(true)
    }
    pub fn merge(&mut self, profile: &Path, source: &str) -> Result<bool> {
        self.commit(profile, self.combined(source)?)
    }

    fn combined(&self, source: &str) -> Result<Self> {
        ensure!(source.len() <= 960_000, "Remote archive too large");
        let remote = Self::validate(serde_json::from_str(source)?)?;
        let mut next = self.clone();
        for (k, other) in remote.0 {
            if let Some(local) = next.0.get_mut(&k) {
                ensure!(
                    local.extension_id == other.extension_id,
                    "Archive ID conflict"
                );
                if let Some(item) = &other.item {
                    ensure!(
                        local
                            .item
                            .as_ref()
                            .is_none_or(|i| i.category == item.category
                                && i.item_id == item.item_id
                                && (i.permit_mix_id == 0
                                    || item.permit_mix_id == 0
                                    || i.permit_mix_id == item.permit_mix_id)),
                        "Archive item conflict"
                    );
                    Self::improve_item(local, item);
                }
                local.definitions.extend(other.definitions);
            } else {
                next.0.insert(k, other);
            }
        }
        Self::validate(next.document())
    }
    pub fn plan(&self) -> Value {
        let registrations: Vec<_> = self
            .0
            .values()
            .filter(|e| e.extension_id >= BASE)
            .map(|e| {
                let (item, cat) = e.item.as_ref().map_or((0, 0), |i| (i.item_id, i.category));
                json!([e.extension_id, item, e.mix_id, e.uses, cat])
            })
            .collect();
        json!(registrations)
    }
    pub fn view(&self, catalog: &Value, profile: &Path) -> Value {
        let mut names = json!({"effects":rows(catalog,"effects").chain(rows(catalog,"referenceEffects")).collect::<Vec<_>>()});
        let lookup = json!({"trialItems":self.0.values().filter_map(|e|e.item.as_ref().filter(|i|i.category==10).map(|i|[i.item_id,e.mix_id])).collect::<Vec<_>>()});
        let grants = GrantNames::new(&mut names, profile, Some(&lookup));
        // Scope is taken from the last validated public snapshot only. Never
        // confuse a player selection, a bundled fallback or a stale ID with
        // an active official deployment.
        let snapshot = official::current(profile).unwrap_or_default();
        let current: BTreeMap<_, _> = rows(&snapshot, "definitions")
            .filter_map(Definition::from_public)
            .map(|d| (d.id, d.values))
            .collect();
        let mut scopes = BTreeMap::<u32, BTreeSet<u32>>::new();
        let mut global = BTreeSet::new();
        let mut mark = |id: &Value, p: &Value| {
            if let (Some(id), Some(p)) = (id.as_u64(), p.as_u64()) {
                if id <= u32::MAX as u64 && p <= 10000 {
                    scopes.entry(id as u32).or_default().insert(p as u32);
                }
            }
        };
        for p in rows(&snapshot, "planets") {
            for id in rows(p, "originalEffects") {
                mark(id, &p["index"]);
            }
        }
        for p in rows(&snapshot, "stations") {
            for id in rows(p, "activeEffectIds") {
                mark(id, &p["planetIndex"]);
            }
        }
        for event in rows(&snapshot, "events") {
            for id in rows(event, "effectIds") {
                if event["planetIndices"] == json!([]) {
                    if let Some(v) = id.as_u64() {
                        global.insert(v as u32);
                    }
                } else {
                    for p in rows(event, "planetIndices") {
                        mark(id, p);
                    }
                }
            }
        }
        let mut records = Vec::new();
        let mut count = 0;
        for e in self.0.values() {
            let ids: BTreeSet<_> = e.definitions.iter().map(|d| d.id).collect();
            count += e.definitions.len();
            let listed: Vec<_> = ids
                .iter()
                .copied()
                .filter(|id| current.get(id) == Some(&[e.mix_id, e.uses]))
                .collect();
            let active = snapshot["updated"].as_f64().map(|_| !listed.is_empty());
            let assignment:Vec<_>=listed.iter().map(|id|json!({"id":id,"global":global.contains(id),"planets":scopes.get(id).cloned().unwrap_or_default()})).collect();
            let mut row = json!({"id":e.extension_id,"mixId":e.mix_id,"stratagemMixId":e.mix_id,
                "uses":e.uses,"archived":true,"extended":true,"effectType":32,"groupKey":"stratagems","family":"archive",
                "sourceIds":ids,"deployments":assignment,"inCatalog":active,"itemId":e.item.as_ref().map(|i|i.item_id),
                "category":e.item.as_ref().map(|i|i.category)});
            grants.resolve(&mut row);
            if row["autoNamed"] != true {
                row["name"] = json!(format!(
                    "临时配发 #{} · MixID {}",
                    ids.first().unwrap(),
                    e.mix_id
                ));
                row["englishName"] = json!(format!(
                    "Grant #{} · MixID {}",
                    ids.first().unwrap(),
                    e.mix_id
                ));
            }
            if let Some(f) = rows(atlas::data(), "extended").find(|f| f[2] == e.mix_id) {
                row["name"] = f[5].clone();
                row["englishName"] = f[6].clone();
                row["family"] = f[4].clone();
            }
            records.push(row);
        }
        records.sort_by_key(|r| r["id"].as_u64());
        json!({"entries":records,"updated":snapshot["updated"],"definitions":count,"mixes":self.0.keys().map(|k|k.0).collect::<BTreeSet<_>>().len(),
          "generated":self.0.values().filter(|e|e.extension_id>=BASE).count()})
    }
}

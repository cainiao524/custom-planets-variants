//! Local loadout experiments. A locally derived link never enters the public
//! registration index, official snapshots, or the grant archive.
use anyhow::{Result, ensure};
use cpv_core::{atlas, official};
use serde_json::Value;
use std::collections::BTreeSet;

// Tag the slot with the stable ItemID as well as its TypeID. A later table
// cannot silently apply a saved permit to a different item reusing the slot.
pub type Permit = [u32; 4]; // [type, item, permit MixID, child MixID]

fn binding(row: &Value) -> Option<Permit> {
    let t = u32::try_from(row["stratagemTypeId"].as_u64()?).ok()?;
    let item = u32::try_from(row["itemId"].as_u64()?).ok()?;
    if !(1..=0xffff).contains(&t) || item == 0 {
        return None;
    }
    let parent = 0xec50_0000 + t;
    let m = 0x5bd1_e995;
    let key = item.wrapping_mul(m);
    let child = (key ^ (key >> 24)).wrapping_mul(m) ^ parent.wrapping_mul(m);
    if child == 0 || child == parent || child == item || item == parent {
        return None;
    }
    Some([t, item, parent, child])
}

// A truncated or empty catalogue must not make every native weapon look
// eligible. The screen and validator have to make the same source choice.
pub fn links(doc: &Value) -> Option<&Vec<Value>> {
    doc["licenseLinks"].as_array().filter(|rows| {
        !rows.is_empty()
            && rows.iter().all(|r| {
                r.as_array().is_some_and(|a| {
                    a.len() == 3
                        && a.iter().all(|id| {
                            id.as_u64()
                                .is_some_and(|x| (1..=u32::MAX as u64).contains(&x))
                        })
                })
            })
    })
}

pub fn options(public: &Value, game: &Value) -> Vec<Permit> {
    let latest =
        if links(game).is_some() && (links(public).is_none() || !official::prefer(public, game)) {
            game
        } else {
            public
        };
    let links = links(latest);
    let blocked: BTreeSet<_> = links
        .into_iter()
        .flatten()
        .filter_map(|p| p[0].as_u64())
        .collect();
    let occupied: BTreeSet<_> = ["licenseLinks", "trialItems"]
        .into_iter()
        .flat_map(|key| latest[key].as_array().into_iter().flatten())
        .flat_map(|row| row.as_array().into_iter().flatten())
        .filter_map(Value::as_u64)
        .collect();
    atlas::trial_catalog()
        .iter()
        .filter_map(|row| {
            let pair = binding(row)?;
            if links.is_none() && row["licenseMixId"].is_number()
                || blocked.contains(&u64::from(pair[1]))
                || pair[2..].iter().any(|v| occupied.contains(&u64::from(*v)))
            {
                return None;
            }
            Some(pair)
        })
        .collect()
}

pub fn validate(plan: &Value) -> Result<()> {
    let Some(rows) = plan.get("localPermits") else {
        return Ok(());
    };
    let table = atlas::trial_catalog();
    let Some(list) = rows.as_array().filter(|a| a.len() <= table.len()) else {
        anyhow::bail!("自选许可列表无效 / Invalid local permits")
    };
    let known: BTreeSet<_> = table.iter().filter_map(binding).collect();
    let mut used: BTreeSet<_> = plan["items"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|row| row["mixId"].as_u64())
        .collect();
    for row in list {
        let pair = serde_json::from_value::<Permit>(row.clone())?;
        ensure!(
            known.contains(&pair),
            "自选许可与战备目录不符 / Invalid local binding"
        );
        ensure!(
            used.insert(u64::from(pair[2])) && used.insert(u64::from(pair[3])),
            "自选许可重复或与手填编号冲突 / Duplicate local or manual ID"
        );
    }
    Ok(())
}

// Restoring or disabling an old selection must remain possible after an
// official update. Only a newly requested association needs a freshness check.
pub fn validate_new(plan: &Value, existing: &Value, public: &Value, game: &Value) -> Result<()> {
    let Some(next) = plan["localPermits"].as_array() else {
        return Ok(());
    };
    let available = options(public, game);
    for row in next {
        if existing["localPermits"]
            .as_array()
            .is_some_and(|p| p.contains(row))
        {
            continue;
        }
        ensure!(
            available.contains(&serde_json::from_value(row.clone())?),
            "战备许可目录已更新，请重新打开战备对照 / Refresh the permit index"
        );
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    #[test]
    fn every_known_type_has_a_distinct_reproducible_pair() {
        let all: Vec<_> = atlas::trial_catalog().iter().filter_map(binding).collect();
        assert_eq!(all.len(), 167);
        assert_eq!(
            all.iter()
                .flat_map(|v| v[2..].iter().copied())
                .collect::<BTreeSet<_>>()
                .len(),
            334
        );
        let current = options(&Value::Null, &Value::Null);
        assert_eq!(current.len(), 59);
        assert!(!current.iter().any(|pair| pair[0] == 155));
        assert_eq!(options(&Value::Null, &json!({"licenseLinks":[]})), current);
        assert!(links(&json!({"licenseLinks":[[false,2,3]]})).is_none());
        assert!(current.contains(&[5, 1695682779, 3964665861, 3319602954]));
        assert!(current.iter().any(|p| p[0] == 32));
        assert!(!current.iter().any(|p| p[0] == 156));
        validate(&json!({"items":[],"localPermits":current})).unwrap();
    }
    #[test]
    fn current_official_association_wins_without_altering_a_saved_plan() {
        let pair = [5u32, 1695682779, 3964665861, 3319602954];
        let old = json!({"updated":100,"licenseLinks":[]});
        let new = json!({"updated":200,"licenseLinks":[[1695682779,22,33]]});
        assert!(!options(&new, &old).contains(&pair));
        assert!(!options(&old, &new).contains(&pair));
        assert!(options(&old, &Value::Null).contains(&pair));
        let plan = json!({"enabled":true,"items":[],"localPermits":[pair]});
        assert!(validate_new(&plan, &Value::Null, &new, &old).is_err());
        validate_new(&plan, &plan, &new, &old).unwrap();
        let clash = json!({"licenseLinks":[[1,2,3964665861u32]]});
        assert!(!options(&clash, &Value::Null).contains(&pair));
    }
    #[test]
    fn local_permits_are_bounded_checked_and_separate() {
        let pair = json!([5, 1695682779, 3964665861u32, 3319602954u32]);
        let manual = json!([{"mixId":3964665861u32}]);
        assert!(validate(&json!({"localPermits":[pair],"items":manual})).is_err());
        for bad in [
            json!([pair, pair]),
            json!([[5, 1695682779, 1, 2]]),
            json!([[true, 3, 4, 5]]),
            json!([{"id":9}]),
            json!(null),
            json!([["5", 1, 2, 3]]),
            json!("all"),
        ] {
            assert!(validate(&json!({"localPermits":bad,"items":[]})).is_err());
        }
        validate(&json!({"items":manual})).unwrap();
    }
}

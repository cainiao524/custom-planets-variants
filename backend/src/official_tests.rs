use super::*;

fn sample() -> Value {
    json!({
        "warId":801, "info":{"warId":801,"layoutVersion":731,
            "planetInfos":[{"index":100,"planetNameId32":9,"settingsHash":3515299681u32}]},
        "status":{"warId":801,"layoutVersion":731,"time":10,
            "planetStatus":[{"index":100,"owner":2,"players":3}],
            "planetActiveEffects":[{"index":100,"galacticEffectId":1439}],
            "globalEvents":[{"effectIds":[1439,1439],"planetIndices":[100]}],
            "spaceStations":[{"planetIndex":100,"activeEffectIds":[]}]},
        "effects":[{"id":1439,"effectType":32,"nameHash":10,"descriptionGamePlayShortHash":45,
            "gameplayEffectId32":0, "flags":0, "descriptionFluffHash":0,
            "descriptionGamePlayLongHash":91, "extraField":"discard",
            "valueTypes":[4,1],"values":[2257364273u32,3]}],
        "items":[{"progressionCategory":10,"itemId":2428534546u32,
                "mixId":2257364273u32,"parentId":3713958336u32},
            {"progressionCategory":11,"mixId":3713958336u32}]
    })
}

#[test]
fn projects_links_and_rejects_partial_or_ambiguous_responses() {
    let raw = sample();
    let s = project(&raw).unwrap();
    assert_eq!(s["effects"][0]["stratagemMixId"], 2257364273u32);
    assert_eq!(
        s["licenseLinks"],
        json!([[2428534546u32, 2257364273u32, 3713958336u32]])
    );
    assert_eq!(s["events"][0]["effectIds"], json!([1439]));
    assert_eq!(s["definitions"][0]["values"], json!([2257364273u32, 3]));
    assert!(s["definitions"][0].get("extraField").is_none());
    let mut unlinked = raw.clone();
    unlinked["items"][0]["parentId"] = json!(99);
    assert_eq!(project(&unlinked).unwrap()["licenseLinks"], json!([]));
    for (pointer, value) in [
        ("/status/warId", json!(800)),
        ("/status/layoutVersion", json!(730)),
        ("/status/globalEvents/0/planetIndices", json!([101])),
        ("/status/planetStatus", json!([])),
        ("/status/planetActiveEffects/0/index", json!(800)),
        ("/effects/0/values", json!([])),
        ("/effects/0/values/0", json!(3.5)),
        ("/effects/0/nameHash", json!(4294967296u64)),
        ("/items", json!([raw["items"][0]])),
    ] {
        let mut bad = raw.clone();
        *bad.pointer_mut(pointer).unwrap() = value;
        assert!(project(&bad).is_err(), "accepted {pointer}");
    }
    for field in ["effects", "items"] {
        let mut bad = raw.clone();
        bad[field]
            .as_array_mut()
            .unwrap()
            .push(raw[field][0].clone());
        assert!(project(&bad).is_err());
    }
}

#[test]
fn deltas_track_grant_parameters_events_and_planets() {
    let mut raw = sample();
    let first = project(&raw).unwrap();
    raw["effects"][0]["values"][1] = json!(1);
    raw["status"]["globalEvents"] = json!([]);
    raw["status"]["planetActiveEffects"] = json!([]);
    raw["items"][0]["parentId"] = json!(1);
    let next = project(&raw).unwrap();
    let delta = diff(&first, &next);
    assert_eq!(delta["changed"], json!([1439]));
    assert_eq!(delta["planets"][0]["before"], json!([1439]));
    assert_eq!(delta["planets"][0]["after"], json!([]));
    assert_eq!(delta["events"], true);
    assert_eq!(delta["links"], true);
    raw["effects"][0]["id"] = json!(1440);
    let delta = diff(&next, &project(&raw).unwrap());
    assert_eq!(delta["removed"], json!([1439]));
    assert_eq!(delta["added"], json!([1440]));
}

#[test]
fn last_good_survives_replays_and_history_is_bounded() {
    let profile = std::env::temp_dir().join(format!("cpv-sync-test-{}", std::process::id()));
    std::fs::create_dir(&profile).unwrap();
    let mut doc = sample();
    save(&profile, &doc, 1.0).unwrap();
    doc["status"]["time"] = json!(11);
    doc["status"]["planetStatus"][0]["players"] = json!(20);
    save(&profile, &doc, 2.0).unwrap();
    assert_eq!(history(&profile).len(), 1);
    let path = profile.join(FILE);
    let original = std::fs::read(&path).unwrap();
    doc["status"]["time"] = json!(10);
    assert!(save(&profile, &doc, 3.0).is_err());
    doc["status"]["time"] = json!(12);
    doc["status"]["layoutVersion"] = json!(730);
    doc["info"]["layoutVersion"] = json!(730);
    assert!(save(&profile, &doc, 3.0).is_err());
    assert_eq!(std::fs::read(&path).unwrap(), original);
    assert_eq!(
        inspect(&profile, &json!(2.0)).unwrap()["planets"][0]["players"],
        20
    );
    assert!(prefer(&current(&profile).unwrap(), &json!({"updated":1.0})));
    assert!(!prefer(
        &current(&profile).unwrap(),
        &json!({"updated":3.0})
    ));
    doc = sample();
    for i in 0..14 {
        doc["status"]["time"] = json!(i + 12);
        doc["effects"][0]["nameHash"] = json!(i + 30);
        save(&profile, &doc, (i + 4) as f64).unwrap();
    }
    assert_eq!(history(&profile).len(), 12);
    assert!(inspect(&profile, &json!(2.0)).is_err());
    assert_eq!(
        summary(&profile)["history"][0]["delta"]["changed"],
        json!([1439])
    );
    assert!(!profile.join("war-proxy").exists());
    std::fs::remove_file(path).unwrap();
    std::fs::remove_dir(profile).unwrap();
}

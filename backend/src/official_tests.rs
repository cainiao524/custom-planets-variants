use super::*;

#[test]
fn region_sync_promotes_known_and_classifies_future_templates_without_mutating_defaults() {
    let mut raw = sample();
    raw["info"]["layoutVersion"] = json!(736);
    raw["status"]["layoutVersion"] = json!(736);
    let r = json!({"planetIndex":100,"regionIndex":0,"settingsHash":12564835,
                   "regionSize":1,"maxHealth":717171,"flags":0,"damageMultiplier":1.25});
    let mut next = r.clone();
    next["settingsHash"] = json!(4012345678u32);
    next["regionIndex"] = json!(1);
    next["regionType"] = json!("Harbor");
    let mut unsupported = r.clone();
    unsupported["regionIndex"] = json!(2);
    unsupported["settingsHash"] = json!(4012345679u32);
    unsupported["futureLayout"] = json!([1, 2]);
    raw["info"]["planetRegions"] = json!([r, next, unsupported]);
    let snap = project(&raw).unwrap();
    let mut view = crate::atlas::data().clone();
    crate::atlas::merge_public_regions(&mut view, &snap, true);
    crate::atlas::set_region_snapshot(&snap);
    assert_eq!(view["templates"]["12564835"], json!([1,717171,0,1.25]));
    assert_eq!(view["regions"]["12564835"][2], "Metropolis");
    assert_eq!(view["regions"]["4012345678"][2], "Harbor");
    assert_eq!(view["regions"]["4012345679"][2], "Unknown");
    assert_eq!(view["unsupportedRegions"], json!([4012345679u32]));
    assert_eq!(view["worlds"]["100"]["regions"][1]["settingsHash"], 4012345678u32);
    assert!(crate::atlas::data()["templates"]["12564835"].is_null());
    let plan = json!({"regions":[{"settingsHash":4012345678u32,"regionSize":1,
                  "maxHealth":717171,"flags":0,"damageMultiplier":1.25}]});
    assert!(crate::atlas::world(&plan, 4).is_ok());
    crate::atlas::set_region_snapshot(&Value::Null);
    assert!(crate::atlas::world(&plan, 4).is_err());
}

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
fn ship_events_preserve_numeric_identity_and_validate_galaxy_options() {
    let mut raw = sample();
    raw["status"]["globalEvents"][0] = json!({
        "eventId":1501083, "id32":3024757915u32, "expireTime":85115331,
        "title":"omit", "effectIds":[], "planetIndices":[]
    });
    assert_eq!(project(&raw).unwrap()["events"][0], json!({
        "eventId":1501083, "id32":3024757915u32, "expireTime":85115331,
        "effectIds":[], "planetIndices":[]
    }));
    for mode in ["liberty_day", "festival_of_reckoning", "both", "off"] {
        let opts = json!({"shipDecor":mode, "poll":60});
        let doc = crate::atlas::document(&json!([]), &opts);
        assert_eq!(crate::atlas::import_options(&doc).unwrap(), opts);
        for old in [true, false] {
            let mut legacy = doc.clone();
            legacy["galaxy"]["earthFireworks"] = json!(old);
            assert_eq!(crate::atlas::import_options(&legacy).unwrap(), opts);
        }
    }
    for opts in [json!({"shipDecor":false}),json!({"shipDecor":"other"}),
                 json!({"earthFireworks":1}),json!({"earthFireworks":null})] {
        assert!(crate::atlas::galaxy(&opts).is_err());
    }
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
fn void_switches_keep_their_meaning_only_for_the_reviewed_template_and_flag() {
    let profile = std::env::temp_dir().join(format!("cpv-void-switch-{}", std::process::id()));
    std::fs::create_dir(&profile).unwrap();
    let mut doc = sample();
    doc["effects"] = json!([
        {"id":1381, "effectType":95, "nameHash":2229965964u32,
         "descriptionGamePlayShortHash":2028632657, "valueTypes":[16,15], "values":[152966721,1]},
        {"id":1382, "effectType":95, "nameHash":1299477023,
         "descriptionGamePlayShortHash":3099849699u32, "valueTypes":[16,15], "values":[3194790369u32,0]}
    ]);
    doc["status"]["planetActiveEffects"] = json!([]);
    doc["status"]["globalEvents"] = json!([]);
    save(&profile, &doc, 1.0).unwrap();
    let live = crate::catalog(&profile).unwrap();
    assert_eq!(live["publicSource"], true);
    assert_eq!(live["effects"][0]["identityValues"], json!([152966721, 1]));
    assert_eq!(live["effects"][1]["identityValues"], json!([3194790369u32, 0]));
    for (i, label) in ["启用模板 19", "停用模板 20"].iter().enumerate() {
        assert!(live["effects"][i]["name"].as_str().unwrap().contains(*label));
    }
    doc["effects"][0]["values"][1] = json!(0);
    doc["effects"][1]["values"][0] = json!(152966721);
    save(&profile, &doc, 2.0).unwrap();
    let changed = crate::catalog(&profile).unwrap();
    for row in changed["effects"].as_array().unwrap() {
        assert_eq!(row["identityChanged"], true);
        assert!(row.get("reference_note").is_none());
    }
    std::fs::remove_file(profile.join(FILE)).unwrap();
    std::fs::remove_dir(profile).unwrap();
}

#[test]
fn all_guides_survive_sync_without_freezing_changed_parameters() {
    let profile = std::env::temp_dir().join(format!("cpv-all-guides-{}", std::process::id()));
    std::fs::create_dir(&profile).unwrap();
    let offline = crate::catalog(&profile).unwrap();
    let mut doc = sample();
    let fields = ["id", "effectType", "gameplayEffectId32", "flags", "nameHash",
        "descriptionGamePlayShortHash", "descriptionGamePlayLongHash", "descriptionFluffHash",
        "values", "valueTypes"];
    doc["effects"] = Value::Array(offline["effects"].as_array().unwrap().iter().map(|row| {
        let mut def = json!({});
        for field in fields {
            def[field] = row[field].clone();
        }
        def
    }).collect());
    save(&profile, &doc, 1.0).unwrap();
    let synced = crate::catalog(&profile).unwrap();
    assert_eq!(synced["publicSource"], true);
    assert_eq!(synced["effects"].as_array().unwrap().len(), 322);
    for (guide, row) in offline["effects"].as_array().unwrap().iter()
        .zip(synced["effects"].as_array().unwrap()) {
        for key in ["id", "name", "englishName", "description", "englishDescription",
                    "stratagemDetails", "values", "valueTypes", "evidence"] {
            assert_eq!(guide[key], row[key], "{} {key}", guide["id"]);
        }
    }
    for def in doc["effects"].as_array_mut().unwrap() {
        match def["id"].as_i64().unwrap() {
            1363 => def["values"][1] = json!(99),
            1273 => def["valueTypes"][0] = json!(2),
            1435 => def["values"][0] = json!(1),
            1439 => def["values"][1] = json!(8),
            _ => {}
        }
    }
    save(&profile, &doc, 2.0).unwrap();
    let next = crate::catalog(&profile).unwrap();
    let effects = next["effects"].as_array().unwrap();
    let changed: Vec<_> = effects.iter().filter(|r| r["identityChanged"] == true)
        .map(|r| {
            assert!(r.get("description").is_none());
            assert!(r.get("reference_note").is_none());
            r["id"].as_i64().unwrap()
        }).collect();
    assert_eq!(changed, [1273, 1363, 1435]);
    let grant = effects.iter().find(|r| r["id"] == 1439).unwrap();
    assert_eq!(grant["values"][1], 8);
    assert!(grant["stratagemDetails"]["zh"].is_string());
    std::fs::remove_file(profile.join(FILE)).unwrap();
    std::fs::remove_dir(profile).unwrap();
}

#[test]
fn new_localized_text_is_plain_and_never_shows_unbound_game_tokens() {
    assert_eq!(crate::plain_effect_text("<i=1>Test</i>").as_deref(), Some("Test"));
    for raw in ["#AMOUNT%", "#V_ONE", "减少#V_TWO秒", "<other>"] {
        assert!(crate::plain_effect_text(raw).is_none());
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

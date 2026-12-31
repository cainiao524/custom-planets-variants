use super::*;
use crate::{CATALOG, catalog, write_json};
use std::fs;

fn profile(case: &str) -> std::path::PathBuf {
    let dir = std::env::temp_dir().join(format!("cpv-texts-{}-{case}-{}", std::process::id(),
        std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos()));
    fs::create_dir_all(&dir).unwrap();
    dir
}
fn guide(id: i64) -> Value {
    let data: Value = serde_json::from_str(CATALOG).unwrap();
    data["effects"].as_array().unwrap().iter().find(|r| r["id"] == id).unwrap().clone()
}
fn args(rows: Value) -> Value {
    json!({"remote":json!({"effects":rows,"catalog_revision":"text-test"}).to_string(),"etag":"\"tag\""})
}
fn first(c: &Value, id: i64) -> &Value {
    c["effects"].as_array().unwrap().iter().find(|r| r["id"] == id).unwrap()
}

#[test]
fn text_only_persists_across_reload_and_never_changes_grants_or_parameters() {
    let dir = profile("reload");
    let initial = catalog(&dir).unwrap();
    let mut doc: Value = serde_json::from_str(CATALOG).unwrap();
    for row in doc["effects"].as_array_mut().unwrap() {
        if row["id"] == 1441 || row["id"] == 1439 {
            row["name"] = json!("在线新名称");
            row["englishName"] = json!("Online title");
            row["description"] = json!("第一行\n第二行");
            row["englishDescription"] = json!("Longer information");
            row["mixId"] = json!(7);
            row["aliases"] = json!(["not imported"]);
            row["groupKey"] = json!("ignored");
            row["experimental"] = json!(false);
        }
    }
    let raw = json!({"remote":doc.to_string(),"etag":"\"abc\""});
    assert!(save(&dir, &raw, 1.).unwrap());
    assert!(!save(&dir, &raw, 2.).unwrap());
    let updated = catalog(&dir).unwrap();
    let mut expected = first(&initial, 1441).clone();
    for key in FIELDS {
        expected[key] = first(&doc,1441)[key].clone();
    }
    expected["onlineText"] = json!(true);
    assert_eq!(first(&updated,1441), &expected);
    assert_eq!(first(&updated,1439), first(&initial,1439));
    assert_eq!(updated["effectTexts"]["updatedRows"], 1);
    assert_eq!(updated["effectTexts"]["missing"], json!([]));
    assert_eq!(updated["effectTexts"]["updated"], 1.);
    assert!(!fs::read_to_string(dir.join(FILE)).unwrap().contains("not imported"));
    doc["effects"].as_array_mut().unwrap().retain(|r| r["id"] != 1441);
    save(&dir, &json!({"remote":doc.to_string()}), 3.).unwrap();
    let restored = catalog(&dir).unwrap();
    assert_eq!(restored["effectTexts"]["missing"], json!([1441]));
    assert_eq!(first(&restored,1441), first(&initial,1441));
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn live_identity_gates_text_and_new_definitions_appear_only_from_official_data() {
    let dir = profile("identity");
    let mut fresh = guide(1441);
    fresh["id"] = json!(67891);
    fresh["name"] = json!("新官方效果");
    fresh["englishDescription"] = json!("New live effect");
    save(&dir, &args(json!([fresh])), 1.).unwrap();
    assert!(catalog(&dir).unwrap()["effects"].as_array().unwrap().iter().all(|r|r["id"] != 67891));
    let def = identity(&fresh).unwrap();
    let mut game = def.clone();
    game["identityValues"] = game.as_object_mut().unwrap().remove("values").unwrap();
    game["identityTypes"] = game.as_object_mut().unwrap().remove("valueTypes").unwrap();
    let path = dir.join("war-proxy/catalog.json");
    let check_game = |r: &Value| {
        write_json(&path, &json!({"effects":[r],"updated":1})).unwrap();
        catalog(&dir).unwrap()
    };
    assert_eq!(first(&check_game(&game),67891)["name"], "新官方效果");
    for key in ["flags","gameplayEffectId32","nameHash","descriptionGamePlayLongHash",
                "descriptionGamePlayShortHash","descriptionFluffHash","effectType","identityTypes","identityValues"] {
        let mut changed = game.clone();
        changed[key] = if key.starts_with("identity") { json!([0,0]) } else { json!(9999) };
        let current = check_game(&changed);
        assert_ne!(first(&current,67891)["name"], "新官方效果", "{key}");
        assert_eq!(current["effectTexts"]["mismatched"],1);
    }
    let mut partial = game.clone();
    partial.as_object_mut().unwrap().remove("flags");
    assert_ne!(first(&check_game(&partial),67891)["name"],"新官方效果");
    let snapshot = json!({"updated":2,"effects":[game],"definitions":[def],
        "planets":[],"events":[],"stations":[],"licenseLinks":[],"trialItems":[]});
    write_json(&dir.join("official-history.json"), &json!({"schema":1,"snapshots":[snapshot]})).unwrap();
    let latest = catalog(&dir).unwrap();
    assert_eq!(first(&latest,67891)["englishDescription"], "New live effect");
    assert_eq!(latest["publicSource"], true);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn old_marker_only_help_cannot_undo_pair_guidance_but_new_text_can_refresh() {
    let dir = profile("surge");
    let mut marker = guide(1355);
    marker["description"] = json!("数值词条 #1354 另选。");
    marker["englishDescription"] = json!("Numeric modifier #1354 is separate.");
    let mut value = guide(1354);
    value["description"] = json!("CPV 的激增组只选标记。");
    save(&dir,&args(json!([marker,value])),1.).unwrap();
    let cards=catalog(&dir).unwrap();
    for id in [1354,1355] {
        assert_eq!(first(&cards,id)["description"],guide(id)["description"]);
    }
    assert_eq!(first(&cards,1355)["englishDescription"],guide(1355)["englishDescription"]);
    marker["description"] = json!("新说明");
    save(&dir,&args(json!([marker])),2.).unwrap();
    assert_eq!(first(&catalog(&dir).unwrap(),1355)["description"],"新说明");
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn invalid_download_keeps_last_good_and_damaged_cache_falls_back() {
    let dir = profile("atomic");
    let mut row = guide(1410);
    row["description"] = json!("验证文案");
    save(&dir,&args(json!([row])),3.).unwrap();
    let previous = fs::read(dir.join(FILE)).unwrap();
    for bad in [json!({"remote":"{"}), args(json!([])), args(json!([row,row])),
        args(json!([guide(1439)])), args(json!([{"id":1}]))] {
        assert!(save(&dir, &bad,4.).is_err());
    }
    for bad in ["", "bad\u{202e}text", "<script>"] {
        row["name"] = json!(bad);
        assert!(save(&dir,&args(json!([row])),4.).is_err());
    }
    assert_eq!(previous, fs::read(dir.join(FILE)).unwrap());
    assert_eq!(first(&catalog(&dir).unwrap(),1410)["description"],"验证文案");
    fs::write(dir.join(FILE), b"broken").unwrap();
    assert_eq!(first(&catalog(&dir).unwrap(),1410)["description"],guide(1410)["description"]);
    fs::remove_dir_all(dir).unwrap();
}

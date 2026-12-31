use super::*;
struct Temp(std::path::PathBuf);
impl Temp {
    fn new() -> Self {
        use std::sync::atomic::{AtomicUsize, Ordering};
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        let p = std::env::temp_dir().join(format!(
            "cpv-grant-{}-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir(&p).unwrap();
        Self(p)
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}
fn sample(id: u32, mix: u32, uses: u32) -> Value {
    let seed: Value = serde_json::from_str(SEED).unwrap();
    let mut d = seed["entries"][0]["definitions"][0].clone();
    d["id"] = json!(id);
    d["values"] = json!([mix, uses]);
    json!({"definitions":[d],"grantItems":[[44556677,mix,10,777]],"private":"never-archive"})
}
#[test]
fn seed_preserves_official_allowances_and_fixed_hot_dog() {
    let dir = Temp::new();
    let a = Archive::open(&dir.0).unwrap();
    assert!(a.0.len() >= 71);
    assert!(a.0.values().map(|e| e.definitions.len()).sum::<usize>() >= 92);
    assert_eq!(a.0[&(4252990341, 0)].extension_id, 9034);
    assert_eq!(a.0[&(2257364273, 3)].extension_id, 1501858);
    assert_eq!(a.0[&(1402882285, 3)].extension_id, 1668302);
    assert!(a.plan().as_array().unwrap().len() >= 70);
    assert!(a.0.values().filter(|e| e.item.is_some()).count() >= 71);
    assert_eq!(a.export().unwrap(), SEED);
}
#[test]
fn archive_survives_retirement_restart_reuse_collision_and_replay() {
    let dir = Temp::new();
    let mut a = Archive::open(&dir.0).unwrap();
    let first = sample(1750, 100600004, 2);
    assert!(a.record(&dir.0, &first).unwrap());
    assert!(!a.record(&dir.0, &first).unwrap());
    let saved = a.0[&(100600004, 2)].extension_id;
    // Reuse the old official ID with a distinct MixID that hashes to the same slot.
    a.record(&dir.0, &sample(1750, 101600004, 2)).unwrap();
    a.record(&dir.0, &sample(1751, 100600004, 2)).unwrap();
    a.record(&dir.0, &sample(1752, 100600004, 5)).unwrap();
    for _ in 0..15 {
        assert!(!a.record(&dir.0, &json!({"definitions":[]})).unwrap())
    }
    assert_eq!(a.0[&(100600004, 2)].extension_id, saved);
    assert_ne!(a.0[&(101600004, 2)].extension_id, saved);
    assert_ne!(a.0[&(100600004, 5)].extension_id, saved);
    assert_eq!(a.0[&(100600004, 2)].definitions.len(), 2);
    assert!(!a.export().unwrap().contains("never-archive"));
    assert_eq!(Archive::open(&dir.0).unwrap(), a);
}
#[test]
fn remote_is_validated_and_merged_never_replaced() {
    let dir = Temp::new();
    let mut a = Archive::open(&dir.0).unwrap();
    let original_count = a.0.len();
    let mut other = a.clone();
    a.record(&dir.0, &sample(1801, 781223344, 6)).unwrap();
    other.observe(&sample(1802, 791223355, 7)).unwrap();
    let input = other.export().unwrap();
    assert!(a.merge(&dir.0, &input).unwrap());
    assert_eq!(a.0.len(), original_count + 2);
    assert!(!a.merge(&dir.0, &input).unwrap());
    let bytes = a.export().unwrap();
    for bad in [
        ("unknown", "https://untrusted.invalid"),
        ("definitions", "oops"),
        ("extensionId", "123"),
    ] {
        let mut data: Value = serde_json::from_str(&bytes).unwrap();
        data["entries"][0][bad.0] = json!(bad.1);
        assert!(a.merge(&dir.0, &data.to_string()).is_err());
        assert_eq!(fs::read_to_string(dir.0.join(FILE)).unwrap(), bytes);
    }
    let mut doc = a.document();
    doc.entries[0].item.as_mut().unwrap().item_id = 1;
    assert!(
        a.merge(&dir.0, &serde_json::to_string(&doc).unwrap())
            .is_err()
    );
    assert_eq!(a.export().unwrap(), bytes);
}
#[test]
fn backups_recover_without_rewriting_corrupt_bytes() {
    let dir = Temp::new();
    let mut a = Archive::open(&dir.0).unwrap();
    a.record(&dir.0, &sample(1801, 781223344, 6)).unwrap();
    let expected = a.clone();
    a.record(&dir.0, &sample(1802, 791223355, 7)).unwrap();
    fs::write(dir.0.join(FILE), b"{broken").unwrap();
    let mut b = Archive::open(&dir.0).unwrap();
    assert_eq!(b, expected);
    assert_eq!(
        fs::read(dir.0.join("grant-archive.invalid-0.json")).unwrap(),
        b"{broken"
    );
    assert!(b.merge(&dir.0, &a.export().unwrap()).unwrap());
    assert_eq!(a, b);
}
#[test]
fn unexpected_definitions_and_unlisted_item_fields_never_enter_the_archive() {
    let dir = Temp::new();
    let mut a = Archive::open(&dir.0).unwrap();
    for (field, invalid) in [
        ("values", json!([0, 0])),
        ("valueTypes", json!([4, 3])),
        ("effectType", json!(4)),
        ("shell", json!("cmd")),
        ("values", json!([45, 1.5])),
    ] {
        let mut fake = sample(1800, 4500000, 1);
        fake["definitions"][0][field] = invalid;
        assert!(!a.record(&dir.0, &fake).unwrap());
    }
    let mut extra = sample(1801, 782223333, 8);
    extra["grantItems"] = json!([[23, 782223333, 0, 0], [24, 782223333, 10, 0]]);
    a.record(&dir.0, &extra).unwrap();
    assert!(a.0[&(782223333, 8)].item.is_none());
}

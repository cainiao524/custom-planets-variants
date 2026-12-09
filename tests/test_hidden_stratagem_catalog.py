"""Regression checks for the hidden stratagem browse-only catalog."""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

class HiddenStratagemCatalogTests(unittest.TestCase):
    def setUp(self):
        self.catalog = json.loads((ROOT / "ui/assets/armory_catalog.json").read_text(encoding="utf-8"))
        self.audit = json.loads((ROOT / "research/hidden-content/audit-26926980.json").read_text(encoding="utf-8"))
        self.hidden = self.catalog["hiddenStratagems"]

    def test_hidden_entries_never_supply_inventory_ids(self):
        self.assertEqual(len(self.hidden), 10)
        self.assertEqual(len({r["key"] for r in self.hidden}), 10)
        for row in self.hidden:
            self.assertTrue(row["hiddenContent"])
            self.assertEqual(row["build"], self.audit["build"])
            self.assertNotIn("id", row)
            self.assertIsNone(row["licenseMixId"])

    def test_buzzard_matches_audit(self):
        buzzard = {r["stratagemTypeId"]: r for r in self.hidden if r["key"].startswith("buzzard-")}
        self.assertEqual(set(buzzard), {20, 46, 79, 109, 115, 125, 140, 155, 156})
        for row in self.audit["buzzard"]:
            entry = buzzard[row["typeId"]]
            self.assertEqual(entry["displayNameLocIds"], [row["displayNameLocId"]])
            self.assertEqual(entry["entityHashes"], row["entityHashes"])
            self.assertEqual(entry["extraStratagemId"], row["extraStratagemId"])
            self.assertEqual(entry["cooldown"], 300 if row["typeId"] == 155 else 45)
            if row["englishName"]:
                self.assertEqual(entry["name"], row["englishName"])
                self.assertEqual(entry["nameStatus"], "localized")
            else:
                self.assertEqual(entry["nameStatus"], "internal_name_translation")
        self.assertEqual(sum(bool(r["entityHashes"]) for r in buzzard.values()), 8)

    def test_shredder_is_not_misidentified(self):
        row = next(r for r in self.hidden if r["key"] == "shredder")
        self.assertIsNone(row["stratagemTypeId"])
        self.assertEqual(row["displayNameLocIds"], self.audit["shredder"]["nameLocIds"])
        self.assertEqual(row["entityHashes"], [])
        self.assertEqual(row["status"], "identity_unresolved")
        self.assertEqual(row["zhNameStatus"], "community_translation")

if __name__ == "__main__":
    unittest.main()

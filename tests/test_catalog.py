import json
import pathlib
import unittest


class Catalog(unittest.TestCase):
    def setUp(self):
        path = pathlib.Path(__file__).parents[1] / 'assets/war_catalog.json'
        self.catalog = json.loads(path.read_text('utf8'))
        self.rows = {row['id']: row for row in self.catalog['effects']}

    def test_complete_distinct_categorized(self):
        self.assertEqual(len(self.catalog['effects']), 321)
        self.assertEqual(len(self.rows), 321)
        self.assertGreaterEqual(len({row['groupKey'] for row in self.rows.values()}), 10)
        for row in self.rows.values():
            self.assertTrue(row['name'] and row['groupLabel'])
            self.assertIsInstance(row['experimental'], bool)
            if row['effectType'] == 94:
                self.assertEqual(row['groupKey'], 'variants')
            if row['effectType'] == 32:
                self.assertEqual(row['groupKey'], 'stratagems')
        self.assertNotIn(1184, self.rows)
        self.assertNotIn(1185, self.rows)

    def test_stratagem_license_and_verified_references(self):
        child = self.rows[1154]
        license_row = self.rows[1428]
        self.assertEqual(child['englishName'], 'Temporary stratagem: Orbital Railcannon Strike')
        self.assertEqual(license_row['englishName'], child['englishName'] + ' (license reference)')
        self.assertEqual(license_row['name'], child['name'] + '（许可证引用）')
        self.assertIn('MixID 0x0C064A00', license_row['aliases'])
        for effect_id, mix_id, label in ((1426, '0x8DFA4622', '飞鹰掠过'), (1427, '0x166D0C91', '轨道彩纸秀')):
            with self.subTest(effect_id=effect_id):
                row = self.rows[effect_id]
                self.assertEqual(row['effectType'], 32)
                self.assertNotIn('unconfirmed', row['englishName'])
                self.assertEqual(row['name'], '临时配发：' + label)
                self.assertIn(f'MixID {mix_id}', row['aliases'])

    def test_all_grants_match_official_definitions(self):
        grants = [x for x in self.rows.values() if x["effectType"] == 32]
        self.assertEqual(len(grants), 92)
        for row in grants:
            self.assertGreater(row["mixId"], 0)
            self.assertEqual(row["mixId"], self.catalog["effect_reference"][str(row["id"])]["mixId"])

    def test_verified_presence_and_companion_tags(self):
        refs = self.catalog['effect_reference']
        for effect_id, native, thin_hash, group in (
            (1431, 'bugs_acid', 0x80D76742, 'enemies'),
            (1432, 'hiveworld_infested_planet', 0xC53504C3, 'events'),
            (1433, 'bugs_defiler', 0xB1C3C409, 'enemies'),
            (1436, 'bots_armadas', 0xA5B831BE, 'enemies'),
        ):
            with self.subTest(effect_id=effect_id):
                row = self.rows[effect_id]
                ref = refs[str(effect_id)]
                self.assertEqual(row['effectType'], 71)
                self.assertEqual(row['groupKey'], group)
                self.assertEqual(row['native'], native)
                self.assertEqual(row['values'][0], thin_hash)
                self.assertEqual(ref['verified_presence']['thinHash'], thin_hash)
                self.assertEqual(ref['nameHash'], row['nameHash'])
                self.assertTrue(row['description'] and row['englishDescription'])
        for tag, presence in ((1430, 1431), (1434, 1433), (1435, 1436)):
            self.assertEqual(self.rows[tag]['effectType'], 40)
            self.assertEqual(self.rows[tag]['groupKey'], 'tags')
            self.assertEqual(refs[str(tag)]['pairedEffectId'], presence)
            self.assertEqual(refs[str(presence)]['pairedEffectId'], tag)
        self.assertNotIn('pairedEffectId', refs['1432'])

    def test_user_notes_survive_reference_indexing(self):
        refs = self.catalog['effect_reference']
        for effect_id in (1416, 1420, 1421, 1422, 1423, 1425, 1430, 1431, 1432, 1433, 1434):
            with self.subTest(effect_id=effect_id):
                row = self.rows[effect_id]
                self.assertEqual(refs[str(effect_id)]['note'], row['reference_note'])
                self.assertEqual(refs[str(effect_id)]['nameHash'], row['nameHash'])
        self.assertEqual(refs['1425']['reference_cell'], 'B5')
        self.assertEqual(refs['1432']['reference_cell'], 'B203')

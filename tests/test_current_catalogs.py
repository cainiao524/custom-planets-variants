import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(name):
    return json.loads((ROOT / name).read_bytes())


class CurrentCatalogs(unittest.TestCase):
    def test_reviewed_effect_names_and_identity_are_shared(self):
        cpv = read('assets/war_catalog.json')
        rows = {e['id']: e for e in cpv['effects']}
        expected = {
            1132: '关联战备：A/M-23 电磁冲击波迫击哨戒炮', 1177: '黑洞（早期状态）',
            1304: '阿尔法哨站', 1336: '弹药拾取调整', 1368: '治疗针容量调整',
            1396: '终结族遏制系统控制塔（图标）',
            1404: '利维坦封锁屏障（效果 A）', 1405: '利维坦封锁屏障（效果 B）',
            1406: '寂域内部星球', 1415: '监视者生成调整', 1429: '食腐虫与扑袭虫生成调整',
        }
        for i, label in expected.items():
            with self.subTest(i=i):
                ref = cpv['effect_reference'][str(i)]
                self.assertEqual(rows[i]['name'], label)
                self.assertEqual(ref['reviewedName'], label)
                self.assertEqual(ref['effectType'], rows[i]['effectType'])
                self.assertEqual(len(ref['identityValues']), 2)
        self.assertEqual(rows[1132]['effectType'], 50)
        self.assertNotEqual(rows[1406]['name'], rows[1407]['name'])
        self.assertNotEqual(rows[1406]['name'], rows[1417]['name'])

    def test_terrain_bindings(self):
        p = read('assets/terrain_catalog.json')
        table = {e['settingsHash']: e['internalName'] for e in p['planets']}
        self.assertEqual(len(table), 438)
        self.assertEqual(p['build'], 27243501)
        atlas = read('assets/atlas.json')
        self.assertEqual(dict(atlas['terrains']), table)
        self.assertEqual(atlas['weather'].keys(), atlas['worlds'].keys())
        reference = read('assets/terrain_reference.json')
        self.assertEqual((reference["warId"], reference["layoutVersion"]), (801, 731))
        self.assertEqual(len(reference["planetInfos"]), 273)
        for row in reference["planetInfos"]:
            key = str(row["index"])
            selected = row["settingsHash"]
            self.assertEqual(atlas["worlds"][key]["settingsHash"], selected)
            self.assertIn(selected, table)

    def test_variants_and_extended_trials(self):
        data = read("assets/war_catalog.json")
        groups = read("assets/hostops_planet_effects.json")["variantGroups"]
        effects = {e["id"] for e in data["effects"]}
        self.assertEqual(len(groups), 19)
        for group in groups:
            self.assertTrue(set(group["effectIds"]) <= effects)
        atlas = read("assets/atlas.json")
        trials = read("assets/stratagem_trials.json")["entries"]
        names = {x["extendedId"]: x["zh"] for x in trials if x.get("extendedId")}
        self.assertEqual(set(names), set(range(9001, 9101)))
        self.assertEqual({x[0] for x in atlas["extended"]}, set(names))
        mixes = {x["extendedId"]: x["mixId"] for x in trials if x.get("extendedId")}
        for row in atlas["extended"]:
            self.assertTrue(row[5] and row[6] and names[row[0]])
            self.assertEqual(row[2], mixes[row[0]])

    def test_galaxy_grants_are_not_planet_variants(self):
        data = read('assets/war_catalog.json')
        rows = {e['id']: e for e in data['effects']}
        trials = read('assets/stratagem_trials.json')['entries']
        self.assertEqual(len({t['mixId'] for t in trials}), len(trials))
        for eid, tid, mix, param, name in [(1437, 148, 1427614189, 2, 'Eagle Napalm Airstrike'),
                                          (1438, 62, 4252990341, 0, 'Hot Dog')]:
            row = rows[eid]
            self.assertEqual((row['effectType'], row['groupKey']), (32, 'stratagems'))
            self.assertEqual(row['values'], [mix, param])
            self.assertEqual(data['effect_reference'][str(eid)]['mixId'], mix)
            self.assertEqual(row['englishName'], 'Temporary stratagem: ' + name)
            trial, = [t for t in trials if eid in t['effectIds']]
            self.assertEqual((trial['stratagemTypeId'], trial['mixId']), (tid, mix))
            if eid == 1438:
                self.assertEqual(trial['extendedId'], 9034)
        events = read('assets/atlas.json')['events']
        self.assertFalse(any({1437,1438,1439,1440}.intersection(e['effectIds']) for e in events))
        native = read('assets/native_effects.json')['byPlanet']
        for eid, tid, mix, indices in [(1439,156,2257364273,{245,246,249}), (1440,46,1402882285,{72,110,111})]:
            self.assertEqual({int(p) for p, ids in native.items() if eid in ids}, indices)
            self.assertEqual(rows[eid]['values'], [mix, 3])
            entry, = [t for t in trials if eid in t['effectIds']]
            self.assertEqual((entry['stratagemTypeId'], entry['mixId']), (tid, mix))
        self.assertFalse(any({1437, 1438}.intersection(ids) for ids in native.values()))
        for group in read('assets/hostops_planet_effects.json')['variantGroups']:
            self.assertFalse({1437, 1438}.intersection(group['effectIds']))

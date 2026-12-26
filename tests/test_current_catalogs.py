import hashlib
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(name):
    return json.loads((ROOT / name).read_bytes())


class CurrentCatalogs(unittest.TestCase):
    def test_all_public_definition_fields_match_reviewed_gwe(self):
        catalog = read('assets/war_catalog.json')
        fields = ('id', 'effectType', 'gameplayEffectId32', 'flags', 'nameHash',
                  'descriptionGamePlayShortHash', 'descriptionGamePlayLongHash',
                  'descriptionFluffHash', 'valueTypes', 'values')
        rows = sorted(catalog['effects'], key=lambda row: row['id'])
        # Canonical snapshot of the 315 archived rows plus the six-row supplement.
        public = [{key: row[key] for key in fields} for row in rows]
        payload = json.dumps(public, sort_keys=True, separators=(',', ':')).encode()
        self.assertEqual(hashlib.sha256(payload).hexdigest(),
                         'e4ee22308ab1653720f164212c6ad2c87696a0958f5c886badc2653dd111775f')
        for row in rows:
            ref = catalog['effect_reference'][str(row['id'])]
            with self.subTest(effect=row['id']):
                for key in ('nameHash', 'descriptionGamePlayShortHash', 'effectType', 'name'):
                    self.assertEqual(row[key], ref[key])
                if row['effectType'] != 32:
                    self.assertEqual(row['values'], ref['identityValues'])
                for field in ('evidence', 'evidenceEn'):
                    self.assertTrue(row[field].strip())
                details = row.get('stratagemDetails', row)
                for lang in (('zh', 'en') if row['effectType'] == 32
                             else ('description', 'englishDescription')):
                    self.assertTrue(details[lang].strip())
                    self.assertNotRegex(details[lang], r'#[a-zA-Z_]|</?i[=>]')
                self.assertIsNone(re.search(r'[\u3400-\u9fff]', row['evidenceEn']))

    def test_cooldowns_and_grants_are_distinct(self):
        rows = {r['id']: r for r in read('assets/war_catalog.json')['effects']}
        trials = {t['mixId']: t for t in read('assets/stratagem_trials.json')['entries']}
        self.assertEqual(rows[1131]['licenseMixId'], trials[3467463065]['licenseMixId'])
        self.assertEqual(rows[1131]['stratagemTypeId'], 58)
        self.assertIn('战备待识别', rows[1175]['name'])
        for i, row in rows.items():
            if row['effectType'] == 36:
                self.assertIn('冷却', row['name'])
                self.assertNotIn('临时装备', row['name'])
            if row['effectType'] in (32, 36) and row['valueTypes'][0] == 4 and i not in (1175, 1428):
                t = trials[row['values'][0]]
                self.assertEqual(row['itemId'], t['itemId'])
                self.assertEqual(row['stratagemTypeId'], t['stratagemTypeId'])
        self.assertIn('磁轨炮', rows[1135]['name'])
        self.assertIn('-120', rows[1289]['name'])
        self.assertIn('模板 6', rows[1395]['description'])
        self.assertIn('终结族 → 防御', rows[1395]['description'])
        self.assertIn('模板 5', rows[1432]['description'])
        self.assertIn('模板 22', rows[1404]['description'])
        for i in (1144, 1366):
            self.assertNotIn('-50%', rows[i]['name'])
        for i in (1439, 1440):
            self.assertIn('重新装填战备 155', rows[i]['stratagemDetails']['zh'])

    def test_reviewed_effect_names_and_identity_are_shared(self):
        cpv = read('assets/war_catalog.json')
        rows = {e['id']: e for e in cpv['effects']}
        expected = {
            1132: '关联战备：A/M-23 电磁冲击波迫击哨戒炮', 1177: '黑洞（早期状态）',
            1304: '阿尔法哨站', 1336: '弹药拾取调整', 1368: '治疗针容量调整',
            1396: '终结族遏制系统控制塔（图标）',
            1404: '寂域守城条件（推定）', 1405: '寂域风暴条件（推定）',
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

    def test_void_guides_are_searchable_and_distinguish_mission_pools(self):
        catalog = read('assets/war_catalog.json')
        rows = {e['id']: e for e in catalog['effects']}
        expected = {1373, 1374, 1375, 1376, 1381, 1382, *range(1404, 1413), 1417}
        for i in expected:
            with self.subTest(i=i):
                row = rows[i]
                ref = catalog['effect_reference'][str(i)]
                self.assertIn('寂域', row['aliases'])
                self.assertEqual(ref['identityValues'], row['values'])
                self.assertEqual(ref['reviewedName'], row['name'])
                self.assertEqual(ref['nameHash'], row['nameHash'])
                self.assertEqual(ref['descriptionGamePlayShortHash'], row['descriptionGamePlayShortHash'])
                for field in ('description', 'englishDescription'):
                    if row['effectType'] == 71:
                        self.assertIn(row['native'], row[field])
                    if row['groupKey'] == 'events':
                        self.assertIn('25480438', row[field])
        for i, n, operation in [(1410, 23, 3120863352), (1411, 24, 1334938443), (1412, 21, 878895250)]:
            row = rows[i]
            self.assertIn(f'模板 {n}', row['aliases'])
            self.assertIn(str(operation), row['description'])
            self.assertIn(str(operation), row['englishDescription'])
            self.assertIn('光能者 → 普通作战', row['description'])
            self.assertIn(f'只选 #{i}', row['description'])
        self.assertIn('不含毒素授粉', rows[1410]['name'])
        self.assertIn('可出毒素授粉', rows[1411]['name'])
        self.assertIn('难度 3–10', rows[1411]['description'])
        self.assertIn('抑制毒素授粉', rows[1411]['aliases'])
        self.assertIn('SUPPRESS TOXIC POLLINATION', rows[1411]['aliases'])
        self.assertNotIn('SUPPRESS TOXIC POLLINATION', rows[1410]['aliases'])
        self.assertIn('虚空集群一', rows[1410]['aliases'])
        self.assertIn('虚空集群二', rows[1411]['aliases'])
        self.assertIn('利维坦封锁屏障（效果 A）', rows[1404]['aliases'])
        self.assertIn('利维坦封锁屏障（效果 B）', rows[1405]['aliases'])
        self.assertIn('#1373 + #1381 + #1382', rows[1381]['description'])
        self.assertEqual(rows[1381]['values'], [152966721, 1])
        self.assertEqual(rows[1382]['values'], [3194790369, 0])
        self.assertIn('#1404 + #1373', rows[1404]['description'])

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

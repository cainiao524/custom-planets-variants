"""Owner loadout and temporary effects must never claim the other's IDs."""
import asyncio
import json
import tempfile
import unittest
from pathlib import Path
from test_war_status_addon import addon, flow

ROOT = Path(__file__).resolve().parents[1]
CAT = json.loads((ROOT / 'assets/registration_history.json').read_bytes())['snapshots'][-1]
ROWS = [dict(progressionCategory=cat, itemId=i, mixId=m, parentId=p)
        for cat, i, m, p in CAT['rows']]
ROWS.append(dict(progressionCategory=0, itemId=1042447730, mixId=1788177336, parentId=933127708))
TABLE = json.loads((ROOT / 'assets/stratagem_trials.json').read_bytes())['entries']
ALL = [list(addon.local_permit_binding(r['stratagemTypeId'])) for r in TABLE if not r['licenseMixId']]
FLARE = [5, 1695682779, 3964665861, 3319602954]
EMPTY = {'items': [], 'customization': []}
TEST_EFFECT = dict(addon.ARCHIVE_TEMPLATE, id=1088)
GAME = {'planetStatus': [{'index': 100}], 'planetActiveEffects': [], 'globalEvents': []}


class Permits(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.hook = addon.WarStatusAddon()
        self.hook.plan_path = self.root / 'plan.json'
        self.hook.health_path = str(self.root / 'health.json')
        self.hook.plan_path.write_text(json.dumps(dict(schema=2, galaxy={}, preRegister=False,
            targets=[dict(planet=100, effect_mode='append', effects=[])])))
        self.save([FLARE])

    def save(self, selected, items=None, **extra):
        data = dict(enabled=True, items=items or [], customization=[], localPermits=selected)
        data.update(extra)
        (self.root / 'inventory-preview.json').write_text(json.dumps(data))

    def send(self, path=addon.ITEM_CATALOG, doc=ROWS, code=200):
        msg = flow(path, doc)
        msg.response.status_code = code
        self.hook.process_response(msg)
        return json.loads(msg.response.content)

    def owned(self, doc=EMPTY):
        return [r['mixId'] for r in self.send(addon.INVENTORY, doc)['items']]

    def test_official_table_is_unmodified_even_with_every_permit(self):
        self.assertEqual(len(ALL), 59)
        self.assertIn(FLARE, ALL)
        self.save(ALL)
        for doc in (ROWS, {'items': ROWS, 'future': {'data': 3}}):
            res = self.send(doc=doc)
            items = res if type(doc) is list else res['items']
            if type(doc) is dict:
                self.assertEqual(res['future'], doc['future'])
            self.assertEqual(items[:len(ROWS)], ROWS)
            self.assertEqual(len(items) - len(ROWS), 2 * len(ALL))
            self.assertEqual(len(addon.public_links(items)), 113 + len(ALL))
            self.assertEqual(self.owned(), [v for pair in ALL for v in pair[2:]])
            snap = json.loads((self.root / 'item-catalog.json').read_bytes())
            self.assertEqual(len(snap['licenseLinks']), 113)
            self.assertEqual(len(snap['trialItems']), 116)
            self.assertNotIn(str(FLARE[2]), json.dumps(snap))
        self.assertEqual(self.hook.item_catalog['localBlocked'], [])
        self.assertEqual(len(self.hook.inventory['localOwned']), 59)

    def test_empty_plan_round_trip_and_independent_manual_limits(self):
        manual = [dict(mixId=10000+i, amount=1, isDiscovered=True) for i in range(128)]
        self.save(ALL, manual)
        self.send()
        self.assertEqual(len(self.owned()), 128 + 2 * len(ALL))
        self.save([], manual)
        self.assertEqual(len(self.owned()), 128)
        self.assertEqual(self.send(), ROWS)
        self.save(ALL, manual, enabled=False)
        self.assertEqual(self.send(), ROWS)
        self.assertEqual(self.owned(), [])
        self.assertNotIn('localOwned', self.hook.inventory)

    def test_tampered_plans_and_wrong_identity_are_rejected(self):
        for bad in ([FLARE, FLARE], [[5, 1, 2, 3]], [[5, 1695682779, 1, 2]],
                    [[False, 1, 2, 3]], [None], [FLARE] * 168, 'all', [[168, 1, 2, 3]]):
            self.save(bad)
            self.assertEqual(self.send(), ROWS)
            self.assertEqual(self.owned(), [])
        self.save([FLARE], [dict(mixId=FLARE[2], amount=1, isDiscovered=True)])
        self.assertEqual(self.send(), ROWS)
        self.assertEqual(self.owned(), [])

    def test_official_parent_appearing_disables_local_card_but_not_other_cards(self):
        self.save([FLARE, ALL[1]])
        self.send()
        self.assertEqual(len(self.owned()), 4)
        new = ROWS + [dict(progressionCategory=11, itemId=57, mixId=57),
                      dict(progressionCategory=10, itemId=FLARE[1], mixId=61, parentId=57)]
        response = self.send(doc=new)
        self.assertEqual(response[:len(new)], new)
        self.assertEqual(self.hook.item_catalog['localReplaced'], [5])
        self.assertEqual(self.owned(), ALL[1][2:])
        self.send()
        self.assertEqual(len(self.owned()), 4)

    def test_catalog_must_precede_inventory_and_stale_pairs_are_revoked(self):
        self.assertEqual(self.owned(), [])
        self.send()
        self.assertEqual(self.owned(), FLARE[2:])
        self.save([ALL[1]])
        self.assertEqual(self.owned(), [])
        self.send()
        self.assertEqual(self.owned(), ALL[1][2:])
        for code, doc in [(503,ROWS), (200,{}), (200,[]), (200,[{}]), (200,[None])]:
            self.send(doc=doc, code=code)
            self.assertEqual(self.owned(), [])
            self.send()
            self.assertEqual(self.owned(), ALL[1][2:])

    def test_concurrent_inventory_waits_for_items(self):
        async def exercise():
            first = flow(addon.INVENTORY, EMPTY)
            task = asyncio.create_task(self.hook.response(first))
            await asyncio.sleep(0)
            self.assertFalse(task.done())
            await self.hook.response(flow(addon.ITEM_CATALOG, ROWS))
            await task
            return json.loads(first.response.content)
        self.assertEqual([r['mixId'] for r in asyncio.run(exercise())['items']], FLARE[2:])

    def test_collisions_skip_one_pair_and_preserve_its_source(self):
        self.save([FLARE, ALL[1]])
        for clash in (dict(progressionCategory=0, itemId=55, mixId=FLARE[2]),
                      dict(progressionCategory=11, itemId=FLARE[3], mixId=56),
                      dict(progressionCategory=10, itemId=FLARE[1], mixId=FLARE[1]),
                      dict(progressionCategory=10, itemId=55, mixId=FLARE[1])):
            new = ROWS + [clash]
            out = self.send(doc=new)
            self.assertEqual(out[:len(new)], new)
            self.assertEqual(self.owned(), ALL[1][2:])
            self.assertEqual(self.hook.item_catalog['localBlocked'], [5])

    def test_inventory_deduplicates_without_altering_owned_row_or_customization(self):
        self.send()
        for sequence in ([],FLARE[2:3], FLARE[3:], FLARE[2:]):
            doc = dict(items=[dict(mixId=m, amount=2, isDiscovered=True) for m in sequence],
                       customization=[{'key':'leave untouched'}])
            after = self.send(addon.INVENTORY, doc)
            self.assertEqual(after['items'][:len(sequence)], doc['items'])
            self.assertEqual(after['customization'], doc['customization'])
            self.assertCountEqual([r['mixId'] for r in after['items']], FLARE[2:])
            self.assertEqual(self.send(addon.INVENTORY, after), after)

    def test_flare_9046_is_still_independent_when_selected_for_planet(self):
        self.hook.plan_path.write_text(json.dumps(dict(schema=2, galaxy={}, preRegister=True,
            targets=[dict(planet=100, effect_mode='append', effects=[9046])])))
        self.send('/api/WarSeason/GalacticWarEffects', [TEST_EFFECT])
        items = self.send()
        self.assertEqual([r['mixId'] for r in items if r['itemId']==FLARE[1]], [FLARE[1],FLARE[3]])
        self.assertIn(9046, self.hook.buzzard.available())
        status = self.send('/api/WarSeason/801/Status', GAME)
        self.assertEqual(status['planetActiveEffects'], [dict(index=100, galacticEffectId=9046)])
        self.assertEqual(self.owned(), FLARE[2:])

if __name__ == '__main__':
    unittest.main()

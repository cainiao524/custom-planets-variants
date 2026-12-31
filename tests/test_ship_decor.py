"""Synthetic public war data. No game or network required."""
import copy
import importlib.util
from pathlib import Path
import unittest


spec = importlib.util.spec_from_file_location(
    "decor_addon", Path(__file__).resolve().parents[1] / "proxy/war_status_addon.py")
addon = importlib.util.module_from_spec(spec)
spec.loader.exec_module(addon)
LIBERTY, FESTIVAL = 3024757915, 582317299


class ShipDecorTests(unittest.TestCase):
    def setUp(self):
        self.status = dict(time=90123, planetStatus=[dict(index=0), dict(index=1)],
                           planetActiveEffects=[], globalEvents=[
                               dict(eventId=1900000000, id32=1234, effectIds=[1439],
                                    planetIndices=[1], title="Order", expireTime=200000)])

    def rewrite(self, **options):
        self.report = {}
        original = copy.deepcopy(self.status)
        result, count = addon.rewrite_status(
            self.status, dict(targets=[], galaxy=options), {1330, 1439},
            effect_types={1330: 71}, effect_hashes={1330: 4025304168}, recovery=self.report)
        self.assertEqual(original, self.status)
        self.assertEqual(count > 0, original != result)
        return result

    def test_both_then_follow_game_and_idempotent_refresh(self):
        out = self.rewrite(shipDecor="both")
        self.assertEqual([e["id32"] for e in out["globalEvents"]], [1234, LIBERTY, FESTIVAL])
        self.assertEqual(out["globalEvents"][0], self.status["globalEvents"][0])
        self.assertEqual(len({e["eventId"] for e in out["globalEvents"]}), 3)
        for e in out["globalEvents"][1:]:
            self.assertEqual(e["expireTime"], 90123 + 86400)
            self.assertEqual((e["effectIds"], e["planetIndices"]), ([], []))
        self.assertEqual(self.rewrite(), self.status)
        self.status = out
        self.assertEqual(self.rewrite(shipDecor="both"), out)

    def test_existing_event_with_rewards_is_not_deleted(self):
        event = dict(eventId=1501083, id32=LIBERTY, flag=4, title="x", effectIds=[1329,1330],
                     planetIndices=[0], expireTime=120000, extra=True)
        self.status["globalEvents"].append(event)
        self.assertEqual(self.rewrite(shipDecor="liberty_day"), self.status)
        for mode in ["off", "festival_of_reckoning"]:
            out = self.rewrite(shipDecor=mode)
            self.assertEqual(out["globalEvents"][1], dict(event,id32=0))
            self.assertEqual(len(out["globalEvents"]), 2 if mode == "off" else 3)

    def test_never_evict_or_partially_replace_on_overflow(self):
        rows = self.status["globalEvents"]
        rows.extend(dict(eventId=n, id32=n) for n in range(1, 7))
        self.assertEqual(self.rewrite(shipDecor="both"), self.status)
        self.assertEqual(self.report["ship_decor"]["ship"], "capacity")
        self.assertEqual(len(self.rewrite(shipDecor="liberty_day")["globalEvents"]), 8)
        rows.extend([dict(eventId=20,id32=FESTIVAL),dict(eventId=21,id32=LIBERTY)])
        self.assertEqual(self.rewrite(shipDecor="liberty_day"), self.status)
        self.assertEqual(self.report["ship_decor"]["ship"], "capacity")

    def test_legacy_switch_does_not_touch_fireworks_or_event_effects(self):
        self.status["globalEvents"].append(dict(id32=LIBERTY, planetIndices=[0], effectIds=[1329, 1330]))
        self.status["planetActiveEffects"] = [dict(index=0, galacticEffectId=1330)]
        out = self.rewrite(earthFireworks=False, shipDecor="both")
        self.assertEqual(out["planetActiveEffects"], self.status["planetActiveEffects"])
        self.assertEqual(out["globalEvents"][:2], self.status["globalEvents"])
        self.assertEqual(self.report["ship_decor"], {"ship": "ok"})
        self.status["globalEvents"].pop()
        self.status["planetActiveEffects"].clear()
        self.assertEqual(self.rewrite(earthFireworks=True), self.status)

    def test_missing_time_leaves_existing_events_intact(self):
        self.status.pop("time")
        self.assertEqual(self.rewrite(shipDecor="both"), self.status)
        self.assertEqual(self.report["ship_decor"], {"ship": "clock"})

    def test_reject_unknown_modes(self):
        for options in ({"shipDecor":"liberty"}, {"shipDecor":None}, {"shipDecor":0}):
            with self.assertRaises(ValueError):
                addon.normalize_targets(dict(targets=[],galaxy=options))

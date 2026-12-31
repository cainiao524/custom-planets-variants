"""Offline mitmproxy hook/transform regression. Never opens network listeners."""
import importlib.util
import json
from pathlib import Path
from types import SimpleNamespace
import unittest
import os
import tempfile
import asyncio
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("war_status_addon", Path(__file__).resolve().parents[1]/"proxy/war_status_addon.py")
addon = importlib.util.module_from_spec(spec)
spec.loader.exec_module(addon)
PLAN = {"targets": [{"planet": 182, "variant": "test"}], "variants": {"test": [1373, 1386]}}
BASE = {"planetStatus": [{"index": 182}], "planetActiveEffects": [], "unchanged": {"owner": 4}}


def flow(path, document, host=addon.HOST, method="GET"):
    return SimpleNamespace(request=SimpleNamespace(pretty_host=host, path=path, method=method),
                           response=SimpleNamespace(status_code=200, content=json.dumps(document).encode(), headers={"etag": "old"}))


class EffectModeTests(unittest.TestCase):
    def test_game_capture_keeps_identity_for_online_text_without_copying_freeform_fields(self):
        raw = dict(id=1441, effectType=36, gameplayEffectId32=0, flags=1,
                   descriptionFluffHash=0, nameHash=1739263684, descriptionGamePlayLongHash=2572251108,
                   descriptionGamePlayShortHash=4223398790, valueTypes=[4, 1], values=[4294006725, -90])
        public = addon.public_effect(dict(raw, name="unused", private="not public"))
        types, values = raw.pop("valueTypes"), raw.pop("values")
        self.assertEqual(public, dict(raw, identityTypes=types, identityValues=values))

    def test_reviewed_effect_subjects_are_public_numbers_only(self):
        for typ in (1, 21, 23, 25, 36, 40, 50, 56, 70, 71, 72, 80, 95, 96, 97):
            row = {'id': 1406, 'effectType': typ, 'values': [3250061308.0, -70]}
            self.assertEqual(addon.public_effect(row)['identityValues'], [3250061308, -70])
            self.assertEqual(addon.public_effect(dict(row, valueTypes=[4, 2]))['identityTypes'], [4, 2])
            self.assertTrue(addon.public_effect(dict(row, valueTypes=[False, 1]))['unreviewedParameters'])
            for bad in ([1], [1, 0, 4], [True, 0], [1.5, 0], ['1', 0], [2**32, 0]):
                self.assertNotIn('identityValues', addon.public_effect(dict(row, values=bad)))
        self.assertNotIn('identityValues', addon.public_effect(dict(row, effectType=32)))

    def setUp(self):
        self.plan = {"targets": [
            {"planet": 7, "effects": [1, 4, 4], "effect_mode": "append"},
            {"planet": 16, "effects": [3, 5, 5], "effect_mode": "replace"},
        ]}
        self.doc = {"planetStatus": [{"index": n} for n in (7, 16, 37)],
                    "planetActiveEffects": [
                        {"index": 7, "galacticEffectId": 1, "extra": "original"},
                        {"index": 16, "galacticEffectId": 2},
                        {"index": 37, "galacticEffectId": 2},
                        {"index": 16, "galacticEffectId": 3},
                        {"index": 16, "galacticEffectId": 3},
                    ]}

    @staticmethod
    def ids(doc, planet):
        return [e['galacticEffectId'] for e in doc['planetActiveEffects'] if e['index'] == planet]

    def test_modes_follow_each_refresh_and_only_change_enabled_planets(self):
        report = {}
        before = json.dumps(self.doc)
        result, changes = addon.rewrite_status(self.doc, self.plan, {1, 3, 4, 5}, recovery=report)
        self.assertGreater(changes, 0)
        self.assertEqual(json.dumps(self.doc), before)
        self.assertEqual(self.ids(result, 7), [1, 4])
        self.assertEqual(result['planetActiveEffects'][0]['extra'], 'original')
        self.assertEqual(self.ids(result, 16), [3, 5])
        self.assertEqual(report['replaced_effects'], {16: [3, 5]})
        self.assertEqual(self.ids(result, 37), [2])
        self.assertEqual(addon.rewrite_status(result, self.plan, {1, 3, 4, 5}), (result, 0))
        for n in (7, 16):
            self.doc['planetActiveEffects'].append({"index": n, "galacticEffectId": 99})
        result, _ = addon.rewrite_status(self.doc, self.plan, {1, 3, 4, 5})
        self.assertEqual(self.ids(result, 7), [1, 99, 4])
        self.assertEqual(self.ids(result, 16), [3, 5])
        self.plan["targets"][1]["enabled"] = False
        result, _ = addon.rewrite_status(self.doc, self.plan, {1, 4})
        self.assertEqual(self.ids(result, 16), [2, 3, 3, 99])

    def test_empty_replace_clears_and_empty_append_preserves(self):
        for row in self.plan['targets']:
            row['effects'] = []
        report = {}
        result, changes = addon.rewrite_status(self.doc, self.plan, None, recovery=report)
        self.assertEqual(changes, 3)
        self.assertEqual(self.ids(result, 16), [])
        self.assertEqual(self.ids(result, 7), [1])
        self.assertEqual(self.ids(result, 37), [2])
        self.assertEqual(report['replaced_effects'], {16: []})

    def test_unavailable_ids_defer_entire_replacement_and_retry(self):
        for catalog in (None, {1, 3, 4}):
            report = {}
            result, _ = addon.rewrite_status(self.doc, self.plan, catalog, recovery=report)
            self.assertEqual(self.ids(result, 16), [2, 3, 3])
            self.assertIn(5, report['deferred_replacements'][16])
            self.assertNotIn('replaced_effects', report)
            if catalog:
                self.assertEqual(self.ids(result, 7), [1, 4])
        result, _ = addon.rewrite_status(self.doc, self.plan, {1, 3, 4, 5}, recovery={})
        self.assertEqual(self.ids(result, 16), [3, 5])

    def test_explicit_mode_does_not_infer_legacy_partners_or_count_original_slots(self):
        ids = [1244, *range(100, 131)]
        target = self.plan['targets'][1]
        target['effects'] = ids
        result, _ = addon.rewrite_status(self.doc, self.plan, set(ids + [1, 4, 1386]),
                                         effect_types={1244: 40, 1386: 71})
        self.assertEqual(self.ids(result, 16), ids)

    def test_mismatched_variant_in_replace_preserves_original_and_other_planets(self):
        target = self.plan['targets'][1]
        target['variant_groups'] = ['pair']
        self.plan['variant_definitions'] = {'pair': [
            {'id': 3, 'effectType': 40, 'nameHash': 103},
            {'id': 5, 'effectType': 71, 'nameHash': 105}]}
        report = {}
        result, _ = addon.rewrite_status(self.doc, self.plan, {1, 3, 4, 5}, recovery=report,
                                         effect_types={3: 40, 5: 71}, effect_hashes={3: 103, 5: 999})
        self.assertEqual(self.ids(result, 16), [2, 3, 3])
        self.assertEqual(self.ids(result, 7), [1, 4])
        self.assertEqual(report['deferred_replacements'], {16: [3, 5]})

    def test_invalid_or_ambiguous_modes_fail_validation(self):
        for invalid in [False, None, 'over', 42, []]:
            self.plan['targets'][1]['effect_mode'] = invalid
            with self.assertRaises(ValueError):
                addon.normalize_targets(self.plan)
        self.plan['targets'][1].update(effect_mode='replace', exclude_effects=[2])
        with self.assertRaises(ValueError):
            addon.normalize_targets(self.plan)


class NativeEffectTests(unittest.TestCase):
    def setUp(self):
        self.target = {"planet": 127, "effects": [], "exclude_effects": [1241, 1241]}
        self.plan = {"targets": [self.target]}
        self.entries = [{"index": pid, "galacticEffectId": eid}
                        for pid, eid in [(127, 1241), (85, 1252), (127, 1431), (51, 1241)]]
        self.doc = {"planetStatus": [{"index": n} for n in (127, 51, 85)],
                    "planetActiveEffects": self.entries}
        self.report = {}

    def apply_plan(self, allowed=(1241, 1252, 1431), name_hash=260372133):
        return addon.rewrite_status(self.doc, self.plan, allowed, recovery=self.report,
                                    effect_types={1241: 71, 1252: 71},
                                    effect_hashes={1241: name_hash, 1252: 1664620687})

    def test_removal_only_is_planet_specific_reversible_and_keeps_the_source(self):
        before = json.dumps(self.doc)
        result, changes = self.apply_plan()
        self.assertEqual(changes, 1)
        self.assertEqual(result["planetActiveEffects"], self.entries[1:])
        self.assertEqual(json.dumps(self.doc), before)
        self.assertEqual(self.report["excluded_effects"], {127: [1241]})
        self.target["enabled"] = False
        self.assertEqual(self.apply_plan(), (self.doc, 0))

    def test_no_catalog_or_changed_identity_keeps_the_original(self):
        for allowed, name in [(None, 260372133), ([], 260372133), ([1241], 123)]:
            self.report.clear()
            self.assertEqual(self.apply_plan(allowed, name), (self.doc, 0))
            self.assertEqual(self.report["skipped_exclusions"], {127: [1241]})
        self.target["exclude_effects"] = [1252]
        self.assertEqual(self.apply_plan(), (self.doc, 0))
        self.assertEqual(self.report["absent_exclusions"], {127: [1252]})
        self.target["planet"] = 85
        self.assertEqual(self.apply_plan()[1], 1)

    def test_removal_frees_a_slot_before_merging(self):
        self.entries.extend({"index": 127, "galacticEffectId": n} for n in range(1, 31))
        self.target["effects"] = [1431, 999]
        result, changes = self.apply_plan([1241, 1431, 999])
        self.assertEqual(changes, 2)
        self.assertEqual(len(result["planetActiveEffects"]), len(self.entries))
        self.assertEqual(result["planetActiveEffects"][-1]["galacticEffectId"], 999)

    def test_invalid_exclusions_and_conflicts_rejected(self):
        self.target["effects"] = [1431]
        for invalid in [1241, [False], [-1], [0], [2**31], [1431]]:
            self.target["exclude_effects"] = invalid
            with self.assertRaises(ValueError):
                self.apply_plan()


class AtlasTests(unittest.TestCase):
    def setUp(self):
        self.info=dict(warId=5,layoutVersion=1,planetInfos=[
            dict(index=7,position=dict(x=0,y=0),settingsHash=897386910,maxHealth=1000),
            dict(index=16,position=dict(x=.2,y=.1),settingsHash=897386910,maxHealth=1000)],
            planetRegions=[])
        self.doc=dict(warId=5,layoutVersion=1,planetStatus=[dict(index=7,owner=3,players=7,health=800)],
                      planetRegions=[],campaigns=[],planetActiveEffects=[dict(index=7,galacticEffectId=55)])
        self.factory=dict(settingsHash=2340207578,maxHealth=800000,regionSize=3,flags=1,damageMultiplier=1.2,
                          owner=3,health=6000,availabilityFactor=.8,isAvailable=True,regen=1.5)
        self.city=dict(self.factory,settingsHash=4196558004,flags=0,isAvailable=False)
        self.edit=dict(x=.33,y=-.25,health=500,waypoints=[16],regions=[self.factory,self.city])
        self.target=dict(planet=7,effects=[],atlas=self.edit)
        self.plan={'targets':[self.target]}

    def test_regions_definition_and_state_separate_reversible_and_sorted(self):
        before=json.dumps((self.doc,self.info))
        world=addon.map_definitions(self.info,self.plan)
        self.assertEqual([r['settingsHash'] for r in world['planetRegions']],[2340207578,4196558004])
        self.assertNotIn('owner',world['planetRegions'][0])
        self.assertEqual([r['regionIndex'] for r in world['planetRegions']],[0,1])
        out,count=addon.rewrite_status(self.doc,self.plan,set(),region_reference=world,recovery={})
        self.assertTrue(count)
        self.assertEqual(out['planetStatus'][0]['position'],world['planetInfos'][0]['position'])
        self.assertEqual(out['planetStatus'][0]['health'],500)
        self.assertEqual([r['isAvailable'] for r in out['planetRegions']],[True,False])
        self.assertEqual(out['planetRegions'][0]['regerPerSecond'],1.5)
        self.assertEqual(json.dumps((self.doc,self.info)),before)
        self.target['enabled']=False
        self.assertEqual(addon.map_definitions(self.info,self.plan),self.info)
        self.assertEqual(addon.rewrite_status(self.doc,self.plan,set(),region_reference=self.info,recovery={})[0],self.doc)

    def test_new_node_dormant_and_global_only_apply_on_matching_war(self):
        self.plan={'targets':[dict(planet=501,effects=[],atlas={'new':True,'terrain':897386910,'x':.4,'y':.3})],
                   'galaxy':{'dormant':True,'race':2,'effects':[10]}}
        world=addon.map_definitions(self.info,self.plan)
        out,_=addon.rewrite_status(self.doc,self.plan,{10},region_reference=world,recovery={})
        self.assertEqual([p['index'] for p in out['planetStatus']],[7,16,501])
        self.assertEqual(len([e for e in out['planetActiveEffects'] if e['galacticEffectId']==10]),3)
        stale,_=addon.rewrite_status(self.doc,self.plan,{10},region_reference=dict(world,warId=4),recovery={})
        self.assertEqual(len(stale['planetStatus']),1)

    def test_per_planet_global_and_station_suppression(self):
        self.doc['planetStatus'].append(dict(index=16,owner=3))
        self.doc['globalEvents']=[dict(eventId=1,planetIndices=[],effectIds=[5,6,7])]
        self.doc['spaceStations']=[dict(planetIndex=7,activeEffectIds=[88,89])]
        self.plan['galaxy']=dict(blocked=[6],effects=[5,8])
        self.target['atlas']={'blocked':[5,88]}
        out,_=addon.rewrite_status(self.doc,self.plan,{5,8},recovery={})
        self.assertEqual(out['spaceStations'][0]['activeEffectIds'],[89])
        self.assertEqual(out['globalEvents'][0]['effectIds'],[7])
        self.assertEqual(EffectModeTests.ids(out,7),[55,8])
        self.assertEqual(EffectModeTests.ids(out,16),[5,8])
        self.assertEqual(self.doc['globalEvents'][0]['effectIds'],[5,6,7])

    def test_optional_pairs_do_not_override_exact_mode(self):
        row=dict(planet=7,effects=[1435],effect_mode='append')
        plan={'targets':[row],'galaxy':{'autoPairs':True}}
        options=dict(effect_types={1435:40,1436:71},effect_hashes={1435:100,1436:101},recovery={})
        result,_=addon.rewrite_status(self.doc,plan,{1435,1436},**options)
        self.assertEqual(EffectModeTests.ids(result,7),[55,1435,1436])
        row['effect_mode']='replace'
        result,_=addon.rewrite_status(self.doc,plan,{1435,1436},**options)
        self.assertEqual(EffectModeTests.ids(result,7),[1435])

    def test_new_regions_wait_for_current_definitions(self):
        pending={}
        result,_=addon.rewrite_status(self.doc,self.plan,set(),region_reference=self.info,recovery=pending)
        self.assertEqual(result['planetRegions'],[])
        self.assertEqual(pending['pending_regions'],[7])

    def test_numeric_override_requires_identity_and_valid_slot(self):
        rule=addon.NUMERIC[55]
        rows=[dict(id=55,effectType=rule[0],valueTypes=[rule[5],0],values=[100,0],nameHash=rule[6])]
        self.assertEqual(addon.numeric_effects(rows,{'55':110}),1)
        self.assertEqual(addon.numeric_effects(rows,{'55':99999}),0)
        self.assertEqual(rows[0]['values'],[110,0])
        rows[0]['nameHash']=12
        self.assertEqual(addon.numeric_effects(rows,{'55':105}),0)
        self.assertEqual(rows[0]['values'],[110,0])

    def test_polling_unchanged_by_default_and_limited_to_status(self):
        hook=addon.WarStatusAddon()
        data={'pollingConfiguration':[{'id32':1370749971,'interval':300},{'id32':12,'interval':300}]}
        f=flow('/api/Configuration/GameClient',data)
        hook.process_response(f)
        self.assertEqual(json.loads(f.response.content),data)
        hook.plan={'targets':[],'galaxy':{'poll':15}}
        hook.process_response(f)
        self.assertEqual([r['interval'] for r in json.loads(f.response.content)['pollingConfiguration']],[15,300])

    def test_new_official_region_can_be_copied_but_extra_schema_is_preserved(self):
        row = dict(settingsHash=4012345678, maxHealth=712345, regionSize=2, flags=0, damageMultiplier=1.5)
        official = dict(row, planetIndex=2, regionIndex=0, regionType="Harbor")
        info = dict(planetInfos=[dict(index=1),dict(index=2)], planetRegions=[official])
        plan = dict(targets=[dict(planet=1, atlas=dict(regions=[row]))])
        result = addon.map_definitions(info, plan)
        self.assertEqual(result["planetRegions"][-1], dict(official, planetIndex=1))
        official["extraLayout"] = {"future": True}
        self.assertEqual(addon.map_definitions(info, plan), info)
        with self.assertRaises(ValueError):
            addon.map_definitions(dict(info, planetRegions=[]), plan)

    def test_extended_and_trial_buzzard_share_one_slot_without_extra_rearm(self):
        atlas=json.loads((Path(__file__).resolve().parents[1]/'assets/atlas.json').read_bytes())
        self.assertEqual(set(map(int,atlas['regions'])),addon.REGION_HASHES)
        self.assertEqual({r[0]:tuple(r[1:4]) for r in atlas['extended']},addon.EXTENDED)
        self.assertEqual(len(addon.EXTENDED),100)
        self.assertEqual([r[0] for r in atlas['extended'] if r[4]=='buzzard'],list(range(9001,9009)))
        self.assertEqual({int(k):v for k,v in atlas['values'].items()},addon.NUMERIC)
        trial=addon.BuzzardTrial()
        trial.selections={7:[125]}
        trial.types=[125]
        trial.report={'planet':7,'planets':{7:{}}}
        trial.sync_extended({'targets':[dict(planet=7,effects=[9001])]})
        trial.ready={'items','effects'}
        self.doc['planetActiveEffects']=[dict(index=7,galacticEffectId=9001)]
        out,count=trial.overlay(self.doc)
        self.assertEqual(count,0)
        self.assertEqual(EffectModeTests.ids(out,7),[9001])
        self.assertNotIn(addon.TRIAL_BASE+155,trial.registrations())


class BuzzardTrialTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.hook = addon.WarStatusAddon()
        self.hook.plan_path = self.root / "plan.json"
        self.hook.plan_path.write_text(json.dumps({"targets": []}), "utf8")
        self.hook.health_path = str(self.root / "health.json")
        self.hook.reload_plan()
        self.config = self.root / "buzzard-trial.json"
        self.plan = {"enabled": True, "planet": 182, "types": [20, 156]}
        self.config.write_text(json.dumps(self.plan), "utf8")
        self.items = [{"mixId": 2474408748, "itemId": 2474408748, "progressionCategory": 11},
                      {"mixId": 700547364, "itemId": 1238358532, "parentId": 2474408748,
                       "progressionCategory": 10}]
        self.effects = [{"id": 1279, "effectType": 32, "valueTypes": [4, 1], "values": [2074801524, 0]}]
        self.gwe = "/api/WarSeason/GalacticWarEffects"
        self.status = "/api/WarSeason/801/Status"

    def send(self, path, doc, code=200):
        f = flow(path, doc)
        f.response.status_code = code
        self.hook.process_response(f)
        return json.loads(f.response.content)

    def test_mission_vessel_reuses_known_non_stratagem_row_without_duplication(self):
        self.config.write_text(json.dumps({**self.plan,"types":[32]}),"utf8")
        items=self.items+[dict(progressionCategory=0,itemId=1042447730,mixId=1788177336)]
        self.assertEqual(self.send(addon.ITEM_CATALOG,items),items)
        self.assertEqual(self.send(self.gwe,self.effects)[-1]["values"][0],1788177336)
        self.assertEqual(len(self.send(self.status,BASE)["planetActiveEffects"]),1)
        self.send(addon.ITEM_CATALOG,self.items)
        self.assertEqual(self.send(self.status,BASE),BASE)

    def test_whole_trial_table_matches_resource_and_shared_companions(self):
        source = Path(__file__).resolve().parents[1]/"assets/stratagem_trials.json"
        data=json.loads(source.read_bytes())["entries"]
        self.assertEqual([x['stratagemTypeId'] for x in data],list(range(1,168)))
        for row in data:
            tid=row['stratagemTypeId']
            self.assertEqual(addon.TRIAL_TABLE[tid],
                (row['itemId'],row['mixId'],max(0,row['uses']),row['extraStratagemId']))
            if row['extendedId']:
                self.assertEqual(addon.EXTENDED[row['extendedId']],addon.TRIAL_TABLE[tid][:3])
        self.config.write_text(json.dumps({**self.plan,'types':[1,3,19,20,46,54,155,167]}),'utf8')
        self.send(addon.ITEM_CATALOG,self.items)
        result=self.send(self.gwe,self.effects)
        active=self.send(self.status,BASE)['planetActiveEffects']
        self.assertEqual([r['galacticEffectId']-addon.TRIAL_BASE for r in active],[1,3,19,20,46,54,155,167])
        self.assertEqual(len(result),9)
        self.config.write_text(json.dumps({**self.plan,'types':[1,167]}),'utf8')
        self.assertEqual([r['galacticEffectId']-addon.TRIAL_BASE for r in self.send(self.status,BASE)['planetActiveEffects']],[1,167])

    def test_buzzard_native_rearm_does_not_disable_eagle_or_explicit_rearm(self):
        self.config.write_text(json.dumps({**self.plan,'types':[3,20,46]}),'utf8')
        self.send(addon.ITEM_CATALOG,self.items)
        self.send(self.gwe,self.effects)
        def ids():
            return [i-addon.TRIAL_BASE for i in EffectModeTests.ids(self.send(self.status,BASE),182)]
        self.assertEqual(ids(),[3,20,46,54])
        self.assertEqual(self.hook.buzzard.report['planets'][182]['companions'],[54])
        self.config.write_text(json.dumps({**self.plan,'types':[20,155,155]}),'utf8')
        self.send(addon.ITEM_CATALOG,self.items)
        self.send(self.gwe,self.effects)
        self.assertEqual(ids(),[20,155])
        self.assertEqual(self.hook.buzzard.report['planets'][182]['companions'],[])

    def test_official_rearm_uses_child_mix_once_and_cooldown_is_not_a_grant(self):
        self.config.write_text(json.dumps({**self.plan,'types':[20,46,155,155]}),'utf8')
        rearm=dict(progressionCategory=10,itemId=2218957487,mixId=4294006725,parentId=1971768661)
        result=self.send(addon.ITEM_CATALOG,self.items+[rearm])
        self.assertEqual([r for r in result if r['itemId']==2218957487],[rearm])
        cooldown=dict(id=1441,effectType=36,nameHash=1739263684,valueTypes=[4,1],values=[4294006725,-90])
        result=self.send(self.gwe,self.effects+[cooldown])
        grants=[r for r in result if r.get('effectType')==32 and r.get('values',[0])[0]==4294006725]
        self.assertEqual([r['id'] for r in grants],[addon.TRIAL_BASE+155])
        self.assertEqual(addon.numeric_effects([cooldown],{'1441':-45}),1)
        self.assertEqual(cooldown['values'],[4294006725,-45])

    def test_planet_and_galaxy_buzzards_use_only_requested_slots(self):
        self.config.write_text(json.dumps({**self.plan,'enabled':False}),'utf8')
        plan={'targets':[{'planet':182,'effects':[9001,9006],'effect_mode':'append'}],
              'galaxy':{'effects':[9001,9002]}}
        self.hook.plan_path.write_text(json.dumps(plan),'utf8')
        self.hook.reload_plan()
        items=self.send(addon.ITEM_CATALOG,self.items)
        effects=self.send(self.gwe,self.effects)
        self.assertFalse(any(r['itemId']==2218957487 or r['mixId']==4294006725 for r in items))
        self.assertEqual({r['id']:r['values'] for r in effects[1:]},
                         {9001:[1595311067,2],9002:[4057060964,3],9006:[363224733,1]})
        original=[dict(index=p,galacticEffectId=i) for p in (182,198) for i in range(1,31)]
        doc=dict(BASE,planetStatus=[{'index':182},{'index':198}],planetActiveEffects=original)
        result=self.send(self.status,doc)
        self.assertEqual(EffectModeTests.ids(result,182),[*range(1,31),9001,9006])
        self.assertEqual(EffectModeTests.ids(result,198),[*range(1,31),9001,9002])
        self.assertEqual(self.send(self.status,result),result)

    def test_disabling_manual_only_planet_preserves_other_active_catalog_entries(self):
        self.config.write_text(json.dumps({**self.plan,'itemIds':[4294967295],'others':[
            {'planet':198,'types':[167],'enabled':True}]}),'utf8')
        doc=dict(BASE,planetStatus=[{'index':182},{'index':198}])
        self.send(addon.ITEM_CATALOG,self.items)
        self.send(self.gwe,self.effects)
        self.assertEqual(EffectModeTests.ids(self.send(self.status,doc),198),[addon.TRIAL_BASE+167])
        self.config.write_text(json.dumps({'planet':198,'types':[167],'enabled':True}),'utf8')
        out=self.send(self.status,doc)
        self.assertEqual(EffectModeTests.ids(out,198),[addon.TRIAL_BASE+167])
        self.assertEqual(EffectModeTests.ids(out,182),[])

    def test_pending_manual_id_requires_an_actual_stratagem_and_keeps_known_entries(self):
        self.config.write_text(json.dumps({**self.plan,"types":[1],"itemIds":[4294967295]}),'utf8')
        self.send(addon.ITEM_CATALOG,self.items+[dict(itemId=4294967295,mixId=45,progressionCategory=1)])
        self.send(self.gwe,self.effects)
        out=self.send(self.status,BASE)
        self.assertEqual(len(out['planetActiveEffects']),1)
        self.assertEqual(self.hook.buzzard.report['planets'][182]['pendingItems'],[4294967295])
        self.send(addon.ITEM_CATALOG,self.items+[dict(itemId=4294967295,mixId=45,progressionCategory=10)])
        self.assertEqual(len(self.send(self.status,BASE)['planetActiveEffects']),1)
        result=self.send(self.gwe,self.effects)
        self.assertEqual(result[-1]['values'],[45,0])
        self.assertEqual(len(self.send(self.status,BASE)['planetActiveEffects']),2)

    def test_all_ui_choices_resolve_to_distinct_local_entries(self):
        asset = Path(__file__).resolve().parents[1] / "ui/assets/armory_catalog.json"
        rows = json.loads(asset.read_text("utf8"))["hiddenStratagems"]
        selected = sorted(r["stratagemTypeId"] for r in rows
                          if r["key"].startswith("buzzard-") and r["extraStratagemId"] == 155)
        self.assertEqual(len(selected), 8)
        self.assertEqual(selected, [20,46,79,109,115,125,140,156])
        self.config.write_text(json.dumps({**self.plan, "types": selected}), "utf8")
        items = self.send(addon.ITEM_CATALOG, self.items)
        effects = self.send(self.gwe, self.effects)
        active = self.send(self.status, BASE)["planetActiveEffects"]
        self.assertEqual(len(active), 8)
        self.assertEqual(len({r["mixId"] for r in items}), len(self.items) + 8)
        self.assertFalse(any(r["itemId"]==2218957487 or r["mixId"]==4294006725 for r in items))
        self.assertNotIn(addon.TRIAL_BASE + 155, [r["id"] for r in effects])
        self.assertEqual(self.hook.buzzard.report['planets'][182]['companions'],[])
        for tid, row in zip(selected, active):
            effect, = [e for e in effects if e["id"] == row["galacticEffectId"]]
            child, = [i for i in items if i["mixId"] == effect["values"][0]]
            expected = addon.TRIAL_TABLE[tid][0]
            self.assertEqual(child["itemId"],expected)
            self.assertEqual(child["mixId"],addon.TRIAL_TABLE[tid][1])
            self.assertNotIn("parentId",child)
            self.assertEqual(child["progressionCategory"],10)
            self.assertEqual(child["tags"],[])
            self.assertFalse(child["isConsumable"])
            self.assertEqual(effect["values"][1],{20:2,46:2,79:2,109:3,115:1,125:2,140:3,156:1}[tid])

    def test_trial_labels_capture_only_a_valid_public_item_reference(self):
        row = dict(id=1438, effectType=32, nameHash=1181673243, valueTypes=[4, 1],
                   values=[4252990341, 0], ignored="discard")
        data = {"galacticEffects": [row]}
        self.assertEqual(self.send(self.gwe, data)["galacticEffects"][0], row)
        published = json.loads((self.root / "catalog.json").read_text("utf8"))["effects"]
        self.assertEqual(published, [dict(id=1438, effectType=32, nameHash=1181673243,
                                          stratagemMixId=4252990341, identityTypes=[4, 1],
                                          grantParameter=0)])
        for types, values in [([4], [4252990341]), ([4, 1, 2], [4252990341, 1, 2]),
                              (None, [4252990341.0])]:
            self.assertEqual(addon.public_effect(dict(row, valueTypes=types, values=values))['stratagemMixId'], 4252990341)
        for override in (dict(effectType=71), dict(valueTypes=[2, 1]), dict(values=[]),
                         dict(values=[1.25]), dict(valueTypes=[]), dict(values=[0]),
                         dict(values=[False, 0]), dict(values=[2**32, 0])):
            self.assertNotIn("stratagemMixId", addon.public_effect({**row, **override}))

    def test_local_only_preserves_inventory_and_published_catalog(self):
        items = self.send(addon.ITEM_CATALOG, {"items": self.items, "other": 1})
        self.assertEqual(items["other"], 1)
        self.assertEqual(items["items"][:2], self.items)
        self.assertEqual(len(items["items"]), 4)
        self.assertEqual(self.send(self.status, BASE), BASE)
        result = self.send(self.gwe, {"galacticEffects": self.effects})["galacticEffects"]
        self.assertEqual([e["id"] for e in result], [1279, 1129316372, 1129316508])
        self.assertEqual([e["values"][0] for e in result[1:]], [3281702796, 2257364273])
        self.assertEqual(self.hook.allowed, {1279})
        cached = json.loads((self.root / "catalog.json").read_text("utf8"))
        self.assertEqual([r["id"] for r in cached["effects"]], [1279])
        doc = dict(BASE, planetStatus=[{"index": 182}, {"index": 198}])
        local = self.send(self.status, doc)
        self.assertEqual(local["planetActiveEffects"], [
            {"index": 182, "galacticEffectId": 1129316372},
            {"index": 182, "galacticEffectId": 1129316508}])
        self.assertEqual(self.send(self.status, local), local)
        self.assertEqual(self.hook.rewrites, 1)
        health = json.loads((self.root / "health.json").read_text("utf8"))
        self.assertEqual(health["buzzard_trial"]["status"], "local_response")
        inventory = {"items": [], "customization": []}
        self.assertEqual(self.send(addon.INVENTORY, inventory), inventory)
        self.assertFalse((self.root / "inventory-preview.json").exists())
        for request in [flow(self.status, doc, method="POST"), flow(self.status, doc, host="example.org")]:
            self.hook.process_response(request)
            self.assertEqual(json.loads(request.response.content), doc)
        self.config.write_text(json.dumps({**self.plan, "enabled": False}), "utf8")
        self.assertEqual(self.send(self.status, doc), doc)
        self.assertEqual(self.send(addon.ITEM_CATALOG, self.items), self.items)
        self.assertEqual(self.send(self.gwe, self.effects), self.effects)

    def test_catalog_order_collisions_and_stale_selection(self):
        self.send(self.gwe, self.effects)
        self.assertEqual(self.send(self.status, BASE), BASE)
        self.send(addon.ITEM_CATALOG, self.items)
        self.assertEqual(len(self.send(self.status, BASE)["planetActiveEffects"]), 2)
        rearm_collision = self.items + [{"mixId": 342750091, "itemId": 0x84429AAF}]
        self.assertEqual(self.send(addon.ITEM_CATALOG, rearm_collision)[:3], rearm_collision)
        self.assertEqual(len(self.send(self.status, BASE)["planetActiveEffects"]), 2)
        collision = self.items + [{"mixId": 2257364273, "itemId": 9}]
        self.assertEqual(self.send(addon.ITEM_CATALOG, collision), collision)
        self.assertEqual(self.hook.buzzard.report["items"], "collision")
        self.assertEqual(self.send(self.status, BASE), BASE)
        self.send(addon.ITEM_CATALOG, self.items)
        self.send(self.gwe, self.effects, code=503)
        self.assertEqual(self.send(self.status, BASE), BASE)
        self.send(self.gwe, self.effects)
        self.config.write_text(json.dumps({**self.plan, "types": [46]}), "utf8")
        self.assertEqual(self.send(self.status, BASE), BASE)
        self.send(addon.ITEM_CATALOG, self.items)
        self.send(self.gwe, self.effects)
        self.assertEqual(len(self.send(self.status, BASE)["planetActiveEffects"]), 1)
        for invalid in ["{", json.dumps({**self.plan, "types": [168]})]:
            self.config.write_text(invalid, "utf8")
            self.assertEqual(self.send(self.status, BASE), BASE)
            self.assertEqual(self.hook.buzzard.report["status"], "invalid")

    def test_shared_catalog_local_selections_and_independent_capacity(self):
        second = {"enabled":True, "planet":198, "types":[20,46]}
        self.config.write_text(json.dumps({**self.plan,"others":[second]}), "utf8")
        doc = dict(BASE, planetStatus=[{"index":182},{"index":198}])
        self.assertEqual(len(self.send(addon.ITEM_CATALOG, self.items)),len(self.items)+3)
        self.assertEqual(len(self.send(self.gwe, self.effects)),len(self.effects)+3)
        def active(original, planet):
            return [r["galacticEffectId"] - 0x43500000 for r in self.send(self.status, original)["planetActiveEffects"]
                    if r["index"]==planet and r["galacticEffectId"] > 0x43500000]
        self.assertEqual(active(doc,182), [20,156])
        self.assertEqual(active(doc,198), [20,46])
        exact = dict(doc, planetActiveEffects=[{"index":182,"galacticEffectId":n} for n in range(1,31)])
        self.assertEqual(active(exact,182), [20,156])
        full = dict(doc, planetActiveEffects=[{"index":182,"galacticEffectId":n} for n in range(1,32)])
        self.assertEqual(active(full,182), [])
        self.assertEqual(active(full,198), [20,46])
        self.assertEqual(self.hook.buzzard.report["planets"][182]["status"],"full")
        self.config.write_text(json.dumps({**self.plan,"enabled":False,"others":[second]}), "utf8")
        self.assertEqual(active(doc,182), [])
        self.assertEqual(active(doc,198), [20,46])

    def test_plan_effects_have_priority_and_no_other_planet_can_borrow_trial_ids(self):
        plan = {"targets": [{"planet": 182, "effects": [1279]},
                            {"planet": 198, "effects": [1129316508]}]}
        self.hook.plan_path.write_text(json.dumps(plan), "utf8")
        self.send(self.gwe, self.effects)
        self.send(addon.ITEM_CATALOG, self.items)
        original = [{"index": 182, "galacticEffectId": i} for i in range(1, 31)]
        doc = dict(BASE, planetActiveEffects=original, planetStatus=[{"index": 182}, {"index": 198}])
        result = self.send(self.status, doc)
        self.assertEqual(result["planetActiveEffects"], original + [{"index": 182, "galacticEffectId": 1279}])
        self.assertEqual(self.hook.buzzard.report["status"], "full")
        self.assertEqual(self.hook.effect_report["unavailable_effects"], {198: [1129316508]})
        self.config.write_text(json.dumps({**self.plan, "planet": 99}), "utf8")
        self.assertEqual(self.send(self.status, doc), result)
        self.assertEqual(self.hook.buzzard.report["status"], "missing_planet")


class RewardSessionTests(unittest.TestCase):
    """Use a single proxy session across edits. No real API or profile is used."""
    def setUp(self):
        tmp=tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root=Path(tmp.name)
        self.hook=addon.WarStatusAddon()
        self.hook.plan_path=self.root/'plan.json'
        self.hook.health_path=str(self.root/'health.json')
        self.plan={'schema':2,'targets':[dict(planet=182,effects=[],effect_mode='replace')],'galaxy':{}}
        self.items=[dict(itemId=111,mixId=111,progressionCategory=10)]
        self.effects=[dict(id=i,effectType=32,valueTypes=[4,1],values=[m,0]) for i,m in
                      [(1438,4252990341),(1437,1427614189),(1343,1427614189),(50001,4252990341)]]
        self.effects.append(dict(id=55,effectType=54))
        self.path='/api/WarSeason/GalacticWarEffects'
        self.save()

    def save(self):
        self.hook.plan_path.write_text(json.dumps(self.plan),'utf8')

    def send(self,path,doc,code=200):
        f=flow(path,doc)
        f.response.status_code=code
        self.hook.process_response(f)
        return json.loads(f.response.content)

    def status(self,doc=BASE):
        self.save()
        return self.send('/api/WarSeason/801/Status',doc)

    def ids(self,doc=BASE):
        return EffectModeTests.ids(self.status(doc),182)

    def catalogs(self):
        self.send(addon.ITEM_CATALOG,self.items)
        self.send(self.path,self.effects)

    def archived_grant_entry(self,item=6700234,mix=3880012345,uses=3,category=10):
        eid=1000000+(mix*37+uses*7919)%1000000
        self.plan['archivedGrants']=[[eid,item,mix,uses,category]]
        self.plan['targets'][0].update(effect_mode='append',effects=[eid])
        self.save()
        return eid

    def test_grant_archive_retired_grant_remains_selectable_with_original_uses_and_no_rearchive(self):
        eid=self.archived_grant_entry()
        self.plan['galaxy']['allowUnlisted']=True
        definitions=self.send(self.path,self.effects)
        self.assertEqual(next(r['values'] for r in definitions if r['id']==eid),[3880012345,3])
        self.assertFalse(eid in self.hook.allowed)
        self.assertFalse(eid in {e['id'] for e in json.loads((self.root/'catalog.json').read_bytes())['effects']})
        self.assertEqual(self.ids(),[])
        items=self.send(addon.ITEM_CATALOG,self.items)
        self.assertEqual([r['itemId'] for r in items if r['mixId']==3880012345],[6700234])
        self.assertEqual(self.ids(),[eid])
        self.plan['targets'][0]['effects']=[]
        self.plan['galaxy']['effects']=[eid]
        self.assertEqual(self.ids(),[eid])
        self.assertNotIn([6700234,3880012345],json.loads((self.root/'item-catalog.json').read_bytes())['trialItems'])
        self.assertEqual(len(self.hook.buzzard.extended),101)
        self.assertEqual(len(addon.EXTENDED),100)

    def test_grant_archive_three_use_buzzards_preserve_originals_and_dedupe_native_and_events(self):
        self.plan['archivedGrants']=[[1501858,2428534546,2257364273,3,10],[1668302,843717858,1402882285,3,10]]
        self.plan['targets'][0].update(effect_mode='append',effects=[1501858,1668302,9003,9005])
        self.save()
        self.items.extend(dict(itemId=r[1],mixId=r[2],progressionCategory=10) for r in self.plan['archivedGrants'])
        self.effects.extend(dict(id=i,effectType=32,valueTypes=[4,1],values=[m,3]) for i,m in [(1439,2257364273),(1440,1402882285)])
        self.send(addon.ITEM_CATALOG,self.items)
        out=self.send(self.path,self.effects)
        self.assertEqual({r['id']:r['values'][1] for r in out if r['id'] in {9003,9005,1501858,1668302}},
                         {9003:1,9005:2,1501858:3,1668302:3})
        doc=dict(BASE,planetActiveEffects=[dict(index=182,galacticEffectId=1439)],
                 globalEvents=[dict(planetIndices=[],effectIds=[1440])])
        self.assertEqual(self.ids(doc),[1439])
        self.assertEqual(self.ids(),[1501858,1668302])
        self.send(self.path,[e for e in self.effects if e['id'] not in (1439,1440)])
        self.assertEqual(self.ids(),[1501858,1668302])

    def test_grant_archive_unknown_item_requires_live_identity_and_never_creates_a_permit(self):
        for item,cat in [(0,0),(470011,11),(470011,0)]:
            eid=self.archived_grant_entry(item=item,category=cat)
            self.catalogs()
            self.assertNotIn(eid,self.hook.buzzard.available())
            self.assertEqual(self.ids(),[])
            rows=self.items+[dict(itemId=470011,mixId=3880012345,progressionCategory=cat)]
            reply=self.send(addon.ITEM_CATALOG,rows)
            self.assertEqual([r for r in reply if r['mixId']==3880012345],[rows[-1]])
            self.assertEqual(self.ids(),[eid])
            self.send(addon.ITEM_CATALOG,rows+[dict(itemId=466655,mixId=3880012345,progressionCategory=10)])
            self.assertEqual(self.ids(),[])

    def test_grant_archive_item_and_effect_collision_do_not_bypass_allow_unlisted(self):
        eid=self.archived_grant_entry()
        self.plan['galaxy'].update(allowUnlisted=True,effects=[eid])
        self.catalogs()
        self.assertEqual(self.ids(),[eid])
        self.send(addon.ITEM_CATALOG,self.items+[dict(itemId=6700234,mixId=123,progressionCategory=10)])
        self.assertEqual(self.ids(),[])
        self.assertIn(eid,self.hook.buzzard.collisions['items'])
        self.send(addon.ITEM_CATALOG,self.items)
        self.send(self.path,self.effects+[dict(id=eid,effectType=55)])
        self.assertEqual(self.ids(),[])
        self.assertIn(eid,self.hook.buzzard.collisions['effects'])
        self.send(self.path,self.effects)
        self.assertEqual(self.ids(),[eid])

    def test_grant_archive_addition_or_changed_binding_waits_for_catalogs_and_invalid_data_is_rejected(self):
        self.catalogs()
        eid=self.archived_grant_entry()
        self.assertEqual(self.ids(),[])
        self.send(self.path,self.effects)
        self.assertEqual(self.ids(),[])
        self.send(addon.ITEM_CATALOG,self.items)
        self.assertEqual(self.ids(),[eid])
        self.archived_grant_entry(item=22)
        self.assertEqual(self.ids(),[])
        self.catalogs()
        self.assertEqual(self.ids(),[eid])
        for bad in [[1439,123,22,0,10],[eid,22,3880012345,True,10],[eid,22,3880012345,3,1],[eid,22,3880012345,3,10,'path']]:
            with self.assertRaises(ValueError):addon.archive_extensions({'archivedGrants':[bad]})

    def test_grant_archive_only_registered_one_true_flag_alias_is_allowed(self):
        stable,mix=2265180087,1247082912
        eid=self.archived_grant_entry(item=stable,mix=mix,uses=1)
        self.items.extend([dict(itemId=stable,mixId=mix,parentId=240614143,progressionCategory=10),
                           dict(itemId=stable,mixId=stable,progressionCategory=10)])
        self.catalogs()
        self.assertEqual(self.ids(),[eid])
        self.send(addon.ITEM_CATALOG,self.items+[dict(itemId=stable,mixId=1234,progressionCategory=10)])
        self.assertEqual(self.ids(),[])
        self.send(addon.ITEM_CATALOG,[*self.items[:-1],dict(self.items[-1],progressionCategory=11)])
        self.assertEqual(self.ids(),[])
        self.send(addon.ITEM_CATALOG,[*self.items[:-1],dict(self.items[-1],mixId=1258)])
        self.assertEqual(self.ids(),[])

    def test_grant_archive_complete_type_withdrawal_only_uses_known_shape(self):
        eid=self.archived_grant_entry()
        self.send(addon.ITEM_CATALOG,self.items)
        fallback=[dict(id=99,effectType=54,values=[],valueTypes=[])]
        self.send(self.path,fallback)
        self.assertEqual(self.ids(),[eid])
        self.send(self.path,fallback+[dict(id=98,effectType=32,valueTypes=[1],values=[3])])
        self.assertEqual(self.ids(),[])

    def test_permit_links_reject_both_kinds_of_ambiguous_mix(self):
        a = dict(progressionCategory=11, mixId=3, itemId=3)
        b = dict(progressionCategory=10, itemId=1, mixId=2, parentId=3)
        self.assertEqual(addon.public_links([a,b]), [(1,2,3)])
        self.assertEqual(addon.public_links([a,b,dict(b,itemId=4)]), [])
        self.assertEqual(addon.public_links([a,b,dict(a,itemId=4)]), [])

    def test_native_buzzards_reuse_the_real_child_and_never_duplicate_trial_grants(self):
        cases=[(156,2428534546,2257364273,3713958336,1439,9003),
               (46,843717858,1402882285,2148988016,1440,9005)]
        for tid,item,mix,permit,eid,ext in cases:
            self.items += [dict(progressionCategory=10,itemId=item,mixId=mix,parentId=permit),
                           dict(progressionCategory=11,itemId=permit,mixId=permit)]
            self.effects.append(dict(id=eid,effectType=32,valueTypes=[4,1],values=[mix,3]))
        (self.root/'buzzard-trial.json').write_text(json.dumps(dict(enabled=True,planet=182,types=[46,156])),'utf8')
        items=self.send(addon.ITEM_CATALOG,self.items)
        effects=self.send(self.path,self.effects)
        pairs=json.loads((self.root/'item-catalog.json').read_text('utf8'))['licenseLinks']
        for tid,item,mix,permit,eid,ext in cases:
            self.assertIn([item,mix,permit],pairs)
            self.assertEqual([x['mixId'] for x in items if x['itemId']==item],[mix])
            self.assertEqual(next(x['values'] for x in effects if x['id']==eid),[mix,3])
            self.assertIn(ext,self.hook.buzzard.available())
        self.plan['targets'][0].update(effect_mode='append',effects=[9003,9005])
        doc=dict(BASE,planetActiveEffects=[dict(index=182,galacticEffectId=i) for i in (1439,1440)])
        self.assertEqual(sorted(self.ids(doc)),[1439,1440])
        self.assertEqual(sorted(self.ids()),[9003,9005])

    def test_once_per_login_then_switch_without_catalog_refresh(self):
        defs=self.send(self.path,self.effects)[len(self.effects):]
        self.assertEqual(len(defs),100)
        self.assertFalse(self.hook.buzzard.available())
        items=self.send(addon.ITEM_CATALOG,self.items)[1:]
        self.assertEqual(len(items),100)
        self.assertFalse(any(r['itemId']==2218957487 or r['mixId']==4294006725 for r in items))
        self.assertEqual(self.ids(),[])
        for i in [9001,9002,9001,None,*addon.EXTENDED]:
            expected=[] if i is None else [i]
            self.plan['galaxy']['effects']=expected
            self.assertEqual(self.ids(),expected)
            self.assertEqual(len(self.hook.buzzard.available()),100)
        self.assertEqual(self.hook.allowed,{r['id'] for r in self.effects})
        health=json.loads((self.root/'health.json').read_bytes())
        self.assertEqual(health['extended_ready'],100)
        self.assertFalse(health['extended_pending'])
        self.assertGreater(health['last_status_at'],0)
        self.assertEqual(health['applied_plan_digest'],self.hook.plan_digest)

    def test_replace_inherits_only_rewards_and_mixes_dedupe_across_scopes(self):
        self.catalogs()
        self.plan['targets'][0]['effects']=[1437,1343,9001,50001]
        self.plan['galaxy']['effects']=[55,1438,9034,9002]
        self.assertEqual(self.ids(),[1437,9001,50001,9002])
        self.plan['targets'][0].update(effect_mode='append',effects=[9034,1343,9001])
        doc=dict(BASE,planetActiveEffects=[dict(index=182,galacticEffectId=1438)])
        self.assertEqual(self.ids(doc),[1438,1343,9001,55,9002])
        self.assertEqual(self.hook.effect_report['duplicate_rewards'][182],[9034,9034])

    def test_ship_decor_uses_original_event_for_snapshot_and_restores_next_status(self):
        self.catalogs()
        self.plan['galaxy'] = {'shipDecor': 'both'}
        original = dict(eventId=1501141, id32=582317299, expireTime=90816975,
                        planetIndices=[], effectIds=[])
        raw = dict(BASE, time=90787870, globalEvents=[dict(original, title="exclude")])
        changed = self.status(raw)
        self.assertEqual([r['id32'] for r in changed['globalEvents']], [582317299,3024757915])
        self.assertEqual(self.hook.effect_report['ship_decor'], {'ship':'ok'})
        atlas = json.loads((self.root/'atlas-events.json').read_text('utf8'))
        self.assertEqual(atlas['events'], [original])
        self.plan['galaxy'] = {}
        self.assertEqual(self.status(raw)['globalEvents'], raw['globalEvents'])
        self.assertNotIn('ship_decor', self.hook.effect_report)

    def test_trial_snapshot_keeps_official_sources_and_ignores_replays(self):
        self.catalogs()
        self.plan['galaxy']={'blocked':[1438], 'effects':[9034], 'poll':15}
        event = {'planetIndices':[], 'effectIds':[1437,1438]}
        station = {'planetIndex':182, 'activeEffectIds':[1438]}
        raw = dict(BASE, globalEvents=[event], spaceStations=[station])
        self.assertEqual(self.status(raw)['globalEvents'][0]['effectIds'], [1437])
        path = self.root/'atlas-events.json'
        original = json.loads(path.read_text('utf8'))
        self.assertEqual(original['warId'],801)
        self.assertEqual(original['events'],[event])
        self.assertEqual(original['stations'],[station])
        self.assertGreater(original['updated'],0)
        cached=flow('/api/WarSeason/801/Status',dict(BASE,globalEvents=[]))
        cached.metadata={'cpv_cached':True}
        self.hook.process_response(cached)
        self.assertEqual(json.loads(path.read_text('utf8')),original)
        self.status(BASE)
        self.assertEqual(json.loads(path.read_text('utf8')),original)
        self.status(dict(BASE,globalEvents=[]))
        self.assertEqual(json.loads(path.read_text('utf8'))['events'],[])

    def test_official_event_toggle_and_dss_do_not_duplicate_grants(self):
        self.catalogs()
        self.plan['galaxy']['effects']=[9034,1343,9001]
        doc=dict(BASE,globalEvents=[dict(planetIndices=[],effectIds=[1437,1438])])
        self.assertEqual(self.ids(doc),[9001])
        self.plan['galaxy']['blocked']=[1438]
        out=self.status(doc)
        self.assertEqual(out['globalEvents'][0]['effectIds'],[1437])
        self.assertEqual(EffectModeTests.ids(out,182),[9034,9001])
        self.plan['galaxy']['blocked']=[]
        self.assertEqual(self.ids(doc),[9001])
        dss=dict(BASE,spaceStations=[dict(planetIndex=182,activeEffectIds=[1438])])
        self.assertEqual(self.ids(dss),[1343,9001])
        self.assertEqual(doc['globalEvents'][0]['effectIds'],[1437,1438])

    def test_blocking_a_trial_on_one_planet_keeps_it_on_other_replace_planets(self):
        self.catalogs()
        self.plan['targets'] += [dict(planet=7, effects=[], effect_mode='replace',
                                       atlas={'blocked': [1438,55]})]
        self.plan['galaxy']['effects'] = [9001]
        event = dict(eventId=3, planetIndices=[], effectIds=[1438, 1437, 55])
        doc = dict(BASE, planetStatus=[dict(index=i) for i in (182,7,19)], globalEvents=[event])
        out = self.status(doc)
        self.assertEqual(out['globalEvents'][0]['effectIds'], [1437])
        self.assertEqual(EffectModeTests.ids(out,7), [9001])
        self.assertEqual(EffectModeTests.ids(out,182), [1438,9001])
        self.assertEqual(EffectModeTests.ids(out,19), [1438,55,9001])
        self.plan['galaxy']['effects'] = [9034,9001]
        self.assertEqual(self.ids(doc), [1438,9001])
        event['planetIndices']=[7,19]
        self.assertEqual(self.ids(doc), [9034,9001])
        self.assertEqual(event['effectIds'], [1438,1437,55])

    def test_per_item_collisions_and_failed_catalog_recovery(self):
        self.items.append(dict(itemId=5,mixId=1595311067,progressionCategory=10))
        self.effects.append(dict(id=9002,effectType=40))
        self.catalogs()
        self.plan['galaxy']['effects']=[9001,9002,9003]
        self.assertEqual(self.ids(),[9003])
        self.assertEqual(len(self.hook.buzzard.available()),98)
        self.assertEqual(json.loads((self.root/'health.json').read_bytes())['extended_collisions'],[9001,9002])
        self.send(self.path,self.effects,503)
        self.assertEqual(self.ids(),[])
        self.send(self.path,self.effects)
        self.assertEqual(self.ids(),[9003])

    def test_trial_edits_keep_extensions_and_share_identical_grants(self):
        self.catalogs()
        self.plan['galaxy']['effects']=[9001,1438]
        trial=self.root/'buzzard-trial.json'
        for ids,expected in [([125,62],[9001,1438]),([20,46],[9001,1438,9008,9005]),([],[9001,1438])]:
            trial.write_text(json.dumps(dict(planet=182,types=ids,enabled=bool(ids))),'utf8')
            self.assertEqual(self.ids(),expected)
            self.assertEqual(len(self.hook.buzzard.available()),100)

    def test_selected_only_and_manual_opt_in(self):
        self.plan['galaxy']={'preRegister':False,'effects':[9008]}
        self.save()
        self.catalogs()
        self.assertEqual(self.hook.buzzard.available(),{9008})
        self.plan['galaxy'].update(effects=[9008,9002],allowUnlisted=True)
        self.plan['targets'][0]['effects']=[70123]
        self.assertEqual(self.ids(),[70123,9008])
        self.plan['galaxy']['allowUnlisted']=False
        self.assertEqual(self.ids(),[9008])


class TerrainTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.hook = addon.WarStatusAddon()
        self.hook.plan_path = self.root / "plan.json"
        self.hook.health_path = str(self.root / "health.json")
        self.hook.terrain_hashes = {222, 333}
        self.path = "/api/WarSeason/801/WarInfo"
        self.original = {"warId": 801, "layoutVersion": 730, "planetInfos": [
            {"index": 198, "settingsHash": 111, "planetBiomeId32": 99, "secret": "omit"},
            {"index": 0, "settingsHash": 222, "planetNameId32": 1},
            {"index": 1, "settingsHash": 444}],
            "planetRegions": [{"planetIndex": 198, "settingsHash": 555}]}
        self.change = {"targetIndex": 198, "expectedSettingsHash": 111, "sourceSettingsHash": 222}
        self.plan = {"warId": 801, "layoutVersion": 730, "build": 27243501, "changes": [self.change]}

    def send(self, plan, document=None, **kwargs):
        (self.root / "terrain-plan.json").write_text(json.dumps(plan), "utf8")
        f = flow(self.path, document or self.original, **kwargs)
        self.hook.process_response(f)
        return f.response

    def test_biome_mode_follows_verified_source_and_rejects_partial_mappings(self):
        self.hook.terrain_biomes={222: 532}
        out=json.loads(self.send(dict(self.plan,syncBiome=True)).content)
        self.assertEqual(out['planetInfos'][0],dict(self.original['planetInfos'][0],
                         settingsHash=222,planetBiomeId32=532))
        self.assertEqual(self.hook.terrain_report['biomes'],{198:532})
        self.assertEqual(out['planetRegions'],self.original['planetRegions'])
        self.assertEqual(out['planetInfos'][1:],self.original['planetInfos'][1:])
        out=json.loads(self.send(dict(self.plan,syncBiome=False)).content)
        self.assertEqual(out['planetInfos'][0]['planetBiomeId32'],99)
        bad=dict(self.plan,syncBiome=True,changes=[self.change,
                  dict(targetIndex=1,expectedSettingsHash=444,sourceSettingsHash=333)])
        self.assertEqual(json.loads(self.send(bad).content),self.original)
        self.assertEqual(json.loads(self.send(dict(self.plan,syncBiome=1)).content),self.original)

    def test_new_planet_biome_uses_selected_terrain_only(self):
        plan=dict(targets=[dict(planet=520,atlas={'new':True,'terrain':1797727633,
                   'syncBiome':True,'x':0.1,'y':0.3})])
        out=addon.map_definitions(self.original,plan,biomes={1797727633:2100206204})
        self.assertEqual(out['planetInfos'][-1]['planetBiomeId32'],2100206204)
        self.assertEqual(out['planetInfos'][:-1],self.original['planetInfos'])

    def test_replaces_only_the_matched_entry_and_preserves_native_reference(self):
        plan = {**self.plan, "changes": [self.change,
            {"targetIndex": 0, "expectedSettingsHash": 222, "sourceSettingsHash": 333}]}
        res = self.send(plan)
        self.assertEqual(res.headers, {"cache-control":"no-store"})
        expected = json.loads(json.dumps(self.original))
        expected["planetInfos"][0]["settingsHash"] = 222
        expected["planetInfos"][1]["settingsHash"] = 333
        self.assertEqual(json.loads(res.content), expected)
        self.assertEqual(self.hook.region_reference, self.original)
        snapshot = json.loads((self.root / "terrain-reference.json").read_text("utf8"))
        self.assertEqual(snapshot["planetInfos"][0], {"index":198, "settingsHash":111})
        self.assertNotIn("secret", str(snapshot))
        self.assertEqual(self.hook.terrain_report["applied"], {198:222, 0:333})
        self.assertEqual(self.send(None).content, json.dumps(self.original).encode())

    def test_warinfo_variants_request_full_body_only_on_matching_paths(self):
        for path in (self.path, '/api/WarSeason/801/warinfo?x=1', '/WarSeason/801/warInfo/',
                     '/API/WARSEASON/801/WARINFO/?x=1'):
            self.path = path
            f = flow(path, self.original)
            f.request.headers = {'If-None-Match':'old', 'if-modified-since':'today', 'Accept':'json'}
            self.hook.request(f)
            self.assertEqual(f.request.headers, {'Accept':'json','cache-control':'no-cache'})
            self.assertEqual(json.loads(self.send(self.plan).content)['planetInfos'][0]['settingsHash'], 222)
        for path, kwargs in [('/api/WarSeason/801/warinfo/more', {}),
                             (self.path, {'method':'POST'}), (self.path, {'host':'example.org'})]:
            f = flow(path, self.original, **kwargs)
            f.request.headers = {'If-None-Match':'old'}
            self.hook.request(f)
            self.hook.process_response(f)
            self.assertEqual(f.request.headers, {'If-None-Match':'old'})
            self.assertEqual(json.loads(f.response.content), self.original)

    def test_new_hidden_planet_survives_warinfo_status_and_native_terrain_override(self):
        self.hook.plan = {'targets': [dict(planet=501, effects=[], campaign=True,
            owner=3, campaign_race=3, campaign_type=0, force_open=True,
            atlas={'new': True, 'terrain': 2994862260, 'x': 0.5, 'y': 0.4})]}
        for override in (None, self.plan):
            with self.subTest(override=bool(override)):
                info = json.loads(self.send(override).content)
                worlds = {w['index']: w for w in info['planetInfos']}
                self.assertEqual(worlds[501]['settingsHash'], 2994862260)
                self.assertEqual(worlds[501]['position'], {'x': 0.5, 'y': 0.4})
                self.assertEqual(worlds[198]['settingsHash'], 222 if override else 111)
                self.assertEqual(len(worlds), len(self.original['planetInfos']) + 1)
                self.assertNotIn(501, self.hook.terrain_report['original'])
                self.assertEqual(self.hook.terrain_report['applied'][501], 2994862260)
                state = dict(BASE, warId=801, layoutVersion=730, campaigns=[], planetEvents=[])
                out, _ = addon.rewrite_status(state, self.hook.plan, set(),
                                              region_reference=self.hook.region_reference)
                self.assertEqual([r['owner'] for r in out['planetStatus'] if r['index'] == 501], [3])
                self.assertEqual([c['planetIndex'] for c in out['campaigns']], [501])

    def test_dedicated_terrain_wins_but_preserves_atlas_and_reports_final_hash(self):
        self.hook.plan = {'targets':[{'planet':198, 'effects':[],
            'atlas':{'terrain':2100206204, 'x':0.2, 'y':0.4}}]}
        for plan, expected, status in [(self.plan, 222, 'local_response'),
                                       ({**self.plan, 'layoutVersion':729}, 111, 'stale'),
                                       (None, 2100206204, 'local_response')]:
            row = json.loads(self.send(plan).content)['planetInfos'][0]
            self.assertEqual(row['position'], {'x':0.2, 'y':0.4})
            self.assertEqual(row['settingsHash'], expected)
            report = self.hook.terrain_report
            self.assertEqual(report['status'], status)
            self.assertEqual(report['original'], {198:111})
            self.assertEqual(report['returned'], {198:expected})
            self.assertEqual(report['applied'], {} if expected == 111 else {198:expected})
            self.assertEqual(report['ignoredAtlas'], {198:2100206204} if plan else {})

    def test_failed_refresh_replaces_previous_success(self):
        for code, status in [(304,'not_modified'), (503,'http_error'), (200,'incompatible')]:
            self.send(self.plan)
            f = flow(self.path, self.original)
            f.response.status_code = code
            f.response.content = b''
            self.hook.process_response(f)
            self.assertEqual(self.hook.terrain_report, {'http':code,'status':status})
            self.assertEqual(f.response.content, b'')

    def test_wrong_layout_plan_or_endpoint_leaves_original_bytes_and_headers(self):
        bad = [{**self.plan, k: 99} for k in ("build","layoutVersion","warId")]
        for update in [{}, {"sourceSettingsHash": 666}, {"targetIndex": False},
                       {"targetIndex": 1, "expectedSettingsHash": 123}, {"sourceSettingsHash": 222.0}]:
            bad.append({**self.plan, "changes": [self.change, {**self.change, **update}]})
        for plan in bad:
            res = self.send(plan)
            self.assertEqual(res.headers, {"etag":"old"})
            self.assertEqual(res.content, json.dumps(self.original).encode())
        duplicate = {**self.original, "planetInfos": self.original["planetInfos"] * 2}
        self.assertEqual(self.send(self.plan, duplicate).content, json.dumps(duplicate).encode())
        for kwargs in ({"host": "example.org"}, {"method": "POST"}):
            self.assertEqual(self.send(self.plan, **kwargs).content, json.dumps(self.original).encode())


class TestWarStatusAddon(unittest.TestCase):
    def test_weapons_appear_in_both_armory_responses_for_manual_and_bulk_modes(self):
        shear_id, scythe_id = 0x7DE53646, 0xE673DCC8
        template = {"itemId": scythe_id, "mixId": scythe_id,
                    "progressionCategory": 1, "requiredItems": [], "tags": [123]}
        shear = dict(template, itemId=shear_id, mixId=shear_id)
        with tempfile.TemporaryDirectory() as directory:
            hook = addon.WarStatusAddon()
            hook.plan_path = Path(directory) / "plan.json"
            hook.armory_weapons = {shear_id: ("primary", "LAS-22"), scythe_id: ("primary", "LAS-5")}
            path = hook.plan_path.with_name("inventory-preview.json")
            manual = {"mixId": shear_id, "amount": 1, "isDiscovered": False}
            for bulk in (False, True):
                path.write_text(json.dumps({"enabled": True, "unlockAllWeapons": bulk,
                                            "items": [] if bulk else [manual], "customization": []}),
                                encoding="utf-8")
                catalog = flow("/api/Progression/Items?refresh=1", [template])
                catalog.request.headers = {"if-none-match": "old", "authorization": "keep"}
                hook.request(catalog)
                self.assertEqual(catalog.request.headers, {"authorization": "keep", "cache-control": "no-cache"})
                hook.process_response(catalog)
                self.assertEqual(json.loads(catalog.response.content), [template, shear])
                self.assertEqual(catalog.response.headers, {"cache-control": "no-store"})
                self.assertEqual(hook.item_catalog["added"], 1)
                hook.process_response(catalog)
                self.assertEqual(json.loads(catalog.response.content), [template, shear])
                self.assertEqual(hook.item_catalog["added"], 0)
                owned = {"mixId": scythe_id, "amount": 1, "isDiscovered": False}
                inventory = flow(addon.INVENTORY, {"items": [owned]})
                hook.process_response(inventory)
                expected = manual
                expected_owned = owned
                self.assertEqual(json.loads(inventory.response.content),
                                 {"items": [expected_owned, expected]})
            missing = flow(addon.ITEM_CATALOG, [])
            hook.process_response(missing)
            self.assertEqual(hook.item_catalog["status"], "missing_template")
            self.assertEqual(json.loads(missing.response.content), [])
            other_endpoint = flow(addon.ITEM_CATALOG + "/Customize/v2", [template])
            hook.process_response(other_endpoint)
            self.assertEqual(json.loads(other_endpoint.response.content), [template])

    def test_catalog_templates_match_item_kind_and_prefer_series(self):
        weapons = {1: ("primary", "AR-23"), 2: ("primary", "SG-8"),
                   3: ("primary", "SG-8F"), 4: ("secondary", "P-2"),
                   5: ("secondary", "P-41"), 6: ("throwable", "G-6"),
                   7: ("throwable", ""), 8: ("primary", "SG-8A")}
        native = [{"itemId": i, "mixId": i, "tags": [i]} for i in (1, 2, 4, 6)]
        plan = {"items": [{"mixId": i} for i in (3, 5, 7, 8, 100)]}
        result, missing = addon.rewrite_weapon_catalog(native, plan, weapons)
        self.assertEqual(result[:4], native)
        self.assertEqual([(r["itemId"], r["mixId"], r["tags"][0]) for r in result[4:]],
                         [(3, 3, 2), (5, 5, 4), (7, 7, 6), (8, 8, 2)])
        self.assertEqual(missing, 0)

    def test_inventory_refresh_rewrites_items_without_optional_customization(self):
        with tempfile.TemporaryDirectory() as directory:
            hook = addon.WarStatusAddon()
            hook.plan_path = Path(directory) / "plan.json"
            hook.plan_path.with_name("inventory-preview.json").write_text(json.dumps({
                "enabled": True, "items": [{"mixId": 2112173638, "amount": 1, "isDiscovered": False}],
                "customization": [],
            }), encoding="utf-8")
            sample = flow("/api/Progression/Inventory/?refresh=1", {"items": [], "loadouts": []})
            sample.request.headers = {"if-none-match": "old", "if-modified-since": "old", "authorization": "keep"}
            hook.request(sample)
            self.assertEqual(sample.request.headers, {"authorization": "keep", "cache-control": "no-cache"})
            hook.process_response(sample)
            result = json.loads(sample.response.content)
            self.assertEqual([row["mixId"] for row in result["items"]], [2112173638])
            self.assertNotIn("customization", result)
            self.assertEqual(hook.inventory, {"responses": 1, "status": "applied", "http_status": 200, "added": 1})
            unsupported = flow(addon.INVENTORY, {"loadouts": []})
            hook.process_response(unsupported)
            self.assertEqual(hook.inventory["status"], "unsupported_response")
            self.assertEqual(json.loads(unsupported.response.content), {"loadouts": []})

    def test_unlock_all_ignores_legacy_hidden_items(self):
        owned = {"mixId": 1, "amount": 4, "isDiscovered": True}
        document = {"items": [owned], "customization": []}
        manual = {"mixId": 2, "amount": 1, "isDiscovered": False}
        plan = {"enabled": True, "items": [manual], "remove": [1, 2, 4], "customization": []}
        hook = addon.WarStatusAddon()
        hook.armory_weapons = {i: ("primary", "") for i in (1, 2, 3, 4)}
        with tempfile.TemporaryDirectory() as directory:
            hook.plan_path = Path(directory) / "plan.json"
            path = hook.plan_path.with_name("inventory-preview.json")
            for enabled, expected in ((True, [1, 2, 3, 4]), (False, [1, 2])):
                path.write_text(json.dumps(dict(plan, unlockAllWeapons=enabled)), encoding="utf-8")
                sample = flow(addon.INVENTORY, document)
                hook.process_response(sample)
                items = json.loads(sample.response.content)["items"]
                self.assertEqual([row["mixId"] for row in items], expected)
                self.assertEqual(items[:2], [owned, manual])

    def test_attachment_preview_matches_weapon_and_option_in_any_slot(self):
        def preset(weapon, index, slots):
            return {"mixId32": weapon, "index": index, "activeIndex": 2,
                    "slots": slots, "modes": [1, 2, 3, 4]}

        document = {"items": [], "customization": [
            preset(7, 0, [0, 11, 0, 21, 0, 0, 0, 0]),
            preset(7, 1, [0, 0, 0, 11, 0, 0, 0, 0]),
            preset(8, 0, [0, 11, 0, 0, 0, 0, 0, 0]),
        ]}
        plan = {"enabled": True, "items": [], "customization": [],
                "attachmentChanges": [{"weapon": 7, "from": 11, "to": 21},
                                      {"weapon": 7, "from": 21, "to": 31}]}
        preview = addon.rewrite_inventory(document, plan)
        self.assertEqual(preview["customization"], [
            preset(7, 0, [0, 21, 0, 31, 0, 0, 0, 0]),
            preset(7, 1, [0, 0, 0, 21, 0, 0, 0, 0]),
            document["customization"][2],
        ])
        self.assertEqual(document["customization"][0]["slots"][1], 11)

    def test_inventory_preview_uses_only_exact_get_and_preserves_owned_rows(self):
        document = {
            "items": [{"mixId": 1, "amount": 9, "isDiscovered": True},
                      {"mixId": 2, "amount": 1, "isDiscovered": False}],
            "customization": [{"mixId32": 1, "index": 0, "activeIndex": 1,
                               "slots": [0] * 8, "modes": [0] * 4, "extra": True}],
            "limitSettings": {"sample": 12},
        }
        with tempfile.TemporaryDirectory() as directory:
            hook = addon.WarStatusAddon()
            hook.plan_path = Path(directory) / "plan.json"
            config = Path(directory) / "inventory-preview.json"
            plan = {
                "enabled": True,
                "items": [{"mixId": mix_id, "amount": 1, "isDiscovered": False}
                          for mix_id in [1, 3, 3]],
                "customization": [{"mixId32": 1, "index": 0, "activeIndex": 0,
                                   "slots": [1] * 8, "modes": [0] * 4}],
            }
            config.write_text(json.dumps(plan), encoding="utf-8")
            valid = flow(addon.INVENTORY + "?refresh=1", document)
            hook.process_response(valid)
            result = json.loads(valid.response.content)
            self.assertEqual([r["mixId"] for r in result["items"]], [1, 2, 3])
            self.assertEqual(result["items"][:2], document["items"])
            self.assertEqual(result["customization"][0]["slots"], [1] * 8)
            self.assertTrue(result["customization"][0]["extra"])
            self.assertEqual(result["limitSettings"], document["limitSettings"])
            self.assertEqual(valid.response.headers, {"cache-control": "no-store"})
            ignored = [
                flow(addon.INVENTORY + "/other", document),
                flow(addon.INVENTORY, document, method="PUT"),
                flow(addon.INVENTORY, document, host="example.test"),
            ]
            for sample in ignored:
                hook.process_response(sample)
                self.assertEqual(json.loads(sample.response.content), document)
            plan["enabled"] = False
            config.write_text(json.dumps(plan), encoding="utf-8")
            disabled = flow(addon.INVENTORY, document)
            hook.process_response(disabled)
            self.assertEqual(json.loads(disabled.response.content), document)

    def test_initialize_regions_uses_native_ids_and_preserves_existing_state(self):
        document=dict(BASE,warId=801,layoutVersion=7,planetRegions=[dict(planetIndex=182,regionIndex=3,owner=2,health=19,isAvailable=False,availabilityFactor=0)])
        plan={'targets':[{'planet':182,'effects':[],'campaign':True,'campaign_race':3,'initialize_regions':True}]}
        reference={'warId':801,'layoutVersion':7,'planetRegions':[dict(planetIndex=182,regionIndex=3,maxHealth=100),dict(planetIndex=182,regionIndex=9,maxHealth=600000)]}
        before=json.dumps(document);result,count=addon.rewrite_status(document,plan,set(),region_reference=reference)
        self.assertEqual(result['planetRegions'][0],dict(document['planetRegions'][0],owner=3,isAvailable=True,availabilityFactor=1))
        self.assertEqual(result['planetRegions'][1],dict(planetIndex=182,regionIndex=9,owner=3,health=300000,players=0,regerPerSecond=0,isAvailable=True,availabilityFactor=1))
        self.assertEqual(json.dumps(document),before)
        self.assertEqual(addon.rewrite_status(result,plan,set(),region_reference=reference)[1],0)
        for wrong in (None,dict(reference,warId=800),dict(reference,layoutVersion=6),dict(reference,planetRegions=reference['planetRegions']*2)):
            with self.assertRaises(addon.RegionAvailabilityError):addon.rewrite_status(document,plan,set(),region_reference=wrong)
            self.assertEqual(json.dumps(document),before)
        # A planet without native definitions is skipped instead of discarding
        # every other planet's initialization.
        skipped=[]
        result,count=addon.rewrite_status(document,plan,set(),region_reference=dict(reference,planetRegions=[]),region_skips=skipped)
        self.assertEqual(skipped,[(182,'所选星球没有原生分区定义')])
        self.assertEqual(result['planetRegions'],document['planetRegions'])

    def test_initialize_reopens_existing_liberated_regions_without_touching_other_planets(self):
        other=dict(planetIndex=10,regionIndex=1,owner=1,health=0,isAvailable=False,availabilityFactor=0)
        document=dict(BASE,warId=801,layoutVersion=7,planetRegions=[
            dict(planetIndex=182,regionIndex=3,owner=1,health=0,isAvailable=False,availabilityFactor=0,players=15),other])
        reference=dict(warId=801,layoutVersion=7,planetRegions=[dict(planetIndex=182,regionIndex=3,maxHealth=100)])
        plan={'targets':[dict(planet=182,effects=[],campaign=True,campaign_race=3,initialize_regions=True)]}
        result,count=addon.rewrite_status(document,plan,set(),region_reference=reference)
        self.assertGreater(count,0)
        self.assertEqual(result['planetRegions'][0],dict(planetIndex=182,regionIndex=3,owner=3,health=50,isAvailable=True,availabilityFactor=1,players=15))
        self.assertEqual(result['planetRegions'][1],other)
        self.assertEqual(document['planetRegions'][0]['health'],0)
        self.assertEqual(addon.rewrite_status(result,plan,set(),region_reference=reference)[1],0)
        plan['targets'][0]['initialize_regions']=False
        unchanged,_=addon.rewrite_status(document,plan,set())
        self.assertEqual(unchanged['planetRegions'],document['planetRegions'])

    def test_partial_region_plan_keeps_campaigns_and_records_skips(self):
        instance=addon.WarStatusAddon()
        instance.plan={'targets':[dict(planet=182,effects=[],campaign=True,campaign_race=3,initialize_regions=True),
                                  dict(planet=260,effects=[],campaign=True,campaign_race=3,initialize_regions=True)]}
        instance.allowed=set()
        instance.effect_types={1400:71,1401:40,1129:32,1143:32}
        instance.region_reference=dict(warId=801,layoutVersion=7,planetRegions=[dict(planetIndex=182,regionIndex=0,maxHealth=100)])
        snapshots={};instance.snapshot=lambda name,data:snapshots.update({name:data})
        document={'warId':801,'layoutVersion':7,'planetStatus':[{'index':182,'owner':1},{'index':260,'owner':1}],
                  'planetActiveEffects':[],'campaigns':[],'planetRegions':[]}
        f=flow('/api/WarSeason/801/Status',document)
        instance.process_response(f)
        result=json.loads(f.response.content)
        self.assertEqual({c['planetIndex'] for c in result['campaigns']},{182,260})
        self.assertEqual([r['regionIndex'] for r in result['planetRegions']],[0])
        report=snapshots['campaign-diagnostics.json']
        self.assertEqual(report['skipped_region_planets'],[260])
        self.assertIn('260',report['region_error'])
        self.assertEqual(instance.rewrites,1)

    def test_initialize_requires_explicit_enemy_and_campaign(self):
        for values in ({'initialize_regions':1},{'initialize_regions':True},{'initialize_regions':True,'campaign':True,'campaign_race':1}):
            with self.assertRaises(ValueError):addon.normalize_targets({'targets':[dict(planet=182,effects=[],**values)]})

    def test_async_region_reference_fetch_is_cached_and_failure_keeps_campaign(self):
        instance=addon.WarStatusAddon();instance.plan={'targets':[{'planet':182,'effects':[],'campaign':True,'campaign_race':3,'initialize_regions':True}]}
        instance.reload_plan=lambda:None
        snapshots={};instance.snapshot=lambda name,data:snapshots.update({name:data})
        document=dict(BASE,warId=801,layoutVersion=7,planetRegions=[])
        reference={'warId':801,'layoutVersion':7,'planetRegions':[dict(planetIndex=182,regionIndex=4,maxHealth=600000)]}
        with patch.object(instance,'fetch_region_reference',return_value=reference) as fetch:
            f=flow('/api/WarSeason/801/Status',document);asyncio.run(instance.response(f))
            self.assertEqual(json.loads(f.response.content)['planetRegions'][0]['regionIndex'],4)
            asyncio.run(instance.response(flow('/api/WarSeason/801/Status',document)))
            self.assertEqual(fetch.call_count,1)
        instance.region_reference=None
        with patch.object(instance,'fetch_region_reference',side_effect=OSError('network')):
            f=flow('/api/WarSeason/801/Status',document);asyncio.run(instance.response(f))
            self.assertFalse(json.loads(f.response.content)['planetRegions'])
            self.assertTrue(json.loads(f.response.content)['campaigns'])
            self.assertEqual(snapshots['campaign-diagnostics.json']['region_reference_error'],'OSError')

    def test_region_failure_keeps_campaign_and_records_reason(self):
        for regions in (None,[],[dict(planetIndex=182,regionIndex=0,isAvailable=1,availabilityFactor=0)]):
            instance=addon.WarStatusAddon();instance.plan={'targets':[{'planet':182,'effects':[],'open_regions':True,'campaign':True,'campaign_race':3}]}
            snapshots={};instance.snapshot=lambda name,data:snapshots.update({name:data})
            document=dict(BASE,campaigns=[],planetRegions=regions)
            f=flow('/api/WarSeason/801/Status',document);instance.process_response(f)
            result=json.loads(f.response.content)
            self.assertEqual(result['campaigns'][0]['planetIndex'],182)
            self.assertEqual(result['planetRegions'],regions)
            self.assertEqual(instance.rewrites,1)
            self.assertTrue(snapshots['campaign-diagnostics.json']['region_error'])
            self.assertEqual(snapshots['campaign-diagnostics.json']['targets'][0]['campaigns'][0]['race'],3)

    def test_open_native_regions_preserves_other_fields_and_is_idempotent(self):
        document=dict(BASE,planetRegions=[
            dict(planetIndex=182,regionIndex=0,isAvailable=False,availabilityFactor=0,owner=1,health=42,settingsHash=123),
            dict(planetIndex=182,regionIndex=1,isAvailable=True,availabilityFactor=0.5,owner=3,health=99),
            dict(planetIndex=260,regionIndex=0,isAvailable=False,availabilityFactor=0)])
        before=json.dumps(document)
        plan={'targets':[{'planet':182,'effects':[],'open_regions':True}]}
        result,count=addon.rewrite_status(document,plan,set())
        self.assertEqual(count,1)
        self.assertEqual(json.dumps(document),before)
        self.assertEqual(result['planetRegions'][0],dict(document['planetRegions'][0],isAvailable=True,availabilityFactor=1))
        self.assertEqual(result['planetRegions'][1:],document['planetRegions'][1:])
        self.assertEqual(addon.rewrite_status(result,plan,set())[1],0)

    def test_open_regions_never_publishes_a_liberated_sector(self):
        document=dict(BASE,planetRegions=[dict(planetIndex=182,regionIndex=0,isAvailable=False,availabilityFactor=0,health=0,owner=1)])
        before=json.dumps(document)
        skipped=[]
        result,count=addon.rewrite_status(document,{'targets':[{'planet':182,'effects':[],'open_regions':True}]},set(),region_skips=skipped)
        self.assertEqual(count,0)
        self.assertEqual(json.dumps(document),before)
        self.assertEqual(result['planetRegions'][0]['isAvailable'],False)
        self.assertEqual(skipped,[(182,'分区血量为 0，未开放')])

    def test_open_native_regions_validates_atomically(self):
        plan={'targets':[{'planet':182,'effects':[],'open_regions':True}]}
        valid=dict(planetIndex=182,regionIndex=0,isAvailable=False,availabilityFactor=0)
        for regions in (None,[dict(valid,isAvailable=1)],[dict(valid,availabilityFactor=float('inf'))],[dict(valid,regionIndex='0')],[valid,dict(valid,availabilityFactor='0')]):
            document=dict(BASE,planetRegions=regions);before=json.dumps(document)
            with self.assertRaises(ValueError):addon.rewrite_status(document,plan,set())
            self.assertEqual(json.dumps(document),before)
        # An empty native state list only means "this planet has no region yet".
        skipped=[]
        document=dict(BASE,planetRegions=[])
        result,count=addon.rewrite_status(document,plan,set(),region_skips=skipped)
        self.assertEqual(skipped,[(182,'所选星球缺少原生分区状态')])
        self.assertEqual(result['planetRegions'],[])
        for flag in ('true',1,None):
            with self.assertRaises(ValueError):addon.normalize_targets({'targets':[{'planet':182,'open_regions':flag}]})

    def test_missing_region_planet_does_not_disable_other_regions(self):
        document=dict(BASE,warId=801,layoutVersion=7,planetStatus=[{'index':182},{'index':260}],
                      planetRegions=[dict(planetIndex=182,regionIndex=0,owner=1,health=0,isAvailable=False,availabilityFactor=0)])
        reference=dict(warId=801,layoutVersion=7,planetRegions=[dict(planetIndex=182,regionIndex=0,maxHealth=100)])
        plan={'targets':[dict(planet=182,effects=[],campaign=True,campaign_race=3,initialize_regions=True),
                         dict(planet=260,effects=[],campaign=True,campaign_race=3,initialize_regions=True)]}
        skipped=[]
        result,count=addon.rewrite_status(document,plan,set(),region_reference=reference,region_skips=skipped)
        self.assertEqual(skipped,[(260,'所选星球没有原生分区定义')])
        self.assertEqual(result['planetRegions'][0]['owner'],3)
        self.assertEqual(result['planetRegions'][0]['health'],50)
        self.assertEqual({c['planetIndex'] for c in result['campaigns']},{182,260})

    def test_region_diagnostics_report_before_and_after(self):
        instance=addon.WarStatusAddon();instance.plan={'targets':[{'planet':182,'effects':[],'open_regions':True}]}
        snapshots={};instance.snapshot=lambda name,data:snapshots.update({name:data})
        instance.process_response(flow('/api/WarSeason/801/Status',dict(BASE,planetRegions=[dict(planetIndex=182,regionIndex=0,isAvailable=False,availabilityFactor=0,health=42,secret='excluded')])))
        target=snapshots['campaign-diagnostics.json']['targets'][0]
        self.assertFalse(target['server_regions'][0]['isAvailable'])
        self.assertTrue(target['output_regions'][0]['isAvailable'])
        self.assertEqual(target['output_regions'][0]['health'],42)
        self.assertNotIn('secret',json.dumps(target))

    def test_war_info_region_capture_never_changes_response(self):
        instance=addon.WarStatusAddon();seen={};instance.snapshot=lambda name,data:seen.update({name:data})
        f=flow('/api/WarSeason/801/WarInfo',{'planetRegions':[{'planetIndex':0,'regionIndex':0,'settingsHash':4196558004,'unknownSecret':'do-not-copy'}]})
        original=f.response.content;instance.process_response(f)
        self.assertEqual(f.response.content,original)
        self.assertEqual(instance.rewrites,0)
        self.assertEqual(seen['planet-region-definitions.json']['regions'][0]['settingsHash'],4196558004)
        self.assertNotIn('do-not-copy',json.dumps(seen))

    def test_campaign_diagnostics_distinguish_input_from_output(self):
        instance=addon.WarStatusAddon();instance.plan={'targets':[{'planet':260,'effects':[],'campaign':True,'campaign_race':3}]}
        snapshots={};instance.snapshot=lambda name,data:snapshots.update({name:data})
        instance.process_response(flow('/api/WarSeason/801/Status',{'planetStatus':[{'index':260,'owner':1}],'planetActiveEffects':[],'campaigns':[]}))
        report=snapshots['campaign-diagnostics.json'];target=report['targets'][0]
        self.assertFalse(target['server_campaigns'])
        self.assertEqual(target['campaigns'][0]['race'],3)
        self.assertFalse(report['operation_generation_verified'])
        instance.process_response(flow('/api/WarSeason/801/Status',{'planetStatus':[{'index':260,'owner':1}],'planetActiveEffects':[],'campaigns':[],'planetEvents':None,'jointOperations':None}))
        self.assertEqual(instance.rewrites,2)
        self.assertFalse(snapshots['campaign-diagnostics.json']['targets'][0]['server_events'])

    def test_new_campaign_uses_campaign_count(self):
        document=dict(BASE,planetStatus=[{'index':182,'owner':2}],campaigns=[])
        plan={'targets':[{'planet':182,'effects':[],'campaign':True,'campaign_race':3}]}
        result,_=addon.rewrite_status(document,plan,set())
        self.assertEqual(result['campaigns'][0]['count'],20)
        plan['targets'][0]['campaign_count']=12
        result,_=addon.rewrite_status(document,plan,set())
        self.assertEqual(result['campaigns'][0]['count'],12)
        # Server-owned campaigns keep their own operation count.
        document=dict(BASE,planetStatus=[{'index':182,'owner':2}],
                      campaigns=[{'id':7,'planetIndex':182,'type':0,'count':38,'race':2}])
        result,_=addon.rewrite_status(document,plan,set())
        self.assertEqual(result['campaigns'][0]['count'],38)
        for bad in (0,-1,'20',None):
            with self.assertRaises(ValueError):
                addon.normalize_targets({'targets':[{'planet':182,'campaign_count':bad}]})

    def test_multiple_temp_stratagems_are_preserved_even_with_an_old_limit(self):
        catalog={1400:71,1401:40,1129:32,1143:32,1388:32}
        document = dict(BASE, planetActiveEffects=[{'index':182,'galacticEffectId':1129}])
        plan = {'targets': [{'planet':182, 'effects':[1400,1401,1143,1129,1388],
                             'max_temp_stratagems': 1}]}
        result, _ = addon.rewrite_status(document, plan, set(catalog), effect_types=catalog, recovery={})
        self.assertEqual([e['galacticEffectId'] for e in result['planetActiveEffects']], [1129,1400,1401,1143,1388])

    def ready(self):
        instance = addon.WarStatusAddon()
        instance.plan = PLAN
        instance.process_response(flow("/api/WarSeason/GalacticWarEffects", {"galacticEffects": [{"id": 1373}, {"id": 1386}]}))
        return instance

    def test_add_only_and_deduplicate(self):
        original = json.dumps(BASE)
        changed, count = addon.rewrite_status(BASE, PLAN, {1373, 1386})
        self.assertEqual(count, 2)
        self.assertEqual(json.dumps(BASE), original)
        self.assertEqual(changed["unchanged"], BASE["unchanged"])
        self.assertEqual(addon.rewrite_status(changed, PLAN, {1373, 1386})[1], 0)

    def test_unknown_effect_is_atomic(self):
        with self.assertRaises(ValueError):
            addon.rewrite_status(BASE, PLAN, {1373})
        self.assertEqual(BASE["planetActiveEffects"], [])

    def test_manual_effect_uses_the_current_catalog_without_losing_the_plan(self):
        candidate = 987654
        instance = self.ready()
        instance.plan = {"targets": [{"planet": 182, "effects": [1373, candidate]}]}
        original = dict(BASE, planetActiveEffects=[{"index": 182, "galacticEffectId": 1386}])
        status_path = "/api/WarSeason/801/Status"
        catalog_path = "/api/WarSeason/GalacticWarEffects"
        reports = {}
        instance.snapshot = reports.__setitem__

        absent = flow(status_path, original)
        instance.process_response(absent)
        self.assertEqual([r["galacticEffectId"] for r in json.loads(absent.response.content)["planetActiveEffects"]],
                         [1386, 1373])
        self.assertEqual(reports["campaign-diagnostics.json"]["unavailable_effects"], {182: [candidate]})
        self.assertEqual(instance.plan["targets"][0]["effects"], [1373, candidate])

        definition = {"id": candidate, "effectType": 71, "nameHash": 123, "descriptionGamePlayShortHash": 456}
        catalog = flow(catalog_path, {"galacticEffects": [{"id": 1373}, definition]})
        original_catalog = catalog.response.content
        instance.process_response(catalog)
        self.assertEqual(catalog.response.content, original_catalog)
        self.assertEqual(reports["catalog.json"]["effects"][-1], definition)
        available = flow(status_path, original)
        instance.process_response(available)
        self.assertEqual([r["galacticEffectId"] for r in json.loads(available.response.content)["planetActiveEffects"]],
                         [1386, 1373, candidate])
        self.assertEqual(reports["campaign-diagnostics.json"]["unavailable_effects"], {})

    def test_bad_schema(self):
        for document in ({}, [], dict(BASE, planetActiveEffects=[{}]), dict(BASE, planetStatus=[])):
            with self.assertRaises(ValueError):
                addon.rewrite_status(document, PLAN, {1373, 1386})

    def test_new_war_and_query(self):
        instance = self.ready()
        f = flow("/api/WarSeason/9999/Status?x=1", BASE)
        instance.process_response(f)
        self.assertEqual(instance.rewrites, 1)
        self.assertEqual(len(json.loads(f.response.content)["planetActiveEffects"]), 2)
        self.assertNotIn("etag", f.response.headers)

    def test_never_rewrites_requests_or_other_paths(self):
        instance = self.ready()
        for path, host, method in [("/api/Account", addon.HOST, "GET"), ("/api/WarSeason/801/Status", "example.com", "GET"), ("/api/WarSeason/801/Status", addon.HOST, "POST")]:
            f = flow(path, BASE, host, method)
            original = f.response.content
            instance.process_response(f)
            self.assertEqual(f.response.content, original)
        self.assertEqual(instance.rewrites, 0)

    def test_requires_fresh_catalog(self):
        instance = addon.WarStatusAddon()
        instance.plan = PLAN
        f = flow("/api/WarSeason/801/Status", BASE)
        original = f.response.content
        instance.process_response(f)
        self.assertEqual(f.response.content, original)

    def test_rejects_broken_new_catalog(self):
        instance = self.ready()
        instance.process_response(flow("/api/WarSeason/GalacticWarEffects", {"galacticEffects": [{}]}))
        self.assertIsNone(instance.allowed)

    def test_malformed_status_fails_open(self):
        instance = self.ready()
        f = flow("/api/WarSeason/801/Status", BASE)
        f.response.content = b"not json"
        instance.process_response(f)
        self.assertEqual(f.response.content, b"not json")
        self.assertEqual(instance.rewrites, 0)

    def test_multiple_planets_and_disabled(self):
        plan = {"targets": [{"planet": 182, "effects": [1373]}, {"planet": 93, "effects": [1386]}, {"planet": 999, "effects": [999], "enabled": False}]}
        original = dict(BASE, planetStatus=[{"index": 182}, {"index": 93}])
        changed, count = addon.rewrite_status(original, plan, {1373, 1386})
        self.assertEqual(count, 2)
        self.assertEqual(changed["planetActiveEffects"], [{"index": 182, "galacticEffectId": 1373}, {"index": 93, "galacticEffectId": 1386}])
        plan["targets"][0]["enabled"] = False
        changed, count = addon.rewrite_status(original, plan, {1373, 1386})
        self.assertEqual(count, 1)
        self.assertEqual(changed["planetActiveEffects"][0]["index"], 93)

    def test_campaign_and_owner_without_effect_catalog(self):
        plan = {"targets": [{"planet": 182, "effects": [], "owner": 3, "campaign": True, "campaign_type": 2}]}
        original = dict(BASE, planetStatus=[{"index": 182, "owner": 4}], campaigns=[{"id": 10, "planetIndex": 93, "type": 0, "count": 4}])
        ids = {}
        changed, count = addon.rewrite_status(original, plan, None, ids)
        self.assertEqual(changed["planetStatus"][0]["owner"], 3)
        new = changed["campaigns"][-1]
        self.assertEqual((new["id"], new["planetIndex"], new["type"], new["race"]), (11, 182, 2, 3))
        self.assertEqual(addon.rewrite_status(original, plan, None, ids)[0]["campaigns"][-1]["id"], 11)
        self.assertEqual(original["planetStatus"][0]["owner"], 4)
        self.assertEqual(len(original["campaigns"]), 1)
        self.assertEqual(addon.rewrite_status(changed, plan, None, ids)[1], 0)

    def test_campaign_existing_and_collision(self):
        plan = {"targets": [{"planet": 182, "effects": [], "campaign": True, "campaign_type": 3}]}
        original = dict(BASE, campaigns=[{"id": 90, "planetIndex": 182, "type": 0, "count": 4, "keep": "preserved"}])
        changed, _ = addon.rewrite_status(original, plan, None)
        self.assertEqual(changed["campaigns"], [{"id": 90, "planetIndex": 182, "type": 3, "count": 4, "keep": "preserved"}])
        original["campaigns"][0]["planetIndex"] = 93
        changed, _ = addon.rewrite_status(original, plan, None, {182: 90})
        self.assertEqual(changed["campaigns"][-1]["id"], 91)

    def test_cyberstan_native_bots_are_not_replaced_with_terminids(self):
        original={'planetStatus':[{'index':260,'owner':1}], 'planetActiveEffects':[{'index':260,'galacticEffectId':1361}], 'campaigns':[]}
        plan={'targets':[{'planet':260,'effects':[],'owner':1,'campaign':True}]}
        changed,_=addon.rewrite_status(original,plan,None)
        self.assertEqual(changed['campaigns'][0]['race'],3)
        self.assertEqual(changed['planetStatus'][0]['owner'],1)
        # Adding a cross-faction effect must not change native inference.
        plan['targets'][0]['effects']=[1373]
        changed,_=addon.rewrite_status(original,plan,{1373})
        self.assertEqual(changed['campaigns'][0]['race'],3)
        plan['targets'][0]['campaign_race']=4
        changed,_=addon.rewrite_status(original,plan,{1373})
        self.assertEqual(changed['campaigns'][0]['race'],4)
        self.assertEqual(addon.rewrite_status(changed,plan,{1373})[1],0)
        self.assertFalse(original['campaigns'])

    def test_grant_archive_change_keeps_original_enemy_for_new_campaign(self):
        original={'planetStatus':[{'index':93,'owner':4}], 'planetActiveEffects':[], 'campaigns':[]}
        plan={'targets':[{'planet':93,'effects':[],'owner':1,'campaign':True}]}
        changed,_=addon.rewrite_status(original,plan,None)
        self.assertEqual(changed['campaigns'][0]['race'],4)
        original['planetStatus'][0]['owner']=1
        changed,_=addon.rewrite_status(original,plan,None)
        self.assertEqual(changed['campaigns'][0]['race'],1)

    def test_grant_archive_without_opening_campaign(self):
        plan={"targets":[{"planet":182,"effects":[],"owner":3}]}
        original=dict(BASE,campaigns=[{"id":90,"planetIndex":182,"type":2,"count":4,"race":4}])
        changed,_=addon.rewrite_status(original,plan,None)
        self.assertEqual(len(changed["campaigns"]),1)
        self.assertEqual(changed["campaigns"][0],{"id":90,"planetIndex":182,"type":2,"count":4,"race":3})

    def defense_fixture(self):
        original = dict(BASE, time=1000, planetStatus=[{'index':156,'owner':3},{'index':157,'owner':3}],
                        campaigns=[], planetAttacks=[], planetEvents=[], jointOperations=[])
        plan = {'targets':[{'planet':156,'effects':[],'campaign':True,'campaign_type':4,
                            'owner':1,'campaign_race':3,'defense_source':157}]}
        return original, plan

    def test_defense_recipe_links_and_stable_clock(self):
        original, plan = self.defense_fixture()
        ids, states = {}, {}
        changed, count = addon.rewrite_status(original, plan, None, ids, defense_states=states)
        self.assertGreater(count, 0)
        campaign, event, joint = changed['campaigns'][0], changed['planetEvents'][0], changed['jointOperations'][0]
        self.assertEqual(changed['planetStatus'][0]['owner'], 1)
        self.assertEqual(changed['planetAttacks'], [{'source':157,'target':156}])
        self.assertEqual((campaign['type'],campaign['count'],campaign['race']), (4,38,3))
        self.assertEqual(event['campaignId'], campaign['id'])
        self.assertEqual(event['jointOperationIds'], [joint['id']])
        self.assertEqual(event['id'], joint['id'])
        self.assertEqual(event['health'], 990000)
        self.assertEqual(event['maxHealth'], 1000000)
        self.assertEqual(event['expireTime']-event['startTime'], 48*3600)
        self.assertEqual(addon.rewrite_status(changed, plan, None, ids, defense_states=states)[1], 0)
        later = dict(original,time=2000)
        again,_ = addon.rewrite_status(later,plan,None,ids,defense_states=states)
        self.assertEqual(again['planetEvents'][0], event)
        self.assertFalse(original['planetEvents'])

    def test_defense_invalid_source_and_schema_are_atomic(self):
        import copy
        for bad in ('source','time','schema'):
            original,plan=self.defense_fixture()
            if bad=='source': original['planetStatus'][1]['owner']=2
            if bad=='time': original['time']=float('nan')
            if bad=='schema': original['jointOperations']={}
            before=copy.deepcopy(original)
            states={}
            ids={}
            with self.assertRaises(ValueError):
                addon.rewrite_status(original,plan,None,ids,defense_states=states)
            self.assertEqual(original['campaigns'],before['campaigns'])
            self.assertEqual(original['planetStatus'],before['planetStatus'])
            self.assertEqual(states,{})
            self.assertEqual(ids,{})

    def test_defense_source_owner_conflict_rejected_regardless_of_order(self):
        original,plan=self.defense_fixture()
        plan['targets'].append({'planet':157,'effects':[],'owner':2})
        for targets in (plan['targets'],list(reversed(plan['targets']))):
            with self.assertRaises(ValueError):
                addon.rewrite_status(original,{'targets':targets},None)

    def test_defense_proxy_hook_and_disabled_plan(self):
        original,plan=self.defense_fixture()
        instance=self.ready();instance.plan=plan
        f=flow('/api/WarSeason/801/Status',original)
        instance.process_response(f)
        changed=json.loads(f.response.content)
        self.assertEqual(changed['campaigns'][0]['type'],4)
        self.assertEqual(len(changed['jointOperations']),1)
        plan['targets'][0]['enabled']=False
        untouched=flow('/api/WarSeason/801/Status',original)
        instance.process_response(untouched)
        self.assertEqual(json.loads(untouched.response.content),original)

    def test_defense_multiple_targets_avoid_event_id_collisions(self):
        original,plan=self.defense_fixture()
        original['planetStatus'].append({'index':158,'owner':1})
        plan['targets'].append(dict(plan['targets'][0],planet=158,defense_level=38,defense_hours=24))
        original['planetEvents']=[{'id':9999,'planetIndex':9,'eventType':2}]
        original['jointOperations']=[{'id':10000,'planetIndex':8}]
        changed,_=addon.rewrite_status(original,plan,None)
        events=changed['planetEvents'][1:]
        self.assertEqual(len({e['id'] for e in events}),2)
        self.assertTrue(all(e['id']>10000 for e in events))
        self.assertEqual(events[1]['maxHealth'],1900000)
        self.assertEqual(events[1]['expireTime']-events[1]['startTime'],24*3600)
        self.assertEqual(changed['planetEvents'][0],original['planetEvents'][0])

    def test_bad_plan_rejected(self):
        for targets in ([{"planet": 182, "effects": [True]}], [{"planet": 182, "effects": [], "owner": 9}], [{"planet": 182, "effects": [], "campaign_type": 4}], [{"planet": 182, "effects": []}]*2):
            with self.assertRaises(ValueError):
                addon.normalize_targets({"targets": targets})

    def test_verified_effect_pair_is_written_with_campaign(self):
        instance = self.ready()
        instance.plan = {'targets':[{'planet':182,'effects':[1308],'campaign':True,'campaign_type':0,'owner':2}]}
        instance.process_response(flow('/api/WarSeason/GalacticWarEffects', {'galacticEffects':[
            {'id':1307,'effectType':40},{'id':1308,'effectType':71}]}))
        f=flow('/api/WarSeason/801/Status',dict(BASE,campaigns=[]))
        instance.process_response(f)
        result=json.loads(f.response.content)
        self.assertEqual({e['galacticEffectId'] for e in result['planetActiveEffects']},{1307,1308})
        self.assertEqual(result['campaigns'][0]['planetIndex'],182)
        self.assertEqual(result['campaigns'][0]['type'],0)
        self.assertGreater(result['campaigns'][0]['count'],0)
        self.assertEqual(instance.plan['targets'][0]['effects'],[1308])

    def test_pair_requires_both_ids_and_verified_types(self):
        plan={'targets':[{'planet':182,'effects':[1308]}]}
        for allowed,types in [({1308},{1308:71}),({1307,1308},{1307:72,1308:71})]:
            result,_=addon.rewrite_status(BASE,plan,allowed,effect_types=types)
            self.assertEqual(result['planetActiveEffects'],[{'index':182,'galacticEffectId':1308}])

    def test_explicit_effects_use_exact_ids_without_hidden_pair_expansion(self):
        types = {1413: 40, 1414: 71, 1432: 71, 1433: 71, 1434: 40, 1386: 71}
        plan = {"targets": [{"planet": 182, "effects": [1413, 1433, 1434, 1386],
                             "explicit_effects": True}]}
        result, _ = addon.rewrite_status(BASE, plan, set(types), effect_types=types)
        self.assertEqual([e['galacticEffectId'] for e in result['planetActiveEffects']],
                         [1413, 1433, 1434, 1386])

        recovery = {}
        result, _ = addon.rewrite_status(BASE, plan, set(types) - {1434},
                                         effect_types=types, recovery=recovery)
        self.assertEqual([e['galacticEffectId'] for e in result['planetActiveEffects']],
                         [1413, 1433, 1386])
        self.assertEqual(recovery['unavailable_effects'], {182: [1434]})
        self.assertEqual(plan['targets'][0]['effects'], [1413, 1433, 1434, 1386])

        with self.assertRaises(ValueError):
            addon.normalize_targets({"targets": [{"planet": 182, "effects": [],
                                                  "explicit_effects": "true"}]})

    def linked_plan(self):
        members = [
            {'id': 1244, 'effectType': 40, 'nameHash': 1933807093},
            {'id': 1386, 'effectType': 71, 'nameHash': 605870314},
        ]
        return {'targets': [{'planet': 182, 'effects': [1244, 1386, 1373],
                             'variant_groups': ['variant-1244']}],
                'variant_definitions': {'variant-1244': members}}

    def test_linked_group_survives_catalog_gaps_and_definition_changes(self):
        instance = self.ready()
        instance.plan = self.linked_plan()
        reports = {}
        instance.snapshot = reports.__setitem__
        tag, presence = instance.plan['variant_definitions']['variant-1244']
        for second, problem in [
                (None, 'unavailable_effects'),
                (dict(presence, nameHash=1), 'changed_effects'),
                (dict(presence, effectType=40), 'changed_effects'),
                (presence, None)]:
            catalog = [tag, {'id': 1373}] + ([second] if second else [])
            instance.process_response(flow('/api/WarSeason/GalacticWarEffects', catalog))
            status = flow('/api/WarSeason/801/Status', BASE)
            instance.process_response(status)
            rows = json.loads(status.response.content)['planetActiveEffects']
            expected = [1373] if problem else [1244, 1386, 1373]
            self.assertEqual([r['galacticEffectId'] for r in rows], expected)
            self.assertEqual(reports['planets.json']['planets'][0]['originalEffects'], [])
            if problem:
                self.assertEqual(instance.effect_report[problem], {182: [1386]})
                self.assertEqual(instance.effect_report['skipped_groups'], {182: [[1244, 1386]]})
                self.assertEqual(reports['campaign-diagnostics.json'][problem], {182: [1386]})
            else:
                self.assertEqual(instance.effect_report, {})
            self.assertEqual(instance.plan, self.linked_plan())

    def test_switching_modes_always_starts_from_official_status_and_keeps_the_snapshot(self):
        instance = self.ready()
        instance.plan = self.linked_plan()
        reports = {}
        instance.snapshot = reports.__setitem__
        members = instance.plan['variant_definitions']['variant-1244']
        instance.process_response(flow('/api/WarSeason/GalacticWarEffects', members + [{'id': 1373}]))
        target = instance.plan['targets'][0]
        for mode, native, expected in [
                ('append', [19], [19, 1244, 1386, 1373]),
                ('replace', [19, 20], [1244, 1386, 1373]),
                ('append', [19, 20], [19, 20, 1244, 1386, 1373])]:
            target['effect_mode'] = mode
            original = [{'index': 182, 'galacticEffectId': i} for i in native]
            status = flow('/api/WarSeason/801/Status', dict(BASE, planetActiveEffects=original))
            instance.process_response(status)
            rows = json.loads(status.response.content)['planetActiveEffects']
            self.assertEqual([r['galacticEffectId'] for r in rows], expected)
            self.assertEqual(reports['planets.json']['planets'][0]['originalEffects'], native)
            if mode == 'replace':
                self.assertEqual(instance.effect_report['replaced_effects'], {182: expected})
                self.assertEqual(status.response.headers['cache-control'], 'no-store')
            else:
                self.assertNotIn('replaced_effects', instance.effect_report)

    def test_native_effects_share_capacity_without_splitting_or_duplicating_groups(self):
        instance = self.ready()
        instance.plan = self.linked_plan()
        reports = {}
        instance.snapshot = reports.__setitem__
        members = instance.plan['variant_definitions']['variant-1244']
        instance.process_response(flow('/api/WarSeason/GalacticWarEffects', members + [{'id': 1373}]))
        for native, expected, skipped in [
                (list(range(1, 32)), [1373], [1244, 1386]),
                (list(range(1, 31)) + [1244], [1386], [1373]),
                (list(range(1, 30)) + [1386], [1244, 1373], [])]:
            original = [{'index': 182, 'galacticEffectId': i} for i in native]
            status = flow('/api/WarSeason/801/Status', dict(BASE, planetActiveEffects=original))
            instance.process_response(status)
            rows = json.loads(status.response.content)['planetActiveEffects']
            self.assertEqual([r['galacticEffectId'] for r in rows], native + expected)
            self.assertEqual(reports['planets.json']['planets'][0]['originalEffects'], native)
            self.assertEqual(instance.effect_report.get('effect_overflow', {}).get(182, []), skipped)
            self.assertEqual('skipped_groups' in instance.effect_report, len(skipped) == 2)

    def test_robot_surge_pairs_apply_together_or_skip_when_unavailable(self):
        root = Path(__file__).resolve().parents[1]
        catalog = {r['id']:r for r in json.loads((root/'assets/war_catalog.json').read_bytes())['effects']}
        groups = json.loads((root/'assets/hostops_planet_effects.json').read_bytes())['variantGroups']
        for value, marker in [(1354,1355),(1356,1357),(1358,1359)]:
            key = f'variant-{marker}'
            group = next(g for g in groups if g['key']==key)
            self.assertEqual(group['effectIds'],[value,marker])
            self.assertEqual([catalog[i]['effectType'] for i in group['effectIds']],[72,71])
            self.assertEqual(group['legacyMarkerId'],marker)
            members = [{k:catalog[i][k] for k in ('id','effectType','nameHash')} for i in group['effectIds']]
            plan = dict(targets=[dict(planet=182, effects=[value,marker],variant_groups=[key],effect_mode='append')],
                        variant_definitions={key:members})
            types = {r['id']:r['effectType'] for r in members}
            hashes = {r['id']:r['nameHash'] for r in members}
            for native,allowed,expect in [([],set(types),[value,marker]),
                    ([marker],set(types),[marker,value]),([value],set(types),[value,marker]),
                    ([],{marker},[]),([],{value},[]),
                    (list(range(1,32)),set(types),list(range(1,32)))]:
                doc = dict(BASE,planetActiveEffects=[dict(index=182,galacticEffectId=i) for i in native])
                result,_ = addon.rewrite_status(doc,plan,allowed,effect_types=types,effect_hashes=hashes,recovery={})
                self.assertEqual(EffectModeTests.ids(result,182),expect)
            hashes[marker] += 1
            result,_ = addon.rewrite_status(BASE,plan,set(types),effect_types=types,effect_hashes=hashes,recovery={})
            self.assertEqual(EffectModeTests.ids(result,182),[])

    def test_reject_malformed_groups_and_count_only_unique_ids(self):
        plan = self.linked_plan()
        target = plan['targets'][0]
        target['effects'] += [1244] * 32
        self.assertEqual(addon.normalize_targets(plan)[0]['effects'], [1244, 1386, 1373])
        for change in [{'variant_groups': ['unknown']}, {'effects': [1244]},
                       {'variant_groups': 'variant-1244'}, {'effects': list(range(1, 34))}]:
            with self.assertRaises(ValueError):
                addon.normalize_targets(dict(plan, targets=[dict(target, **change)]))

    def test_legacy_pair_does_not_split_at_capacity(self):
        native = [{'index': 182, 'galacticEffectId': i} for i in range(1, 32)]
        original = dict(BASE, planetActiveEffects=native)
        plan = {'targets': [{'planet': 182, 'effects': [1244]}]}
        report = {}
        result, count = addon.rewrite_status(original, plan, {1244, 1386},
                                              effect_types={1244: 40, 1386: 71}, recovery=report)
        self.assertEqual((result, count), (original, 0))
        self.assertEqual(report['skipped_groups'], {182: [[1244, 1386]]})

    def test_opening_zero_count_campaign(self):
        plan={'targets':[{'planet':182,'effects':[],'campaign':True}]}
        original=dict(BASE,campaigns=[{'id':10,'planetIndex':182,'type':0,'count':0}])
        result,count=addon.rewrite_status(original,plan,None)
        self.assertEqual(result['campaigns'][0]['count'],20)
        self.assertGreater(count,0)
        self.assertEqual(original['campaigns'][0]['count'],0)

    def test_force_open_uses_native_city_regions_and_isolates_invalid_targets(self):
        document = dict(BASE, warId=801, layoutVersion=727,
                        planetStatus=[{'index': i, 'owner': 1, 'health': 0} for i in (0, 227, 260)],
                        campaigns=[], planetRegions=[])
        reference = dict(warId=801, layoutVersion=727,
                         planetInfos=[{'index': 227, 'maxHealth': 1000}],
                         planetRegions=[{'planetIndex': 0, 'regionIndex': 2, 'maxHealth': 400},
                                        {'planetIndex': 260, 'regionIndex': 0, 'maxHealth': 0}])
        plan = {'targets': [{'planet': i, 'effects': [113], 'force_open': True,
                             'campaign_type': 3, 'campaign_race': 4} for i in (260, 227, 0, 999)]}
        recovery, skips = {}, []
        result, _ = addon.rewrite_status(document, plan, None, region_reference=reference,
                                         region_skips=skips, recovery=recovery)
        self.assertEqual([(row['planetIndex'], row['type'], row['race'], row['count'])
                          for row in result['campaigns']], [(260, 0, 4, 20), (227, 0, 4, 20), (0, 3, 4, 20)])
        self.assertEqual(result['planetStatus'][1], {'index': 227, 'owner': 4, 'health': 500})
        self.assertEqual([(row['planetIndex'], row['regionIndex'], row['health'])
                          for row in result['planetRegions']], [(0, 2, 200)])
        self.assertEqual(recovery['missing_planets'], [999])
        self.assertEqual(recovery['unavailable_effects'], {0: [113], 227: [113], 260: [113]})
        self.assertEqual(set(recovery['campaign_fallbacks']), {260, 227})
        self.assertEqual(skips[0][0], 260)
        self.assertEqual(document['campaigns'], [])

    def test_status_and_catalog_cache_validators_are_removed(self):
        instance=addon.WarStatusAddon()
        f=flow('/api/WarSeason/801/Status',BASE)
        f.request.headers={'if-none-match':'old','if-modified-since':'old','authorization':'keep'}
        instance.request(f)
        self.assertEqual(f.request.headers,{'authorization':'keep','cache-control':'no-cache'})
        f.request.path='/api/WarSeason/GalacticWarEffects'
        f.request.headers={'if-none-match':'old','if-modified-since':'old','authorization':'keep'}
        instance.request(f)
        self.assertEqual(f.request.headers,{'authorization':'keep','cache-control':'no-cache'})
        f.request.path='/api/Account'
        f.request.headers={'if-none-match':'keep','authorization':'keep'}
        instance.request(f)
        self.assertEqual(f.request.headers,{'if-none-match':'keep','authorization':'keep'})

    def test_observe_only(self):
        result, count = addon.rewrite_status(BASE, {"targets": []}, None)
        self.assertIs(result, BASE)
        self.assertEqual(count, 0)

    def test_ambiguous_catalog_never_grants_permission(self):
        for rows in ([{'id':1373,'effectType':71},{'id':1373,'effectType':40}],
                     [{'id':0,'effectType':71}], [{'id':1373,'effectType':True}],
                     [{'id':1373,'effectType':-1}]):
            instance=self.ready()
            instance.process_response(flow('/api/WarSeason/GalacticWarEffects',{'galacticEffects':rows}))
            self.assertIsNone(instance.allowed)
            self.assertEqual(instance.effect_types,{})

    def test_bad_catalog_cannot_reuse_previous(self):
        instance = self.ready()
        f = flow("/api/WarSeason/GalacticWarEffects", {})
        f.response.content = b"bad json"
        instance.process_response(f)
        self.assertIsNone(instance.allowed)

    def test_live_reload_and_private_cache(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);p=root/"plan.json"
            config={"schema":2,"targets":[{"planet":182,"effects":[1373]}],"health_path":str(root/"health.json")}
            p.write_text(json.dumps(config),encoding="utf8")
            instance=addon.WarStatusAddon()
            with patch.dict(os.environ,{"CPV_WAR_PLAN":str(p)}):instance.load(None)
            catalog=flow("/api/WarSeason/GalacticWarEffects",{"galacticEffects":[{"id":1373,"effectType":71,"accountId":"must-not-cache","values":["must-not-cache"]},{"id":1386,"effectType":71}]})
            instance.process_response(catalog)
            status=flow("/api/WarSeason/801/Status",dict(BASE,accountId="must-not-cache"))
            instance.process_response(status)
            self.assertEqual(json.loads(status.response.content)["planetActiveEffects"][0]["galacticEffectId"],1373)
            config["targets"][0]["effects"]=[1386]
            p.write_text(json.dumps(config),encoding="utf8");stamp=instance.plan_stamp+1000000000;os.utime(p,ns=(stamp,stamp))
            status=flow("/api/WarSeason/801/Status",BASE);instance.process_response(status)
            self.assertEqual(json.loads(status.response.content)["planetActiveEffects"][0]["galacticEffectId"],1386)
            for name in ("catalog.json","planets.json","health.json"):
                self.assertNotIn("must-not-cache",(root/name).read_text("utf8"))

    def test_disabling_live_target_stops_modification(self):
        instance=self.ready()
        instance.plan={"schema":2,"targets":[{"planet":182,"effects":[1373],"enabled":False}]}
        f=flow("/api/WarSeason/801/Status",BASE);original=f.response.content;instance.process_response(f)
        self.assertEqual(f.response.content,original)

    def test_live_ack_waits_for_successful_status_even_with_same_mtime(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);path=root/'plan.json'
            config={'targets':[{'planet':182,'effects':[1373]}],'health_path':str(root/'health.json')}
            path.write_text(json.dumps(config),encoding='utf8')
            instance=addon.WarStatusAddon()
            with patch.dict(os.environ,{'CPV_WAR_PLAN':str(path)}):instance.load(None)
            instance.process_response(flow('/api/WarSeason/GalacticWarEffects',{'galacticEffects':[{'id':1373},{'id':1386}]}))
            instance.process_response(flow('/api/WarSeason/801/Status',BASE))
            old=instance.applied_plan_digest
            stamp=instance.plan_stamp
            config['targets'][0]['effects']=[1386]
            path.write_text(json.dumps(config),encoding='utf8');os.utime(path,ns=(stamp,stamp))
            instance.tick()
            self.assertNotEqual(instance.plan_digest,old)
            self.assertEqual(instance.applied_plan_digest,old)
            instance.process_response(flow('/api/WarSeason/801/Status',{}))
            self.assertEqual(instance.applied_plan_digest,old)
            instance.process_response(flow('/api/WarSeason/801/Status',BASE))
            self.assertEqual(instance.applied_plan_digest,instance.plan_digest)

    def test_tls_diagnostics_do_not_log_credentials(self):
        instance=addon.WarStatusAddon()
        data=SimpleNamespace(context=SimpleNamespace(client=SimpleNamespace(sni=addon.HOST),server=SimpleNamespace(sni=addon.HOST)))
        instance.tls_failed_client(data);instance.tls_failed_server(data)
        self.assertEqual(instance.failures["client_tls"],1)
        self.assertEqual(instance.failures["server_tls"],1)
        other=SimpleNamespace(context=SimpleNamespace(client=SimpleNamespace(sni="example.com"),server=SimpleNamespace(sni="example.com")))
        instance.tls_failed_client(other)
        self.assertEqual(instance.failures["client_tls"],1)
        self.assertFalse(instance.ready)

    def test_connection_diagnostics_only_keep_categories(self):
        instance=addon.WarStatusAddon()
        data=SimpleNamespace(context=SimpleNamespace(client=SimpleNamespace(sni=addon.HOST,error="unknown ca https://secret:password@example.com/private"),server=SimpleNamespace(sni=addon.HOST)))
        instance.tls_failed_client(data)
        self.assertEqual(instance.connection['failure_kind'],'证书信任失败')
        self.assertNotIn('password',json.dumps(instance.connection))
        instance.tls_established_client(data);instance.tls_established_server(data)
        self.assertEqual(instance.connection['client_tls'],1)
        self.assertEqual(instance.connection['server_tls'],1)

    def test_http_failure_categories_hide_url_and_credentials(self):
        instance=addon.WarStatusAddon()
        failed=SimpleNamespace(request=SimpleNamespace(pretty_host=addon.HOST,method='GET',path='/api/WarSeason/801/Status?token=secret',http_version='HTTP/2'),error=SimpleNamespace(msg='HTTP/2 stream reset https://private:secret@example.com'))
        instance.error(failed)
        self.assertEqual(instance.connection['failure_kind'],'HTTP/2 流失败')
        self.assertEqual(instance.connection['failed_endpoint'],'战况接口')
        self.assertNotIn('secret',json.dumps(instance.connection))

    def test_api_router_bypasses_every_other_destination(self):
        import socket
        import socketserver
        import threading
        seen=[]
        class Echo(socketserver.BaseRequestHandler):
            def handle(self):
                self.request.settimeout(3)
                data=self.request.recv(16384);seen.append(data)
                self.request.sendall(data)
        class Server(socketserver.ThreadingTCPServer):
            daemon_threads=True
        with Server(('127.0.0.1',0),Echo) as direct, Server(('127.0.0.1',0),Echo) as core:
            threads=[threading.Thread(target=s.serve_forever,daemon=True) for s in (direct,core)]
            for t in threads:t.start()
            router=addon.ApiOnlyRouter(core.server_address[1])
            try:
                with socket.create_connection(('127.0.0.1',router.port),timeout=3) as client:
                    client.sendall(('CONNECT 127.0.0.1:%s HTTP/1.1\r\n\r\n'%direct.server_address[1]).encode())
                    self.assertIn(b'200',client.recv(4096))
                    client.sendall(b'end-to-end-data');self.assertEqual(client.recv(4096),b'end-to-end-data')
                self.assertEqual(seen,[b'end-to-end-data'])
                with socket.create_connection(('127.0.0.1',router.port),timeout=3) as client:
                    client.sendall(('CONNECT '+addon.HOST+':443 HTTP/1.1\r\nProxy-Authorization: secret\r\n\r\n').encode())
                    data=client.recv(4096)
                    self.assertIn(addon.HOST.encode(),data);self.assertNotIn(b'secret',data)
                self.assertEqual(len(seen),2)
                with socket.create_connection(('127.0.0.1',router.port),timeout=3) as client:
                    client.sendall(('GET http://127.0.0.1:%s/update?q=1 HTTP/1.1\r\nHost: localhost\r\nProxy-Authorization: secret\r\n\r\n'%direct.server_address[1]).encode())
                    data=client.recv(4096)
                    self.assertTrue(data.startswith(b'GET /update?q=1 HTTP/1.1\r\n'))
                    self.assertNotIn(b'secret',data)
                self.assertEqual(len(seen),3)
            finally:
                router.close()
                for s in (direct,core):s.shutdown()

    def test_loaded_is_not_capture_ready(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);p=root/"plan.json";p.write_text(json.dumps({"targets":[],"health_path":str(root/"health.json")}),encoding="utf8")
            instance=addon.WarStatusAddon()
            with patch.dict(os.environ,{"CPV_WAR_PLAN":str(p)}):instance.load(None)
            self.assertFalse(json.loads((root/"health.json").read_text("utf8"))["ready"])


    def test_bulk_unlock_adds_catalogued_permits_and_live_ids(self):
        plan = {"enabled": True, "items": [], "customization": [], "unlockAllStratagems": True}
        result = addon.rewrite_inventory({"items": [], "customization": []}, plan, (), {"11": [7]},
                                         {}, (7, 8, 9))
        self.assertEqual([row["mixId"] for row in result["items"]], [7, 8, 9])
        self.assertTrue(all(row["isDiscovered"] is False for row in result["items"]))

    def test_progression_claims_every_warbond_entry(self):
        with tempfile.TemporaryDirectory() as directory:
            hook = addon.WarStatusAddon()
            hook.plan_path = Path(directory) / "plan.json"
            hook.plan_path.with_name("inventory-preview.json").write_text(json.dumps(
                {"enabled": True, "items": [], "customization": [],
                 "unlockAllStratagems": True}), encoding="utf-8")
            passes = flow(addon.SEASON_PASS, [{"itemIds": [11, 22]}, {"itemIds": [22, 33]}])
            hook.process_response(passes)
            self.assertEqual(hook.warbond_items, {11, 22, 33})
            progression = flow(addon.PROGRESSION, {"purchasedSeasonPassItems": [11]})
            hook.process_response(progression)
            self.assertEqual(
                json.loads(progression.response.content)["purchasedSeasonPassItems"],
                [11, 22, 33])
            again = flow(addon.PROGRESSION, {"purchasedSeasonPassItems": [11, 22, 33]})
            hook.process_response(again)
            self.assertEqual(hook.progression["status"], "unchanged")

    def test_dormant_plan_opens_every_missing_node(self):
        document = {"time": 1_700_000_000.0, "warId": 801, "layoutVersion": 1,
                    "planetStatus": [{"index": 1, "owner": 1, "health": 100,
                                      "players": 0, "regenPerSecond": 1,
                                      "position": {"x": 0.1, "y": 0.2}}],
                    "planetActiveEffects": [], "campaigns": [], "planetAttacks": [],
                    "planetEvents": [], "jointOperations": []}
        plan = {"schema": 2, "targets": [],
                "options": {"openDormantPlanets": True, "dormantRace": 3}}
        changed, count = addon.rewrite_status(document, plan, None, planet_ids={1, 9})
        indexes = [row["index"] for row in changed["planetStatus"]]
        self.assertIn(9, indexes)
        self.assertTrue(any(row["planetIndex"] == 9 for row in changed["campaigns"]))
        self.assertGreaterEqual(count, 1)

    def test_signature_is_stable_and_bound_to_body_and_bucket(self):
        stamp = 1_700_000_000_000_000
        first = addon.sign_request(stamp, b'{"a":1}')
        self.assertEqual(first, addon.sign_request(stamp, b'{"a":1}'))
        self.assertNotEqual(first, addon.sign_request(stamp, b'{"a":2}'))
        self.assertNotEqual(first, addon.sign_request(stamp + addon.BUCKET_US, b'{"a":1}'))
        self.assertEqual(len(addon.SIGNATURE_SALT), 512)
        headers = addon.request_headers("session-token", b'{"a":1}', stamp)
        self.assertEqual(headers["Key_ID"], addon.KEY_ID)
        self.assertEqual(headers["Authorization"], "session session-token")
        self.assertEqual(headers["ct"], str(stamp))

    def test_settlement_and_activity_bodies_keep_the_recovered_shape(self):
        body = addon.settle_body("acct", "uuid")
        self.assertEqual((body["warSeasonId"], body["missionId"]), (801, "uuid"))
        participant = body["participants"][0]
        self.assertEqual(participant["platformAccountId"], "acct")
        self.assertEqual(len(body["badges"]), 2 + len(addon.SETTLE_REWARD_BADGES))
        self.assertTrue(all(row["amount"] == 100 for row in body["badges"][2:]))
        self.assertEqual(addon.settle_body("acct", "u", alt_badges=True)["badges"][0],
                         {"id32": addon.SETTLE_BADGES_ALT[0][0], "amount": 0x54})
        progress = addon.settle_body("acct", "u", weapon_mix_id=123, weapon_factor=5)
        self.assertEqual(progress["participants"][0]["progressedPackages"],
                         [{"id32": 123, "factor": 5}])
        with_samples = addon.settle_body("acct", "u", samples=(1, 2, 3))
        self.assertEqual([row["mixId"] for row in with_samples["participants"][0]["lootedItems"]],
                         list(addon.SAMPLE_IDS))
        coin = addon.coin_body(2)
        self.assertEqual(coin["activityId32"], addon.ACTIVITY_IDS[2])
        self.assertEqual(coin["participants"], [])

    def test_session_is_captured_and_commands_run_once(self):
        hook = addon.WarStatusAddon()
        sample = flow("/api/WarSeason/801/Status", BASE)
        sample.request.headers = {"authorization": "session abc123", "accept": "*/*"}
        hook.request(sample)
        self.assertEqual(hook.token, "abc123")
        self.assertTrue(hook.special["token"])
        with tempfile.TemporaryDirectory() as directory:
            hook.plan_path = Path(directory) / "plan.json"
            (Path(directory) / "special-command.json").write_text(json.dumps({
                "id": "run-1", "action": "coin",
                "params": {"mode": 0, "count": 2, "gap": 0}}), encoding="utf-8")
            with patch.object(addon, "request_signed",
                              return_value=(200, '{"rewards":[{"id32":1}]}')) as sender:
                hook.special_tick()
                hook.special_tick()
            self.assertEqual(sender.call_count, 2)
            result = json.loads((Path(directory) / "special-result.json").read_text("utf-8"))
            self.assertEqual(result["id"], "run-1")
            self.assertTrue(result["ok"])
            self.assertEqual(result["result"]["rewards"], 2)
            self.assertEqual(result["result"]["amount"], 2 * addon.ACTIVITY_REWARD[0])
            log = json.loads((Path(directory) / "special-log.json").read_text("utf-8"))
            self.assertEqual([row["action"] for row in log["entries"]], ["coin"] * 3)
            self.assertTrue(all(row["ok"] for row in log["entries"]))
            self.assertIn("HTTP 200", log["entries"][0]["message"])
            self.assertIn("完成 2 次", log["entries"][-1]["message"])

    def test_special_actions_require_a_session_and_valid_parameters(self):
        hook = addon.WarStatusAddon()
        self.assertFalse(hook.special_execute("coin", {"mode": 0, "count": 1, "gap": 0})["ok"])
        hook.token = "abc"
        self.assertFalse(hook.special_execute("coin", {"mode": 9, "count": 1, "gap": 0})["ok"])
        self.assertFalse(hook.special_execute("coin", {"mode": 0, "count": 0, "gap": 0})["ok"])
        self.assertFalse(hook.special_execute("coin", {"mode": 0, "count": 1, "gap": 99})["ok"])
        self.assertFalse(hook.special_execute("settle", {"factor": 1})["ok"])
        self.assertFalse(hook.special_execute("settle", {"account": "a", "factor": 0})["ok"])
        self.assertTrue(hook.special_execute("status", {})["ok"])


class StoryMeterTests(unittest.TestCase):
    def setUp(self):
        self.base = {"time": 100, "planetStatus": [{"index": 182, "owner": 4, "health": 6000}],
                     "planetActiveEffects": [], "campaigns": [], "planetEvents": [], "storyBeatId32": 43,
                     "globalResources": [{"id32": 42, "maxValue": 100, "other": True}]}
        self.link = {"eventType": 2, "globalResourceId": 194773219, "potentialBuildUp": 12}
        self.target = {"planet": 182, "campaign": True, "campaign_type": 2, "campaign_race": 4,
                       "resource_event": self.link, "effects": []}
        self.meter = {"id32": 194773219, "currentValue": 30, "maxValue": 100, "flags": 0, "changePerSecond": -0.25}
        self.options = {"storyBeatId32": 961985913, "globalResources": [self.meter]}
        self.plan = {"galaxy": self.options, "targets": [self.target]}

    def test_both_story_titles_without_targets_and_restoration(self):
        for beat in (961985913, 1569400648, 0):
            self.options["storyBeatId32"] = beat
            doc, changes = addon.rewrite_status(self.base, dict(self.plan, targets=[]), set())
            self.assertGreater(changes, 0)
            self.assertEqual(doc["storyBeatId32"], beat)
            self.assertEqual(doc["globalResources"], self.base["globalResources"] + [self.meter])
            self.assertEqual(doc["campaigns"], [])
        self.assertEqual(self.base["storyBeatId32"], 43)
        self.assertEqual(addon.rewrite_status(self.base, {"targets":[]}, set())[0], self.base)

    def test_links_stable_and_reuse_existing_event(self):
        states = {}
        for kind, resource in ((2, 194773219), (3, 175685818)):
            self.link.update(eventType=kind, globalResourceId=resource)
            self.meter["id32"] = resource
            doc, _ = addon.rewrite_status(self.base, self.plan, set(), defense_states=states, recovery={})
            event, = doc["planetEvents"]
            self.assertEqual(event["campaignId"], doc["campaigns"][0]["id"])
            self.assertEqual(doc["campaigns"][0]["type"], 2)
            self.assertEqual(event["eventType"], kind)
            self.assertEqual(event["globalResourceId"], resource)
            self.assertEqual(event["potentialBuildUp"], 12)
            self.assertEqual(event["race"], 4)
            updated, _ = addon.rewrite_status(dict(self.base, time=200), self.plan, set(), defense_states=states)
            self.assertEqual(updated["planetEvents"], [event])
            renewed, _ = addon.rewrite_status(dict(self.base, time=event["expireTime"]), self.plan, set(), defense_states=states)
            self.assertEqual(renewed["planetEvents"][0]["startTime"], event["expireTime"])
            event.update(id=55, health=18, startTime=20, jointOperationIds=[40], globalResourceId=0)
            relinked, _ = addon.rewrite_status(doc, self.plan, set())
            self.assertEqual(relinked["planetEvents"], [dict(event, globalResourceId=resource)])
            self.assertEqual(event["globalResourceId"], 0)

    def test_missing_meter_and_native_conflict_do_not_create_an_event(self):
        for base, plan in ((self.base, dict(self.plan, galaxy={})),
                           (dict(self.base, planetEvents=[{"planetIndex":182,"eventType":1,"id":72,"campaignId":81}]), self.plan)):
            recovery = {}
            doc, _ = addon.rewrite_status(base, plan, set(), recovery=recovery)
            self.assertEqual(doc["planetEvents"], base["planetEvents"])
            self.assertIn(182, recovery["resource_skips"])

    def test_preserves_native_defense_owner_and_campaign_before_force_open(self):
        base = dict(self.base, planetStatus=[{"index":182, "owner":1, "health":421}],
                    campaigns=[{"id":81, "planetIndex":182, "race":2, "type":4, "count":23}],
                    planetEvents=[{"id":72, "planetIndex":182, "campaignId":81, "eventType":1}])
        self.target.update(force_open=True, owner=4)
        doc, _ = addon.rewrite_status(base, self.plan, set(), recovery={})
        for key in ("planetStatus", "planetEvents", "campaigns"):
            self.assertEqual(doc[key], base[key])

    def test_invalid_meters_and_links(self):
        for options in ({"storyBeatId32": True}, {"storyBeatId32": 99},
                        {"globalResources":[self.meter, self.meter]},
                        {"globalResources":[dict(self.meter,currentValue=101)]}):
            with self.assertRaises(ValueError):
                addon.normalize_targets(dict(self.plan, galaxy=options))
        for target in (dict(self.target, campaign_type=4), dict(self.target, campaign=False),
                       dict(self.target, resource_event=dict(self.link, potentialBuildUp=-1))):
            with self.assertRaises(ValueError):
                addon.normalize_targets(dict(self.plan, targets=[target]))


if __name__ == "__main__":
    unittest.main()

import json
import sys
import unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools'))
import audit_stratagems as audit
import audit_buzzard_regions as zones


class Registrations(unittest.TestCase):
    def test_official_and_trial_slot_numbers_match_flutter(self):
        import re
        source=(ROOT/'ui/lib/buzzard_trial.dart').read_text(encoding='utf8')
        block=source.split('const _officialGrantTypes = <int, int>{',1)[1].split('};',1)[0]
        current={int(k):int(v) for k,v in re.findall(r'(\d+):\s*(\d+)',block)}
        rows=audit.read('assets/stratagem_trials.json')['entries']
        expected={k:r['stratagemTypeId'] for r in rows for k in r['effectIds']}
        self.assertEqual(current,expected)
        self.assertEqual([current[1439],current[1440]],[156,46])

    def test_history_identity_and_deltas(self):
        data=audit.read('assets/registration_history.json')
        trials=audit.read('assets/stratagem_trials.json')['entries']
        info=audit.report(data,trials,audit.read('ui/assets/armory_catalog.json')['stratagemReference'])
        old,dec,previous,current=info['snapshots']
        self.assertEqual([(v['total'],v['cat10'],v['cat11'],len(v['pairs']),v['bound'])
                          for v in info['snapshots']],[(3020,111,108,108,103),(3113,113,110,110,105),(3117,115,112,112,107),(3119,116,113,113,108)])
        self.assertEqual(len(info['checkedTrials']),58)
        self.assertEqual(info['failedTrials'],[])
        self.assertEqual(len(info['trialEvidence']),58)
        self.assertEqual([x['pair'] for x in info['examples']],[(4119049995,1982351727,3977158988),(1063322614,2928105092,2273387135)])
        self.assertIn(1127,info['examples'][0]['effects'])
        self.assertEqual(info['examples'][1]['typeId'],151)
        self.assertEqual([v['typeId'] for v in info['legacyUnknown']],[None,38,None,None,None,None])
        self.assertFalse(old['probes'] or dec['probes'])
        self.assertEqual(set(map(int,current['probes'])),set(audit.PROBES))
        for index,expected in enumerate([[1119259337,2028427002],[843717858,2428534546],[2218957487]]):
            delta=info['differences'][index]
            self.assertEqual([r[0] for r in delta['added']],expected)
            self.assertFalse(delta['removed'] or delta['rebound'])
        for v in info['snapshots']:
            self.assertEqual(len(v['unresolved']),3)
            self.assertEqual(len(v['unmatched']),5)
            self.assertEqual(v['duplicates']['stable'],[2265180087])
            self.assertEqual(v['duplicates']['parent'],[])
        for row in trials:
            if row['licenseMixId'] is not None:
                self.assertIn((row['itemId'],row['mixId'],row['licenseMixId']),current['pairs'])
        self.assertNotIn((2218957487,4294006725,1971768661),previous['pairs'])
        self.assertIn((2218957487,4294006725,1971768661),current['pairs'])
        for tid in (20,79,109,115,125,140):
            self.assertIsNone(next(r for r in trials if r['stratagemTypeId']==tid)['licenseMixId'])

    def test_damage_zones_use_nonzero_names_not_slot_count_or_zone_id(self):
        import struct
        layout=dict(rowBytes=22072,zoneOffset=512,zoneBytes=552,capacity=38,zoneNameOffset=96)
        row=bytearray(layout['rowBytes'])
        for index in range(38):
            struct.pack_into('<II',row,512+index*552+96,100+index if index<11 else 0,1234)
        first=zones.scan_row(row,layout)
        self.assertEqual((first['named'],first['empty']),(11,27))
        self.assertEqual([x['slot'] for x in first['slots']],list(range(11)))
        struct.pack_into('<I',row,512+37*552+96,999)
        self.assertEqual(zones.scan_row(row,layout)['named'],12)
        with self.assertRaises(ValueError):
            zones.scan_row(row[:-1],layout)

    def test_ambiguous_children_never_become_links(self):
        ambiguous=audit.analyze({'rows':[[11,3,3,None],[10,1,2,3],[10,5,2,3]]})
        self.assertEqual(ambiguous['pairs'],[])
        delta=audit.compare({'date':'a','pairs':[[1,2,3]]},{'date':'b','pairs':[[1,4,5]]})
        self.assertEqual(delta['rebound'],[dict(old=(1,2,3),new=(1,4,5))])

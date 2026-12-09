import hashlib
import json
from pathlib import Path
import struct
import unittest

from verify_stratagem_table import (
    HEADER, ROW_SIZE, STRATAGEM_GROUP_TYPE, TABLE_SHA256,
    _read_rows, compare_progression, reconstruct_upgrade_table, summarize, verify_table,
)


def fixture(internal_name, *, name_loc_id=42, description_loc_id=38):
    encoded_name = internal_name.encode() + b'\0'
    names_offset = ROW_SIZE + 16
    ref_offset = names_offset + len(encoded_name)
    row = bytearray(ROW_SIZE)
    struct.pack_into('<IIQ', row, 0, 46, 0x324A1CE2, 0)
    struct.pack_into('<Q5I', row, 16, names_offset, 37, name_loc_id, description_loc_id, 39, 40)
    struct.pack_into('<i', row, 64, 2)
    struct.pack_into('<f', row, 88, 45)
    struct.pack_into('<QI', row, 136, ref_offset, 1)
    struct.pack_into('<I', row, 184, 155)
    payload = struct.pack('<QQ', 16, 1) + row + encoded_name + struct.pack('<Q', 2**63)
    return struct.pack('<I', 1) + HEADER.pack(b'LDLD', 1, STRATAGEM_GROUP_TYPE, len(payload), 1, 0) + payload


class ReadableStratagemTests(unittest.TestCase):
    def test_buzzard_rows_use_native_references(self):
        data = fixture('BOMBER. CARPET (NAPALM)')
        row, = summarize(list(_read_rows(data, 1)))['buzzard']
        self.assertEqual((row['typeId'], row['dataIdHex'], row['nameLocIds']),
                         (46, '0x324A1CE2', [37, 42]))
        self.assertEqual((row['uses'], row['cooldown'], row['extraStratagemId']), (2, 45, 155))
        self.assertEqual(row['entityHashes'], [str(2**63)])

    def test_shredder_can_match_localization_or_internal_name(self):
        by_name = list(_read_rows(fixture('SHREDDER MISSILE STRIKE'), 1))
        by_locid = list(_read_rows(fixture('HIDDEN', name_loc_id=3081508762), 1))
        by_description = list(_read_rows(fixture('HIDDEN', description_loc_id=2659811575), 1))
        rows = by_name + by_locid + by_description
        self.assertEqual(summarize(rows)['shredder']['directMatches'], rows)

    def test_progression_comparison_keeps_distinct_matches_from_older_catalog(self):
        rows = list(_read_rows(fixture('BOMBER. CARPET (NAPALM)'), 1))
        item_id = 0x324A1CE2
        item = {'itemId': item_id, 'mixId': 128, 'progressionCategory': 10}
        catalog = {'build': '25480438', 'items': [
            item, dict(item, mixId=64), dict(item, mixId=256, progressionCategory=1),
        ]}
        report = compare_progression(rows, catalog)
        self.assertEqual(report['catalogBuild'], 25480438)
        self.assertFalse(report['sameBuild'])
        self.assertEqual(report['category10Rows'], 2)
        self.assertEqual(report['matchedDefinitions'], 1)
        self.assertEqual(report['matches'][0]['itemId'], item_id)
        self.assertEqual(report['matches'][0]['mixIds'], [64, 128])
        self.assertEqual(report['matches'][0]['licenseLinks'], [])
        with self.assertRaisesRegex(ValueError, 'invalid progression item'):
            compare_progression(rows, {'items': [dict(item, mixId=True)]})

    def test_progression_links_only_explicit_category_11_parents(self):
        rows = list(_read_rows(fixture('BOMBER. CARPET (NAPALM)'), 1))
        item_id = 0x324A1CE2
        child = {'itemId': item_id, 'mixId': 128, 'progressionCategory': 10}
        catalog = {'build': 26926980, 'items': [
            dict(child, parentId=512),
            dict(child, mixId=item_id),
            dict(child, mixId=256, parentId=1024),
            dict(child, mixId=384, parentId=2048),
            {'itemId': 42, 'mixId': 512, 'progressionCategory': 11},
            {'itemId': 43, 'mixId': 1024, 'progressionCategory': 1},
        ]}
        report = compare_progression(rows, catalog)
        self.assertTrue(report['sameBuild'])
        self.assertEqual(report['category11Rows'], 1)
        self.assertEqual(report['matchedDefinitionsWithLicenseLinks'], 1)
        self.assertEqual(report['matches'][0]['mixIds'], [128, 256, 384, item_id])
        self.assertEqual(report['matches'][0]['licenseLinks'], [
            {'childMixId': 128, 'licenseMixId': 512},
        ])
        with self.assertRaisesRegex(ValueError, 'invalid progression parent'):
            compare_progression(rows, {'items': [dict(child, parentId=True)]})

    def test_upgrade_csv_reproduces_the_published_table_fingerprint(self):
        export = (
            'row,name,+0,+8,+12,+16,+20,+24,+32,+36,+40,+44,+48,+56\n'
            '0,AMMO RACK MOUNTED TURRET,"0x0000000000000050 / 1.12104e-43,0",'
            '0x188c40a6,0x0,0x0,0x0,0x0,0x5,0x0,0x0,0x0,0x0,0x414054d365acdf30\n'
        )
        data = reconstruct_upgrade_table(export)
        self.assertEqual(len(data), 133)
        self.assertEqual(hashlib.sha256(data).hexdigest(),
                         '6632186bd3f3407422d20f63a0faecbaee3641aaffaf24d37b6080e38e6489a9')
        with self.assertRaisesRegex(ValueError, 'fingerprint'):
            reconstruct_upgrade_table(export.replace('0x188c40a6', '0x188c40a7'))

    def test_rejects_unverified_input_and_corrupt_pointers(self):
        data = bytearray(fixture('BOMBER. CARPET (NAPALM)'))
        with self.assertRaisesRegex(ValueError, 'SHA-256'):
            verify_table(data)
        struct.pack_into('<Q', data, 4 + HEADER.size + 16 + 16, 0)
        with self.assertRaisesRegex(ValueError, 'name pointer'):
            list(_read_rows(data, 1))

    def test_committed_native_report_matches_browse_only_rows(self):
        root = Path(__file__).resolve().parents[2]
        report = json.loads(Path(__file__).with_name('stratagem-table-26926980.json').read_text('utf-8'))
        catalog = json.loads((root / 'ui/assets/armory_catalog.json').read_text('utf-8'))
        by_type = {r['stratagemTypeId']: r for r in catalog['hiddenStratagems']}
        self.assertEqual(report['tableSha256'], TABLE_SHA256)
        self.assertEqual(len(report['buzzard']), 9)
        self.assertEqual(report['shredder']['directMatches'], [])
        shredder = next(r for r in catalog['hiddenStratagems'] if r['key'] == 'shredder')
        self.assertEqual(shredder['descriptionLocIds'], report['shredder']['descriptionLocIds'])
        for row in report['buzzard']:
            with self.subTest(typeId=row['typeId']):
                entry = by_type[row['typeId']]
                self.assertEqual(entry['displayNameLocIds'], [row['nameLocIds'][1]])
                self.assertEqual(entry['entityHashes'], row['entityHashes'])
                self.assertEqual(entry['cooldown'], row['cooldown'])
                self.assertEqual(entry['uses'], row['uses'])
                self.assertEqual(entry['extraStratagemId'], row['extraStratagemId'])
                self.assertIsNone(entry['licenseMixId'])

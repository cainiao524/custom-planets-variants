import struct
import unittest

from terrain_catalog import (
    GROUP_HEADER, PLANET_STRIDE, PLANET_TYPE_ID, TABLE_BYTES, TAIL_ROW,
    _decode_planets, build_catalog, rehearse_terrain, search_terrain,
)
from hidden_content_audit import BUILD, terrain_preview


def group(internal, region, planet_type, name_loc_id, setup=None):
    row = bytearray(PLANET_STRIDE)
    struct.pack_into('<II', row, 8, name_loc_id, 0)
    struct.pack_into('<I', row, 440, planet_type)
    for field, value in ((0, setup), (88, internal), (96, region), (136, region)):
        struct.pack_into('<Q', row, field, len(row) if value else 0xFFFFFFFFFFFFFFFF)
        if value:
            row.extend(value.encode('utf-8') + b'\0')
    return GROUP_HEADER.pack(b'LDLD', 1, PLANET_TYPE_ID, len(row), 1, 0) + row


def fixture(hashes=(123, 789)):
    return (struct.pack('<I', len(hashes))
            + group('planet_042', 'region_sandy', 3, 42, 'setup_sandy')
            + group('planet_forest_coniferous_base', 'region_coniferous', 15, 99)
            + b''.join(TAIL_ROW.pack(0xABCD, value) for value in hashes))


class TerrainCatalogTests(unittest.TestCase):
    def setUp(self):
        self.catalog = {
            'build': BUILD,
            'planets': _decode_planets(fixture(), 2, {'42': 'Sand Planet', '99': 'Pine Forest'}),
        }
        self.warinfo = {'planetInfos': [{'index': 100, 'settingsHash': 123}]}

    def test_parses_localized_names_regions_and_tail_hashes(self):
        sandy, pine = self.catalog['planets']
        self.assertEqual((sandy['name'], sandy['setup'], sandy['settingsHash']),
                         ('Sand Planet', 'setup_sandy', 123))
        self.assertEqual((pine['internalName'], pine['lowlandRegion'], pine['highlandRegion'],
                          pine['planetType'], pine['setup'], pine['settingsHash']),
                         ('planet_forest_coniferous_base', 'region_coniferous', 'region_coniferous',
                          15, None, 789))
        result = list(search_terrain(self.catalog, 'pine CONIFEROUS 0x00000315', 15,
                                     self.warinfo, absent_only=True))
        self.assertEqual(result, [dict(pine, snapshotPlanetIndices=[])])
        result = list(search_terrain(self.catalog, 'planet_042 123', snapshot=self.warinfo))
        self.assertEqual(result[0]['snapshotPlanetIndices'], [100])
        self.assertEqual(result[0]['tableRow'], 0)

    def test_preview_keeps_the_snapshot_intact(self):
        selected = terrain_preview(self.warinfo, self.catalog, 100, '789')
        self.assertEqual(selected['candidateSettingsHash'], 789)
        self.assertEqual(selected['originalSettingsHash'], 123)
        self.assertEqual(self.warinfo, {'planetInfos': [{'index': 100, 'settingsHash': 123}]})

    def test_rehearsal_changes_only_selected_hashes_and_verifies_rollback(self):
        snapshot = {
            'warId': 801,
            'layoutVersion': 727,
            'planetInfos': [
                {'index': 100, 'settingsHash': 123, 'name': 'Original'},
                {'index': 101, 'settingsHash': 555, 'name': 'Other'},
                {'index': 102, 'settingsHash': 789, 'name': 'Source'},
            ],
            'planetRegions': [{'planetIndex': 100, 'settingsHash': 432}],
        }
        change = {'targetIndex': 100, 'expectedSettingsHash': 123, 'sourceSettingsHash': 789}
        second = {'targetIndex': 102, 'expectedSettingsHash': 789, 'sourceSettingsHash': 123}
        plan = {'build': BUILD, 'warId': 801, 'layoutVersion': 727, 'changes': [change, second]}
        report = rehearse_terrain(snapshot, self.catalog, plan)
        self.assertTrue(report['rollbackVerified'])
        self.assertEqual(report['applied'], {
            **snapshot,
            'planetInfos': [{'index': 100, 'settingsHash': 789, 'name': 'Original'},
                            snapshot['planetInfos'][1],
                            {'index': 102, 'settingsHash': 123, 'name': 'Source'}],
        })
        self.assertEqual(snapshot['planetInfos'][0]['settingsHash'], 123)
        # Applying the same plan to a changed snapshot requires a fresh baseline.
        with self.assertRaisesRegex(ValueError, 'changed since'):
            rehearse_terrain(report['applied'], self.catalog, plan)

    def test_rehearsal_rejects_wrong_layout_unknown_source_and_repeated_target(self):
        snapshot = dict(self.warinfo, warId=801, layoutVersion=727)
        change = {'targetIndex': 100, 'expectedSettingsHash': 123, 'sourceSettingsHash': 789}
        plan = {'build': BUILD, 'warId': 801, 'layoutVersion': 727, 'changes': [change]}
        with self.assertRaisesRegex(ValueError, 'build mismatch'):
            rehearse_terrain(snapshot, self.catalog, dict(plan, build=25480438))
        with self.assertRaisesRegex(ValueError, 'layoutVersion mismatch'):
            rehearse_terrain(snapshot, self.catalog, dict(plan, layoutVersion=999))
        with self.assertRaisesRegex(ValueError, 'missing/ambiguous'):
            rehearse_terrain(snapshot, self.catalog,
                             dict(plan, changes=[dict(change, sourceSettingsHash=77)]))
        with self.assertRaisesRegex(ValueError, 'repeated target'):
            rehearse_terrain(snapshot, self.catalog, dict(plan, changes=[change, change]))
        self.assertEqual(snapshot['planetInfos'][0]['settingsHash'], 123)

    def test_duplicate_hash_and_corrupt_row_are_rejected(self):
        with self.assertRaisesRegex(ValueError, 'duplicate'):
            _decode_planets(fixture((123, 123)), 2, {})
        bad_offset = bytearray(fixture())
        struct.pack_into('<Q', bad_offset, 4 + GROUP_HEADER.size + 88, 1)
        with self.assertRaisesRegex(ValueError, 'outside'):
            _decode_planets(bad_offset, 2, {})
        with self.assertRaisesRegex(ValueError, 'settingsHash table'):
            _decode_planets(fixture() + b'\0', 2, {})

    def test_unverified_build_and_ambiguous_snapshot_are_rejected(self):
        with self.assertRaisesRegex(ValueError, 'decoded planet_data'):
            build_catalog(bytes(TABLE_BYTES))
        self.warinfo['planetInfos'].append({'index': 100, 'settingsHash': 789})
        with self.assertRaisesRegex(ValueError, 'duplicate planet'):
            list(search_terrain(self.catalog, snapshot=self.warinfo))
        with self.assertRaisesRegex(ValueError, 'needs a WarInfo'):
            list(search_terrain(self.catalog, absent_only=True))

"""Build or query an offline terrain catalog from a verified 8.0 planet table."""

import argparse
from copy import deepcopy
from hashlib import sha256
import json
from pathlib import Path
import struct

from hidden_content_audit import BUILD, terrain_preview


TABLE_BYTES = 373044
# FileDiver commit 44ff783c26b70453b592949a099eedd9f7739699.
TABLE_SHA256 = 'aaa219597075d517bd483bbbf531f306c9539b0d010cf4dfd4b2166449164809'
PLANET_COUNT = 438
PLANET_STRIDE = 632
PLANET_TYPE_ID = 0x08C2B982
GROUP_HEADER = struct.Struct('<4s5I')
TAIL_ROW = struct.Struct('<II')


def _read_string(data, base, end, field, *, optional=False):
    offset, = struct.unpack_from('<Q', data, base + field)
    if optional and offset == 0xFFFFFFFFFFFFFFFF:
        return None
    start = base + offset
    if offset < PLANET_STRIDE or start >= end:
        raise ValueError('planet text pointer is outside its payload')
    stop = data.find(b'\0', start, end)
    if stop < 0:
        raise ValueError('unterminated planet text')
    text = data[start:stop].decode('utf-8')
    if not text and not optional:
        raise ValueError('missing planet text')
    return text or None


def _decode_planets(data, expected_count, names):
    """Decode LDLD rows without deriving a game index from the table order."""
    tail = len(data) - expected_count * TAIL_ROW.size
    if tail < 4 or struct.unpack_from('<I', data)[0] != expected_count:
        raise ValueError('unexpected planet group count')
    offset = 4
    planets = []
    seen = set()
    for row in range(expected_count):
        if offset + GROUP_HEADER.size > tail:
            raise ValueError('truncated planet group')
        magic, version, type_id, size, wide, _ = GROUP_HEADER.unpack_from(data, offset)
        base = offset + GROUP_HEADER.size
        end = base + size
        if (magic, version, type_id, wide) != (b'LDLD', 1, PLANET_TYPE_ID, 1):
            raise ValueError('unexpected planet group format')
        if size < PLANET_STRIDE or end > tail:
            raise ValueError('invalid planet payload size')
        _, settings_hash = TAIL_ROW.unpack_from(data, tail + row * TAIL_ROW.size)
        if not settings_hash or settings_hash in seen:
            raise ValueError('invalid or duplicate terrain settingsHash')
        seen.add(settings_hash)
        name_loc_id, = struct.unpack_from('<I', data, base + 8)
        planet_type, = struct.unpack_from('<I', data, base + 440)
        internal = _read_string(data, base, end, 88)
        planets.append({
            'key': str(settings_hash),
            'settingsHash': settings_hash,
            'tableRow': row,
            'nameLocId': name_loc_id,
            'name': names.get(str(name_loc_id)),
            'internalName': internal,
            'setup': _read_string(data, base, end, 0, optional=True),
            'lowlandRegion': _read_string(data, base, end, 96),
            'highlandRegion': _read_string(data, base, end, 136),
            'planetType': planet_type,
        })
        offset = end
    if offset != tail:
        raise ValueError('planet groups do not end at the settingsHash table')
    return planets


def build_catalog(data, names=None):
    digest = sha256(data).hexdigest()
    if len(data) != TABLE_BYTES or digest != TABLE_SHA256:
        raise ValueError(f'expected the decoded planet_data for build {BUILD}')
    if names is not None and not isinstance(names, dict):
        raise ValueError('LocID names must be a JSON object')
    return {
        'build': BUILD,
        'planetTableSha256': digest,
        'planets': _decode_planets(data, PLANET_COUNT, names or {}),
    }


def _snapshot_indices(snapshot):
    rows = snapshot['planetInfos']
    if not isinstance(rows, list):
        raise ValueError('WarInfo planetInfos must be a list')
    indices_by_hash = {}
    seen = set()
    for row in rows:
        index, settings_hash = row['index'], row['settingsHash']
        if (type(index) is not int or index < 0 or index in seen or
                type(settings_hash) is not int or not 0 < settings_hash < 2**32):
            raise ValueError('invalid or duplicate planet in the supplied WarInfo')
        seen.add(index)
        indices_by_hash.setdefault(settings_hash, []).append(index)
    return indices_by_hash


def search_terrain(catalog, query='', planet_type=None, snapshot=None, *, absent_only=False):
    if absent_only and snapshot is None:
        raise ValueError('the absent filter needs a WarInfo snapshot')
    by_hash = _snapshot_indices(snapshot) if snapshot is not None else {}
    words = query.casefold().split()
    for row in catalog['planets']:
        if planet_type is not None and row['planetType'] != planet_type:
            continue
        indices = sorted(by_hash.get(row['settingsHash'], ()))
        if absent_only and indices:
            continue
        search = ' '.join(str(value) for value in (
            row['name'] or '', row['internalName'], row['setup'] or '',
            row['lowlandRegion'], row['highlandRegion'],
            row['settingsHash'], f'0x{row["settingsHash"]:08x}',
        )).casefold()
        if all(word in search for word in words):
            yield dict(row, snapshotPlanetIndices=indices if snapshot is not None else None)


def rehearse_terrain(snapshot, catalog, config):
    """Apply a set of terrain choices to a local copy and verify rollback."""
    if not isinstance(snapshot, dict) or not isinstance(config, dict):
        raise ValueError('terrain plan and WarInfo must be JSON objects')
    if config.get('build') != BUILD or catalog.get('build') != BUILD:
        raise ValueError('terrain plan build mismatch')
    for field in ('warId', 'layoutVersion'):
        value = config.get(field)
        if type(value) is not int or value != snapshot.get(field):
            raise ValueError(f'terrain plan {field} mismatch')
    _snapshot_indices(snapshot)
    choices = config.get('changes')
    if not isinstance(choices, list) or not choices:
        raise ValueError('terrain plan needs one or more changes')

    previews = {}
    for choice in choices:
        target_index = choice['targetIndex']
        source_hash = choice['sourceSettingsHash']
        expected_hash = choice['expectedSettingsHash']
        if type(target_index) is not int or target_index in previews:
            raise ValueError('invalid or repeated target planet')
        if any(type(value) is not int or not 0 < value < 2**32
               for value in (source_hash, expected_hash)):
            raise ValueError('invalid terrain settingsHash')
        preview = terrain_preview(snapshot, catalog, target_index, str(source_hash))
        if preview['originalSettingsHash'] != expected_hash:
            raise ValueError(f'planet {target_index} settingsHash changed since the plan was saved')
        previews[target_index] = preview

    applied = deepcopy(snapshot)
    for row in applied['planetInfos']:
        preview = previews.get(row['index'])
        if preview is not None:
            row['settingsHash'] = preview['candidateSettingsHash']

    restored = deepcopy(applied)
    for row in restored['planetInfos']:
        preview = previews.get(row['index'])
        if preview is not None:
            row['settingsHash'] = preview['originalSettingsHash']
    if restored != snapshot:
        raise ValueError('rollback did not reproduce the input snapshot')

    return {
        'build': BUILD,
        'warId': config['warId'],
        'layoutVersion': config['layoutVersion'],
        'changes': list(previews.values()),
        'applied': applied,
        'rollbackVerified': True,
    }


def _json_file(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('planet_data', type=Path, help='Decoded generated_planet_data for 26926980')
    parser.add_argument('--locids', type=Path, help='Optional JSON dictionary of LocID to display name')
    parser.add_argument('--warinfo', type=Path, help='Optional local WarInfo snapshot')
    parser.add_argument('--query', default='', help='Name, region, internal name, or hash')
    parser.add_argument('--planet-type', type=int, help='Filter by PlanetType, e.g. 15 for coniferous')
    parser.add_argument('--absent-from-snapshot', action='store_true')
    scenario = parser.add_mutually_exclusive_group()
    scenario.add_argument('--preview', nargs=2, metavar=('TARGET_INDEX', 'SOURCE_HASH'),
                          type=lambda value: int(value, 0), help='Preview a terrain choice without writing WarInfo')
    scenario.add_argument('--rehearse', type=Path,
                          help='Apply and roll back a local terrain plan in memory')
    args = parser.parse_args()
    try:
        if args.planet_data.stat().st_size != TABLE_BYTES:
            raise ValueError(f'expected the decoded planet_data for build {BUILD}')
        catalog = build_catalog(args.planet_data.read_bytes(),
                                _json_file(args.locids) if args.locids else None)
        snapshot = _json_file(args.warinfo) if args.warinfo else None
        if args.rehearse:
            if snapshot is None:
                raise ValueError('a rehearsal needs a WarInfo snapshot')
            result = rehearse_terrain(snapshot, catalog, _json_file(args.rehearse))
            del result['applied']
            print(json.dumps(result, ensure_ascii=False, indent=2))
            return
        if args.preview:
            if snapshot is None:
                raise ValueError('a preview needs a WarInfo snapshot')
            _snapshot_indices(snapshot)
            target_index, source_hash = args.preview
            catalog['preview'] = terrain_preview(snapshot, catalog, target_index, str(source_hash))
        catalog['planets'] = list(search_terrain(catalog, args.query, args.planet_type, snapshot,
                                                absent_only=args.absent_from_snapshot))
    except (OSError, ValueError, TypeError, KeyError) as error:
        parser.exit(2, f'{error}\n')
    print(json.dumps(catalog, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()

"""Check the published, readable 26926980 stratagem table against the research catalog."""

import argparse
import csv
import hashlib
import io
import json
from pathlib import Path
import struct

from hidden_content_audit import BUILD, SHREDDER, SHREDDER_DESCRIPTION_LOC_IDS


TABLE_SHA256 = 'd5dae760a001ac257c04bdb65d4fd88efa9c0e6767d9e2387b9af642c759c6d6'
GROUP_COUNT = 14
ROW_COUNT = 167
STRATAGEM_GROUP_TYPE = 0x30EB6399
ROW_SIZE = 392
HEADER = struct.Struct('<4s5I')
UPGRADE_GROUP_TYPE = 0x56E1C594
UPGRADE_SHA256_PREFIX = '6632186bd3f34074'
UPGRADE_ROW_OFFSETS = (0, 8, 12, 16, 20, 24, 32, 36, 40, 44, 48, 56)
UPGRADE_ROW = struct.Struct('<QIIIIQIIIII4xQ')


def _read_rows(data, group_count):
    if len(data) < 4 or struct.unpack_from('<I', data)[0] != group_count:
        raise ValueError('unexpected stratagem group count')
    group = 4
    for _ in range(group_count):
        if group + HEADER.size > len(data):
            raise ValueError('truncated stratagem group')
        magic, version, type_id, size, wide, _ = HEADER.unpack_from(data, group)
        if (magic, version, type_id, wide) != (b'LDLD', 1, STRATAGEM_GROUP_TYPE, 1):
            raise ValueError('unexpected stratagem group type')
        base = group + HEADER.size
        stop = base + size
        if size < 16 or stop > len(data):
            raise ValueError('invalid stratagem group size')
        rows_offset, count = struct.unpack_from('<QQ', data, base)
        rows_end = rows_offset + count * ROW_SIZE
        if rows_offset != 16 or count == 0 or rows_end > size:
            raise ValueError('invalid stratagem row descriptor')
        for index in range(count):
            row = base + rows_offset + index * ROW_SIZE
            type_enum, data_id = struct.unpack_from('<II', data, row)
            name_offset, = struct.unpack_from('<Q', data, row + 16)
            if not rows_end <= name_offset < size:
                raise ValueError('invalid stratagem name pointer')
            name_start = base + name_offset
            name_end = data.find(b'\0', name_start, stop)
            if name_end < 0:
                raise ValueError('unterminated stratagem name')
            name = data[name_start:name_end].decode('utf-8')
            loc_ids = struct.unpack_from('<5I', data, row + 24)
            uses, = struct.unpack_from('<i', data, row + 64)
            cooldown, = struct.unpack_from('<f', data, row + 88)
            extra, = struct.unpack_from('<I', data, row + 184)
            hashes = []
            if name.startswith('BOMBER.'):
                ref_offset, ref_count = struct.unpack_from('<QI', data, row + 136)
                if ref_count:
                    if ref_count != 1 or not rows_end <= ref_offset <= size - 8:
                        raise ValueError('unexpected BOMBER entity reference')
                    hashes.append(str(struct.unpack_from('<Q', data, base + ref_offset)[0]))
            yield {
                'typeId': type_enum,
                'dataIdHex': f'0x{data_id:08X}',
                'internalName': name,
                'nameLocIds': list(loc_ids[:2]),
                'descriptionLocId': loc_ids[2],
                'relatedLocIds': list(loc_ids[3:]),
                'uses': uses,
                'cooldown': cooldown,
                'extraStratagemId': extra,
                'entityHashes': hashes,
            }
        group = stop
    if group != len(data):
        raise ValueError('unexpected stratagem trailing data')


def summarize(rows):
    return {
        'rowCount': len(rows),
        'buzzard': sorted((r for r in rows if r['internalName'].startswith('BOMBER.')),
                          key=lambda row: row['typeId']),
        'shredder': {
            'nameLocIds': sorted(SHREDDER),
            'descriptionLocIds': sorted(SHREDDER_DESCRIPTION_LOC_IDS),
            'directMatches': [
                r for r in rows
                if 'shredder' in r['internalName'].casefold() or
                (SHREDDER | SHREDDER_DESCRIPTION_LOC_IDS).intersection(
                    (*r['nameLocIds'], r['descriptionLocId'], *r['relatedLocIds']))
            ],
            'otherNuclearRows': sorted((
                {k: r[k] for k in ('typeId', 'internalName', 'nameLocIds')}
                for r in rows if r['typeId'] in (147, 156)
            ), key=lambda row: row['typeId']),
        },
    }


def compare_progression(rows, catalog):
    """Join data IDs to category-10 items and resolve explicit category-11 parents."""
    if not isinstance(catalog, dict) or not isinstance(catalog.get('items'), list):
        raise ValueError('progression catalog must contain an items array')
    build = catalog.get('build')
    if isinstance(build, str) and build.isascii() and build.isdecimal():
        build = int(build)
    if build is not None and (type(build) is not int or build <= 0):
        raise ValueError('invalid progression catalog build')
    by_item = {}
    licenses = set()
    child_count = 0
    license_count = 0
    for item in catalog['items']:
        if not isinstance(item, dict):
            raise ValueError('progression catalog item must be an object')
        category = item.get('progressionCategory')
        if category not in (10, 11):
            continue
        item_id, mix_id = item.get('itemId'), item.get('mixId')
        if any(type(value) is not int or not 0 < value < 2**32 for value in (item_id, mix_id)):
            raise ValueError('invalid progression item or mix ID')
        if category == 11:
            licenses.add(mix_id)
            license_count += 1
            continue
        parent_id = item.get('parentId')
        if parent_id is not None and (type(parent_id) is not int or not 0 <= parent_id < 2**32):
            raise ValueError('invalid progression parent ID')
        by_item.setdefault(item_id, set()).add((mix_id, parent_id))
        child_count += 1

    matches = []
    for row in sorted(rows, key=lambda row: row['typeId']):
        item_id = int(row['dataIdHex'], 16)
        if item_id in by_item:
            children = by_item[item_id]
            licenses_for_item = sorted((mix, parent) for mix, parent in children if parent in licenses)
            matches.append({
                'typeId': row['typeId'],
                'internalName': row['internalName'],
                'itemId': item_id,
                'mixIds': sorted({mix for mix, _ in children}),
                'licenseLinks': [
                    {'childMixId': mix, 'licenseMixId': parent} for mix, parent in licenses_for_item
                ],
            })
    return {
        'catalogBuild': build,
        'sameBuild': build == BUILD,
        'category10Rows': child_count,
        'category11Rows': license_count,
        'matchedDefinitions': len(matches),
        'matchedDefinitionsWithLicenseLinks': sum(bool(match['licenseLinks']) for match in matches),
        'matches': matches,
    }


def verify_table(data, progression_catalog=None):
    if hashlib.sha256(data).hexdigest() != TABLE_SHA256:
        raise ValueError(f'stratagem table SHA-256 does not match build {BUILD}')
    rows = list(_read_rows(data, GROUP_COUNT))
    if len(rows) != ROW_COUNT or {r['typeId'] for r in rows} != set(range(1, ROW_COUNT + 1)):
        raise ValueError('unexpected or duplicate stratagem type IDs')
    report = {'build': BUILD, 'tableSha256': TABLE_SHA256, **summarize(rows)}
    if progression_catalog is not None:
        report['progressionComparison'] = compare_progression(rows, progression_catalog)
    return report


def reconstruct_upgrade_table(export):
    """Rebuild the one-row 26926980 table from the published hex and name fields."""
    rows = list(csv.DictReader(io.StringIO(export)))
    if len(rows) != 1 or rows[0].get('row') != '0':
        raise ValueError('expected one stratagem upgrade row')
    row = rows[0]
    try:
        fields = [int(row[f'+{offset}'].partition(' / ')[0], 16)
                  for offset in UPGRADE_ROW_OFFSETS]
        name = row['name'].encode('ascii')
        encoded = UPGRADE_ROW.pack(*fields)
    except (AttributeError, KeyError, ValueError, struct.error) as error:
        raise ValueError('invalid stratagem upgrade CSV') from error
    if not name or b'\0' in name or fields[0] != 16 + UPGRADE_ROW.size:
        raise ValueError('invalid stratagem upgrade name pointer')
    payload = struct.pack('<QQ', 16, 1) + encoded + name + b'\0'
    header = HEADER.pack(b'LDLD', 1, UPGRADE_GROUP_TYPE, len(payload), 1, 0)
    data = struct.pack('<I', 1) + header + payload
    if len(data) != 133 or not hashlib.sha256(data).hexdigest().startswith(UPGRADE_SHA256_PREFIX):
        raise ValueError(f'stratagem upgrade table fingerprint does not match build {BUILD}')
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('table', type=Path)
    parser.add_argument('--progression-catalog', type=Path,
                        help='optional local item-catalog.json with build metadata')
    parser.add_argument('--upgrade-csv', type=Path,
                        help='optional whole-table stratagem_upgrade_settings.csv export')
    parser.add_argument('--upgrade-out', type=Path,
                        help='optional output path for the reconstructed upgrade table')
    args = parser.parse_args()
    if args.upgrade_out and not args.upgrade_csv:
        parser.error('--upgrade-out requires --upgrade-csv')
    try:
        catalog = (json.loads(args.progression_catalog.read_text(encoding='utf-8-sig'))
                   if args.progression_catalog else None)
        if args.progression_catalog and catalog is None:
            raise ValueError('progression catalog must contain an items array')
        report = verify_table(args.table.read_bytes(), catalog)
        if args.upgrade_csv:
            upgrade = reconstruct_upgrade_table(args.upgrade_csv.read_text(encoding='utf-8-sig'))
            report['upgradeTable'] = {
                'bytes': len(upgrade),
                'sha256': hashlib.sha256(upgrade).hexdigest(),
                'rowCount': 1,
            }
            if args.upgrade_out:
                args.upgrade_out.write_bytes(upgrade)
    except (OSError, ValueError) as error:
        parser.exit(2, f'{error}\n')
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()

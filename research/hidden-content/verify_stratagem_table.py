"""Check the published, readable 26926980 stratagem table against the research catalog."""

import argparse
import hashlib
import json
from pathlib import Path
import struct

from hidden_content_audit import BUILD, SHREDDER


TABLE_SHA256 = 'd5dae760a001ac257c04bdb65d4fd88efa9c0e6767d9e2387b9af642c759c6d6'
GROUP_COUNT = 14
ROW_COUNT = 167
STRATAGEM_GROUP_TYPE = 0x30EB6399
ROW_SIZE = 392
HEADER = struct.Struct('<4s5I')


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
                    if ref_count != 1 or not rows_end <= ref_offset <= size - 16:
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
            'directMatches': [
                r for r in rows
                if 'shredder' in r['internalName'].casefold() or
                SHREDDER.intersection((*r['nameLocIds'], r['descriptionLocId'], *r['relatedLocIds']))
            ],
            'otherNuclearRows': sorted((
                {k: r[k] for k in ('typeId', 'internalName', 'nameLocIds')}
                for r in rows if r['typeId'] in (147, 156)
            ), key=lambda row: row['typeId']),
        },
    }


def verify_table(data):
    if hashlib.sha256(data).hexdigest() != TABLE_SHA256:
        raise ValueError(f'stratagem table SHA-256 does not match build {BUILD}')
    rows = list(_read_rows(data, GROUP_COUNT))
    if len(rows) != ROW_COUNT or {r['typeId'] for r in rows} != set(range(1, ROW_COUNT + 1)):
        raise ValueError('unexpected or duplicate stratagem type IDs')
    return {'build': BUILD, 'tableSha256': TABLE_SHA256, **summarize(rows)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('table', type=Path)
    args = parser.parse_args()
    try:
        report = verify_table(args.table.read_bytes())
    except (OSError, ValueError) as error:
        parser.exit(2, f'{error}\n')
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()

"""Count named damage zones in a readable FileDiver 26926980 table.

Input is an existing FileDiver datalibrary directory. No running client or
Steam files are touched. The binary layout and ZoneName rule are those of
datalibrary/{datalib.go,entity_component_settings.go,health_component.go}
at the revision below. Table files are not redistributed with the report.
"""
import argparse
import hashlib
import json
from pathlib import Path
import struct

REVISION = '44ff783c26b70453b592949a099eedd9f7739699'
ENTITIES = 'a668370512f18561f2dd20dc2d50f4b0d37972251f64a836b73f1b147d03fa97'
TYPELIB = '51c570d312af23ac3967b65d4d870e717b323bef876cbdbaeed2d437e6b807e2'


def sha(blob):
    return hashlib.sha256(blob).hexdigest()


def require(condition, why):
    if not condition:
        raise ValueError(why)


def damage_layout(lib):
    magic, version, nt, ne, nm, *_ = struct.unpack_from('<4s8I', lib)
    require(magic == b'LTLD' and version == 4, 'Unexpected FileDiver type library')
    table = 36 + 4 * (nt + ne)
    members = table + 36 * nt + 32 * ne
    require(members + 72 * nm <= len(lib), 'Incomplete table descriptors')
    descs = {struct.unpack_from('<I', lib, 36 + 4 * i)[0]:
             struct.unpack_from('<9I', lib, table + 36 * i) for i in range(nt)}

    def desc(key):
        header = descs[key]
        # Raw member columns 3, 4, 6 and 10 hold array flags, TypeID,
        # 64-bit size and 64-bit offset respectively.
        rows = [struct.unpack_from('<18I', lib, members + 72 * i)
                for i in range(header[7], header[7] + header[6])]
        return header[3], rows

    block_size, (lookup, data) = desc(0xB3915DE3)
    stride, fields = desc(data[4])
    zones, = [r for r in fields if r[4] == 0xD19131CF]
    zone_size, (info, _) = desc(zones[4])
    info_size, fields = desc(info[4])
    name_offset = info[10] + fields[2][10]
    capacity = zones[3] >> 16
    require(lookup[4] == 0xFCDFC705 and lookup[6] == data[10] and
            lookup[6] == 16 * (lookup[3] >> 16), 'Component index format changed')
    require(data[10] + data[6] == block_size and data[6] == stride * (data[3] >> 16),
            'Component size mismatch')
    require(zones[6] == zone_size * capacity and info_size == info[6] and
            fields[2][6] == 4 and name_offset + 4 <= info_size, 'Zone layout mismatch')
    return dict(blockBytes=block_size, dataOffset=data[10], rowBytes=stride,
                zoneOffset=zones[10], zoneBytes=zone_size, capacity=capacity,
                zoneNameOffset=name_offset)


def scan_row(row, layout):
    require(len(row) == layout['rowBytes'], 'Truncated health component')
    offset, step = layout['zoneOffset'], layout['zoneBytes']
    region = row[offset:offset + step * layout['capacity']]
    require(len(region) == step * layout['capacity'], 'Truncated zone array')
    populated = []
    for slot in range(layout['capacity']):
        key, = struct.unpack_from('<I', region, slot * step + layout['zoneNameOffset'])
        # Same predicate as FileDiver HealthComponent.ToSimple.
        if key:
            populated.append(dict(slot=slot, nameHash=f'{key:08X}'))
    return dict(named=len(populated), empty=layout['capacity'] - len(populated),
                slots=populated, arraySha256=sha(region))


def audit(folder):
    lib = (folder / 'dl_library.dl_typelib').read_bytes()
    entities = (folder / 'generated_entities.dl_bin').read_bytes()
    require(sha(lib) == TYPELIB and sha(entities) == ENTITIES, 'Use the matching readable table pair')
    layout = damage_layout(lib)
    tag = struct.pack('<I', 0xB3915DE3)
    pos = entities.index(tag + b'LDLD' + struct.pack('<I', 1) + tag)
    size = struct.unpack_from('<I', entities, pos + 16)[0]
    data = entities[pos + 28:pos + 28 + size]
    require(size == layout['blockBytes'] == len(data), 'Bad component payload')
    keys = [(k, i) for k, i in struct.iter_unpack('<QI4x', data[:layout['dataOffset']]) if k]
    index = dict(keys)
    require(len(index) == len(keys), 'Ambiguous component key')
    catalog = Path(__file__).resolve().parents[1] / 'ui/assets/armory_catalog.json'
    records = json.loads(catalog.read_bytes())['hiddenStratagems']
    results = []
    for r in records:
        if r['stratagemTypeId'] not in (20, 46, 79, 109, 115, 125, 140, 156):
            continue
        resource, = r['entityHashes']
        key = int(resource)
        i = index[key]
        start = layout['dataOffset'] + layout['rowBytes'] * i
        row = data[start:start + layout['rowBytes']]
        results.append(dict(typeId=r['stratagemTypeId'], entity=f'{key:016X}', row=i,
                            bytePosition=pos + 28 + start, **scan_row(row, layout)))
    require(len({r['entity'] for r in results}) == 8, 'Expected eight distinct Buzzard attacks')
    return dict(build=26926980, sourceRevision=REVISION, entitiesSha256=ENTITIES,
                typeLibSha256=TYPELIB, layout=layout, entities=results,
                totalSlots=len(results) * layout['capacity'], named=sum(r['named'] for r in results),
                empty=sum(r['empty'] for r in results),
                distinctNames=len({z['nameHash'] for r in results for z in r['slots']}),
                distinctArrays=len({r['arraySha256'] for r in results}), runtimeActivation=None)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('datalibrary', type=Path)
    print(json.dumps(audit(parser.parse_args().datalibrary), indent=2))

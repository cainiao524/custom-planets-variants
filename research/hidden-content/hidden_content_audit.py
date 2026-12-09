"""CPV build 26926980: read-only data audit. No network or game file writes."""
import argparse
import csv
import io
import json
from pathlib import Path
from zipfile import ZipFile

BUILD = 26926980
SHREDDER = {1559561860, 3081508762}
SHREDDER_DESCRIPTION_LOC_IDS = {2659811575}
NAMES = {1395237670: 'Buzzard Napalm Barrage', 3252041496: 'Buzzard 200kg Bombing Run',
         3480287648: 'Buzzard Heavy Strafing Run', 3454572581: 'Buzzard Pursuit Missile Strike',
         3734166189: 'Buzzard Rearm', 228043880: 'Buzzard Mini-Nuke Strike'}

def audit(stratagem_zip, entity_csv):
    with ZipFile(stratagem_zip) as z:
        rows = list(csv.DictReader(io.StringIO(z.read('SavedStratagem.csv').decode('utf-8-sig'))))
    with open(entity_csv, encoding='utf-8-sig', newline='') as f:
        entities = list(csv.DictReader(f))
    ids = [int(r['StratagemTypeID']) for r in rows]
    if len(ids) != len(set(ids)):
        raise ValueError('duplicate stratagem type IDs')
    result = []
    for r in rows:
        if not r['Name'].startswith('[dev] BOMBER.'):
            continue
        tid, loc, extra = (int(r[k]) for k in ('StratagemTypeID', 'DisplayNameLocid', 'ExtraStratagemID'))
        matched = [e for e in entities if e['战备ID'] == str(tid) and e['战备内部名/标签'] == r['Name']]
        hashes = sorted({str(int(e['实体哈希'])) for e in matched})
        if any(not 0 < int(h) < 2**64 for h in hashes):
            raise ValueError('invalid entity hash')
        result.append(dict(typeId=tid, internalName=r['Name'], displayNameLocId=loc,
                           englishName=NAMES.get(loc), extraStratagemId=extra, entityHashes=hashes,
                           licenseMixId=None, status='unverified_runtime'))
    if len(result) != 9 or len([r for r in result if r['entityHashes']]) != 8:
        raise ValueError('unexpected BOMBER coverage; verify input build')
    rearm = next((r for r in result if r['internalName'].endswith('REARM')), None)
    if not rearm or rearm['extraStratagemId'] != 0 or any(r['extraStratagemId'] != rearm['typeId'] for r in result if r is not rearm):
        raise ValueError('unexpected rearm links')
    return dict(build=BUILD, buzzard=sorted(result, key=lambda r:r['typeId']),
                shredder=dict(nameLocIds=sorted(SHREDDER), directMatches=[int(r['StratagemTypeID']) for r in rows if int(r['DisplayNameLocid']) in SHREDDER], licenseMixId=None),
                terrain=dict(coniferous=dict(planetType=15, settingsHash=None, status='requires_current_build_table')))

def terrain_preview(warinfo, catalog, target_index, source_key):
    """Return a diagnostic preview only; never change input or transmit a response."""
    if catalog.get('build') != BUILD:
        raise ValueError('catalog build mismatch')
    rows = catalog.get('planets', [])
    matches = [r for r in rows if r.get('key') == source_key]
    targets = [r for r in warinfo.get('planetInfos', []) if r.get('index') == target_index]
    if len(matches) != 1 or len(targets) != 1:
        raise ValueError('source or target missing/ambiguous')
    source, target = matches[0], targets[0]
    old, new = target.get('settingsHash'), source.get('settingsHash')
    if any(type(v) is not int or not 0 < v < 2**32 for v in (old, new)):
        raise ValueError('unverified or invalid settingsHash')
    return dict(targetIndex=target_index, originalSettingsHash=old, candidateSettingsHash=new,
                sourceKey=source_key, status='offline_preview_only', warnings=['name, weather and terrain may change together'])

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('stratagem_zip', type=Path)
    p.add_argument('entity_csv', type=Path)
    args = p.parse_args()
    print(json.dumps(audit(args.stratagem_zip, args.entity_csv), ensure_ascii=False, indent=2))

if __name__ == '__main__':
    main()

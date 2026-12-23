"""Reproduce protocol tests in a disposable HellForge session. Never starts a game.

Pass the installed LocalBackend and catalogue paths plus saved public JSON.
No user profile, service, system proxy or certificate is changed. The optional
current items fixture is a development override, not native game evidence.
"""
import argparse
import copy
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import urllib.request
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tests'))
from test_war_status_addon import addon, flow

GWE = '/WarSeason/GalacticWarEffects'
STATUS = '/WarSeason/801/Status'
INFO = '/WarSeason/801/warinfo'
INVENTORY = '/Progression/inventory'
ITEMS = '/Progression/items'
BUZZARDS = [20, 46, 79, 109, 115, 125, 140, 156]
CASES = [
    (3, 4119049995, 1982351727, 3977158988),
    (151, 1063322614, 2928105092, 2273387135),
    (46, 843717858, 1402882285, 2148988016),
    (156, 2428534546, 2257364273, 3713958336),
]


def write(file, obj):
    file.write_text(json.dumps(obj, ensure_ascii=False), encoding='utf8')


def ids(doc, pid=100):
    return [r['galacticEffectId'] for r in doc['planetActiveEffects'] if r['index'] == pid]


def sha(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


class Session:
    def __init__(self, folder):
        folder.mkdir()
        self.root = folder
        self.hook = addon.WarStatusAddon()
        self.hook.plan_path = folder / 'plan.json'
        self.hook.health_path = str(folder / 'health.json')
        self.hook.terrain_hashes = {2994862260}
        self.plan()

    def plan(self, effects=(), preregister=False):
        write(self.hook.plan_path, {'schema': 2, 'galaxy': {}, 'preRegister': preregister,
              'targets': [{'planet': 100, 'effects': list(effects), 'effect_mode': 'append'}]})

    def send(self, path, source):
        f = flow('/api' + path, source)
        self.hook.process_response(f)
        return json.loads(f.response.content)


def inventory_matrix(session, items, inventory):
    saved = session.root / 'inventory-preview.json'
    rows = []
    for tid, item, child, permit in CASES:
        known = any(r.get('progressionCategory') == 10 and r['itemId'] == item
                    and r['mixId'] == child and r.get('parentId') == permit for r in items)
        known = known and any(r.get('progressionCategory') == 11 and r['mixId'] == permit for r in items)
        for label, selection in [('baseline', []), ('license', [permit]), ('child', [child]),
                                 ('pair', [permit, child])]:
            write(saved, {'enabled': True, 'items': [
                {'mixId': mix, 'amount': 1, 'isDiscovered': False} for mix in selection],
                'customization': []})
            actual = session.send(INVENTORY, inventory)
            received = [x['mixId'] for x in actual['items'] if x['mixId'] in (permit, child)]
            assert received == selection, (label, tid, received)
            rows.append({'typeId': tid, 'nativePairInInput': known, 'case': label,
                         'responseMixIds': received, 'armoryCard': None, 'loadout': None})
        saved.unlink()
        assert session.send(INVENTORY, inventory) == inventory
    return rows


def terrain_matrix(s, info):
    native = next(x['settingsHash'] for x in info['planetInfos'] if x['index'] == 100)
    assert native == 3515299681
    changed = copy.deepcopy(info)
    next(x for x in changed['planetInfos'] if x['index'] == 100)['settingsHash'] = 2994862260
    report = []
    for build in (26926980, 27243501):
        plan = {'warId': 801, 'layoutVersion': info['layoutVersion'], 'build': build,
                'changes': [{'targetIndex': 100, 'expectedSettingsHash': native,
                             'sourceSettingsHash': 2994862260}]}
        path = s.root / 'terrain-plan.json'
        write(path, plan)
        assert s.send(INFO, info) == changed
        write(path, {**plan, 'layoutVersion': info['layoutVersion'] - 1})
        assert s.send(INFO, info) == info
        write(path, None)
        assert s.send(INFO, info) == info
        report.append({'planBuild': build, 'fixtureLayout': info['layoutVersion'],
                       'settingsHash': [native, 2994862260, native], 'onlyOneField': True,
                       'staleRejected': True, 'clientBuild': None, 'visual': None})
    return report


def trials(folder, items, effects, status):
    results = []
    for i, types in enumerate([[t] for t in BUZZARDS + [155]] + [BUZZARDS, BUZZARDS + [155]]):
        session = Session(folder / f'trial-{i}')
        trial = session.root / 'buzzard-trial.json'
        write(trial, {'enabled': True, 'planet': 100, 'types': types})
        registered = session.send(addon.ITEM_CATALOG.removeprefix('/api'), items)
        defs = session.send(GWE, effects)
        changed = session.send(STATUS, status)
        before = ids(status)
        adds = [e for e in ids(changed) if e not in before]
        mixes = [next(r for r in defs if r['id'] == e)['values'][0] for e in adds]
        assert len(set(mixes)) == len(types), (types, adds, session.hook.buzzard.report)
        for t in types:
            stable, mix = addon.TRIAL_TABLE[t][:2]
            assert mix in mixes and any(r['itemId'] == stable and r['mixId'] == mix for r in registered)
        trial.unlink()
        assert session.send(STATUS, status) == status
        results.append({'types': types, 'grants': adds, 'mixIds': mixes, 'recovered': True,
                        'calls': None, 'cooldown': None, 'automaticRearm': None})
    return results


def exercise(get, script, folder, args):
    info, status, effects, items, inv = (get(p) for p in (INFO, STATUS, GWE, ITEMS, INVENTORY))
    latest = json.loads(args.effects.read_bytes())
    assert not inv['items'], 'Expected a clean temporary profile'
    sess = Session(folder / 'session')
    sess.send(ITEMS, items)
    sess.send(GWE, effects)
    report = {'mode': 'HTTP fixtures plus local CPV response hook, no client',
              'fixture': 'public items override' if args.items else 'installed HellForge catalogue',
              'backendSha256': sha(args.backend), 'itemsCount': len(items),
              'itemsSha256': sha(args.items) if args.items else None,
              'warId': info['warId'], 'fixtureLayout': info['layoutVersion'],
              'baseEffectsCount': len(effects), 'publicEffectsSha256': sha(args.effects)}
    report['inventory'] = inventory_matrix(sess, items, inv)
    report['terrain'] = terrain_matrix(sess, info)
    if args.info:
        report['terrain'] += terrain_matrix(sess, json.loads(args.info.read_bytes()))
    template = next(r for r in latest if r['id'] == 1439)
    hidden = dict(template, id=90001)
    abnormal = dict(template, id=90002, nameHash=4294967295, descriptionGamePlayLongHash=4294967295,
                    descriptionGamePlayShortHash=4294967295, gameplayEffectId32=4294967295)
    alt_type = dict(template, id=90003, effectType=40)
    known = next(r['id'] for r in effects if r['id'] not in ids(status) and r['effectType'] != 32)
    invalid = 999999
    candidates = [known, 90001, 90002, 90003, invalid]
    assert not (set(candidates[1:]) & {r['id'] for r in effects})
    checks = []
    for rows in ([], [hidden], [abnormal], [alt_type]):
        effect = rows[0]['id'] if rows else invalid
        write(script, {'effects': rows, 'status': {
            'planetActiveEffects': [{'index': 100, 'galacticEffectId': effect}]}})
        definitions = get(GWE)
        served = get(STATUS)
        assert effect in ids(served)
        assert all(row in definitions for row in rows)
        sess.plan(candidates)
        assert sess.send(GWE, definitions) == definitions
        posted = sess.send(STATUS, status)
        changed = [e for e in ids(posted) if e not in ids(status)]
        assert set(changed) == {known, *[r['id'] for r in rows]}, (candidates, changed)
        checks.append({'scriptId': effect, 'hasDefinition': bool(rows), 'inHellForgeStatus': True,
                       'appliedFromCleanStatus': changed, 'display': None, 'gameplay': None})
        time.sleep(0.04)
    report['effects'] = checks
    write(script, {})
    sess.plan()
    assert get(GWE) == effects
    assert get(STATUS)['planetActiveEffects'] == status['planetActiveEffects']
    assert sess.send(STATUS, status) == status
    assert get(INVENTORY) == inv
    report['restored'] = True
    report['baseType32'] = sum(r['effectType'] == 32 for r in effects)
    if not report['baseType32']:
        probe = Session(folder / 'no-template')
        write(probe.root / 'buzzard-trial.json', {'enabled': True, 'planet': 100, 'types': [156]})
        probe.send(ITEMS, items)
        probe.send(GWE, effects)
        assert probe.send(STATUS, status) == status
        report['withoutTemplate'] = probe.hook.buzzard.report['effects']
    grants = [r for r in latest if r['effectType'] == 32 and r['id'] not in {e['id'] for e in effects}]
    write(script, {'effects': grants})
    injected = get(GWE)
    assert set(r['id'] for r in grants) <= {r['id'] for r in injected}
    report['addedType32Templates'] = len(grants)
    report['trials'] = trials(folder, items, injected, status)
    write(script, {})
    assert get(GWE) == effects and get(INVENTORY) == inv
    assert get(STATUS)['planetActiveEffects'] == status['planetActiveEffects']
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('backend', 'catalogue', 'effects', 'items', 'info'):
        parser.add_argument('--' + name, type=Path, required=name not in ('items', 'info'))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='cpv-qa-') as tmp:
        folder = Path(tmp)
        proof = folder / 'proof'
        script = folder / 'war-script.json'
        write(script, {})
        cmd = [args.backend.resolve(), '--catalogue', args.catalogue.resolve(),
               '--evidence', proof, '--mode', 'local-session', '--port', '0',
               '--lifetime-seconds', '30', '--startup-fixtures', 'true',
               '--profile-dir', folder / 'profile', '--war-script', script]
        if args.items:
            catalog = folder / 'items.json'
            write(catalog, {'items': json.loads(args.items.read_bytes())})
            cmd.extend(['--item-catalog', catalog])
        with (folder / 'local.log').open('wb') as out:
            proc = subprocess.Popen(cmd, cwd=folder, stdout=out, stderr=out,
                                    creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0))
            try:
                for _ in range(120):
                    if (proof / 'ready.json').is_file():
                        break
                    if proc.poll() is not None:
                        raise RuntimeError('Isolated backend stopped before ready')
                    time.sleep(0.1)
                base = json.loads((proof / 'ready.json').read_bytes())['urls'][0].rstrip('/')
                address = urlsplit(base)
                assert address.scheme == 'http' and address.hostname == '127.0.0.1'
                class LocalOnly(urllib.request.HTTPRedirectHandler):
                    def redirect_request(self, *args):
                        return None
                opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), LocalOnly())
                def get(path):
                    with opener.open(base + path, timeout=4) as response:
                        return json.loads(response.read())
                report = exercise(get, script, folder, args)
                print(json.dumps(report, indent=2))
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    proc.wait(timeout=10)


if __name__ == '__main__':
    main()

"""Read-only reconciliation. Only numeric public catalogue fields enter the report."""
import argparse
from collections import Counter, defaultdict
from pathlib import Path
import json

ROOT = Path(__file__).resolve().parents[1]
PROBES = [3713958336, 2148988016, 1402882285, 2257364273]
UNKNOWN = [4009655719, 929878807, 341431138, 2341239029, 3838322268, 2194525688]


def read(name):
    return json.loads((ROOT / name).read_bytes())


def compact(rows, date, fingerprint):
    """Keep the category 10/11 projection, count and cross-category probe matches."""
    clean = []
    hits = defaultdict(list)
    for cat, item, mix, parent in rows:
        if type(cat) is not int or any(type(n) is not int or not 0 <= n <= 0xffffffff
                                       for n in [item, mix] + ([] if parent is None else [parent])):
            raise ValueError("Invalid item catalogue field")
        row = [cat, item, mix, parent]
        for field, value in zip(("itemId", "mixId", "parentId"), row[1:]):
            if value in PROBES:
                hits[str(value)].append([field, *row])
        if cat in (10, 11):
            clean.append(row)
    return dict(date=date, build=None, source=fingerprint, total=len(rows),
                probes=dict(hits), rows=sorted(clean, key=lambda r: r[2]))


def analyze(snapshot):
    permits = [m for c, _, m, _ in snapshot["rows"] if c == 11]
    children = [(i, m, p) for c, i, m, p in snapshot["rows"] if c == 10]
    parents = Counter(permits)
    mixes = Counter(m for _, m, _ in children)
    linked = [r for r in children if parents[r[2]] == 1 and mixes[r[1]] == 1]
    def repeated(values):
        return sorted(n for n, count in Counter(values).items() if count > 1)
    return {**{k: v for k, v in snapshot.items() if k != "rows"},
            "cat10": len(children), "cat11": len(permits), "pairs": sorted(linked),
            "unresolved": [v for v in children if v not in linked],
            "unusedPermits": sorted(set(permits) - {p for _, _, p in linked}),
            "duplicates": {"permit": repeated(permits), "childMix": repeated(mixes.elements()),
                           "stable": repeated(i for i, _, _ in children),
                           "parent": repeated(p for _, _, p in children if p)}}


def compare(before, after):
    old, new = set(map(tuple, before["pairs"])), set(map(tuple, after["pairs"]))
    removed, added = old - new, new - old
    rebound = [{"old": a, "new": b} for a in sorted(removed) for b in sorted(added)
               if a[0] == b[0] or a[1] == b[1] or a[2] == b[2]]
    return dict(before=before["date"], after=after["date"], added=sorted(added),
                removed=sorted(removed), rebound=rebound)


def report(data, trials, reference):
    versions = [analyze(s) for s in data["snapshots"]]
    entries = {x["itemId"]: x for x in trials}
    if len(entries) != len(trials):
        raise ValueError("Ambiguous stable ID")
    base = {(i, m) for c, i, m, _ in data["snapshots"][0]["rows"] if c == 10}
    matches = [e for e, i, m in data["trialChecks"] if (i, m) in base]
    names = defaultdict(list)
    for x in reference["live"]:
        names[x["name"]].append(x["id"])
    for v in versions:
        v["unmatched"] = [p for p in v["pairs"] if p[0] not in entries]
        v["bound"] = len(v["pairs"]) - len(v["unmatched"])
    ids = {r[0] for r in versions[-1]["pairs"]}
    return dict(columns=["stableItemId", "childMixId", "licenseMixId"],
                snapshots=versions, differences=[compare(a, b) for a, b in zip(versions, versions[1:])],
                checkedTrials=matches,
                failedTrials=[row for row in data["trialChecks"] if tuple(row[1:]) not in base],
                trialEvidence=[{"effectId": e, "itemId": i, "childMixId": m,
                                "matches": (i,m) in base} for e,i,m in data["trialChecks"]],
                legacyUnknown=[
                    dict(itemId=i, typeId=entries.get(i, {}).get("stratagemTypeId"),
                         pairs=[p for p in versions[-1]["pairs"] if p[0] == i]) for i in UNKNOWN],
                sameName={k: v for k, v in names.items() if len(v) > 1},
                loadoutExceptions=[dict(itemId=r["id"], name=r["name"], historicalEligible=r["loadoutEligible"],
                                        currentParent=r["id"] in ids, source=group)
                                   for group in ("live", "unreleased") for r in reference[group]
                                   if r["loadoutEligible"] != (r["id"] in ids)],
                examples=[dict(itemId=i, typeId=entries[i]["stratagemTypeId"],
                               pair=next((p for p in versions[-1]["pairs"] if p[0] == i),None),
                               effects=entries[i]["effectIds"]) for i in [4119049995, 1063322614]])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--items", type=Path, help="Optional local Progression/items response")
    parser.add_argument("--date", default="local")
    args = parser.parse_args()
    data = read("assets/registration_history.json")
    if args.items:
        import hashlib
        raw = args.items.read_bytes()
        obj = json.loads(raw)
        rows = obj if isinstance(obj, list) else obj["items"]
        data["snapshots"].append(compact([[r["progressionCategory"], r["itemId"], r["mixId"],
                                           r.get("parentId")] for r in rows], args.date,
                                         hashlib.sha256(raw).hexdigest()))
    print(json.dumps(report(data, read("assets/stratagem_trials.json")["entries"],
                            read("ui/assets/armory_catalog.json")["stratagemReference"]),
                     ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

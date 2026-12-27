"""Refresh packaged CPV region names, WarInfo defaults and proxy IDs offline.

Inputs: helldivers-2/json planets/planetRegion.json and unmodified WarSeason
WarInfo JSON. Optional --server points to an hf-war-server source checkout.
Never uses a custom server snapshot as the official deployment list.
"""
import argparse
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
KEYS = ("regionSize", "maxHealth", "flags", "damageMultiplier")
EXTRA = ("regionType", "region_type", "name")
SLOT = ("planetIndex", "regionIndex", "settingsHash", *KEYS)


def read(path):
    return json.loads(path.read_bytes())


def sync(metadata, info, server=None):
    atlas_file = ROOT / "assets/atlas.json"
    proxy_file = ROOT / "proxy/war_status_addon.py"
    atlas = read(atlas_file)
    layout = info["layoutVersion"]
    if info["warId"] != atlas["warId"] or layout < atlas.get("regionLayout", atlas["layoutVersion"]):
        raise ValueError("War or layout is older than the packaged reference")
    names = atlas["regions"]
    for key, record in sorted(metadata.items()):
        kind, label = record["region_type"], record["name"].strip()
        if not isinstance(kind, str) or not kind.strip() or not label or not 0 < int(key) <= 0xFFFFFFFF:
            raise ValueError(f"Invalid region {key}")
        old = names.get(key)
        zh = old[0] if old and old[0] != old[1] else label
        names[key] = [zh, label, kind]

    slots = sorted(info["planetRegions"], key=lambda r: (r["planetIndex"], r["regionIndex"]))
    if not slots or {str(p["index"]) for p in info["planetInfos"]} != set(atlas["worlds"]):
        raise ValueError("Check the planet index before rebuilding the region catalogue")
    for world in atlas["worlds"].values():
        world["regions"] = []
    for row in slots:
        planet = str(row["planetIndex"])
        regions = atlas["worlds"][planet]["regions"]
        key = str(row["settingsHash"])
        if (set(row).difference(SLOT, EXTRA)
                or any(type(row[k]) not in (str, int) or not 0 < len(str(row[k]).strip()) <= 160
                       for k in EXTRA if k in row)
                or any(type(row.get(k)) is not int for k in SLOT if k != "damageMultiplier")
                or type(row.get("damageMultiplier")) not in (int, float)
                or row["regionIndex"] != len(regions) or not 0 < int(key) <= 0xFFFFFFFF
                or row["regionSize"] not in range(4) or not 1 < row["maxHealth"] <= 2147483647
                or not 0 <= row["flags"] <= 255 or not 0 < row["damageMultiplier"] <= 100):
            raise ValueError(f"Invalid region at {planet}/{row['regionIndex']}")
        label = str(row.get("name", f"#{key}"))
        entry = names.setdefault(key, [label, label, "Unknown"])
        if entry[1] == f"#{key}" and "name" in row:
            entry[:2] = [label, label]
        entry[2] = str(row.get("regionType", row.get("region_type", entry[2])))
        regions.append({k: row[k] for k in ("settingsHash", *KEYS)})
        # Keep formerly observed defaults. Some hashes have distinct per-slot sizes.
        atlas["templates"][key] = [row[k] for k in KEYS]
    atlas["regionLayout"] = layout
    active = {r["settingsHash"] for r in slots}
    if set(map(int, atlas["templates"])) != active:
        atlas["deployedRegions"] = sorted(active)
    else:
        atlas.pop("deployedRegions", None)
    proxy = proxy_file.read_bytes()
    ids = ", ".join(sorted(names, key=int)).encode()
    proxy, n = re.subn(rb"(?m)^REGION_HASHES = [^{\r\n]*\{[^}\r\n]*\}", b"REGION_HASHES = {" + ids + b"}", proxy)
    if n != 1:
        raise ValueError("Proxy region registry not found")

    if server:
        path = server / "data/planet-region-names.json"
        data = read(path)
        data["comment"] = "Names and kinds from helldivers-2/json planets/planetRegion.json. Deployment and per-slot values from official WarInfo."
        data["regionLayout"] = layout
        data["warId"] = info["warId"]
        data["officialRegions"] = [{k: r[k] for k in (*SLOT, *EXTRA) if k in r} for r in slots]
        for key, (_, label, kind) in names.items():
            if kind != "Unknown":
                data["names"].setdefault(key, {}).update(en=label, kind=kind)
        path.write_bytes((json.dumps(data, ensure_ascii=False, indent=2) + "\n").encode())
    atlas_file.write_bytes((json.dumps(atlas, ensure_ascii=False, separators=(",", ":")) + "\n").encode())
    proxy_file.write_bytes(proxy)
    print(f"Layout {layout}, {len(slots)} slots, {len(set(r['settingsHash'] for r in slots))} deployed hashes, {len(names)} total")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--metadata", required=True, type=Path)
    parser.add_argument("--war-info", required=True, type=Path)
    parser.add_argument("--server", type=Path)
    args = parser.parse_args()
    sync(read(args.metadata), read(args.war_info), args.server)

#!/usr/bin/env python3
"""Rebuilds Vitrolite/Resources/stops.json, the bus and streetcar stops, from the City's official TTC timetable.

    Tools/stops.py FILE.zip   the "merged GTFS" zip linked in docs/FEEDS.md
Each row is [old ID, pole number, name, latitude, longitude], then the new ID where it is not the pole number.
In timetables from 3 January 2027 the two are the same for all but a few stops. Old IDs are kept from the last file, and
empty for stops that had none there.
Stops with an error, and writes nothing, if the data looks wrong.
"""
import csv, io, json, math, pathlib, sys, zipfile

RESOURCES = pathlib.Path(__file__).resolve().parent.parent / "Vitrolite/Resources"


def metres(a, b):
    return math.hypot((a[0] - b[0]) * 111195, (a[1] - b[1]) * 111195 * math.cos(math.radians(a[0])))


def rebuild(stops, before, platforms):
    """`stops` are rows of stops.txt, `before` the rows of the current stops.json, `platforms` the subway and LRT ones."""
    known = {row[1]: row for row in before}
    rows, odd, moved = [], [], []
    for s in stops:
        if s["stop_id"] in platforms or (s.get("location_type") or "0") != "0" or not s["stop_lat"].strip() or not s["stop_lon"].strip():
            continue
        place, old = (float(s["stop_lat"]), float(s["stop_lon"])), known.get(s["stop_code"])
        # A number given to another corner is another stop, so its old ID would bring the wrong times.
        if old and metres(place, old[3:5]) > 200:
            moved.append((old, s["stop_name"], place))
            old = None
        rows.append([old[0] if old else "", s["stop_code"], s["stop_name"].strip(), round(place[0], 6), round(place[1], 6)])
        if s["stop_id"] != s["stop_code"]:
            rows[-1].append(s["stop_id"])
            odd.append(s["stop_id"])
    codes = {r[1] for r in rows}
    gone = [r for r in before if r[1] not in codes]
    print(f"stops {len(rows)} | without an old ID {sum(not r[0] for r in rows)} | gone {len(gone)} | ID is not the pole number {len(odd)}")
    print("moved over 200 m:", moved)
    if len(odd) > len(rows) * 0.01 or len(codes) != len(rows) or len(gone) > len(before) * 0.1:
        sys.exit("This does not look like the same list of stops.")
    ids = [r[5] if len(r) > 5 else r[1] for r in rows]
    if len(set(ids)) != len(ids):
        sys.exit("Two stops share an ID.")
    return sorted(rows, key=lambda r: int(r[1]))


if __name__ == "__main__":
    out = RESOURCES / "stops.json"
    patterns = json.loads((RESOURCES / "network.json").read_text())["patterns"].values()
    with zipfile.ZipFile(sys.argv[1]).open("stops.txt") as f:
        stops = list(csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")))
    rows = rebuild(stops, json.loads(out.read_text()), {p for v in patterns for p in v["stops"]})
    out.write_text("[\n" + ",\n".join(json.dumps(r, separators=(",", ":"), ensure_ascii=False) for r in rows) + "\n]\n")
    print("wrote", out.stat().st_size, "bytes")

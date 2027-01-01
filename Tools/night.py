#!/usr/bin/env python3
"""Rebuilds Vitrolite/Resources/night.json, the stops of each Blue Night route, from the City's official TTC timetable.

    Tools/night.py            download the newest timetable, then rebuild
    Tools/night.py FILE.zip   rebuild from a copy already here
Each row is [route, direction, [pole numbers where it can be boarded]]. Stops with an error, and writes nothing, if the data
looks wrong.
"""
import csv, io, json, sys, zipfile
from collections import defaultdict
from timetable import RESOURCES, download


def build(path):
    z = zipfile.ZipFile(path)

    def rows(name):
        return csv.DictReader(io.TextIOWrapper(z.open(name), "utf-8-sig"))

    routes = {r["route_id"]: r["route_short_name"] for r in rows("routes.txt")}
    poles = {s["stop_id"]: s["stop_code"] for s in rows("stops.txt")}
    # "East - 300A Bloor-Danforth towards Warden": only the first word is the same for every trip, because many turn back early.
    trips = {t["trip_id"]: (routes[t["route_id"]], t["trip_headsign"].split(" - ")[0] + "bound") for t in rows("trips.txt")
             if len(routes[t["route_id"]]) == 3 and routes[t["route_id"]][0] == "3"}
    calls = defaultdict(list)
    for s in rows("stop_times.txt"):
        if s["trip_id"] in trips:
            calls[s["trip_id"]].append((int(s["stop_sequence"]), poles[s["stop_id"]], s.get("pickup_type") or "0"))
    stops = defaultdict(set)
    for trip, visits in calls.items():
        # Nobody can board where a trip ends.
        stops[trips[trip]].update(pole for _, pole, pickup in sorted(visits)[:-1] if pickup != "1")

    known = {row[1] for row in json.loads((RESOURCES / "stops.json").read_text())}
    new = {pole for group in stops.values() for pole in group} - known
    print(f"routes {len({r for r, _ in stops})} | directions {len(stops)} | boarding places {sum(map(len, stops.values()))} | not in stops.json {len(new)}")
    if new:
        sys.exit("Rebuild stops.json first, with Tools/stops.py.")
    ways = defaultdict(set)
    for route, way in stops:
        ways[route].add(way)
    if len(ways) < 25 or any(w not in ({"Eastbound", "Westbound"}, {"Northbound", "Southbound"}) for w in ways.values()):
        sys.exit(f"This does not look like the Blue Night network: {dict(ways)}")
    return [[route, way, sorted(stops[route, way], key=int)] for route, way in sorted(stops)]


if __name__ == "__main__":
    file = None if len(sys.argv) > 1 else download()[0]
    rows = build(file.name if file else sys.argv[1])
    out = RESOURCES / "night.json"
    out.write_text("[\n" + ",\n".join(json.dumps(r, separators=(",", ":")) for r in rows) + "\n]\n")
    print("wrote", out.stat().st_size, "bytes")

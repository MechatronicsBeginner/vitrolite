#!/usr/bin/env python3
"""The stops of each Blue Night route in surface.json, from the City's official TTC timetable. Run by Tools/refresh.py.

Each row is [route, direction, [pole numbers where it can be boarded]]. Stops with an error if the data looks wrong.
"""
import csv, io, sys, zipfile
from collections import defaultdict


def build(path, known):
    """`known` are the pole numbers of every stop in the same file."""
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

    new = {pole for group in stops.values() for pole in group} - known
    print(f"routes {len({r for r, _ in stops})} | directions {len(stops)} | boarding places {sum(map(len, stops.values()))} | unknown stops {len(new)}")
    if new:
        sys.exit(f"Night routes use stops that are not listed: {sorted(new)[:20]}")
    ways = defaultdict(set)
    for route, way in stops:
        ways[route].add(way)
    if len(ways) < 25 or any(w not in ({"Eastbound", "Westbound"}, {"Northbound", "Southbound"}) for w in ways.values()):
        sys.exit(f"This does not look like the Blue Night network: {dict(ways)}")
    return [[route, way, sorted(stops[route, way], key=int)] for route, way in sorted(stops)]


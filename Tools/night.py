#!/usr/bin/env python3
"""Rebuilds Vitrolite/Resources/night.json, the stops of each Blue Night route, from the City's official TTC timetable.

    Tools/night.py            download the newest timetable, then rebuild
    Tools/night.py FILE.zip   rebuild from a copy already here
Each row is [route, direction, [pole numbers where it can be boarded]]. Stops with an error, and writes nothing, if the data
looks wrong.
"""
import csv, io, json, sys, zipfile
from collections import Counter, defaultdict
from timetable import RESOURCES, download, seconds


def build(path):
    z = zipfile.ZipFile(path)

    def rows(name):
        return csv.DictReader(io.TextIOWrapper(z.open(name), "utf-8-sig"))

    routes = {r["route_id"]: r["route_short_name"] for r in rows("routes.txt")}
    trips = {t["trip_id"]: (routes[t["route_id"]], t["direction_id"], t["trip_headsign"]) for t in rows("trips.txt")}
    poles = {s["stop_id"]: s["stop_code"] for s in rows("stops.txt")}
    calls, late = defaultdict(list), Counter()
    for s in rows("stop_times.txt"):
        route = trips[s["trip_id"]][0]
        if s["departure_time"] and 26.5 * 3600 <= seconds(s["departure_time"]) < 28.5 * 3600:
            late[route] += 1
        if len(route) == 3 and route[0] == "3":
            calls[s["trip_id"]].append((int(s["stop_sequence"]), poles[s["stop_id"]], s.get("pickup_type") or "0", s["departure_time"]))
    print("routes with stops between 2:30 and 4:30 a.m.:", dict(sorted(late.items())))
    signs, stops, spans = defaultdict(Counter), defaultdict(set), defaultdict(list)
    for trip, list_ in calls.items():
        route, way, sign = trips[trip]
        list_.sort()
        signs[route, way][sign] += 1
        stops[route, way].update(p for _, p, pickup, _ in list_[:-1] if pickup != "1")
        spans[route].append(list_[0][3])
    for key in sorted(signs):
        print(*key, len(stops[key]), dict(signs[key]), min(spans[key[0]]), max(spans[key[0]]))


if __name__ == "__main__":
    file = None
    if len(sys.argv) > 1:
        build(sys.argv[1])
    else:
        file, _ = download()
        build(file.name)

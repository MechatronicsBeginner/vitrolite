#!/usr/bin/env python3
"""Every trip of one published TTC timetable, for planning: buses, streetcars, subway and LRT. Run by Tools/refresh.py.

The format is described in docs/FEEDS.md. Stops with an error if the data looks wrong.
"""
import csv, io, sys, zipfile
from collections import Counter, defaultdict
from timetable import calendar, seconds


def steps(numbers):
    """Each number less the one before it. Small numbers keep the file short."""
    return [b - a for a, b in zip([0] + numbers, numbers)]


def build(path, published, platforms):
    z = zipfile.ZipFile(path)

    def rows(name):
        return csv.DictReader(io.TextIOWrapper(z.open(name), "utf-8-sig"))

    routes = {r["route_id"]: (r["route_short_name"], int(r["route_type"])) for r in rows("routes.txt")}
    # Platforms keep the City's ID, as in network.json. Other stops go by the number on the pole, as in surface.json.
    access = {}
    poles = {s["stop_id"]: s["stop_id"] if s["stop_id"] in platforms else s["stop_code"] for s in rows("stops.txt")}
    used_as = Counter(poles.values())
    for s in rows("stops.txt"):
        access[poles[s["stop_id"]]] = s.get("wheelchair_boarding") or "0"
    trips = {t["trip_id"]: t for t in rows("trips.txt")}

    visits = defaultdict(list)
    for s in rows("stop_times.txt"):
        visits[s["trip_id"]].append((int(s["stop_sequence"]), poles[s["stop_id"]], s["arrival_time"], s["departure_time"],
                                     s.get("pickup_type") or "0", s.get("drop_off_type") or "0"))

    groups, problems, waits, ramps = {}, Counter(), Counter(), Counter()
    for trip, stops in visits.items():
        info = trips[trip]
        route, kind = routes[info["route_id"]]
        stops.sort()
        if len(stops) < 2 or not all(s[2] and s[3] for s in stops):
            problems["short or without times"] += 1
            continue
        arrive, leave = [seconds(s[2]) for s in stops], [seconds(s[3]) for s in stops]
        waits[sum(a != b for a, b in zip(arrive[1:-1], leave[1:-1]))] += 1
        # The time at a stop is when the vehicle leaves it, and at the last one, when it gets there.
        times = leave[:-1] + arrive[-1:]
        if any(b < a for a, b in zip(times, times[1:])):
            problems["runs backwards"] += 1
            continue
        ramp = int(info.get("wheelchair_accessible") or "0")
        ramps[route if ramp != 1 else "yes"] += 1
        places = tuple(s[1] for s in stops)
        no_boarding = tuple(i for i, s in enumerate(stops[:-1]) if s[4] == "1")
        no_leaving = tuple(i for i, s in enumerate(stops) if i and s[5] == "1")
        group = groups.setdefault((route, kind, int(info["direction_id"]), info["trip_headsign"].strip(), places, no_boarding, no_leaving, ramp),
                                  ({}, defaultdict(list)))
        run = group[0].setdefault(tuple(steps([t - times[0] for t in times])[1:]), len(group[0]))
        group[1][info["service_id"]].append((times[0], run))

    services = calendar(rows, {t["service_id"] for t in trips.values()})
    used = {p for g in groups for p in g[4]}
    twice = [p for p in used if used_as[p] > 1]
    number = {p: i for i, p in enumerate(sorted(used, key=int))}
    patterns = []
    for (route, kind, way, sign, places, no_boarding, no_leaving, ramp), (runs, starts) in sorted(groups.items(), key=lambda g: g[0]):
        pattern = {"route": route, "kind": kind, "way": way, "sign": sign, "access": ramp, "stops": steps([number[p] for p in places]), "runs": [list(r) for r in runs],
                   "trips": {s: [n for start, (_, run) in zip(steps([t for t, _ in sorted(list_)]), sorted(list_)) for n in (start, run)]
                             for s, list_ in sorted(starts.items())}}
        if no_boarding: pattern["noBoarding"] = list(no_boarding)
        if no_leaving: pattern["noLeaving"] = list(no_leaving)
        patterns.append(pattern)
    made = {"published": published, "from": min(s["from"] for s in services.values()), "to": max(s["to"] for s in services.values()),
            "services": services, "stops": sorted(used, key=int), "access": "".join(access[p] for p in sorted(used, key=int)),
            "patterns": patterns}

    print("trips", len(visits), "by kind", dict(Counter(routes[trips[t]["route_id"]][1] for t in visits)), "| left out", dict(problems))
    print("patterns", len(patterns), "| runs", sum(len(p["runs"]) for p in patterns), "| stops used", len(used), "| services", len(services))
    print("trips with a wait at n stops on the way:", waits.most_common(5), "| not marked accessible, by route:", dict(ramps),
          "| stops:", dict(Counter(access[p] for p in used)))
    if twice or sum(problems.values()) > len(visits) * 0.01:
        sys.exit(f"Too much of the timetable could not be read. Numbers used twice: {twice[:20]}")
    return made


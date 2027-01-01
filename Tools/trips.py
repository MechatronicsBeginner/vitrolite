#!/usr/bin/env python3
"""Every trip of one published TTC timetable, for planning: buses, streetcars, subway and LRT. Run by Tools/refresh.py.

The format is described in docs/FEEDS.md. Stops with an error if the data looks wrong.
"""
import csv, gzip, io, json, sys, zipfile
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
    poles = {s["stop_id"]: s["stop_id"] if s["stop_id"] in platforms else s["stop_code"] for s in rows("stops.txt")}
    used_as = Counter(poles.values())
    trips = {t["trip_id"]: t for t in rows("trips.txt")}

    visits = defaultdict(list)
    for s in rows("stop_times.txt"):
        visits[s["trip_id"]].append((int(s["stop_sequence"]), poles[s["stop_id"]], s["arrival_time"], s["departure_time"],
                                     s.get("pickup_type") or "0", s.get("drop_off_type") or "0"))

    groups, problems, waits, access = {}, Counter(), Counter(), Counter()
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
        access[info.get("wheelchair_accessible") or "0"] += 1
        places = tuple(s[1] for s in stops)
        no_boarding = tuple(i for i, s in enumerate(stops[:-1]) if s[4] == "1")
        no_leaving = tuple(i for i, s in enumerate(stops) if i and s[5] == "1")
        group = groups.setdefault((route, kind, int(info["direction_id"]), info["trip_headsign"].strip(), places, no_boarding, no_leaving),
                                  ({}, defaultdict(list)))
        run = group[0].setdefault(tuple(steps([t - times[0] for t in times])[1:]), len(group[0]))
        group[1][info["service_id"]].append((times[0], run))

    services = calendar(rows, {t["service_id"] for t in trips.values()})
    used = {p for g in groups for p in g[4]}
    twice = [p for p in used if used_as[p] > 1]
    number = {p: i for i, p in enumerate(sorted(used, key=int))}
    patterns = []
    for (route, kind, way, sign, places, no_boarding, no_leaving), (runs, starts) in sorted(groups.items(), key=lambda g: g[0]):
        pattern = {"route": route, "kind": kind, "way": way, "sign": sign, "stops": steps([number[p] for p in places]), "runs": [list(r) for r in runs],
                   "trips": {s: [n for start, (_, run) in zip(steps([t for t, _ in sorted(list_)]), sorted(list_)) for n in (start, run)]
                             for s, list_ in sorted(starts.items())}}
        if no_boarding: pattern["noBoarding"] = list(no_boarding)
        if no_leaving: pattern["noLeaving"] = list(no_leaving)
        patterns.append(pattern)
    made = {"published": published, "from": min(s["from"] for s in services.values()), "to": max(s["to"] for s in services.values()),
            "services": services, "stops": sorted(used, key=int), "patterns": patterns}

    print("trips", len(visits), "by kind", dict(Counter(routes[trips[t]["route_id"]][1] for t in visits)), "| left out", dict(problems))
    print("patterns", len(patterns), "| runs", sum(len(p["runs"]) for p in patterns), "| stops used", len(used), "| services", len(services))
    print("trips with a wait at n stops on the way:", waits.most_common(5), "| wheelchair:", dict(access))
    if twice or sum(problems.values()) > len(visits) * 0.01 or len(visits) < 50000:
        sys.exit(f"This does not look like the whole TTC timetable. Numbers used twice: {twice[:20]}")
    return made


def text(made):
    return json.dumps(made, separators=(",", ":"), ensure_ascii=False) + "\n"


if __name__ == "__main__":  # Tools/trips.py FILE.zip: what the file would weigh, and what the City's columns hold
    network = json.loads((__import__("timetable").RESOURCES / "network.json").read_text())
    z = zipfile.ZipFile(sys.argv[1])
    for name in z.namelist():
        with z.open(name) as f:
            print(name, z.getinfo(name).file_size, *[f.readline().decode("utf-8-sig").strip() for _ in range(3)], sep="\n  ")
    made = build(sys.argv[1], "", {p for v in network["patterns"].values() for p in v["stops"]})
    data = text(made).encode()
    print("bytes", len(data), "| zipped", len(gzip.compress(data)))
    for name, part in {"runs": [p["runs"] for p in made["patterns"]], "trips": [p["trips"] for p in made["patterns"]],
                       "stops": [p["stops"] for p in made["patterns"]]}.items():
        part = text(part).encode()
        print(" ", name, len(part), "| zipped", len(gzip.compress(part)))
    print("signs", [p["sign"] for p in made["patterns"]][::60])
    def col(file, key): return dict(Counter(r.get(key) for r in csv.DictReader(io.TextIOWrapper(z.open(file), "utf-8-sig"))).most_common(8))
    print("wheelchair_boarding", col("stops.txt", "wheelchair_boarding"), "pickup", col("stop_times.txt", "pickup_type"), "drop", col("stop_times.txt", "drop_off_type"), "blocks", len(set(t for t in [r.get("block_id") for r in csv.DictReader(io.TextIOWrapper(z.open("trips.txt"), "utf-8-sig"))])))
    names = json.loads((__import__("timetable").RESOURCES / "routes.json").read_text())
    for r in csv.DictReader(io.TextIOWrapper(z.open("routes.txt"), "utf-8-sig")):
        have = names.get(r["route_short_name"])
        if have != r["route_long_name"]: print("name", r["route_short_name"], r["route_type"], repr(r["route_long_name"]), "have", have)
        if r["route_type"] == "0": print("streetcar", r["route_short_name"], r["route_long_name"])
    shapes = Counter((t["route_id"], t["direction_id"], t["shape_id"], t["trip_headsign"]) for t in csv.DictReader(io.TextIOWrapper(z.open("trips.txt"), "utf-8-sig")))
    cars = {r["route_id"] for r in csv.DictReader(io.TextIOWrapper(z.open("routes.txt"), "utf-8-sig")) if r["route_type"] == "0"}
    for k, n in sorted(shapes.items()):
        if k[0] in cars: print("shape", *k, n)

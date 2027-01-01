#!/usr/bin/env python3
"""Rebuilds Vitrolite/Resources/timetable.json: subway and LRT departures from the City's official TTC timetable.

    Tools/timetable.py            download the newest timetable, then rebuild
    Tools/timetable.py FILE.zip   rebuild from a copy already here
The format is described in docs/FEEDS.md. Stops with an error, and writes nothing, if the data looks wrong.
"""
import csv, datetime, io, json, pathlib, sys, tempfile, urllib.request, zipfile
from collections import Counter, defaultdict

PACKAGE = "merged-gtfs-ttc-routes-and-schedules"
API = "https://ckan0.cf.opendata.inter.prod-toronto.ca/api/3/action/package_show?id=" + PACKAGE
RESOURCES = pathlib.Path(__file__).resolve().parent.parent / "Vitrolite/Resources"
DAYS = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]


def download():
    with urllib.request.urlopen(API, timeout=60) as r:
        package = json.load(r)["result"]
    print("licence:", package.get("license_id"), "|", package.get("license_title"))
    found = [x for x in package["resources"] if x["format"].upper() == "ZIP"]
    for x in found:
        print("offered:", x["name"], x.get("last_modified"), x["url"])
    newest = max(found, key=lambda x: x.get("last_modified") or x["created"])
    file = tempfile.NamedTemporaryFile(suffix=".zip")
    with urllib.request.urlopen(newest["url"], timeout=300) as r:
        while part := r.read(1 << 20):
            file.write(part)
    file.flush()
    return file, (newest.get("last_modified") or newest["created"])[:10]


def seconds(text):
    h, m, s = text.split(":")
    return int(h) * 3600 + int(m) * 60 + int(s)


def calendar(rows, used):
    """The days each of the `used` services runs. `rows` reads one of the City's files."""
    services = {c["service_id"]: {"days": "".join(c[d] for d in DAYS), "from": c["start_date"], "to": c["end_date"], "add": [], "drop": []}
                for c in rows("calendar.txt") if c["service_id"] in used}
    for c in rows("calendar_dates.txt"):
        if c["service_id"] in used:
            s = services.setdefault(c["service_id"], {"days": "0000000", "from": c["date"], "to": c["date"], "add": [], "drop": []})
            s["add" if c["exception_type"] == "1" else "drop"].append(c["date"])
    for s in services.values():
        s["add"].sort(); s["drop"].sort()
    return services


def build(path, published):
    z = zipfile.ZipFile(path)

    def rows(name):
        return csv.DictReader(io.TextIOWrapper(z.open(name), "utf-8-sig"))

    if "frequencies.txt" in z.namelist() and any(rows("frequencies.txt")):
        sys.exit("The timetable now uses frequencies.txt, which this script does not read.")
    patterns = json.loads((RESOURCES / "network.json").read_text())["patterns"]
    lines = {p["line"] for p in patterns.values()}
    routes = {r["route_id"]: r["route_short_name"] for r in rows("routes.txt")
              if r["route_short_name"] in lines and r["route_type"] in "012"}
    if set(routes.values()) != lines:
        sys.exit(f"Lines missing from the timetable: {lines - set(routes.values())}")
    trips = {t["trip_id"]: (routes[t["route_id"]], t["service_id"]) for t in rows("trips.txt") if t["route_id"] in routes}

    calls = defaultdict(list)
    for s in rows("stop_times.txt"):
        if s["trip_id"] in trips:
            calls[s["trip_id"]].append((int(s["stop_sequence"]), s["stop_id"], s["departure_time"], s.get("pickup_type") or "0"))

    runs, departures, unknown, unmatched = defaultdict(dict), defaultdict(lambda: defaultdict(list)), Counter(), 0
    for trip, (line, service) in trips.items():
        stops = sorted(calls[trip])
        places = [{p: i for i, p in enumerate(v["stops"])} if v["line"] == line else {} for v in patterns.values()]
        best = max(range(len(places)), key=lambda k: sum(s[1] in places[k] for s in stops))
        where, key = places[best], list(patterns)[best]
        unknown.update((line, s[1]) for s in stops if s[1] not in where)
        # Nobody can board where a trip ends, so its last stop is left out.
        ride = [(where[s[1]], seconds(s[2])) for s in stops[:-1] if s[1] in where and s[3] != "1"]
        if not ride or [i for i, _ in ride] != sorted({i for i, _ in ride}):
            unmatched += 1
            continue
        start, times = ride[0][1], dict(ride)
        run = tuple(times[i] - start if i in times else None for i in range(len(patterns[key]["stops"]) - 1))
        number = runs[key].setdefault(run, len(runs[key]))
        departures[key][service].append((start, number))

    services = calendar(rows, {service for _, service in trips.values()})
    print("published", published, "| trips", len(trips), "| left out", unmatched)
    print("services", json.dumps(services))
    print("platforms not in network.json:", unknown.most_common(20))
    for key in patterns:
        print(key, "runs", len(runs[key]), {s: len(t) for s, t in departures[key].items()})
    if unmatched > len(trips) * 0.01 or any(not departures[key] for key in patterns):
        sys.exit("Too much of the timetable does not match network.json.")
    return {"published": published, "from": min(s["from"] for s in services.values()), "to": max(s["to"] for s in services.values()),
            "services": services,
            "patterns": {key: {"runs": list(runs[key]), "trips": {s: [n for t in sorted(d) for n in t] for s, d in sorted(departures[key].items())}}
                         for key in patterns}}


def merge(new, old, today):
    """The City publishes the next timetable before it starts, so the one still running is kept until it ends."""
    return [p for p in old if p["from"] < new["from"] and p["to"] >= today] + [new]


if __name__ == "__main__":
    if len(sys.argv) > 1:
        result = build(sys.argv[1], "")  # no date, so the app prefers a downloaded copy
    else:
        file, published = download()
        result = build(file.name, published)
    out = RESOURCES / "timetable.json"
    old = json.loads(out.read_text())["periods"] if out.exists() else []
    today = datetime.date.today() - datetime.timedelta(days=1)  # trains after midnight belong to the day before
    periods = merge(result, old, today.strftime("%Y%m%d"))
    print("periods", [(p["from"], p["to"]) for p in periods])
    out.write_text(json.dumps({"source": "City of Toronto Open Data, " + PACKAGE, "periods": periods}, separators=(",", ":"), sort_keys=True) + "\n")
    print("wrote", out.stat().st_size, "bytes")

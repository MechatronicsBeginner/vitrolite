#!/usr/bin/env python3
"""Rebuilds timetable.json, surface.json and trips.json in Vitrolite/Resources from the City's official TTC timetable.

    Tools/refresh.py            download the newest timetable, then rebuild
    Tools/refresh.py FILE.zip   rebuild from a copy already here
The formats are described in docs/FEEDS.md. Stops with an error, and writes nothing, if the data looks wrong.
"""
import csv, datetime, gzip, io, json, sys, zipfile
import night, stops, timetable, tracks, trips
from timetable import RESOURCES


def surface(path, published, last, platforms, days):
    """Stops, route names, night buses and streetcar lines. `last` is the newest one we have, which knows the old stop IDs."""
    z = zipfile.ZipFile(path)

    def rows(name):
        return csv.DictReader(io.TextIOWrapper(z.open(name), "utf-8-sig"))

    places = stops.rebuild(rows("stops.txt"), last["stops"], platforms)
    # Lines 1 to 6 have names of their own in the app. Names of routes that stopped are kept, in case the live feed still uses them.
    names = {r["route_short_name"]: r["route_long_name"].strip() for r in rows("routes.txt") if len(r["route_short_name"]) > 1 or int(r["route_short_name"]) > 6}
    print("new or changed route names:", {k: v for k, v in names.items() if last["routes"].get(k) != v})
    return {"published": published, **days, "stops": places, "routes": {**last["routes"], **names},
            "night": night.build(path, {r[1] for r in places}), "streetcars": tracks.build(path)}


def text(source, periods):
    """One stop, route or pattern to a line, so that a pull request shows what changed."""
    def dump(x):
        return json.dumps(x, separators=(",", ":"), ensure_ascii=False, sort_keys=True)

    def part(x):
        if isinstance(x, list) and x and not isinstance(x[0], str):
            return "[\n" + ",\n".join(map(dump, x)) + "\n]"
        return "{\n" + ",\n".join(f"{dump(k)}:{dump(v)}" for k, v in sorted(x.items())) + "\n}" if isinstance(x, dict) else dump(x)

    bodies = ["{" + ",\n".join(f"{dump(k)}:{part(v)}" for k, v in sorted(p.items())) + "}" for p in periods]
    return f'{{"source":{dump(source)},"periods":[' + ",\n".join(bodies) + "]}\n"


if __name__ == "__main__":
    if len(sys.argv) > 1:
        path, published = sys.argv[1], ""  # no date, so the app prefers a downloaded copy
    else:
        file, published = timetable.download()
        path = file.name
    platforms = {p for v in json.loads((RESOURCES / "network.json").read_text())["patterns"].values() for p in v["stops"]}
    old = {name: json.loads(f.read_text())["periods"] if (f := RESOURCES / f"{name}.json").exists() else [] for name in ("timetable", "surface", "trips")}
    new = {"timetable": timetable.build(path, published)}
    days = {k: new["timetable"][k] for k in ("from", "to")}
    new["surface"] = surface(path, published, old["surface"][-1], platforms, days)
    new["trips"] = trips.build(path, published, platforms) | days
    if len(new["trips"]["stops"]) < 5000 or len({p["route"] for p in new["trips"]["patterns"]}) < 150:
        sys.exit("This is not the whole TTC timetable.")
    strangers = set(new["trips"]["stops"]) - platforms - {r[1] for r in new["surface"]["stops"]}
    if strangers:
        sys.exit(f"Trips use stops that are not listed: {sorted(strangers)[:20]}")

    today = (datetime.date.today() - datetime.timedelta(days=1)).strftime("%Y%m%d")  # trains after midnight belong to the day before
    for name, period in new.items():
        periods, out = timetable.merge(period, old[name], today), RESOURCES / f"{name}.json"
        source = "City of Toronto Open Data, " + timetable.PACKAGE
        if name == "timetable":
            data = json.dumps({"source": source, "periods": periods}, separators=(",", ":"), sort_keys=True) + "\n"
        else:
            data = text(source, periods)
        json.loads(data)
        out.write_text(data)
        print(name, [(p["from"], p["to"]) for p in periods], len(data.encode()), "bytes,", len(gzip.compress(data.encode())), "zipped")

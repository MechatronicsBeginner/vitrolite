#!/usr/bin/env python3
"""The streetcar lines drawn on the map, in surface.json, from the City's official TTC timetable. Run by Tools/refresh.py.

Each route gives its busiest path, then any branch that leaves it. Routes now run by replacement buses are still drawn.
"""
import csv, io, math, sys, zipfile
from collections import Counter, defaultdict

NEAR, BRANCH, DETAIL = 60, 300, 6  # metres: counts as the same street; shortest branch drawn; error allowed in the drawing
SQUASH = 111195 * math.cos(math.radians(43.67))


def flat(path):
    return [(lat * 111195, lon * SQUASH) for lat, lon in path]


def off(p, a, b):
    """Metres from p to the line between a and b."""
    dx, dy = b[0] - a[0], b[1] - a[1]
    f = max(0, min(1, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / (dx * dx + dy * dy or 1)))
    return math.hypot(p[0] - a[0] - f * dx, p[1] - a[1] - f * dy)


def simplify(path):
    """Leaves out points that the line passes within DETAIL metres of anyway."""
    points, keep, todo = flat(path), {0, len(path) - 1}, [(0, len(path) - 1)]
    while todo:
        a, b = todo.pop()
        far, i = max(((off(points[i], points[a], points[b]), i) for i in range(a + 1, b)), default=(0, 0))
        if far > DETAIL:
            keep.add(i)
            todo += [(a, i), (i, b)]
    return [path[i] for i in sorted(keep)]


def branches(path, drawn):
    """The parts of `path` that are on no street in `drawn`, each joined to where it leaves it."""
    points, lines = flat(path), [flat(d) for d in drawn]
    new = [all(off(p, a, b) > NEAR for line in lines for a, b in zip(line, line[1:])) for p in points]
    parts, start = [], None
    for i, apart in enumerate(new + [False]):
        if apart and start is None:
            start = i
        elif not apart and start is not None:
            part = points[max(0, start - 1):i + 1]
            if sum(math.dist(a, b) for a, b in zip(part, part[1:])) > BRANCH:
                parts.append(path[max(0, start - 1):i + 1])
            start = None
    return parts


def build(path):
    z = zipfile.ZipFile(path)

    def rows(name):
        return csv.DictReader(io.TextIOWrapper(z.open(name), "utf-8-sig"))

    # Night streetcars, 301 to 312, run on the same streets. Lines 5 and 6 are drawn with the subway.
    routes = {r["route_id"]: r for r in rows("routes.txt") if r["route_type"] == "0" and r["route_short_name"].startswith("5") and len(r["route_short_name"]) == 3}
    used = defaultdict(Counter)
    for t in rows("trips.txt"):
        if t["route_id"] in routes:
            used[t["route_id"]][t["shape_id"]] += 1
    wanted, shapes = {s for c in used.values() for s in c}, defaultdict(list)
    for p in rows("shapes.txt"):
        if p["shape_id"] in wanted:
            shapes[p["shape_id"]].append((int(p["shape_pt_sequence"]), round(float(p["shape_pt_lat"]), 5), round(float(p["shape_pt_lon"]), 5)))
    made = {}
    for id_, route in routes.items():
        drawn, total = [], sum(used[id_].values())
        for shape, trips in used[id_].most_common():
            if trips < total * 0.03:  # trips to and from the garage
                break
            path = simplify([p[1:] for p in sorted(shapes[shape])])
            drawn += branches(path, drawn) if drawn else [path]
        for i, path in enumerate(drawn):
            made[route["route_short_name"] + (f"-{i + 1}" if i else "")] = {"name": route["route_long_name"], "path": path}
    print("streetcar lines", {k: len(v["path"]) for k, v in made.items()})
    if len(routes) < 7 or any(len(v["path"]) < 2 for v in made.values()):
        sys.exit("This does not look like the streetcar network.")
    return made

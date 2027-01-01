"""Summarises rail coverage of gtfsrt.ttc.ca beside ntas.ttc.ca. Prints counts, never raw feeds."""
import json, re, struct, time, urllib.request
from collections import Counter, defaultdict

def get(url):
    try:
        r = urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"}), timeout=40)
        return r.status, r.read()
    except urllib.error.HTTPError as e: return e.code, b""
    except Exception as e: return repr(e), b""

def fields(b):
    i = 0
    def varint():
        nonlocal i
        n = s = 0
        while True:
            c = b[i]; i += 1; n |= (c & 127) << s; s += 7
            if c < 128: return n
    while i < len(b):
        k = varint(); w = k & 7
        if w == 0: v = varint()
        elif w == 1: v = b[i:i+8]; i += 8
        elif w == 5: v = b[i:i+4]; i += 4
        elif w == 2:
            n = varint(); v = b[i:i+n]; i += n
        else: raise ValueError(w)
        yield k >> 3, v

def many(b, f): return [v for k, v in fields(b) if k == f]
def one(b, f, d=None): return next(iter(many(b, f)), d)
def text(b, f): return one(b, f, b"").decode()
def signed(n): return n - (1 << 64) if n and n >> 63 else n

pats = json.load(open("Vitrolite/Resources/network.json"))["patterns"]
items = pats.items() if isinstance(pats, dict) else ((f"{p.get('line')}:{p.get('direction')}", p) for p in pats)
platform = {str(s): k for k, p in items for s in p["stops"]}
RAIL = {k.split(":")[0] for k in platform.values()}
print("rail lines", sorted(RAIL), "platforms", len(platform))

s, page = get("https://gtfsrt.ttc.ca/")
print("index", s, sorted(set(re.findall(r"(?:https?://gtfsrt\.ttc\.ca)?/?(?:trips|vehicles|alerts)/[\w/-]+", page.decode(errors="replace"))))[:40])
for p in ("trips/update", "trips/subway", "trips/all", "vehicles/position", "vehicles/subway", "alerts/subway"):
    s, b = get(f"https://gtfsrt.ttc.ca/{p}?format=binary")
    try: n = len(many(b, 2)) if s == 200 else "-"
    except Exception: n = "not protobuf"
    print("endpoint", p, s, len(b), "bytes", n, "entities")

def snapshot():
    s, b = get("https://gtfsrt.ttc.ca/trips/update?format=binary")
    now = time.time()
    print("\n== trips/update", s, len(b), time.strftime("%F %T UTC", time.gmtime(now)))
    if s != 200: return {}
    print("feed age s", round(now - one(one(b, 1), 3, 0)))
    routes, rel, hits, delays, kinds, vehicles = Counter(), Counter(), Counter(), Counter(), Counter(), 0
    times = defaultdict(dict)
    for e in many(b, 2):
        tu = one(e, 3)
        if tu is None: continue
        t = one(tu, 1, b""); r = text(t, 5); tid = text(t, 1)
        stops = many(tu, 2)
        routes[r] += 1
        on = [x for x in stops if text(x, 4) in platform]
        if on: hits[r] += 1
        if r not in RAIL and not on: continue
        rel[(r, "trip", one(t, 4, 0))] += 1
        vehicles += one(tu, 3) is not None
        for x in stops:
            rel[(r, "stop", one(x, 5, 0))] += 1
            ev = one(x, 2) or one(x, 3)
            if ev is None: kinds["no time"] += 1; continue
            d, at = signed(one(ev, 1)), one(ev, 2)
            kinds[f"time={at is not None} delay={d is not None}"] += 1
            if d is not None: delays["zero" if d == 0 else "nonzero"] += 1
            if at: times[text(x, 4)][tid] = at
    print("trips", sum(routes.values()), "routes", len(routes))
    print("rail-numbered routes", {r: routes[r] for r in sorted(RAIL) if routes[r]})
    print("routes touching a rail platform", dict(hits.most_common(10)))
    print("relationships", dict(rel)); print("event fields", dict(kinds)); print("delays", dict(delays), "with vehicle", vehicles)
    return times

a = snapshot()
want = list(platform)[::max(1, len(platform) // 36)][:40]
s, b = get("https://ntas.ttc.ca/api/ntas/get-next-train-time/" + "%7C".join(want))
now = time.time(); ntas = json.loads(b) if s == 200 else []
print("\nntas", s, "answered", len(ntas), "with trains", sum(bool(x.get("nextTrains")) for x in ntas))
for x in ntas[:40]:
    c = str(x["stopCode"]); mine = sorted((t - now) / 60 for t in a.get(c, {}).values() if t > now - 30)[:3]
    print(platform.get(c), c, "ntas", x.get("nextTrains") or "none", "| feed", [round(m, 1) for m in mine])
if a:
    for _ in range(3):
        time.sleep(75); n = snapshot()
        moved = [n[s][t] - a[s][t] for s in a for t in a[s] if t in n.get(s, {})]
        print("same trip+stop", len(moved), "changed", sum(m != 0 for m in moved), "biggest s", max(map(abs, moved), default=0))

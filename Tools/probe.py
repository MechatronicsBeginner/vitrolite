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
plain = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", page.decode(errors="replace")))
print("index text:", plain[:1500])

def snapshot():
    s, b = get("https://gtfsrt.ttc.ca/trips/subway?format=binary")
    now = time.time()
    print("\n== trips/subway", s, len(b), time.strftime("%F %T UTC", time.gmtime(now)))
    if s != 200: return {}
    print("feed age s", round(now - one(one(b, 1), 3, 0)))
    routes, rel, hits, delays, kinds, vehicles = Counter(), Counter(), Counter(), Counter(), Counter(), 0
    times = defaultdict(dict); unknown = Counter(); shown = []
    for e in many(b, 2):
        tu = one(e, 3)
        if tu is None: continue
        t = one(tu, 1, b""); r = text(t, 5); tid = text(t, 1)
        stops = many(tu, 2)
        routes[r] += 1
        on = [x for x in stops if text(x, 4) in platform]
        if on: hits[r] += 1
        unknown.update(text(x, 4) for x in stops if text(x, 4) not in platform)
        if len(shown) < 4: shown.append((r, tid, "start", text(t, 2), text(t, 3), "stops", len(stops), [(text(x, 4), *[round((one(ev, 2, 0) - now) / 60, 1) if ev else None for ev in (one(x, 2), one(x, 3))]) for x in stops[:4]]))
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
    print("stop ids not in network.json", len(unknown), list(unknown)[:12])
    print("platforms covered", dict(Counter(platform[c] for c in times if c in platform)), "of", dict(Counter(platform.values())))
    for x in shown: print("  sample", x)
    return times

def ntas():
    want, out = list(platform), {}
    for i in range(0, len(want), 120):
        s, b = get("https://ntas.ttc.ca/api/ntas/get-next-train-time/" + "%7C".join(want[i:i+120]))
        print("ntas", s)
        for x in json.loads(b) if s == 200 else []:
            out[str(x["stopCode"])] = [int(m) for m in re.findall(r"\d+", x.get("nextTrains") or "")]
    return out

a = snapshot(); live = ntas(); now = time.time()
both, gaps, rows = Counter(), defaultdict(list), 0
for c, k in platform.items():
    mine = sorted((t - now) / 60 for t in a.get(c, {}).values() if t > now - 30); n = live.get(c, [])
    both[(k[0], "both" if mine and n else "feed only" if mine else "ntas only" if n else "neither")] += 1
    if mine and n: gaps[k[0]].append(abs(mine[0] - n[0] - .5))
    if (mine or n) and rows < 24 and int(c) % 5 == 0:
        rows += 1; print(k, c, "ntas", n[:3], "| feed", [round(m, 1) for m in mine[:3]])
print("first-train coverage", sorted(both.items()))
for k, g in gaps.items(): print("line", k, "gap min: median", round(sorted(g)[len(g)//2], 1), "worst", round(max(g), 1), "n", len(g), "within 1 min", sum(x <= 1 for x in g))
old = a
for _ in range(2):
    time.sleep(30); n = snapshot()
    moved = [n[s][t] - old[s][t] for s in old for t in old[s] if t in n.get(s, {})]
    print("same trip+stop", len(moved), "changed", sum(m != 0 for m in moved), "biggest s", max(map(abs, moved), default=0)); old = n

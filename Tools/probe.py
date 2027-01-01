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

from concurrent.futures import ThreadPoolExecutor
def feed():
    s, b = get("https://gtfsrt.ttc.ca/trips/subway?format=binary"); got = time.time()
    trips, seen = {}, []
    try: es, stamp = many(b, 2), one(one(b, 1), 3, 0)
    except Exception as e: return got, s, None, trips
    for e in es:
        tu = one(e, 3); t = one(tu, 1, b"")
        trips[text(t, 5), text(t, 1), text(one(tu, 3, b""), 1)] = [(text(x, 4), one(one(x, 2) or one(x, 3) or b"", 2, 0)) for x in many(tu, 2)]
    return got, s, round(got - stamp), trips
def ntas():
    want = [c for c in platform]; out = {}
    for i in range(0, len(want), 120):
        s, b = get("https://ntas.ttc.ca/api/ntas/get-next-train-time/" + "%7C".join(want[i:i+120]))
        for x in json.loads(b) if s == 200 else []: out[str(x["stopCode"])] = [int(m) for m in re.findall(r"\d+", x.get("nextTrains") or "")]
    return out
def compare(f, live):
    now = f[0]; at = defaultdict(list)
    for (r, *_), st in f[3].items():
        for c, t in st: at[c].append((t - now) / 60)
    tot, hit, ftot, fhit, off = Counter(), Counter(), Counter(), Counter(), defaultdict(Counter)
    for c, ns in live.items():
        L = platform[c][0]; first = [m for m in at[c] if m > -2]
        for i, n in enumerate(ns):
            k = (L, "next" if i == 0 else "later"); tot[k] += 1
            if first:
                d = min((m - n for m in first), key=abs); hit[k] += abs(d) <= 1.5
                if i == 0: off[L][round(d)] += 1
        for m in first: ftot[L] += 1; fhit[L] += any(abs(m - n) <= 1.5 for n in ns)
    for k in sorted(tot): print("app times also in feed", k, hit[k], "/", tot[k])
    for L in sorted(ftot): print("feed times also in app source, line", L, fhit[L], "/", ftot[L], "| next-train offset min", sorted(off[L].items()))

with ThreadPoolExecutor() as ex:
    n = ex.submit(ntas); f0 = feed()
    while not f0[3]: time.sleep(3); f0 = feed()
    live = n.result()
compare(f0, live)
polls = [f0]
for _ in range(14): time.sleep(4); polls.append(feed())
print("polls (age s, trains)", [(p[1], p[2], len(p[3])) for p in polls])
full = [p for p in polls if p[3]]; a, z = full[0], full[-1]
print("seconds apart", round(z[0] - a[0]), "trains kept id", len(a[3].keys() & z[3].keys()), "of", len(a[3]))
for L in sorted(RAIL):
    mv = []
    for k in a[3].keys() & z[3].keys():
        if k[0] == L:
            b = dict(z[3][k]); mv += [b[c] - t for c, t in a[3][k] if c in b]
    ts = [t for k, v in a[3].items() if k[0] == L for c, t in v]
    print("line", L, "trains", sum(k[0] == L for k in a[3]), "same stop", len(mv), "time changed", sum(m != 0 for m in mv), "range s", (min(mv), max(mv)) if mv else None,
          "| dates", dict(Counter(time.strftime("%F", time.gmtime(t)) for t in ts)), "stops per train", sorted(len(v) for k, v in a[3].items() if k[0] == L))
# How precise are the times? Seconds past the feed's own clock, modulo a minute.
print("time minus feed clock, mod 60", Counter(int(t - (a[0] - a[2])) % 60 for v in a[3].values() for _, t in v).most_common(5))
print("vehicle ids", [k[2] for k in list(a[3])[:5]], "duplicate stops in a train", sum(len(v) != len(dict(v)) for v in a[3].values()))

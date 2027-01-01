import csv,io,json,zipfile,collections,random,sys
sys.path.insert(0,"Tools"); from stops import metres
z=zipfile.ZipFile("city.zip"); R=lambda n: csv.DictReader(io.TextIOWrapper(z.open(n),"utf-8-sig"))
S=list(R("stops.txt")); print("COLUMNS",list(S[0]),collections.Counter(s.get("location_type") for s in S))
plat={p for v in json.load(open("Vitrolite/Resources/network.json"))["patterns"].values() for p in v["stops"]}
print("PLATFORMS",len(plat),"in file",len(plat&{s["stop_id"] for s in S}))
before=json.load(open("before.json"))
print("PLATFORM=CODE",[r for r in before if r[1] in plat],[s for s in S if s["stop_id"] in plat&{r[1] for r in before}])
print("ODD",[s for s in S if s["stop_id"]!=s["stop_code"]][:5])
rows=json.load(open("Vitrolite/Resources/stops.json"))
nid=lambda r:(r+[r[1]])[5]; new={nid(r):r[3:5] for r in rows}; old={r[0]:r[3:5] for r in rows if r[0]}; toold={nid(r):r[0] for r in rows}
names={r["route_id"]:r["route_short_name"] for r in R("routes.txt")}; rt={t["trip_id"]:names[t["route_id"]] for t in R("trips.txt")}
seqs=collections.defaultdict(list)
for s in R("stop_times.txt"): seqs[s["trip_id"]].append((int(s["stop_sequence"]),s["stop_id"]))
shapes=collections.defaultdict(int)
for t,c in seqs.items(): shapes[(rt[t],tuple(i for _,i in sorted(c)))]+=1
shapes={k:v for k,v in shapes.items() if k[0] not in "12456"}
print("TRIPS",len(seqs),"SHAPES",len(shapes),"stops used but not in stops.json",len({i for k in shapes for i in k[1]}-set(new)))
def near(m,a,b): return a in m and b in m and metres(m[a],m[b])<LIM
def vote(c):
    o=n=0
    for a,b in zip(c,c[1:]):
        x,y=near(old,a,b),near(new,a,b); o+=x and not y; n+=y and not x
    return "old" if o>n else "new" if n>o else "none"
for LIM in (1500,):
    for cut in (2,5,1000):
        r={w:collections.Counter() for w in("old","new")}
        for (_,c),k in shapes.items():
            c=c[-cut:]; r["new"][vote(c)]+=k
            # a stop with no known old ID gets a number nobody knows
            r["old"][vote([toold.get(i) or "?"+i for i in c])]+=k
        print("LIMIT",LIM,"last",cut,"stops | truly old",dict(r["old"]),"| truly new",dict(r["new"]))
random.seed(1); pick=random.sample(sorted(shapes),30)
json.dump([[k[0],list(k[1])] for k in pick],open("trips.json","w"),separators=(",",":"))

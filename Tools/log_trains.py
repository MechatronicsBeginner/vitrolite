"""Records what the TTC says about the next trains at every subway and LRT platform, for the replay in ReplayTests.swift.
  python3 Tools/log_trains.py trains.jsonl --minutes 65 --start 07:15    (Toronto time; starts at once if that has passed)
Three requests every 15 seconds. One line per request: when it was answered, and only the platforms whose text changed."""
import argparse, json, pathlib, sys, time, urllib.error, urllib.request
from datetime import datetime
from zoneinfo import ZoneInfo

ROOT = pathlib.Path(__file__).resolve().parent.parent
URL = "https://ntas.ttc.ca/api/ntas/get-next-train-time/"
# Both directions of a line stay in one request, so each direction is a single moment in time.
# Line 1 takes the TTC 4 to 8 seconds to answer, so it goes alone.
GROUPS = [["1"], ["2", "4"], ["5", "6"]]
REFUSED = (403, 429)


class Recorder:
    def __init__(self, patterns, fetch, out, clock=time.time, sleep=time.sleep, every=15):
        self.fetch, self.out, self.clock, self.sleep, self.every = fetch, out, clock, sleep, every
        self.groups = [(lines, [s for p in patterns.values() if str(p["line"]) in lines for s in p["stops"]]) for lines in GROUPS]
        self.known = {}
        self.answers = self.failures = self.refusals = 0

    def write(self, row):
        self.out.write(json.dumps(row, separators=(",", ":")) + "\n")
        self.out.flush()

    def ask(self, lines, platforms):
        """One request. Returns False if the TTC refused it."""
        asked = self.clock()
        try:
            rows = json.loads(self.fetch(URL + "%7C".join(platforms)))
            times = {str(r["stopCode"]): r.get("nextTrains") or "" for r in rows}
            if not times: raise ValueError("no platforms in the answer")
        except Exception as error:
            code = getattr(error, "code", None)
            self.failures += 1
            self.write({"t": round(self.clock(), 1), "lines": lines, "error": str(code or type(error).__name__)})
            return code not in REFUSED
        now, changed = self.clock(), {}
        for p in platforms: # null: the TTC left this platform out, which is not the same as "no trains"
            if p not in self.known or self.known[p] != times.get(p): changed[p] = self.known[p] = times.get(p)
        self.answers += 1
        self.write({"t": round(now, 1), "took": round(now - asked, 1), "lines": lines, "set": changed})
        return True

    def run(self, minutes):
        end, pause = self.clock() + minutes * 60, 60
        while (began := self.clock()) < end:
            for group in self.groups:
                if self.ask(*group): continue
                self.refusals += 1
                if self.refusals == 5: return # five in a row: stop asking altogether
                self.sleep(pause)
                pause = min(pause * 2, 300)
                break
            else:
                self.refusals, pause = 0, 60
            self.sleep(max(0, began + self.every - self.clock()))


def live(url):
    request = urllib.request.Request(url, headers={"User-Agent": "train-log/1.0"})
    with urllib.request.urlopen(request, timeout=20) as answer: return answer.read()


def wait_seconds(start, now):
    """Seconds until a Toronto clock time today, or 0 if it has passed."""
    hour, minute = map(int, start.split(":"))
    return max(0, (now.replace(hour=hour, minute=minute, second=0, microsecond=0) - now).total_seconds())


if __name__ == "__main__":
    options = argparse.ArgumentParser()
    options.add_argument("file")
    options.add_argument("--minutes", type=float, default=65)
    options.add_argument("--start", default="")
    options = options.parse_args()
    if options.start: time.sleep(wait_seconds(options.start, datetime.now(ZoneInfo("America/Toronto"))))
    print("Started", datetime.now(ZoneInfo("America/Toronto")).strftime("%a %d %b %H:%M:%S"), "Toronto time", flush=True)
    with open(options.file, "w") as out:
        recorder = Recorder(json.load(open(ROOT / "Vitrolite/Resources/network.json"))["patterns"], live, out)
        recorder.run(options.minutes)
    print(f"{recorder.answers} answers, {recorder.failures} failures")
    if recorder.refusals == 5: sys.exit("The TTC refused five times in a row, so the recording stopped early.")
    if recorder.answers < 0.9 * options.minutes * 60 / recorder.every * len(GROUPS): sys.exit("Under 90% of the expected answers.")

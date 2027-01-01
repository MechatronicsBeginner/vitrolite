"""python3 Tools/live_lines.py [PREVIOUS.json]: prints which lines have live times that stopped changing, as {"stopped":["6"]}.

Asks the TTC for every platform three times over 4.5 minutes. On a working line almost every countdown moves each time. A line
changes state only when both gaps agree; otherwise it keeps the one in PREVIOUS.json. What was measured goes to stderr.
"""
import json, pathlib, sys, time, urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
ASK = "https://ntas.ttc.ca/api/ntas/get-next-train-time/"
# Seconds between them. Unequal, because trains exactly one gap apart would make a busy line look still.
GAPS = (100, 170)
# Share of platforms that gave the same answer twice.
STUCK, MOVING = 0.5, 0.3
# Fewer platforms with a train soon is no evidence either way, as at night.
ENOUGH, SOON = 4, 30
UNKNOWN = ["6"]  # the same as LineCheck.unknown in the app


def platforms():
    """Line by platform. The last stop of each direction has no departures."""
    patterns = json.loads((ROOT / "Vitrolite/Resources/network.json").read_text())["patterns"]
    return {stop: key.split(":")[0] for key, p in patterns.items() for stop in p["stops"][:-1]}


def ask(ids):
    for left in (2, 1, 0):
        try:
            request = urllib.request.Request(ASK + "%7C".join(ids), headers={"User-Agent": "Vitrolite/1.0 (line check)"})
            with urllib.request.urlopen(request, timeout=30) as answer:
                return {row["stopCode"]: row.get("nextTrains") or "" for row in json.load(answer)}
        except (OSError, ValueError, KeyError, TypeError) as problem:
            if not left: raise SystemExit(f"The TTC did not answer: {problem}")
            time.sleep(20)


def soon(times):
    first = times.split(",")[0].strip()
    return not first.isdigit() or int(first) <= SOON  # "Due" counts


def shares(line_of, before, after):
    """By line: how many platforms could be compared, and the share of them that did not change."""
    same = {line: [] for line in line_of.values()}
    for stop, line in line_of.items():
        if before.get(stop) and after.get(stop) and soon(before[stop]): same[line].append(before[stop] == after[stop])
    return {line: (len(s), sum(s) / len(s) if s else 0) for line, s in same.items()}


def judge(line_of, samples, previous):
    gaps = [shares(line_of, a, b) for a, b in zip(samples, samples[1:])]
    stopped = []
    for line in sorted(set(line_of.values())):
        seen = [gap[line] for gap in gaps]
        enough = all(count >= ENOUGH for count, _ in seen)
        stuck = enough and all(share >= STUCK for _, share in seen)
        moving = enough and all(share <= MOVING for _, share in seen)
        if stuck or (line in previous and not moving): stopped.append(line)
        print(f"Line {line}:", ", ".join(f"{share:.0%} of {count} unchanged" for count, share in seen),
              "| stopped" if line in stopped else "| live", file=sys.stderr)
    return stopped


def main():
    previous = UNKNOWN
    if len(sys.argv) > 1: previous = json.loads(pathlib.Path(sys.argv[1]).read_text())["stopped"]
    line_of, samples = platforms(), []
    for wait in (0, *GAPS):
        time.sleep(wait)
        samples.append(ask(list(line_of)))
    print(json.dumps({"stopped": judge(line_of, samples, previous)}))


if __name__ == "__main__": main()

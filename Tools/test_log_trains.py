import io, json, unittest, urllib.error
from datetime import datetime
from log_trains import Recorder, wait_seconds

PATTERNS = {f"{n}:0": {"line": n, "stops": [f"{n}a", f"{n}b", f"{n}end"]} for n in "12456"}


class Clock:
    now = 0.0
    def time(self): return self.now
    def sleep(self, seconds): self.now += seconds


def record(answer, minutes):
    """Runs the recorder against a made-up TTC. `answer` gets the request number and the platforms."""
    clock, out, urls = Clock(), io.StringIO(), []
    def fetch(url):
        urls.append((clock.now, url))
        return json.dumps(answer(len(urls), url.rsplit("/", 1)[1].split("%7C")))
    recorder = Recorder(PATTERNS, fetch, out, clock.time, clock.sleep)
    recorder.run(minutes)
    return recorder, urls, [json.loads(line) for line in out.getvalue().splitlines()]


class LogTrains(unittest.TestCase):
    def test_asks_every_platform_every_15_seconds(self):
        _, urls, rows = record(lambda n, ids: [{"stopCode": i, "nextTrains": "4, 8"} for i in ids], 1)
        self.assertEqual([t for t, _ in urls], [0] * 3 + [15] * 3 + [30] * 3 + [45] * 3)
        self.assertEqual(sorted(k for r in rows[:3] for k in r["set"]), sorted(f"{n}{s}" for n in "12456" for s in ("a", "b", "end")))
        self.assertTrue(all(r["set"] == {} for r in rows[3:]), "unchanged times were written again")

    def test_a_platform_left_out_is_not_an_empty_one(self):
        _, _, rows = record(lambda n, ids: [{"stopCode": i, "nextTrains": None} for i in ids if i != "1b"], 0.2)
        self.assertEqual(rows[0]["set"], {"1a": "", "1b": None, "1end": ""})

    def test_backs_off_when_refused_and_then_gives_up(self):
        def refuse(n, ids): raise urllib.error.HTTPError("", 403, "", {}, None)
        recorder, urls, rows = record(refuse, 60)
        self.assertEqual([t for t, _ in urls], [0, 60, 180, 420, 720])
        self.assertEqual(recorder.refusals, 5)
        self.assertEqual(rows[0]["error"], "403")

    def test_waits_for_the_start_time_but_not_past_it(self):
        self.assertEqual(wait_seconds("07:15", datetime(2027, 1, 4, 6, 45)), 1800)
        self.assertEqual(wait_seconds("07:15", datetime(2027, 1, 4, 7, 40)), 0)


if __name__ == "__main__": unittest.main()

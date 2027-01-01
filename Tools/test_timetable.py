"""python3 Tools/test_timetable.py: checks timetable.py on a tiny invented timetable. Line 4 only ever has five stations."""
import io, json, pathlib, tempfile, unittest, zipfile
from unittest import mock
import timetable

FILES = {
    "routes.txt": "route_id,route_short_name,route_type\nr4,4,1\nb,4,3\n",
    "trips.txt": "route_id,service_id,trip_id\nr4,1,full\nr4,1,short\nb,1,bus\n",
    "calendar.txt": "service_id," + ",".join(timetable.DAYS) + ",start_date,end_date\n1,1,1,1,1,1,0,0,20270103,20270213\n",
    "calendar_dates.txt": "service_id,date,exception_type\n1,20270215,1\n1,20270111,2\n",
    "stop_times.txt": "trip_id,stop_sequence,stop_id,departure_time\nfull,1,a,25:10:00\nfull,2,b,25:12:00\nfull,3,c,25:14:00\n"
                      "short,1,b,08:00:00\nshort,2,c,08:02:00\nbus,1,a,09:00:00\n",
}


class TimetableTest(unittest.TestCase):
    def test_build(self):
        with tempfile.TemporaryDirectory() as folder:
            folder = pathlib.Path(folder)
            (folder / "network.json").write_text(json.dumps({"patterns": {"4:0": {"line": "4", "stops": ["a", "b", "c"]}}}))
            with zipfile.ZipFile(folder / "t.zip", "w") as z:
                for name, text in FILES.items():
                    z.writestr(name, text)
            with mock.patch.object(timetable, "RESOURCES", folder):
                made = timetable.build(folder / "t.zip", "2027-01-01")
        self.assertEqual(made["patterns"]["4:0"], {"runs": [(0, 120), (None, 0)], "trips": {"1": [28800, 1, 90600, 0]}})
        self.assertEqual((made["services"]["1"]["add"], made["services"]["1"]["drop"]), (["20270215"], ["20270111"]))

    def test_running_timetable_is_kept_until_it_ends(self):
        def period(a, b):
            return {"from": a, "to": b}
        old, new = period("20270103", "20270213"), period("20270214", "20270327")
        self.assertEqual(timetable.merge(new, [old], "20270210"), [old, new])
        self.assertEqual(timetable.merge(new, [old], "20270214"), [new])
        self.assertEqual(timetable.merge(old, [old], "20270110"), [old])


if __name__ == "__main__":
    unittest.main()

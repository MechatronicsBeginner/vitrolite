"""python3 Tools/test_timetable.py: checks the scripts behind refresh.py on a tiny invented timetable."""
import io, json, pathlib, tempfile, unittest, zipfile
from unittest import mock
import refresh, timetable, tracks, trips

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

    def test_trips(self):
        files = {
            **FILES, "trips.txt": "route_id,service_id,trip_id,trip_headsign,direction_id,wheelchair_accessible\n"
                                  "b,1,one,East - 7,0,1\nb,1,two,East - 7,0,1\nb,1,late,East - 7,0,1\n",
            "routes.txt": "route_id,route_short_name,route_type\nb,7,3\n",
            "stops.txt": "stop_id,stop_code,wheelchair_boarding\n43285,20,2\n10,10,1\n900,77,0\n",
            "stop_times.txt": "trip_id,stop_sequence,stop_id,arrival_time,departure_time,pickup_type,drop_off_type\n"
                              + "".join(f"{t},1,10,{h}:00:00,{h}:00:00,0,0\n{t},2,43285,{h}:01:00,{h}:01:00,1,0\n{t},3,900,{h}:03:00,{h}:04:00,0,0\n"
                                        for t, h in (("one", "08"), ("late", "25"), ("two", "09"))),
        }
        with tempfile.TemporaryDirectory() as folder:
            path = pathlib.Path(folder) / "t.zip"
            with zipfile.ZipFile(path, "w") as z:
                for name, text in files.items():
                    z.writestr(name, text)
            made = trips.build(path, "2027-01-01", {"900"})
        # Stops go by the number on the pole, platforms by the City's ID.
        self.assertEqual((made["stops"], made["access"]), (["10", "20", "900"], "120"))
        self.assertEqual(made["patterns"], [{"route": "7", "kind": 3, "way": 0, "sign": "East - 7", "access": 1, "stops": [0, 1, 1], "runs": [[60, 120]],
                                             "trips": {"1": [28800, 0, 3600, 0, 57600, 0]}, "noBoarding": [1]}])
        self.assertEqual(json.loads(refresh.text("x", [made]))["periods"], [made])

    def test_streetcar_branches(self):
        main = [(43.65, -79.40), (43.65, -79.39), (43.65, -79.38)]
        self.assertEqual(tracks.simplify(main), [main[0], main[2]])
        # The same street the other way adds nothing. A branch starts where it leaves the street.
        self.assertEqual(tracks.branches(main[::-1], [main]), [])
        branch = main[:2] + [(43.655, -79.39), (43.66, -79.39)]
        self.assertEqual(tracks.branches(branch, [main]), [branch[1:]])


if __name__ == "__main__":
    unittest.main()

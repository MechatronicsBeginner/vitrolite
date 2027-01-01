# Live feeds

Checked 1 January 2027. None need a key. Cloud sessions may block these hosts (`ntas.ttc.ca` was allowed on that date); the Mac build can reach them.

| What | URL | Notes |
| --- | --- | --- |
| Rail arrivals | `ntas.ttc.ca/api/ntas/get-next-train-time/{platform}%7C{platform}…` | undocumented |
| Rail arrivals, official | `gtfsrt.ttc.ca/trips/subway?format=binary` | 14 KB, every line at once; the backup when `ntas` fails |
| Vehicles | `gtfsrt.ttc.ca/vehicles/position?format=binary` | buses and streetcars, no rail |
| Arrivals | `gtfsrt.ttc.ca/trips/update?format=binary` | over 3 MB as text; always use binary. No rail |
| Alerts | `gtfsrt.ttc.ca/alerts/all?format=binary` | also `/alerts/subway` |
| Bikes | `tor.publicbikesystem.net/ube/gbfs/v1/en/station_information` and `/station_status` | JSON |
| Timetable | `open.toronto.ca/dataset/merged-gtfs-ttc-routes-and-schedules` | about 60 MB zip |
| City files, for the app | `raw.githubusercontent.com/MechatronicsBeginner/vitrolite/timetable-data/` + `timetable.json`, `surface.json`, `trips.json` | made from that zip; 27, 209 and 318 KB zipped |

**Rail arrivals** return `[{"line":"1","direction":"1","nextTrains":"4, 8, 12","directionText":"Northbound to Finch","stopCode":"13859"}]`.
`nextTrains` is text. Platform numbers are in `network.json`, per pattern.
Join platforms with `%7C` ("|") to ask for many at once: 224 in one request worked, in 5 seconds. A platform with no trains
comes back with empty `nextTrains`, so one left out means "no answer". The app asks for 40 at a time.

Ask in batches, not one request per platform: the TTC's firewall answers 403 to an address that sends too many requests.
Seen on 1 January 2027, when one pass over every line was 78 requests. After a 403 the app goes to the official feed. If that fails too, it pauses 15 seconds and tries once more.

**Line 6 is frozen here too.** On 1 January 2027, 32 of its 36 platforms gave exactly the same minutes from 9:41 to 10:12 a.m.,
batched or asked one at a time. Only Duncanwoods and Finch West moved, and no train could be followed from them. Until it moves, Line 6 times and trains are not real.
Lines 1, 2, 4 and 5 moved normally. A platform's "0" lasted about a minute, so "0" means 0 to 0.99, like the rest.

**Recording trains**: `Tools/log_trains.py` asks all 234 platforms in 3 requests every 15 seconds. 417 requests in 35 minutes
were all answered, usually in 1 to 8 seconds; Line 1 is the slowest. About 7.5 KB a minute. Recordings stay as workflow artifacts for 90 days, not in the repo.

**Rail arrivals, official**: listed on the TTC's own feed page, `gtfsrt.ttc.ca`. One entity per train, with the predicted time
at each stop ahead. Stop ids match `network.json`. Measured on the morning of 1 January 2027, a holiday; weekday not checked yet:
- Lines 1, 2, 4 and 5 are live: predictions moved within a minute. 482 of 483 times were within 1.5 minutes of a `ntas` time,
  so both probably come from the same TTC system, and one may not survive a failure of the other.
- It has gaps `ntas` does not. The next train was missing at 18 of 191 platforms, 10 of them on Line 5.
- It often answers 200 with no trains at all: 5 of 15 requests in one minute. Empty means "ask again", not "no trains".
- Line 6 is stuck: every time in it was dated 1 December 2026. Drop times in the past.
- Only an arrival time is given, good to about a minute. Train ids are not steady: 20 of 58 trip and vehicle id pairs were gone a minute later.

How the app uses it: after any `ntas` failure, for 30 seconds before trying `ntas` again. An empty answer is asked for twice more, 2 seconds
apart, then the last good one is used while the feed's own clock says it is under 90 seconds old. Past times and repeated
platforms are dropped. A platform it leaves out is "no answer", never "no trains". The screen says the backup is in use.
**Stopped lines**: on 1 January 2027 `ntas` kept answering for Line 6 with the same minutes. At 32 of 36 platforms nothing changed from
9:41 to 10:12, and at 31 of 34 nothing changed in 160 seconds from 10:13, while no platform on any other line stayed the same. Line 6 in the
official feed is no help: it is stuck at 1 December 2026.
- `live-lines.yml` asks for every platform three times over 4.5 minutes, and puts `{"stopped":["6"]}` on the `live-lines` branch.
  Half the platforms unchanged in both gaps means stopped, under 30% means live, and anything else keeps the last state, as at night.
- The app reads that from `raw.githubusercontent.com` before it shows a time, and shows the timetable for those lines. With no answer it uses
  the last one, and on a new phone it treats Line 6 as stopped. A line comes back without an app update.
- It is asked to run three times an hour, but GitHub started no scheduled run in its first six and a half hours on 1 January 2027. Until one runs,
  that file changes only when somebody starts the workflow by hand or changes its files. `timetable.yml` depends on the same scheduler.
- So the phone checks too (`FreezeWatch`), on the answers it gets anyway, and what it saw wins over the file. Half of a line's platforms
  unchanged for 100 seconds means stopped, for up to six hours. 70% changed means live, for ten minutes. It needs four platforms with a
  train soon, so the map or the Arrivals tab has to be open, and for Line 4 the Arrivals tab. Short visits add up.
  Tried on all platforms recorded every 20 seconds for 5 minutes at 6 p.m. on 1 January: Line 6 was called stopped after 2 minutes, no other line was.
  The first two minutes of a new freeze can still look live on a phone that has not seen it, until the GitHub job runs again.
- The file is not instant either: GitHub keeps files for five minutes. Moving times are also no proof that they are right.
- If the job fails, the last state stays. GitHub emails the owner about failures, and when it turns off schedules in a repo idle for 60 days.

`LIVE_TTC=1 swift test --filter testLive` compares the two sources for real, from a machine that can reach both.

**Vehicles**: entities with no trip are parked in a yard; drop them. `stop_id` is in one of two sets, see "Stop IDs" below. Occupancy: 0 empty, 1 many seats, 2 few seats, 3 standing, 4 crushed, 5 full. `bearing` is the direction of travel: on 1 January 2027 every one of 885 vehicles had one, and for 549 that had moved it was within 3 degrees of their actual path at the median, within 45 for 508.

**Arrivals** look about 30 minutes ahead, never to the end of a longer trip, and name only the route and vehicle: no timetable trip and no
branch. The planner matches each vehicle to the closest trip in the timetable with the same stops, and adds that trip's running times after the last prediction.
On 1 January 2027, matched against the Sunday timetable, 1,408 of 1,442 vehicles fitted one. For 104 of those the branch could not be known, and the screen says so.

**Arrivals**: a trip's first stop often has only a departure. Relationship 1 is skipped, 2 is no data.

**Alerts**: no severity field. Effect 11 is accessibility (elevators and escalators), tied to platform `stop_id`s.
`active_period` can lie in the future, so filter by time.
Each alert has its own number as ID. All 25 kept theirs over two minutes on 1 January 2027, so the app uses it to avoid notifying twice.
Elevator and escalator alerts name no route, only platforms. `LIVE_TTC=1 swift test --filter testLiveAlerts` checks this again.
Titles look like `Dupont: Escalator 2S1E out of service from Line 1 Finch via Union platform to concourse…`: the station comes
first, and later names are directions. Trust the name over the `stop_id`s: Museum's alerts also list Aga Khan Park & Museum.
Elevators read `Cedarvale: Elevator ELV02-B out of service between Line 5 platform, Line 1 northbound platform/east concourse, and…`,
and the `stop_id`s cover every platform of the station, not only the ones that elevator serves.

**Bikes**: e-bikes are at `num_bikes_available_types.ebike`, and are included in `num_bikes_available`.

**Route names** in `surface.json` first came from an extract that lacked 15 routes, the new 345 and 373 night buses among them. Added on
1 January 2027 from ttc.ca, and every bus and streetcar name matched the City timetable that day. The TTC's maps are its copyright: cite them by title and date, never commit them.

**Stop IDs changed.** The City timetable posted 31 December 2026, for service from 3 January 2027, gives every stop a new
`stop_id`: the number on the pole, except for 8 stops (43285 to 43292). The arrivals feed switched early, on 1 January 2027:
old IDs at about 1:15 a.m., new ones by 9:31 a.m. (1,268 trips read as new, none as old, 108 could not tell; 20 of its 8,068 stops are not in our list).
5,370 IDs exist in both sets but mean different stops, typically 12 km apart. The 234 subway and LRT platforms kept theirs.
- The pole number is the steady one: 8,925 of the old list's 9,109 are in the new file, none more than 200 m away. Saved stops use it.
- `StopNumbers` reads each trip's stops with both sets. Stops in a row are under 1.5 km apart in the right set and scattered in
  the wrong one. Tried on all 93,218 bus and streetcar trips in the City's file: no trip chose the wrong set, and 0.04% could not tell.
- It needs 5 trips and 95% agreement. Otherwise, as in a half-finished change, stop pages show no times and say why.
- It uses the arrivals feed alone, so it holds if the vehicles feed changes on another day.
- 299 stops have no old ID here, so they would say they are not covered if the feed went back.
- To see what the feed uses now: run the Build workflow with "live" ticked, or push a commit with `[live]`. It sends one request.

**Files**: `Tools/refresh.py` rebuilds three files from the City's zip. Each has `periods`: the published timetable running now and,
for its last days, the next one. `network.json` is made by hand: patterns are keyed `line:direction` with `stops` (platforms),
`names` and `t` (minutes from the start). The rebuild stops if the City's subway platforms no longer match it.

`surface.json`, 720 KB, per period:
- `stops` rows are `[old ID, pole number, name, lat, lon]`, plus the new ID where it is not the pole number.
- `routes` are names by number. Names of routes that ended are kept.
- `night` rows are `[route, direction, [pole numbers]]` for the Blue Night routes, 35 on 1 January 2027. The direction is the first
  word of the trip's sign, because many trips turn back before the end of the route.
- `streetcars` are the lines on the map: a route's busiest path, then its branches as `504-2` and so on. Routes that run with
  replacement buses for now are included.

`trips.json`, 2.4 MB, has every trip of every route, subway and LRT too, for trip planning (`TripTable.swift` reads it). Per period:
- `stops` are pole numbers, or platform ids for the subway and LRT. `access` has one digit for each: 1 accessible, 2 not, 0 unknown.
- `patterns` are trips of one `route` with the same `sign` and stops. `kind` is the City's: 0 streetcar, and Lines 5 and 6; 1 subway; 3 bus.
- `stops` in a pattern, each of its `runs` (seconds between stops) and the starts in `trips` are differences from the number before.
  `trips[service]` is flat: start, run number, next trip. `noBoarding` and `noLeaving` are places in the pattern.
- Measured on the timetable from 3 January 2027: 102,038 trips (28 more had one stop or no times), 1,382 patterns, 10,338 runs. No trip waits at a stop on the way.
- Trip `access` marks all streetcar trips as not accessible, which looks like a mistake. Do not use it for streetcars without another TTC source.

`timetable.json` is subway and LRT only, 81 KB.
`patterns[id].runs` are seconds from the start of a trip to each boarding station, `null` where it does not stop.
`patterns[id].trips[service]` is flat: trip start in seconds, run number, next trip. Starts can pass 24:00. Holidays are in `services[].add` and `drop`.

**Timetable updates**: `timetable.yml` runs every morning and puts tested, changed files on the `timetable-data` branch. The app
fetches `timetable.json` twice a day, and the other two only when that one is newer. It checks everything in them
(`TimetableUpdate.swift`, `Surface.swift`, `TripTable.swift`) before saving them. A failed or bad
download changes nothing. The dates inside decide which timetable is used, so a new one waits for its first day.
- If the repo goes private, updates stop: the app uses what it has until that ends, then says it has no times. If it is renamed,
  GitHub answered at the old address of another renamed repo on 1 January 2027, but change the address in `TransitClient` too.
- Older copies of the app read the same files. If a format has to change, publish it under a new name and keep the old one.
- If a line gains or loses a station, change `network.json` first. Copies of the app with the old map refuse the new file.

**Licence**: the City's Open Government Licence – Toronto asks for the sentence "Contains information licensed under the Open
Government Licence – Toronto.", a link to the licence where possible, and no suggestion of official status. Settings > About has both.

**GO and UP Express** need a free Metrolinx key: `api.openmetrolinx.com/OpenDataAPI/Help/Registration/en`.

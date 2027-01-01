# Working in this repo

## Commands
- `Tools/check.sh` runs engine tests and type-checks every screen without a Mac. First run installs Swift (about 2 min).
- `Tools/check.sh types` is types only, about 4 seconds. Use it after each edit.
- Mac build: put `[build]` in a commit message, or `[build][shots]` to also get simulator screenshots.
  Batch changes first. `[build][testflight]` on main also sends it to TestFlight.
- TestFlight keys live only in the `testflight` GitHub environment. This repo is public: never print or commit them.

## Map (lines)
| File | Holds |
| --- | --- |
| Core/Network.swift (171) | stations, lines, patterns, stops, step-free list, geometry |
| Core/Trains.swift (91) | position estimator and tracker |
| Core/Planner.swift (84) | trip planner (Dijkstra, rapid transit only) |
| Core/Feeds.swift (188), Protobuf.swift (64) | GTFS-Realtime decoding |
| Core/TransitClient.swift (215) | every network request, with a short cache |
| Core/Places.swift (61) | Explore entries |
| App/AppModel.swift (257) | all app state, polling, saved settings, navigation |
| Map/TransitMapView.swift (330) | MKMapView layer, markers, camera |
| Map/MarkerArt.swift (152) | marker drawing |
| Screens/Components.swift (221) | shared views: bullets, times, tile sign, pickers |
| Screens/*Screen.swift | one file per tab |
| Tests/…/CoreTests.swift (245) | all tests; fake TTC in `testClient` |
| Tools/AppleStubs | stand-ins for Apple frameworks, used only by check.sh |

`Vitrolite/` is a synchronized Xcode folder: new files join the app automatically. Never edit project.pbxproj to add one.

## Conventions
- `Core` imports only Foundation, so it runs on Linux and inside a widget. Logic goes there, with a test.
- Views get state from `@Environment(AppModel.self)`. Network calls go through `TransitClient`, never from a view.
- Train position is minutes of running time from the start of the line, not distance.
- A nil platform reading means "no answer"; an empty one means "no trains". Keep them different on screen.
- Plain words on screen, no jargon. Line numbers always shown, because colour must not carry meaning alone.
- Using a new Apple API? Add its signature to Tools/AppleStubs, from Apple's documentation, not from memory.

## Traps already hit
- `.task` on a `Group` runs once per row. Attach it to a stack.
- Two sheets cannot be up at once. Open the second from the first one's `onDismiss`.
- "4 min" means 4.0 to 4.99. The estimator uses 4.5.
- Step-free trips may ride through a station without elevators. Only boarding, leaving and changing need them.
- Resources/stops.json is 640 KB. Query it with a one-line script; do not read it.

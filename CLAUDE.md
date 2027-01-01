# Working in this repo

## Commands
- `Tools/check.sh` runs engine tests and type-checks every screen without a Mac. First run installs Swift (about 2 min).
- `Tools/check.sh types` is types only, about 4 seconds. Use it after each edit.
- Mac build: put `[build]` in a commit message, or `[build][shots]` to also get simulator screenshots.
  `[build][shots=vehicles]` takes only the pictures with that word in their name, which is much quicker. `[shots=trip|saved]` takes either.
  Batch changes first. `[build][testflight]` on main also sends it to TestFlight.
- City files: put `[data]` in the message of a push that changes one of their Tools scripts, and GitHub rebuilds and commits them to your branch.
- `REPLAY_LOG=trains.jsonl swift test --filter testReplayRecording` scores the train positions. Recordings come from the Record trains workflow.
- TestFlight keys live only in the `testflight` GitHub environment. This repo is public: never print or commit them.

## Map (lines)
| File | Holds |
| --- | --- |
| Core/Network.swift (190) | stations, lines, patterns, stops, step-free list, geometry |
| Core/Trains.swift (95) | position estimator and tracker |
| Core/JourneyPlanner.swift (163) | plans a trip: options, step-free, live first ride. Start here for anything about trips |
| Core/TripSearch.swift (355) | the RAPTOR search, which vehicles to catch, and live vehicles matched to the timetable (`LiveStart`) |
| Core/TripBoard.swift (143) | the timetable ready for searching, and walks between stops |
| Core/Journey.swift (117) | a planned trip: walks and rides with every stop and time; `TripEnd` is where it starts or ends |
| Core/AvoidedLines.swift (36) | lines a trip may not use, and the words for them |
| Core/TripLook.swift (150) | what a trip card says: waits, bus bays, countdown, alerts for a trip, and places near someone |
| Core/TripFocus.swift (135) | what the map shows for one trip: marked places, its own stops, and which trains and buses matter |
| Core/Fares.swift (88), Screens/FareSection.swift | TTC prices with the date checked, and how many fares a trip can cost |
| Core/Planner.swift (100) | older planner (Dijkstra, rapid transit only), for days no timetable covers |
| Core/StopNumbers.swift (72) | which of the TTC's two sets of stop IDs the arrivals feed uses |
| Core/Feeds.swift (212), Protobuf.swift (64) | GTFS-Realtime decoding |
| Core/Elevators.swift (67) | elevator outages: which station, which trips |
| Core/TransitClient.swift (317) | every network request, with a short cache; `load(platforms:)` picks the subway source |
| Core/SubwayBackup.swift (57) | the official subway feed, used when `ntas` fails |
| Core/AlertWatch.swift (129) | alerts for chosen lines and routes: which, when, never twice, and the words of a notification |
| Core/RideAlong.swift (349) | a trip under way: stage, following the vehicle, reminders, and what the Lock Screen shows |
| Core/LineCheck.swift (89) | lines whose live times stopped changing: the `live-lines` branch, overruled by what the phone saw |
| Core/FreezeWatch.swift (58) | how the phone itself sees a line stop or move again |
| Core/Places.swift (61) | Explore entries |
| Core/Timetable.swift (86) | scheduled departures, for when nothing live answers; data from Tools/refresh.py |
| Core/TimetableUpdate.swift (103) | checks, combines and saves downloaded timetables |
| Core/Surface.swift (90) | stops, route names, night stops and streetcar lines for a day; `CityStore` keeps downloads |
| Core/TripTable.swift (127) | every scheduled trip, for planning |
| Core/NightBuses.swift (100) | closed subway or failed feed (`SubwayState`), and Blue Night routes near a place |
| Core/Spoken.swift | Siri's sentences, routes as people say them, a station's own stops, scheduled buses, and `within` (a time limit) |
| Intents/Actions.swift | the Siri and Shortcuts actions, their ready-made phrases, and opening the app at a place |
| Intents/Entities.swift | the stops, lines and destinations those actions take, and the Spotlight index |
| Intents/Assistant.swift | data for answering without a screen; uses `AppModel`'s when the app is open |
| Intents/AnswerView.swift, AnswerGallery.swift | the card beside Siri's words; `-answers YES` asks the real actions with live data (debug only) |
| Core/Clock.swift (22) | clock times in Toronto |
| Core/StationBoard.swift (183) | everything the widget shows, worked out in advance, and its loader |
| Core/Colours.swift (43) | line colours and the contrast sum |
| App/LineAlerts.swift (160) | permission, background checks and notifications; runs without `AppModel` |
| App/RideCompanion.swift (149) | the ride-along's polling, notifications and Live Activity |
| App/AppModel.swift (476) | all app state, polling, saved settings, navigation |
| Screens/NightScreen.swift (150) | night buses, and the note that explains why there are no trains |
| Map/TransitMapView.swift (330) | MKMapView layer, markers, camera |
| Core/VehicleMarks.swift (36) | each vehicle's picture, when it shows, and where its pointer sits |
| Map/MarkerArt.swift (174) | marker drawing |
| Screens/PlanScreen.swift (310) | the trip form, the time sheet, and planning again every minute |
| Screens/JourneyCard.swift (320) | the trip card and its parts: `TripBar`, `JourneySteps`, `TripAlerts`, `SourceLabel`, `RouteBadge` |
| Screens/EndPicker.swift (145), App/PlaceSearch.swift (56) | choosing where a trip starts or ends; address search by Apple Maps |
| Screens/TripPanel.swift (100) | the trip's summary and steps over the bottom of the map |
| Screens/Components.swift (283) | shared views: bullets, times, tile sign, pickers |
| Screens/*Screen.swift | one file per tab |
| Widget/BoardView.swift (208) | how the widget looks; `-widgets YES` shows every size in the app (WidgetGallery.swift, debug only) |
| VitroliteWidget/VitroliteWidget.swift (121) | the widget extension: settings, timeline, sizes |
| Widget/RideView.swift, VitroliteWidget/RideLiveActivity.swift | the ride-along on the Lock Screen and in the Dynamic Island |
| Tests/…/CoreTests.swift (364) | all tests; fake TTC in `testClient` |
| Tests/…/Replay.swift (197) | scores the estimator against a recording from Tools/log_trains.py |
| Tests/…/RideReplay.swift | scores ride-along reminders against a recording; run it after any change to how trains are followed |
| Tests/…/TripSearchTests.swift | the search against brute force; after changing it, run the 500 trips named there |
| Tools/AppleStubs | stand-ins for Apple frameworks, used only by check.sh |

`Vitrolite/` is a synchronized Xcode folder: new files join the app automatically. Never edit project.pbxproj to add one.
`Vitrolite/Core` joins the widget automatically too. Any other app file the widget needs is listed once in project.pbxproj, under
"App files the widget also uses", and in `Tools/check.sh`.
`Config/Info.plist` holds only what build settings cannot: background modes and task names. Xcode merges the rest in.

## Conventions
- `Core` imports only Foundation, so it runs on Linux and inside a widget. Logic goes there, with a test.
- Views get state from `@Environment(AppModel.self)`. Network calls go through `TransitClient`, never from a view.
- Train position is minutes of running time from the start of the line, not distance.
- The TTC's rail countdowns list trains that never come, and run slow while trains are held. Do not tell trains apart by their place in the list.
  A countdown jumping up from 0 is the reliable sign: a train left.
- A nil platform reading means "no answer"; an empty one means "no trains". Keep them different on screen.
- Plain words on screen, no jargon. Line numbers always shown, because colour must not carry meaning alone.
- Using a new Apple API? Add its signature to Tools/AppleStubs, from Apple's documentation, not from memory.

## Apple design (applies to every new screen)
Source: developer.apple.com/design/human-interface-guidelines. Add `.md` to a page's address to read it without JavaScript.
- Standard SwiftUI controls first. Floating controls use `.floating(in:)`; never glass inside lists or cards.
- Red text and buttons use the accent colour, never `Color.streetcar`, which is unreadable in dark mode.
- Text contrast 4.5 or more in light and dark. `testTextColoursMeetApplesContrastMinimum` checks the shared colours.
- Tap targets 44 points, never under 28. Every icon button has an accessibility label.
- Details plus a time in one row: use `SplitRow`, so the largest text sizes still fit.
- Any animation of our own stops when Reduce Motion is on.
- Title Case for titles, section headers and buttons; sentences for messages. Sheets have a Close or Cancel button, top left.
- Check `[shots]` in light, dark and large before calling a screen done.

## Apple versions
- iOS 27 and newer only (peter, 1 January 2027), built with Xcode 27 on GitHub's standard `xcode-27` machine, which is free while the repo
  is public. Apple takes only builds made with the iOS 27 tools from April 2027. Do not add `#available` for anything older.
- The workflow names Xcode 27.3 itself, because the machine opens 27.1 by default.

## Traps already hit
- A new iOS 27 simulator shows blank screens for its first five minutes or so. The workflow looks again until a picture has something in it.
- Two files may not share a name, even in different folders.
- Phones download from the `timetable-data` and `live-lines` branches. Never delete or rename them, or change a file's format there: publish a new name.
- Tests that name a date use `CoreTests.january`, not the bundled timetable. A test that only fits today's City data stops every update.
- A feed can answer on time with frozen values. An answer alone does not prove that times are live; see "Stopped lines" in FEEDS.md.
- In the widget's settings types, one property per line: Apple's intents tool fails on `let a: A, b: B`, and only on a Mac.
- The widget cannot see the app's saved settings or files. That would take an App Group, which is one more thing to register.
- One `ToolIntent` turns off every ready-made Siri phrase on phones with the new Siri. A new action with a phrase has to be a `ToolIntent` too.
- Siri's answers may run with no screen and no `AppModel`. Take data from `Assistant.data()`, and never ask iOS a permission question there.
- GitHub's Mac has Xcode 27.3 but no iOS 27.3 simulator, so the minimum stays 27.0 and newer calls need `@available`.
- On a simulator's Home Screen the widget stays grey unless the app is signed: build with `CODE_SIGN_IDENTITY=-`, not
  `CODE_SIGNING_ALLOWED=NO`. Unsigned, iOS cannot hand the widget its settings. `-widgets YES` works either way.
- A bare `Divider` inside a button or link label draws vertically. Wrap it in a `VStack`.
- `.foregroundStyle(.secondary)` inside a button is pale red, not grey. Use `Color.secondary`.
- `.task` on a `Group` runs once per row. Attach it to a stack.
- Two sheets cannot be up at once. Open the second from the first one's `onDismiss`.
- "4 min" means 4.0 to 4.99. The estimator uses 4.5.
- Step-free trips may ride through a station without elevators. Only boarding, leaving and changing need them.
- An accessibility alert's platform IDs can include the wrong station. Use `network.stations(for:)`, never the title text.
- A stop's `id` is its pole number, not the feed's ID. Use `feedID(_:)` with the set `StopNumbers` found, or another stop's times appear.
- Resources/surface.json is 720 KB and trips.json 2.4 MB. Query them with a one-line script; do not read them.

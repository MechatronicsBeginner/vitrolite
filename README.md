# Vitrolite

Live Toronto transit for iPhone and iPad, in Swift: subway and LRT trains, streetcars, buses and Bike Share.
SwiftUI screens, Apple Maps, no third-party code, no server, no API key. iOS 27 or newer. Answers Siri, Shortcuts and Spotlight.
Named after the glass tile in the original 1954 subway stations.

## What it does

| Tab | What you get |
| --- | --- |
| **Map** | Trains, streetcars, buses and Bike Share docks on Apple Maps, each layer switchable |
| **Arrivals** | A line diagram with every station and the trains moving along it |
| **Plan** | Trips by subway, LRT, streetcar, bus and Blue Night routes, from an address, a station, a stop or where you are. Live times for the first ride, and a step-free filter that avoids stations with an elevator out |
| **Explore** | Places to eat, see and go out, sorted by the station you get off at |
| **Saved** | Starred stations and stops, a stop finder, service alerts, notifications for your subway lines, streetcars and buses, and line colour settings |

## Status

Early and in progress. It builds with Apple's compiler, and all five tabs have opened with live data in the iPhone
simulator. It has **not** been installed on a real phone yet, is not on the App Store, and its train positions have not
been compared against real trains.

| Next up (planned, not built) | |
| --- | --- |
| Check the train estimator against reality | Fares |
| Ride-along with "get off next stop" | GO Transit and UP Express |

Details and what counts as done: [docs/ROADMAP.md](docs/ROADMAP.md).

## Put it on your iPhone from Windows

The app reaches the phone through Apple's TestFlight. Setup happens once, all of it in a browser:

1. **Join** the [Apple Developer Program](https://developer.apple.com/programs/enroll/): 99 USD a year, age of majority,
   Apple Account with two-factor authentication.
2. **Register the app.** At developer.apple.com, Identifiers, add the App ID `io.github.mechatronicsbeginner.vitrolite`, and a
   second one for the widget, `io.github.mechatronicsbeginner.vitrolite.widget`. Neither needs any capability ticked.
   In App Store Connect, Apps, add a new iOS app with that ID. Its name there must be unique on the App Store.
3. **Make a key.** In App Store Connect, Users and Access, Integrations, click Request Access. Apple reviews the request,
   so do this early. Once approved, generate a team key with the Admin role; lower roles have been refused when signing
   this way. The `.p8` file downloads once. Anyone holding it controls the account.
4. **Store it.** In this repo's Settings, Environments, make `testflight`, limit it to the `main` branch, and add the
   secrets `ASC_KEY_P8` (the file's whole text), `ASC_KEY_ID`, `ASC_ISSUER_ID` and `APPLE_TEAM_ID`. Never commit them.
5. **Add yourself** as an internal tester in the app's TestFlight tab, and install TestFlight on the iPhone.

For each build: Actions tab, **Build**, Run workflow on `main`, tick TestFlight. Builds last 90 days.

With a Mac: open `Vitrolite.xcodeproj` in Xcode 27 or newer, pick your team, press Run.

## What is real

| Shown | Source | |
| --- | --- | --- |
| Subway and LRT arrivals | `ntas.ttc.ca`, then `gtfsrt.ttc.ca` if it fails | the TTC's own predictions; the second has gaps, and the app says when it is in use |
| Subway and LRT positions | worked out from those arrivals | **estimated** |
| Buses, streetcars, stop arrivals, alerts | `gtfsrt.ttc.ca` | GPS and TTC predictions |
| Bikes | Bike Share Toronto GBFS | real counts |

Nothing is simulated. If a feed stops answering, the app says so instead of filling the gap.

## How train positions work

The TTC publishes no GPS for trains, only "next train in 4, 8, 12 min" at each platform. `Core/Trains.swift` runs the
timetable backwards: if a platform is 30 minutes along the line and a train is 4 minutes away, it is at the 26 minute mark.

- **Counting once.** Every platform ahead of a train reports it, so each platform only counts trains between itself
  and the previous platform asked.
- **Rounding.** "4 min" means 4.0 to 4.99, so 4.5 is used. Without this every train sits half a minute too far ahead.
- **Jitter.** Whole-minute readings jump, so positions are blended: `new = predicted + 0.35 * (measured - predicted)`.
  Raise the gain to react faster, lower it for smoother motion.

The tests hide trains at known positions behind rounded predictions and check they are found again. The average error
is 5 to 9 seconds there. Real error is larger, because real trains wait in stations and slow down.

## Layout

    Vitrolite/Core       the engine: feeds, train estimator, trip planner, networking. No UI.
    Vitrolite/App        app state, colours, location
    Vitrolite/Map        Apple Maps layer and marker drawing
    Vitrolite/Screens    SwiftUI screens
    Vitrolite/Resources  stations, running times, timetables, 9,224 stops, icon
    Tests                engine tests
    Tools/check.sh       tests and type checks without a Mac
    docs/ROADMAP.md      what comes next
    docs/FEEDS.md        the live feed formats

## Known limits

- Trip plans follow the TTC timetable, with live times for the first ride only. They leave out detours and closures after that.
- Walks in trip plans are estimates: 1.3 times the straight line, at 4.5 km/h. Real paths, hills and station exits are not known.
- On a day the timetable in the app does not cover, only subway and LRT trips that leave now can be planned.
- Address search needs a connection. Apple Maps gets the typed words, not your location.
- GO Transit and UP Express are not included. Metrolinx requires registering for an API key.
- Step-free information is in `Core/Network.swift`, checked on 1 January 2027 against the TTC's rail map of 10 December
  2026. Only Islington, King (both due in 2027) and Old Mill (2028) are not step-free; update the list when they open.
- An elevator outage rules out the whole station, even if another elevator there still works.
- `ntas.ttc.ca` is public but undocumented, and can change without notice.
- Stations and running times are from November 2026, bus and streetcar stops from the City's file of 31 December 2026.

## Credits

Contains information licensed under the Open Government Licence – Toronto. Station order and running times come from the
City's TTC timetable, as extracted by github.com/32teeth/live-streetcar-subway-ttc (CC BY-SA 4.0); stops come from the City's
timetable itself, with their older IDs and the route names via github.com/lucasygu/ttc (MIT). Not affiliated with the TTC.

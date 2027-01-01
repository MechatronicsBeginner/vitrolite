# Vitrolite

Live Toronto transit for iPhone and iPad, in Swift: subway and LRT trains, streetcars, buses and Bike Share.
SwiftUI screens, Apple Maps, no third-party code, no server, no API key. iOS 17 or newer.
Named after the glass tile in the original 1954 subway stations.

## Put it on your iPhone from Windows

1. **Build.** Put `[build]` in a commit message, or run **Build** from the repo's Actions tab. One of GitHub's Macs
   builds it and puts `Vitrolite.ipa` on the Releases page.
2. **Install.** On the PC, install iTunes and iCloud from apple.com (not the Microsoft Store), then Sideloadly from
   sideloadly.io. Plug in the iPhone, drag in `Vitrolite.ipa`, enter an Apple ID, press Start.
3. **Trust.** On the iPhone: Settings, General, VPN & Device Management, your Apple ID, Trust.
   Then Settings, Privacy & Security, Developer Mode, on.

Sideloadly is not made by Apple and needs an Apple ID sign-in, so a spare Apple ID is the safer choice. With a free
Apple ID the app must be re-signed every 7 days; Sideloadly can do that by itself over Wi-Fi.

With a Mac: open `Vitrolite.xcodeproj` in Xcode 16 or newer, pick your team, press Run.

## What is real

| Shown | Source | |
| --- | --- | --- |
| Subway and LRT arrivals | `ntas.ttc.ca` | the TTC's own predictions |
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
    Vitrolite/Resources  stations, running times, 9,109 stops, icon
    Tests                engine tests
    Tools/check.sh       tests and type checks without a Mac
    docs/ROADMAP.md      what comes next

## Known limits

- Trip plans cover the subway and LRT only. Adding buses and streetcars needs the full TTC timetable and a
  schedule-based router such as RAPTOR.
- GO Transit and UP Express are not included. Metrolinx requires registering for an API key.
- Step-free information is in `Core/Network.swift`, checked on 1 January 2027. College, King and Museum were due to get
  elevators by the end of 2026; update the list when they open.
- `ntas.ttc.ca` is public but undocumented, and can change without notice.
- Stations and running times are from November 2026, bus stops from March 2026.

## Credits

Contains information licensed under the Open Government Licence – Toronto. Station order and running times come from the
City's TTC timetable, as extracted by github.com/32teeth/live-streetcar-subway-ttc (CC BY-SA 4.0); stops and routes via
github.com/lucasygu/ttc (MIT). Not affiliated with the TTC.

# Roadmap

One item per chat, in order. Each lists what must be true to call it done. Size: S is one sitting, M a few, L is staged.

| # | Item | Size | Status |
| --- | --- | --- | --- |
| 1 | First build on the phone | S | builds on a Mac; install needs an Apple Developer account |
| 2 | Check the estimator against reality | M | recorder and replay built; first rush-hour recording due 4 January 2027 |
| 3 | Live elevator outages | S | checked in the simulator against a real outage |
| 4 | Home Screen widget | M | built; refresh timing and the Lock Screen need a phone |
| 5 | Ride-along with "get off next stop" | M | built; reminders with the phone locked need a real ride, and a weekday recording is due 4 January 2027 |
| 6 | Timetable data pipeline | M | built and updates itself, buses and streetcars included; load time on a phone waits for TestFlight |
| 7 | Bus and streetcar trip planning | L | built; speed on a phone and walking times need a real trip, and live first rides need a day with a timetable, from 3 January 2027 |
| 8 | GO Transit and UP Express | M | needs Metrolinx key |
| 9 | Alerts for your lines | M | built; how late iOS makes them is unknown until a week on a phone |
| 10 | Fares | S | TTC fares built; GO fares and TTC/GO transfers wait for item 8 |
| 11 | Match Apple's design guidelines | M | checked in the simulator; VoiceOver and Reduce Motion need a phone |
| 12 | Official feed as subway backup | S | built; weekday check of the feed due 4 January 2027 |
| 13 | Follow the TTC's new stop IDs | S | built; the live feed switched on 1 January 2027, and is checked once more on 3 January |
| 14 | Night buses when the subway is closed | S | built; not yet watched at night, due 2 and 4 January 2027 at 3 a.m. |
| 15 | Hide live times that stopped changing | S | built, on the phone and as a GitHub job; GitHub has not started the job by itself yet, and Line 6 moving again has not been seen |
| 16 | Vehicle pictures on the map | S | built; direction pointers need a look on a real phone |
| 17 | Siri, Shortcuts and Spotlight | M | built; nobody has spoken to it yet, which needs TestFlight on an iPhone with iOS 27.3 |
| 18 | Map focused on a planned trip | S | built; dragging the panel and following a real trip need a phone |
| 19 | Trip planning screens | M | built and checked in the simulator; live countdowns and nearby stops need a phone |

## 1. First build on the phone
Push, fix whatever Apple's compiler rejects, review the screenshots, install through TestFlight (setup in the README).
- Mac build green. Installed on the iPhone 16 Pro Max. Every tab opened with live data.
- Five stations compared with ttc.ca at the same minute; differences written down here.
- Map stays smooth with buses on at city zoom.

1 January 2027: Apple's compiler accepted the app unchanged, and all five tabs opened in the simulator with live data.
Some showed "No answer" because the TTC refuses too many requests; the app now asks in batches (see FEEDS.md).
Left: TestFlight upload, install, the five-station comparison, and map smoothness on the phone.

## 2. Check the estimator against reality
Tests only prove it on perfect trains. Log real predictions on a Linux runner for an hour at rush hour, then replay them.
- Reported: how well a position now predicts the arrival 5 minutes later, per line, before and after tuning.
- Gain, gate and polling step chosen from that data, with the numbers recorded in this file. Batched requests make
  asking every platform, not every third, affordable now.
- A trimmed log kept as a test fixture, under 200 KB.

How: the Record trains workflow records and scores. `Replay.swift` says what counts as the truth and what each number means.
The truth comes from the same TTC system as the predictions, so this tests the app's reading of the TTC, not the TTC.

Trial, 35 minutes of holiday service on the morning of 1 January 2027, nothing tuned yet. Minutes, about 5 minutes ahead:

| Line | Typical error | Worst tenth | Within 1 min | Extra trains drawn | Trains not drawn |
| --- | --- | --- | --- | --- | --- |
| 1 | 0.58 | 2.33 | 67% | 19% | 5% |
| 2 | 0.48 | 1.26 | 81% | 16% | 2% |
| 4 (28 checks only) | 0.48 | 1.10 | 86% | 17% | 23% |
| 5 | 0.60 | 1.95 | 70% | 19% | 6% |
| 6 | the feed is frozen, see FEEDS.md | | | | |

- Most extra trains sit beside a real one: the same train, drawn twice. Asking every platform cut them from 18% to 12% overall.
- Gain from 0.2 to 1 and gate from 1.2 to 3 moved the typical error by 0.07 at most, so the way trains are located matters more.
- Nothing changes until rush hour is measured, on Monday 4 January 2027 from 7:15 to 8:20 a.m.

## 3. Live elevator outages
The alerts feed already carries them; the planner ignores them.
- Platform IDs in effect-11 alerts matched to stations. Escalator-only alerts do not block step-free trips.
- Shown on the station page. Step-free trips avoid affected boarding, leaving and transfer stations, and say why.
- If the alerts feed is down, step-free results say outages could not be checked.

1 January 2027: the station named at the start of the alert wins over its platform IDs, because the TTC tags Museum's
alerts with Aga Khan Park & Museum's platforms too. An outage rules out the whole station, even where a second elevator
may still work.

Later that day a real one appeared: Cedarvale's elevator between the Line 5 platform, the Line 1 northbound platform and
the upper concourse. With live data, Cedarvale's sign said "Elevator outage reported", a step-free trip from Dupont to
Keelesdale changed at Eglinton instead and showed the alert, and one from Cedarvale said there was no step-free trip and why.
The alert names the platforms that elevator serves, so blocking only those is possible. It would need a checked list of every
station's elevators: the TTC's wording alone does not say whether another one covers the same trip.

## 4. Home Screen widget
- Small, medium and Lock Screen sizes, fetching the TTC itself through `Core`.
- The station is chosen in the widget's own settings. That avoids needing an App Group.
- Shows arrival clock times, not "3 min", because iOS decides when a widget refreshes and a countdown would go stale.
- Shows the time it was last updated.

Built 1 January 2027: small, medium, the Lock Screen rectangle, and the line above the clock. No circle, which has no room to
say which way a train goes. Each widget has its own station or single direction, and its own colour-blind safe switch.
- It asks the TTC about every 15 minutes, if iOS allows. In between it drops trains as they pass. When a line's live times run out, or are
  30 minutes old, that line changes to the timetable, marked as scheduled. After that it says it is out of date.
- Live clock times are the TTC's whole minutes plus half a minute, so they can be off by a minute even when the TTC is right.
- Left, on a phone: how often iOS really refreshes it, and the Lock Screen, StandBy and tinted looks.

## 5. Ride-along
- Start from a planned trip: current step, next stop, stops left.
- Local notification one stop before changing or leaving, and a Live Activity. No push server.
- Uses train predictions, not GPS, since most of Line 1 and 2 is underground. Says so when it loses the train.
- "Tell Me When to Get Off" is under each planned trip that leaves within the hour. The reminder comes one stop before, and at least 2 minutes.
- iOS gives a closed app no time to look at the TTC, so with the phone locked the reminder uses the last times the app had. The screen says so.
- Scored on the recording of 1 January 2027 (a holiday, 108 rides of 4 and 8 stops, truth from the same TTC system). Typical reminder 2 minutes
  before the stop. Too late for 5% with the app open, and for 2 to 9% with the phone locked. Most of those start at the end of a line.
  Repeat on a weekday: `REPLAY_LOG=trains.jsonl swift test --filter testReplayRides`.
- If that is too weak in use: a push server, or `BGContinuedProcessingTask`, which iOS may stop at any time.
- Left for a real phone: the permission question, a reminder with the phone locked, the Lock Screen changing by itself when the train leaves,
  and whether Focus modes silence it. Getting through a Focus needs Apple's Time Sensitive capability on the App ID.
- iOS removes the Live Activity when the app is next opened after the trip, or after some hours.

## 6. Timetable data pipeline
Everything about scheduled buses and streetcars depends on this.
- First measure: size of the TTC timetable after removing repeats, and load time on the phone. Write both down here
  before choosing between bundling it and downloading it. A private repo cannot serve downloads to the app.
- Built. Every morning `timetable.yml` rebuilds the subway timetable, stops, route names, night buses, streetcar lines and all trips.
  The app downloads them, checks them and switches on their first day, without a restart.
- `network.json` (subway and LRT stations) stays made by hand, because a new station also needs its name, its place on the map and
  a step-free check. The morning job fails if the City's platforms stop matching it.
- Measured 1 January 2027, subway and LRT only: 6,723 trips, 81 KB (27 KB zipped), so it is bundled.
- Measured the same day, every route: 102,038 trips, 2.4 MB (318 KB zipped). Small enough to do both: `trips.json` is bundled, so
  planning works at once and offline, and newer ones are downloaded. Nothing in the app reads it until item 7.
  Load time: 0.34 seconds on a GitHub Linux machine, in a debug build. A phone waits for TestFlight.
- Built. The app downloads the newest timetable, twice a day at most, so the fallback outlives the bundled one, which ends on
  13 February 2027. See "Timetable updates" in FEEDS.md. Proven only when the City posts the next one, about 11 February.
- Built. Subway fallback: when every live subway source fails, station pages show the timetable's next trains, marked
  "scheduled, not live". Scheduled times never move trains on the map and never mix with live ones in a list.
  It switches back by itself when live times return. Holidays use the timetable's own exceptions (`calendar_dates.txt`).

## 7. Bus and streetcar trip planning
- RAPTOR in `Core`, replacing Dijkstra for mixed trips, with walking between nearby stops.
- Start from an address, a saved place or "here".
- Choices: fastest, fewest transfers, least walking, step-free.
- Live delays applied to the first leg. Blue Night routes work after 1:30 a.m.
- Overnight: the TTC's Blue Night Network map (10 December 2026) has 35 routes, 300 to 396. They are separate routes, not
  late runs of the day ones: 307 Bathurst is a bus though 511 is a streetcar, and 300 and 334 stand in for Lines 2 and 5.
  Trips between about 1:30 and 5 a.m. belong to the day before in the timetable, with times past 24:00.
- Check route lists against that map, not the System or Downtown maps of 20 December 2026, which show holiday service.
- Checked against a slow brute-force search on 500 random trips. Under 300 ms on the phone.

1 January 2027, built:
- The search agreed with brute force on all 500 random trips, half of them step-free, up to five rides. Average 6 ms, slowest 16 ms, in a release
  build on a Linux machine. The first plan also reads the timetable, and that is the slow part: 0.34 seconds in a debug build there.
- "Less Walking", not "least": the least can take hours longer. It counts walking five times over, and arrives at most 30 minutes later.
- A change needs two spare minutes after the walk, one for a train. Where a later bus still leaves three, the plan leaves home later.
- Step-free: the TTC says every streetcar is accessible (ttc.ca, Riding the Streetcar), so the City's marks for streetcar trips are ignored.
  Its marks for stops count, and they rule out most stops on 506 and 512. Not checked against the street.
- Dijkstra stays for days no timetable covers, such as 1 and 2 January 2027: subway and LRT only, and the screen says so.
- Left: a trip on a phone, to check the walking estimates and the time of the first plan.

## 8. GO Transit and UP Express
Register for the key now: approval is manual and can take up to 10 business days.
- Key typed into the app's settings and kept in the Keychain. Never in the repo.
- GO and UP trains on the map, departures at their stations, and alerts. Works without a key by hiding the layer.
- Metrolinx's licence read first; its limits on branding and sharing noted here.

## 9. Alerts for your lines
Without a server, iOS chooses when the app may check in the background, so alerts can be late.
- Pick lines, streetcar and bus routes, days and hours. Checks when iOS allows, and always when the app opens.
- The settings screen says plainly that alerts are not guaranteed.
- If that proves too weak in a week of use, decide then whether a small server is worth it.
- The settings screen lists the background checks iOS allowed in the past 7 days. Judge the week by that number.
- Left for a real phone: the permission question, a check that iOS starts by itself, a banner on the Lock Screen, and a tap on it.
- Elevators are a choice, for stations on the chosen lines. They never count for a bus route, because those alerts name only platforms.
- Streetcar and bus routes since 1 January 2027. Night and express buses are routes of their own and are chosen separately. Surveys never notify.

## 10. Fares
- Cost per trip option, with transfers between TTC and GO, sourced from official pages and dated.

1 January 2027, the TTC half:
- Prices and rules come from ttc.ca/Fares-and-passes, read that day, and live in `Core/Fares.swift`. They are typed in, so a fare change needs an
  app update. The screen gives the date they were checked.
- One fare covers a trip unless a tap may come over two hours after the first. Then the card says "up to" two fares, because the data does not
  say which stations let you change from a bus without tapping.
- Not counted: the monthly cap of 47 paid trips, which the app cannot see, and free-ride days.
- Left: GO fares and One Fare transfers, with item 8.

## 11. Match Apple's design guidelines
Every screen follows the Human Interface Guidelines. The standing rules are in CLAUDE.md under "Apple design".
- Readable in light, dark and very large text, shown by simulator screenshots.
- Left for a real phone: VoiceOver, Reduce Motion, tap comfort, and Increase Contrast.
- Left for a Mac: a layered Liquid Glass icon, which needs Apple's Icon Composer. Flat dark and tinted icons are in.

## 12. Official feed as subway backup
The order is `ntas`, then the TTC's official feed, then the timetable (item 6).
- When `ntas` fails, times and trains come from the official feed, and the screen says some may be missing.
- Empty, old or stuck answers never show as live times or as "no trains".
- The app returns to `ntas` by itself.
- Both seem to share one TTC system, so this covers an `ntas` outage, not a wider one. The timetable covers that.
- Checked on a weekday: gaps and agreement measured again, and recorded in FEEDS.md.

## 14. Night buses when the subway is closed
- "Closed" needs the live source to answer with no trains and the timetable to have a gap of over 90 minutes. A failed feed is
  reported as failed, and only adds what the timetable says. No trains while the timetable has some is reported as just that.
- Station pages, the map, Arrivals and Plan then lead to the Blue Night routes nearby, with live times and no scheduled ones.
- `surface.json` lists each night route's stops, not its times. It is rebuilt every morning.
- Left: what `ntas` really answers overnight, seen at 3 a.m. Planning a night trip is item 7.

## 16. Vehicle pictures on the map
- Close up, each vehicle is a badge: Apple's train, streetcar or bus picture, the line or route number, and a pointer for direction.
- Further out it shrinks to a small arrowhead, or a dot when the TTC sends no direction. A selected vehicle keeps its picture.
- The layer menu uses the same pictures, so it doubles as the key to the map.

## 17. Siri, Shortcuts and Spotlight
- Actions: next arrivals, service alerts, plan a trip, start a trip (Lock Screen countdown and reminders), and two that open the app.
- Plan a trip takes a time to leave, a time to arrive by, or both. When nothing arrives in time it says so, then gives the soonest trip.
- They answer without opening the app. The TTC gets 5 seconds, then the timetable answers and says it is scheduled.
- The new Siri takes requests in people's own words. Apple's developer preview allows that from iOS 27.3 on a phone with Apple Intelligence,
  in builds from Xcode and for TestFlight's internal testers only. App Store submissions open in spring 2027. Checked 1 January 2027:
  developer.apple.com/documentation/appintents/siri-ai-developer-preview
- Older Siri, Shortcuts, Spotlight and the Action Button work for everyone, with phrases that include "Vitrolite".
- Left for a phone: real questions by voice, whether iOS gives a background action the location ("Where are you starting from?" is the
  fallback), speed when the app was not running, Spotlight results, and the Lock Screen countdown when Siri starts a trip.
- Not done: Apple's Maps actions ("Take me home"). Its `startNavigation` fits "start a trip", and Siri knows its phrases already.
  Look at it once the actions above work by voice.

## 19. Trip planning screens
From peter's design review of 1 January 2027.
- Trips open as short cards to compare. A tap shows every step, with each wait on a line of its own, and the bus bay where the TTC names one.
- Arrive By finds the trip that leaves latest and still gets there. It searches forward at several start times instead of backward in time.
- "Live", "Scheduled" and "Usual average" each have an icon and a word. Only live times count down. There is no "minutes late", because the
  feed does not say which timetable trip a vehicle is on, so lateness would be a guess.
- Alerts for a trip's routes sit on its card in the TTC's own words, also ones that begin before a later trip. Surveys are left out.
- The place picker goes from here, saved and recent to what is nearby. Walks are estimates.
- Avoid Lines keeps a trip off any subway, LRT or streetcar line, and off a streetcar's Blue Night route. It is not remembered after the
  app closes, because a forgotten filter would quietly make every trip worse. Bus routes cannot be avoided yet.

## 18. Map focused on a planned trip
- Other lines fade to 15%. Other stations, stops and vehicles are hidden. "Only This Trip" in the layer menu brings them back.
- Start, changes and end have their own marks and names. Walks are dashed straight lines, not streets.
- Vehicles: the next three trains, buses or streetcars to each stop where the rider gets on, from an hour before. Once a ride
  starts, also those further along it. Buses are matched by the TTC's predicted stops, not by route number.
- The summary sits over the bottom of the map. Opened, it lists the steps, and tapping one moves the map there.
- If the buses' feeds fail, the panel says so and shows none.

## Not doing
- Points, coupons and partner deals: they need businesses and a server, and add nothing to getting around.
- Shared "hidden gems": needs accounts and moderation.
- Crowding guesses for trains: the TTC publishes none, so any number would be invented.

## 13. Follow the TTC's new stop IDs
Background in FEEDS.md. Wrong times at the right stop would look live and break the "real data only" rule.
- The stop list rebuilt from the City's file, keeping the old ID beside the new one. On 1 January 2027 that added 299
  stops and dropped 184.
- The app works out which IDs the live feed is using from the distance between each trip's stops. If neither set fits, stop
  pages say so and show no times.
- Saved stops survive the change, matched by pole number.
- Checked against the live feed again on 3 January 2027, when the timetable starts, and the result recorded in FEEDS.md.

## 15. Hide live times that stopped changing
Found 1 January 2027 on Line 6, whose times from the TTC were frozen. See "Stopped lines" in FEEDS.md.
- A stopped line shows timetable times marked "scheduled, not live", says why, and has no trains on the map.
- Every line is watched from outside the app, because nobody sees a freeze in the ten seconds they look.
- It switches back by itself. Check that when Line 6 recovers, and compare its times with real trains once.

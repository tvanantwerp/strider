# Treadmill Controller: design

Date: 2026-12-04
Status: approved by the owner on 2026-12-04

## What this is and why

A small Mac menu bar app that controls a KingSmith WalkingPad MC11 treadmill and records each walk, so the owner never needs KingSmith's phone app.

The owner walks on the treadmill at a standing desk while working on the Mac, with the screens right in front of them. They want three things:

1. **Fine speed control from the Mac.** This includes keyboard shortcuts that work in any app, so they never have to leave their work.
2. **A live view** of speed, time, distance, steps and heart rate.
3. **A local record of every walk** they can go back and read. The main reason: they wear a Garmin Forerunner 255 and a Garmin HRM-Pro+ chest strap while walking, and the watch often gets the distance wrong. They correct it by hand in Garmin Connect, using the treadmill's distance. Nothing needs to sync anywhere.

### Goals

- Read and control the treadmill over Bluetooth, from a native Mac app.
- Read heart rate and step cadence from the Garmin chest strap at the same time, when it's in range.
- Save every walk locally, with enough detail to answer "how far did I actually walk?" later.
- Show miles by default, with a setting to switch to metric.

### Non-goals

- Apple Health, Garmin Connect, Strava or any other sync.
- An iPhone or iPad version.
- Workout programs, intervals, goals or coaching.
- Incline. The MC11 doesn't have it.
- App Store distribution. This is built and run on the owner's own Mac.

### Anti-goals: failure even if it "works"

- **The belt must never do anything the owner didn't ask for.** The app never starts the belt or changes its speed by itself: not on launch, not on reconnect, not after a crash.
- **Garmin must keep working.** The app must not take the chest strap away from the Forerunner watch. Today's test showed both can stay connected at once.
- **No heavyweight app.** It sits in the menu bar all day, so it should be light on memory, CPU and battery.

## How we'll build it (approaches)

| Approach | Trade-off | Chosen? |
|---|---|---|
| **Native Swift app** (SwiftUI + Apple's Bluetooth library, CoreBluetooth) | Looks exactly like the approved mockups because they *are* standard Mac controls. Menu bar panel, launch at login, Bluetooth permission and shortcuts that work in any app are all built in. Small and light. The only downside: Swift is less familiar to the owner if they want to tinker later. | **Yes** |
| Web-tech desktop app (Electron or Tauri, with pnpm) | Familiar web stack, but much heavier for a menu bar tool. Looking truly native takes effort, and the third-party Bluetooth add-ons are the least reliable part on macOS. | No |
| Python app built on the test scripts (bleak, with uv) | The Bluetooth code already works, but Python's menu bar tools only make plain text menus, not the approved panel. Packaging as a real Mac app and shortcuts that work in any app are awkward. | No |

The owner chose the native Swift app.

## What we already know about the hardware

All of this was confirmed on 2026-12-04 with throwaway Python scripts while the owner walked.

### The treadmill (WalkingPad MC11)

- It advertises as **`KS-AP-MC11`**. It uses the standard Bluetooth **Fitness Machine Service** (known as FTMS, service `0x1826`). Firmware is `J41_V301.08.14`.
- **Live data** comes from the Treadmill Data characteristic (`0x2ACD`), as notifications about once per second. The flags are `0x2484`, which means each packet contains, in order:
  - speed: 2 bytes, in units of 0.01 km/h
  - total distance: 3 bytes, in metres, changing in 10 m jumps
  - calories: 2 bytes for the total, 2 bytes per hour, 1 byte per minute (only the total is non-zero)
  - elapsed time: 2 bytes, in seconds
  - **steps**: 3 bytes. This is KingSmith's own addition, flag bit 13, and isn't part of the standard. It climbs about 100 per minute at 2.5 mph, which matches walking.
  - All numbers are little-endian (lowest byte first).
  - Example packet: `84249001a01e003402000000941bcd2d00` = 4.00 km/h, 7840 m, 564 kcal, 7060 s, 11,725 steps.
- **Speed range** (`0x2AD4`): 1.0–12.0 km/h in steps of 0.1 km/h, which is about 0.6–7.5 mph.
- **Control** goes through the Fitness Machine Control Point (`0x2AD9`). You write a command and get the reply as an indication.
  - **Verified:** `00` (ask for control) followed by `02` plus the target speed (2 bytes, 0.01 km/h units) works while the belt is running. Both commands got the reply "success" (`80 xx 01`). The belt reached the new speed within about a second. **No unlock handshake was needed.**
  - **Not yet tested:** start (`07`) and stop/pause (`08 01` for stop, `08 02` for pause).
- **Machine status** (`0x2ADA`) and **training status** (`0x2AD3`) also exist. At rest the training status read `01 0d` ("manual mode").
- **KingSmith's private channels** (services `ffc0`, `fff0`, `24e2521c-…` and `ff00`) sent nothing during the tests. The app does not use them.
- **The treadmill keeps its own counters for the current session.** Time, distance, calories and steps were already at 98 minutes when the app first connected. So the app can join a walk partway through and still record the true totals.
- **Only one Bluetooth connection at a time.** That's fine, since the owner doesn't use the phone app.

### The chest strap (Garmin HRM-Pro+)

- It advertises as `HRMPro+:<number>` with the standard Heart Rate service (`0x180D`) and the standard Running Speed and Cadence service (`0x1814`). The Mac connected to it while the owner's Forerunner was also connected, and both kept working.
- **Heart rate** (`0x2A37`) arrives about once a second.
- **Running speed and cadence** (`0x2A53`) arrives about once a second:
  - Speed is in 1/256 m/s. It read 2.49 mph, matching the treadmill.
  - Cadence was **49 per minute**. That counts one foot, so it's about 98 steps per minute. Over the same stretch the treadmill counted about 100 steps per minute.
  - The strap sends **no step total and no distance** over Bluetooth, only cadence. The app has to add up cadence over time to get a step count.

## What the owner decided

### Interface

The approved mockup is `.superpowers/brainstorm/49349-1796398957/content/final-look-v4.html` in this project. The earlier options are in the same folder.

**Menu bar item.** While walking, it shows a walking figure plus speed and distance, like "🚶 2.5 mph · 4.89 mi". When idle, it shows just the icon.

**Menu bar panel**, opened by clicking the menu bar item:
- **Top:** the current speed in large text, with − and + buttons.
- **Middle:** a 2×2 grid of time, distance, steps and heart rate.
- **A divider, then two buttons:** a red **Pause** on the left (green **Start** or **Resume** when the belt is stopped), and **Show More…** on the right. The left button reads **Resume** while paused, and **Start** before the walk begins. See "What counts as one walk" below.
- **Footer:** small grey connection status, with a dot for each of "Treadmill" and "HRM-Pro+".

**Full window**, opened from **Show More…** and landing on the Now tab. It has a sidebar with three tabs:
- **Now:** the live numbers plus a live chart of speed and heart rate for the current walk.
- **History:** walks grouped by day, newest first. Each day heading shows that day's total distance. Each walk is a card with the distance in large text, then start time, duration, steps and average heart rate in small text. A **Copy** button copies the distance. Clicking a walk opens its full details.
- **Settings.**

**Units:** miles and mph by default, with a setting to switch to km and km/h.

### Steps: which number to trust

- Record **both** step counts for every walk: the treadmill's, and the one added up from the strap's cadence.
- **Show the strap's count**, unless the two differ by too much. Then show the treadmill's count with a ⚠︎ mark.
- The owner wasn't sure what counts as "too far off". Starting point: **more than 10%** of the treadmill's count. In today's 30-second sample they were within about 2%. This should be easy to change once there are a few real walks to compare.
- *(My call)* **When the strap covered only part of the walk**, compare only the stretch where both were connected. If they agree within the limit, the shown count is: the strap's steps for that stretch, plus the treadmill's steps for the rest of the walk. Otherwise, show the treadmill's count with ⚠︎. To make this possible, every per-second sample also stores the treadmill's step counter.

### What counts as one walk

- **A walk ends only when the treadmill is turned off.** Pausing the belt while the treadmill stays on is a break, and the walk carries on when the belt starts again.
- So one walk can cover several stretches of belt movement. The walk's totals are the sum of those stretches.
- If the treadmill's own counters reset during a break, the app adds the next stretch on top of what it already has. It doesn't start a new walk.
- The walk's time is the time the belt was moving, not the time on the clock.

### Treadmill controls

- The owner has **no remote**. The only other controls are the buttons on the treadmill's own panel.
- Speed changes made there must show up in the app right away. They will, because the app shows what the treadmill reports, not what it last sent.

### Heart rate strap

If the strap and the treadmill are both connected at the same time, the owner is wearing the strap for this walk. Record its data with the walk. No prompt is needed.

## Calls made on the owner's behalf

These are my decisions, not the owner's. They're listed so the owner can change any of them.

1. **Telling "turned off" apart from "the Mac lost touch".**
   - The walk ends when the treadmill disappears from Bluetooth while the Mac is awake, and doesn't come back within 2 minutes.
   - If the Mac was asleep or the app wasn't running, the app looks at the treadmill's counters when it reconnects:
     - If they are still counting from where it left off, or show a paused belt with the same totals, it's the same walk.
     - If they are back near zero and the treadmill has been off, it's a new walk.
   - If the app connects partway through a walk, it still records the true totals from the treadmill's counters. Heart rate and strap steps only cover the part where the app was connected.
   - The builder should check on the real treadmill whether it goes to standby by itself after a long pause, and what its counters do across a pause. Then adjust these rules to match.
2. **Speed buttons and shortcuts change speed by 0.1 mph** (0.1 km/h in metric). The treadmill only accepts 0.1 km/h steps, so each mph target is rounded to the nearest 0.1 km/h. Every press must actually change the speed sent; never send the same value twice in a row because of rounding.
3. **Keyboard shortcuts that work in any app**, changeable in Settings. Defaults: speed up `⌃⌥↑`, speed down `⌃⌥↓`, pause/resume `⌃⌥.`. Resume only works from a paused belt. **Starting a new walk has no shortcut by default**, only the panel button, so a stray key press can't start the belt while nobody is on it.
4. **Taking control only when needed.** On some FTMS treadmills, once an app "asks for control", the machine's own controls can stop working until the app lets go, and letting go may stop the belt. So the app does **not** ask for control when it connects. It only asks just before sending a command the owner triggered. **The first test on the real treadmill** (owner present) checks whether the buttons on the treadmill's panel still work after the Mac has taken control, and again after the Mac disconnects. If it doesn't, we come back to the owner before building further.
5. **Start, pause and resume.**
   - The panel button sends pause (`08 02`) and resume/start (`07`). It never sends stop (`08 01`), because turning the treadmill off is how a walk ends.
   - None of these has been tried on the real treadmill yet. The owner must be present and agree before each test.
   - If start or resume doesn't work over Bluetooth, the panel says to use the treadmill's own buttons.
6. **Where history lives.** Walks are saved with Apple's built-in database tool (SwiftData), in the app's folder under `~/Library/Application Support/`. Each walk keeps:
   - its totals
   - both step counts
   - average and maximum heart rate
   - calories
   - a sample every second (speed, distance, treadmill step counter, heart rate, cadence) for the charts and the step comparison
   
   That's about 7,200 samples for a two-hour walk, which is small. Settings has an **Export CSV** button, so the data is never trapped in the app.
7. **Copy copies just the number in the current units**, for example `4.89`. That's what you'd type into Garmin Connect's distance box.
8. **Finding devices.** On first run the app connects to anything named `KS-AP-MC11`, and to the first device offering the standard Heart Rate service with a name starting `HRMPro`. It remembers both, and reconnects to them automatically from then on. Settings has a "Forget devices" button.
9. **Launch at login:** a setting, on by default.
10. **Walk details** (clicking a walk in History) show:
    - distance with a Copy button
    - steps from both sources
    - average and maximum heart rate
    - calories and average speed
    - a chart of speed and heart rate over the walk

## Constraints and practical notes for the builder

- **Tools:**
  - Xcode 26.3 and Swift 6.2 are installed, along with `xcodegen`. Keep the project as an `xcodegen` `project.yml`, so the setup stays readable text.
  - Use the latest versions of any libraries, without pinning to a specific version.
  - The global shortcuts should use the `KeyboardShortcuts` Swift package by Sindre Sorhus, unless something built in does the job.
  - Use Swift Charts for the charts.
- **Bluetooth permission:** the app needs a Bluetooth usage description in its Info.plist. If it is sandboxed, it also needs the Bluetooth device entitlement.
- **Mac sleep or app quit mid-walk:** the treadmill keeps running, controlled by its own panel buttons. When the app reconnects, if the treadmill's counters show the same session is still going, carry on recording the same walk. Gaps in the per-second samples are fine.
- **Testing without walking:**
  - Write the packet-decoding code so it can be tested with the real bytes captured above.
  - Add a pretend treadmill and strap, so the screens can be built and checked without Bluetooth or anyone walking.
  - Test commands that move the belt only with the owner present, and only after asking them.
- **Code comments:** prefer documentation comments on types and functions. Use inline comments only where the code would be truly puzzling without one.

## Left to the builder

- How the code is split into files and modules.
- Exact visual polish within standard macOS look and feel, following the approved mockup.
- How walk boundaries are detected in detail: which mix of machine status, training status and counter resets proves reliable on the real treadmill.
- How strap cadence is turned into a step count, as long as the rule "cadence × 2, added up over time" holds and rounding doesn't build up errors.

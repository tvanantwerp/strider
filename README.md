# Strider

A small Mac menu bar app that controls a KingSmith WalkingPad MC11 treadmill over Bluetooth and keeps a record of every walk. You don't need KingSmith's phone app.

It's built for walking at a standing desk while you work. You can change the speed from the keyboard in any app, watch your numbers live, and go back later to see exactly how far you walked. That last part is handy when a watch gets the distance wrong and you want to fix it by hand.

## What it does

- **Menu bar readout.** While you walk, the menu bar shows a walking figure with your speed and distance, like `🚶 2.5 mph · 4.89 mi`.
- **Quick panel.** Click the menu bar item to see your speed with − and + buttons, plus time, distance, steps and heart rate. There's a button to pause, resume or start the belt.
- **Keyboard shortcuts that work in any app:**
  - Speed up: `⌃⌥↑`
  - Speed down: `⌃⌥↓`
  - Pause or resume: `⌃⌥.`
  - Start a new walk has no shortcut by default, so a stray key press can't start the belt while nobody is on it. You can set one in Settings.
- **Heart rate strap.** Strider reads heart rate from the heart rate monitor you choose in Settings, and steps too from monitors that count them, such as the Garmin HRM-Pro+. Your Garmin watch stays connected to the strap at the same time.
- **Walk history.** Every walk is saved on your Mac. The History tab groups walks by day and shows each walk's distance, time, steps and heart rate. A Copy button copies the distance, ready to paste into Garmin Connect. Click a walk to see its full details and a chart of speed and heart rate.
- **Export.** Settings can save all your walks as CSV files, so your data is never stuck in the app.
- **Miles or kilometres.** Miles and mph by default, with a setting to switch.

The app never starts the belt or changes its speed on its own: not when it opens, not when it reconnects, and not after a crash. Only you do that.

Nothing syncs anywhere. There is no Apple Health, Garmin Connect or Strava link.

## What you need

- A Mac running **macOS 26** or later
- A **KingSmith WalkingPad MC11**. Other treadmills that use the standard Bluetooth fitness machine service might work, but haven't been tried.
- Optional: a heart rate monitor that uses the standard Bluetooth heart rate service, such as a **Garmin HRM-Pro+** chest strap.

## Install

1. Download [Strider.dmg](https://github.com/tvanantwerp/strider/releases/latest/download/Strider.dmg) from the [latest release](https://github.com/tvanantwerp/strider/releases/latest) and open it.
2. Drag **Strider** onto the **Applications** folder.
3. Open Strider from Applications. macOS says it can't check the app for malicious software, because Strider isn't signed with a paid Apple developer certificate. Click **Done**.
4. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to the message about Strider. Confirm with your password or Touch ID.
5. When macOS asks to let Strider use Bluetooth, say yes, or it can't reach the treadmill. If you said no, turn it on in **System Settings → Privacy & Security → Bluetooth**.

Strider has no Dock icon. Look for it in the menu bar.

**Updating.** Strider checks for a new version once a day. When there is one, a red dot appears on the walking figure in the menu bar, and the panel offers to install it. To check now, right-click the menu bar item and choose **Check for Updates…**, or use **Updates** in Settings, where you can also turn off the daily check. Version 1.0 can't update itself, so to get off 1.0, quit Strider and repeat steps 1 to 4 one last time. macOS may ask about Bluetooth once more then.

## Build it yourself

You need **Xcode 26** or later, and **XcodeGen**, which builds the Xcode project from `project.yml`: `brew install xcodegen`.

1. Get the code and go into its folder:

   ```sh
   git clone https://github.com/tvanantwerp/strider.git
   cd strider
   ```

2. Make the Xcode project:

   ```sh
   xcodegen generate
   ```

3. Build the app:

   ```sh
   xcodebuild -scheme Strider -configuration Release -derivedDataPath build/Release build
   ```

4. Copy it into Applications:

   ```sh
   cp -R build/Release/Build/Products/Release/Strider.app /Applications/
   ```

5. Open **Strider** from Applications. An app you built yourself opens without the **Open Anyway** step.

A copy you build yourself doesn't update itself. To update it, pull the latest code and repeat steps 2 to 4. Quit the app before copying the new one over.

## Using it

**Connecting.** Switch on the treadmill, open Settings, and click **Find…** next to Treadmill. Pick yours from the list of nearby treadmills, which shows each one's signal strength. Do the same for a heart rate monitor, if you use one. Strider remembers both and reconnects to them from then on. It never connects to a device you haven't chosen, so it can't take over someone else's treadmill. The heart rate monitor connects only during a walk. Use **Forget** next to a device to stop using it.

The treadmill only accepts one Bluetooth connection at a time, so close KingSmith's phone app if it's open.

**Walking.** Press Start in the panel, or use the buttons on the treadmill. Speed changes made on the treadmill show up in the app right away. Each press of − or + (or the speed shortcuts) changes the speed by 0.1 mph, or 0.1 km/h in metric.

After a pause, the belt restarts at 1.6 km/h (1.0 mph). That's the treadmill's doing, not the app's.

After a pause, the treadmill won't start again until the belt has stopped and a second or two has passed. If you press Resume before then, Strider waits and resumes the belt as soon as the treadmill is ready. The panel says it's waiting, and **Cancel Resume** keeps the belt paused instead. The button stays **Cancel Resume** until the belt moves. Strider stops waiting, and sends nothing, if the treadmill says it stopped or reset, or your Mac goes to sleep.

**What counts as one walk.** The treadmill decides when a walk is over, not the app. A walk ends when you switch the treadmill off, when the treadmill says it was stopped or reset, or when its own counters go back to zero because it has started a new session. Choosing a different treadmill in Settings also ends the walk, so two treadmills' sessions are never saved as one walk. Pausing is just a break, however long it lasts, and the walk carries on when the belt starts again. If your Mac sleeps or the app quits mid-walk, the treadmill keeps going, and the app picks up the same walk when it reconnects.

**Steps.** The app records two step counts: the treadmill's, and one worked out from the strap. It shows the strap's count, unless the two are more than 10% apart. Then it shows the treadmill's count with a ⚠︎ mark. Many treadmills and straps don't count steps. When only one of them does, the app shows that count. When neither does, steps are left out of the screens, and the step columns in the CSV export are left empty.

**The main window.** Choose **Show More…** in the panel to open it. It has three tabs:

- **Now:** your live numbers and a chart of speed and heart rate for the walk in progress
- **History:** your past walks
- **Settings:** units, heart rate zones, keyboard shortcuts, launch at login, your treadmill and heart rate monitor, CSV export, and updates

## Where your walks are kept

Walks are saved in `~/Library/Application Support/Strider/`. To keep a copy somewhere else, use **Export CSV…** in Settings. It saves two files: `walks.csv`, with one row for each walk, and `samples.csv`, with a reading for every second of every walk.

## Reporting a problem

If something doesn't work, please [open an issue](https://github.com/tvanantwerp/strider/issues/new). Strider has only been tried with a WalkingPad MC11 and a Garmin HRM-Pro+, so reports about other treadmills and heart rate monitors are especially welcome. To include the details that help most:

1. Make sure the device is connected. A heart rate monitor only connects during a walk.
2. Try the thing that doesn't work, so its messages are included.
3. Open Settings and click **Copy Device Info** in the Devices section.
4. Paste it into the issue between two lines of three backticks (`` ``` ``), so it keeps its layout.

It copies the versions of Strider and macOS, your devices' names as they give them over Bluetooth (some include part of a serial number, such as `HRMPro+:123456`), what they say they support, and the last few messages Strider swapped with each of them, as hex. Those messages include a few seconds of readings from your current walk, such as speed and distance, and your heart rate, which some straps send with the time between beats. It doesn't include your walk history or your settings, such as your age. You can read it all before you paste it.

## Trying it without a treadmill

The app can run with a pretend treadmill and strap. That's useful for trying it out or for working on the screens. Build a Debug copy and start it with `-simulate YES`:

```sh
xcodebuild -scheme Strider -configuration Debug -derivedDataPath build/DerivedData build
build/DerivedData/Build/Products/Debug/Strider.app/Contents/MacOS/Strider -simulate YES
```

Pretend walks are only kept in memory, so they never mix with your real history. A simulated run also leaves the launch at login setting alone.

A simulated run starts with a pretend treadmill and heart rate monitor already chosen. **Find…** in Settings lists pretend devices to choose from. Choices and other settings changes made in a simulated run aren't saved. **Copy Device Info** describes the pretend devices, and says so at the top.

Like the WalkingPad MC11, the pretend treadmill won't start the belt while it slows down after a pause, or for 2 seconds after it stops. Press Pause and then Resume straight away to see Strider wait for it.

More options change what the pretend devices do after a number of seconds, to try out what happens when a walk ends or the strap drops out:

- `-simulateOffAfter 60` switches the pretend treadmill off after 60 seconds
- `-simulateStopAfter 60` stops the pretend treadmill after 60 seconds, as if someone pressed a stop button, and keeps it on and connected with the belt still. Press Start to begin a new walk.
- `-simulateStrapOffAfter 30` switches the pretend strap off after 30 seconds

The pretend treadmill and strap both count steps, like the WalkingPad MC11 and the Garmin HRM-Pro+. Two more options turn that off, to see how walks look on setups that don't count steps:

- `-simulateTreadmillSteps NO` makes the pretend treadmill send no step counts
- `-simulateStrapSteps NO` makes the pretend strap send heart rate only, like most straps

Use both to try a walk with no steps at all.

`-simulateUpdate 1.2` shows the reminder for a new version 1.2: a red dot on the menu bar figure, a line in the panel and an Install item in the right-click menu. A simulated run never updates, so clicking them does nothing.

## Running the tests

The code is in two parts:

- `TreadmillCore`: a Swift package with the logic that doesn't need a screen or Bluetooth, such as reading the treadmill's data, tracking walks and counting steps
- `App`: the Mac app itself

Test each part on its own:

```sh
swift test --package-path TreadmillCore
xcodebuild test -scheme Strider -derivedDataPath build/DerivedData
```

The app's tests use a fake Bluetooth link and an in-memory database. They never touch Bluetooth or your saved walks.

## Making a release

Tag the commit with a version number and push the tag:

```sh
git tag v1.2
git push origin v1.2
```

GitHub then runs the tests, builds `Strider.dmg` for both Apple Silicon and Intel Macs, and publishes a release with it. The release text comes from `.github/release-notes.md`, followed by a list of the pull requests merged since the last release.

To make the DMG on your own Mac instead, run `scripts/make-dmg.sh 1.2`. It's saved as `build/Strider.dmg`.

## Other files

- `docs/hardware-notes.md`: what was learned by testing the real treadmill over Bluetooth
- `docs/follow-ups.md`: work to look into later
- `tools/hardware-checks/check.py`: the Python script used for those hardware tests. Run it with [uv](https://docs.astral.sh/uv/), for example `uv run --with bleak python -I tools/hardware-checks/check.py watch 30`.

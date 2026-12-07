# Follow-ups

Work to look into later. Each item can become a GitHub issue once the repo has a remote.

## Refactor the belt control logic into a state machine

**Why:** `App/AppState.swift` tracks the belt with several separate flags: the pause hold, the last speed the Mac sent, the last speed the treadmill announced, the restart speed, and the walk tracker's last reading. Each event updates some of them. Most of the bugs found in review lived in combinations of those flags nobody had thought about:

- **+ after a resume could slow the belt.** It stepped from a reading taken partway up the climb back to speed.
- **Two quick pause presses could restart the belt.**
- **+ while the belt slowed after a pause could restart it.**

**Idea:** a small pure `BeltController` in `TreadmillCore`, built like `WalkTracker`:

- An enum of states, each carrying only the data that makes sense in it: idle, moving, pausing, paused, resuming.
- An enum of events: a reading arrives, the treadmill announces a target, a command succeeds or fails, a disconnect, an owner press.
- One transition function, `(state, event) -> (newState, [command])`, with an exhaustive `switch` over (state, event). The compiler then forces every pairing to be handled.
- Only an owner-press event can produce a command. That makes "the belt never does anything the owner didn't ask for" part of the design, and the core tests can check it without the fake Bluetooth link.

**Scope:** move the belt logic out of `AppState` (about 330 lines today) into the controller. `AppState` keeps the Bluetooth link, the recorder, sleep and wake handling, and the timer. The existing `AppStateTests` are the check that behaviour didn't change.

**Also consider at the same time:** surfacing the treadmill's "paused by user" status (Machine Status `02 02`) as an event. Then a pause from the treadmill's own panel gets the same protection as a pause from the Mac.

# Hardware notes: WalkingPad MC11 checks

Checked on 2026-12-04 with `tools/hardware-checks/check.py`, with the owner walking on the treadmill. The belt was mid-walk throughout: about 2½ hours in, at 4.0 km/h (2.5 mph).

## Check 1: taking control

The treadmill accepted "ask for control" (`00` → `80 00 01`) and a speed command set to the belt's current speed (`02 90 01` → `80 02 01`). The belt didn't change. While the Mac held control, the owner used the treadmill's panel buttons, and the reported speed followed them: 4.0 up to 5.6 km/h and back to 4.0. **Taking control doesn't lock out the panel.**

## Check 2: panel buttons after the Mac disconnects

After the script disconnected, the panel buttons still worked: 4.0 up to 6.4 km/h and back to 4.0. The belt kept going.

Two things learned along the way:

- The belt changes speed gradually, about 0.3 km/h per second, so a big change takes several seconds to show up in Treadmill Data.
- Each press of a panel speed button changes the target by 0.8 km/h (about 0.5 mph). The treadmill announces the new target straight away on Machine Status (`0x2ADA`) as `05` plus a 2-byte speed in 0.01 km/h, for example `05 e0 01` = 4.80 km/h. This happens whether or not the Mac holds control.

## Check 3: pause from the Mac

Pause (`08 02`) was accepted (`80 08 01`). The belt slowed to a stop over about 5 seconds. Elapsed time froze as soon as the command was accepted. Distance, calories and steps held their values. **Nothing reset.** Machine Status sent `02 02` ("paused by user"), and Training Status went `01 0f` then `01 01`. **Treadmill Data notifications stopped about 3 seconds after the speed reached 0.** Nothing more arrived while paused.

## Check 4: resume from the Mac

Start/resume (`07`) was accepted (`80 07 01`). The treadmill counted down 3, 2, 1 on Training Status (`03 0e 33…`, `03 0e 32…`, `03 0e 31…`). Then it sent Machine Status `04` ("started") and Training Status `01 0d` ("manual mode"). **The belt restarted at 1.6 km/h, not at the speed it had before the pause.** Elapsed time, distance and steps carried on from where they paused.

## Check 5: start from other states

The MC11's panel has **no stop button**, only start, pause, + and −. The only way to stop it fully is the power switch, which can't be reached while walking. So check 5 became two checks:

- **5a, after a pause from the panel:** a 20-second listen while panel-paused got **no Treadmill Data at all**. Then `07` was accepted and behaved exactly as in check 4: countdown, restart at 1.6 km/h, counters carried on.
- **5b, after switching off and on:** pending. This runs at the end of today's walk.

## Check 6: standby after a long pause

The owner doesn't know whether the treadmill switches itself off after a long pause. **Unknown.**

## What this means for the app

- When the app connects to a paused treadmill, it hears nothing until the belt moves again. A walk restored from storage has to stay active through that silence. Only a lost connection counts toward ending a walk.
- After a resume, the belt runs at 1.6 km/h until someone changes it. The app shows what the treadmill reports.

ELAPSED_COUNTS_WHILE_PAUSED: no
COUNTERS_RESET_ON_PAUSE: no
START_FROM_STOPPED_WORKS: yes

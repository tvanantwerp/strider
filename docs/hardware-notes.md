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
- **5b, after switching off and on:** checked on 2026-12-10. The treadmill had been switched off overnight and was just switched on, with the owner standing on the belt. `00` and `07` were both accepted straight away. The same 3, 2, 1 countdown followed, then Machine Status `04` and Training Status `01 0d`. **The belt started at 1.6 km/h (1.0 mph), and elapsed time, distance and steps all started from zero.** For the first 36 seconds, Treadmill Data reported distance 0 m and steps 0 while elapsed time went up. Once the app took over, distance and steps went up normally, so the treadmill seems to start counting distance and steps a little late.

## Check 6: standby after a long pause

The owner doesn't know whether the treadmill switches itself off after a long pause. **Unknown.**

## What this means for the app

- When the app connects to a paused treadmill, it hears nothing until the belt moves again. A walk restored from storage has to stay active through that silence. Only a lost connection counts toward ending a walk.
- After a resume, the belt runs at 1.6 km/h until someone changes it. The app shows what the treadmill reports.
- Starting a freshly switched-on treadmill works the same way as resuming. The app doesn't need a separate "start from off" path.

## Later checks with the app

- **Bluetooth ID:** switching the treadmill off and on doesn't change it. On 2026-12-07 and 2026-12-08 it was `2701A6CF-8A42-BC87-C018-3B3B1A73A4C3` both times, so the app's "reconnect to the known device" shortcut keeps working.
- **Steps, treadmill against strap:** for the 2026-12-08 walk (about 2 hours, 8.78 km), the treadmill counted 12,657 steps and the strap 12,369, about 2.3% apart. That's well inside the app's 10% limit. Early in that walk, at about 1,050 treadmill steps, they were about 8% apart.
- **The early ⚠︎:** the ⚠︎ shows right after the strap connects and clears after a while. On 2026-12-10, 41 seconds into a walk, the saved walk had 58 treadmill steps and 47 strap steps (19% apart), already marked as disagreeing. The app judges the difference from the very first shared step, when a couple of seconds of lag between the two sources is enough to cross 10%. It needs a minimum amount of shared counting before it judges.

## What the treadmill says about itself

Read on 2026-12-14 with `check.py info`, which only reads and sends no commands, while the owner was walking at 4.0 km/h with Strider quit.

- **Supported Speed Range (`0x2AD4`):** `6400b0040a00`, which is 1.00 to 12.00 km/h in steps of 0.10 km/h. This is exactly what the app assumes today.
- **Fitness Machine Feature (`0x2ACC`):** `4412000001000000`. It reports total distance, step count, expended energy and elapsed time. It accepts a target for speed only. Start and pause aren't feature bits in the standard, so this says nothing about them. Step count is listed as a standard feature, even though the steps arrive in KingSmith's own field of Treadmill Data.
- **Supported Inclination Range** and **Supported Heart Rate Range:** all zeros, so neither is supported.
- **Machine Status, read directly:** `059001`, meaning target speed changed to 4.00 km/h. **Training Status:** `010d`, manual mode.
- **Device Information:** model `MC11`, hardware `king`, firmware `J41_V301.08.14`, software `V0.0.7`. The manufacturer name is empty. It also reports a serial number and a system ID; those identify one particular treadmill, so they aren't recorded here and shouldn't go in public bug reports.
- **Other services:** four that aren't part of the standard (`ffc0`, `fff0`, `ff00`, and `24e2521c-f63b-48ed-85be-c5330a00fdf7`). Strider doesn't use them.

ELAPSED_COUNTS_WHILE_PAUSED: no
COUNTERS_RESET_ON_PAUSE: no
START_FROM_STOPPED_WORKS: yes

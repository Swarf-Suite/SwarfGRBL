# Test plan: features since v2.3

Hands-on checks for features that are only simulator-tested so far, and for what they may have affected. Tick each
one when it has been tried on the real machine (FoxAlien XE-Ultra). Update both Macs to the same build first: the link
refuses a Mac on an older version.

Status: ⬜ not tried · ✅ works · ❌ problem (add a note)

## 1. XYZ probe block (commit 149f82f)

Before anything else: Settings ▸ Probe ▸ XYZ block, and enter the measured values (front and reverse thickness, lip
width, dot to each side face, side touch depth).

- ⬜ Continuity: touch the clip to the bit and the block's top, then each side face. The probe pin (`Pn:P` in the
  console) lights each time. If a side face doesn't, the anodising doesn't conduct there: note where it does.
- ⬜ Z only, front side up, on a corner: Z ends where the plate gave before (within 0.05 mm).
- ⬜ Z only, reverse side up.
- ⬜ X and Y on each of the four corners (front-left, front-right, back-left, back-right): the bit diameter is asked
  for every time. Cut a shallow mark at X0 Y0 and measure that it's on the corner.
- ⬜ X, Y and Z together on one corner.
- ⬜ A miss (lift the block away): ALARM 5 or a "didn't touch" message, and no offsets changed.
- ⬜ Settings ▸ Probe ▸ Z plate still works the old way (plate thickness, Z only).
- ⬜ Bit-change probe (between group files) uses Z only, on whichever device is chosen.

## 2. Group files: Z memory and the bit check

Make a group of three files: the first two with the same bit in the header (for example `(T1: 6 mm flat …)`), the
third with another (`(T1: 3 mm ball …)`). Files from SwarfPath have this header already.

- ⬜ Start file 1 with "Then run the rest". At the end: spindle off, Z rises, and the dialog says
  **Same bit: no change**. Start next… opens the Start dialog with an info note and no re-probe step.
- ⬜ File 2 runs at the same Z (no probe in between).
- ⬜ At the end of file 2: the dialog asks for a bit change. Pressing Start next in the Job panel without probing:
  the Start dialog shows a red note and Start stays off.
- ⬜ Tick "Z is right for the new bit": Start works (only do this with the Z really set).
- ⬜ Instead, probe Z after the change: the red note goes away and the checklist says "(done)".
- ⬜ Zero Z by hand instead of probing: also counts.
- ⬜ From the other Mac: the same refusal, the same dialogs.
- ⬜ A file with no bit in its header counts as "another bit" (probe needed).

## 3. Start blocked outside the travel

- ⬜ Homed, set work zero near the back-right so the file goes past the travel: the Start dialog shows the overrun
  in red and Start stays off.
- ⬜ Not homed: only the old warning (the position isn't known).

## 4. Notifications and Dock badge

- ⬜ With SwarfGRBL in front and behind: a notification and sound on job done, bit change, error pause and alarm.
- ⬜ Dock badge: N% while running, **Bit** at a bit change, **‖** when held or paused, **!** on an alarm or error, **✓**
  when done, nothing when idle.
- ⬜ Both Macs show it (the one without the machine too).

## 5. Hold to jog

Pick **Hold** in the Jog panel.

- ⬜ Hold a jog button: moves while held, stops promptly on release. All six directions.
- ⬜ Arrow keys and Page Up / Down the same way. Escape stops.
- ⬜ Hold and switch to another app (⌘Tab) while holding: it stops within about half a second.
- ⬜ Homed: hold until it stops by itself at the end of travel (no alarm, no switch hit).
- ⬜ Not homed: stops after the largest step at most.
- ⬜ From the other Mac over Wi-Fi: same, and pulling Wi-Fi mid-hold stops it within a second.
- ⬜ Step mode (picking a step size) still jogs one step per press.

## 6. Macro buttons

- ⬜ The Park button shows under Probe… and moves where the Park macro says. Edit Park's G-code to your back-right
  corner if needed, or pin your own macro and unpin Park.
- ⬜ Tick "Show as a button in the Position panel" on another macro: a second button appears (two columns).
- ⬜ Buttons are greyed while a job runs or the machine isn't idle.
- ⬜ The pin shows on the other Mac after sync.
- ⬜ A macro that would go past the travel is refused with a message.

## 7. Test runs (Start dialog ▸ Run)

Use scrap and a simple pocket or profile file.

- ⬜ **Test cut** at Z -0.5: the cut is 0.5 mm deep everywhere the file goes deeper, and full depth is never reached.
  The Job panel shows **TEST RUN · Depth limited to Z -0.5**, and the console says how many lines changed.
- ⬜ Test cut with a Z below the file's deepest cut: a note says it changes nothing, and Start stays off.
- ⬜ **Air cut** (10 mm, spindle off): the spindle never starts, and the cutter follows the path 10 mm up. Check the
  plunges are 10 mm above the stock.
- ⬜ Air cut with "Leave the spindle off" unticked: the spindle starts, still 10 mm up.
- ⬜ Air cut with Z zero near the top of travel (homed): the Start dialog refuses with the overrun in red.
- ⬜ **Check** on a good file: takes seconds, nothing moves, the Job panel says "GRBL accepted every line", and
  afterwards the machine is idle, still homed, at the same position (DRO unchanged).
- ⬜ Check on a file with a deliberate mistake (for example a `G1 X10` before any F): the panel lists the line and
  error, and the run doesn't pause.
- ⬜ Start a normal job straight after a check: it runs normally (no check mode left on, no TEST RUN badge).
- ⬜ Pause a test cut (Pause), then Resume…: the dialog says it resumes as the same test, and it does (still limited).
- ⬜ Stop a check part way: GRBL comes back idle, not in check mode.
- ⬜ Start a test run from the other Mac: the same behaviour and badge.
- ⬜ A file with G38 probing or G10/G92 in it: a test cut or air cut is refused with a message; a normal cut and a
  check still work.
- ⬜ **Trace outline**: the spindle stays off, Z goes to the safe height (or the file's top if that's higher), and the
  cutter goes round the rectangle of the cut extents. Greyed out while a job runs.

## Things these changes touch (check they still work)

- ⬜ A normal Start, Start next in a group, Resume after Pause: no change from before.
- ⬜ The spindle-off cut warning (a file with no M3) still shows for a normal cut, and is skipped for an air cut with
  the spindle off and for a check.
- ⬜ Both Macs must run the same build (the link refuses older versions).

## 8. Settings editor (Tools ▸ Settings)

- ⬜ The table lists all `$` settings with names and units; ones that differ from the FoxAlien profile are gold.
- ⬜ Change a harmless one (for example $110 max X rate, then put it back): Return sends it, the console shows
  `$110=…`, and the table re-reads with the new value.
- ⬜ $20, $22, $130 and the like ask before sending. Cancel sends nothing.
- ⬜ Bad values (`2` for $20, `abc`, `0` for $100) show a red reason and Set stays off.
- ⬜ ↺ puts the shown value back without sending.
- ⬜ Greyed while a job runs. Works from the other Mac too.
- ⬜ After changing $130–$132, the travel banner offers to update SwarfGRBL's travel to match.

## 9. Exact line tracking (line-number firmware only)

- ⬜ On the FoxAlien (`[OPT:VZ,…]`, no N): the console does *not* log "Line numbers on", and lines go out as before
  (no `N` added). Pause → Resume picks a line the same way as before.
- ⬜ A file that already has its own `N` numbers still runs normally (they're left alone on the FoxAlien).
- ⬜ Simulator check: built-in sim with `lineNumbers` on (tests cover this: `LineNumberTests`).

## 10. Depth-aware drawing (3D view)

- ⬜ A multi-pass pocket: during the job, gold (cut) stays visible in Iso/Front/Right even where deeper passes lie in
  front of it.
- ⬜ **Show down to** slider (top right, under the view buttons): dragging up hides the lower passes; all the way down
  reads "all". Loading another file resets it.
- ⬜ **Follow cutter** on, during a job: only passes at or above the cutter's depth show, and they drop as it goes
  deeper. Off, or with no job running, the slider applies again. The setting is remembered.
- ⬜ The tool cone and work-zero axes still draw over the gold.

## 11. Large files

- ⬜ Open a big 3D finishing file (hundreds of thousands of lines): the window stays responsive while "Loading
  toolpath…" shows.
- ⬜ Resume dialog on a big file: typing a line number deep into the file doesn't freeze the window; "Working out the
  moves…" shows briefly, then the plan. Start stays greyed until the plan is there.
- ⬜ (Affected) Resume dialog on a normal file: the plan appears straight away and changes as you change the line.

## 12. Job history (Tools ▸ History)

- ⬜ Run a short file to the end: a **Done** row appears with the file name, time, duration and "by …".
- ⬜ Stop a job part way: a **Stopped** row appears about 7 seconds later, saying the line it stopped at.
- ⬜ Pause (Z up): one **Paused** row, not Stopped. Resume and finish: a second row, "resumed from line …", Done.
- ⬜ A test cut or air cut shows its mode badge; a Check run shows **Checked** and how many lines were refused.
- ⬜ A file group: one row per file, with "Group n/m".
- ⬜ Run a job from the other Mac: the row appears on both Macs, "on Garage" when it was started from the design Mac.
- ⬜ Clicking a row selects that file. A file since deleted shows grey, and clicking it does nothing.
- ⬜ Filter box narrows by file or group name.
- ⬜ (Affected) Both Macs on the new build: the library upgrades without fuss (new history table), and sync still works.

## 13. Garage mode (View ▸ Garage Mode, ⌃⌘G)

- ⬜ Turning it on goes full screen with the big layout; ⌃⌘G or **Leave garage mode** goes back and out of full screen.
- ⬜ Already full screen before turning it on: leaving garage mode keeps the window full screen.
- ⬜ The screen doesn't sleep while garage mode is open, even with no job (leave it 15+ minutes).
- ⬜ Quit in garage mode and reopen: it comes back in garage mode, full screen.
- ⬜ File menu at the top right lists recently run files first; choosing one selects it, and Start opens the usual
  Start dialog (run modes, checks, everything the same).
- ⬜ Jog buttons, steps and Hold work; Pause, Resume, Stop and the bit-change steps work and are easy to hit.
- ⬜ Banners (alarms, settings, travel) still show at the top; toasts still appear.
- ⬜ (Affected) The normal window: buttons and the DRO are the same size as before; Probe, Resume and Start dialogs open
  as before (the sheets moved into a shared modifier).

## 14. Start PIN (Settings ▸ Start PIN)

- ⬜ With no PIN set, Start and Resume look and work as before.
- ⬜ Set a PIN on one Mac: Start on both Macs shows "PIN to start", and Start stays greyed until something is typed.
- ⬜ A wrong PIN is refused after about a second ("That's not the PIN") and nothing moves; the right one starts the job.
- ⬜ Resume from a line asks for it; Resume after Hold doesn't. Hold and Stop never ask.
- ⬜ A file group: the PIN is asked for once, not again at each Start next.
- ⬜ Garage mode: the PIN can be typed in the Start dialog there.
- ⬜ Change it and turn it off with the current PIN; a wrong current PIN is refused.
- ⬜ **Forgot it?** asks for Touch ID or the Mac's password, then removes the PIN. Cancelling keeps it.
- ⬜ (Affected) Saving other machine settings keeps the PIN and the settings on both Macs.

## 15. Stock view (3D view ▸ Stock)

- ⬜ Pick a SwarfPath file and click **Stock**: a block the size of the real stock appears with the finished cuts in it.
  Compare it with SwarfPath's own simulation.
- ⬜ Play, pause and drag the slider both ways: cuts appear and disappear in order, with the cone at the cutter.
- ⬜ Orbit, zoom, pan and the Iso / Top / Front / Right buttons work; holes cut right through show the grid.
- ⬜ A file group: choose the last file. It says "After …" and shows the earlier files' cuts.
- ⬜ A V-bit file shows V grooves, a ball-nose file shows rounded ones.
- ⬜ A file that names no bit says "(assumed)" in amber. **Change…** sets another bit and the picture updates.
- ⬜ A surfacing program shows a 24 mm cutter's passes.
- ⬜ Run a job with Stock showing: it follows the cutting ("Following the job"), on both Macs, and the job runs smoothly.
- ⬜ Test cut: the stock shows only the limited depth. Air cut and Check: the stock stays whole.
- ⬜ Stop part way, then resume: the stock carries on from the same place.
- ⬜ A very big 3D file: "Working out the stock…" shows briefly and the window stays responsive.
- ⬜ No false "rapid move goes through uncut stock" warnings on files you know are good. If one appears, note the file and line.
- ⬜ (Affected) **Toolpath** view: lines, gold progress, Show down to and Follow cutter work as before. The choice of
  Toolpath or Stock is remembered. Garage mode has it too.

## 16. Webcam (3D view ▸ Camera)

- ⬜ With the webcam plugged into the garage Mac, **Camera** appears on both Macs. The first time, the garage Mac asks for
  permission; after Allow the picture comes up on both without reopening anything.
- ⬜ The camera's light is on only while a window shows the picture, on either Mac.
- ⬜ Corner, fill and close work, in the normal window and in garage mode; the 3D view still orbits beside the picture.
- ⬜ Wave a hand in front of it: the delay on the design Mac is well under a second.
- ⬜ Unplug the webcam: both Macs say so within a few seconds. Plug it in again: the picture comes back by itself.
- ⬜ Turn the garage Mac's Wi-Fi off: the design Mac dims the picture and says "Not live". On again: it comes back.
- ⬜ Run a job with the picture open on both Macs: the job runs smoothly, with no pauses in the cut.
- ⬜ With the picture open on the design Mac, Stop, Hold and hold-to-jog there respond as fast as without it.
- ⬜ (Affected) A new design Mac still links to a garage Mac on the version before the camera, and can update it.

## 17. Time-lapse (Time-lapse menu, on the hub)

- ⬜ Record by hand from the picture's red button and from the menu; the frame count goes up, and stopping says where it
  was saved. **Show Time-lapses in Finder** opens the folder, and the video plays.
- ⬜ **Record Every Job** on: a job started on either Mac is filmed and saved when it ends, at about 30 s long.
- ⬜ Pause and Resume, and a file group with a bit change: one video, without the waiting.
- ⬜ Close the camera picture during a job: the record button moves beside **Camera** and the recording goes on.
- ⬜ Quit the hub while recording: the video up to then is saved and plays.
- ⬜ (Affected) A job with recording on runs as smoothly as without; Stop and Hold respond as fast.

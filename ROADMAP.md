# Roadmap

Status key: ✅ done · 🚧 in progress · ⬜ planned · 💡 idea

## To do

### Test on the machine
- ⬜ Work through [docs/TEST-PLAN.md](docs/TEST-PLAN.md): everything built since the XYZ probe (test runs, settings
  editor, line tracking, job history, garage mode, start PIN, Stock view). Simulator-tested only so far.
- ⬜ Measure the XYZ probe block (front and reverse thickness, lip width, dot to each side face, side touch depth) and enter
  the values in Settings ▸ XYZ block measurements.
- ⬜ Check the XYZ probe: the side touches land on bare aluminium (the black anodising may not conduct), each corner
  zeroes where expected (cut a shallow mark at X0 Y0 and measure), and Z matches the plate within 0.05 mm.
- ⬜ Agent on its own while the hub is down, on two Macs.

### Next
- 🚧 **Webcam view** of the machine: live on the Mac it's plugged into, and sent to the other Mac apart from the job.
  Built Dec 2026; still to check with the garage camera on two Macs (docs/TEST-PLAN.md, section 16).
- 🚧 **Time-lapse videos** on the hub, by hand or with every job. Built Dec 2026; still to check on a real job (section 17).
- ⬜ **A UI test that drives both apps** (today the two-Mac flows are covered by in-process link tests and the rehearsal).
- ⬜ **SwarfEngrave** sends to the hub the same way SwarfPath does (`POST /api/jobs`, `X-Source: SwarfEngrave`); see its
  [roadmap](https://github.com/Swarf-Suite/SwarfEngrave/blob/main/ROADMAP.md).

### Ideas
- 💡 Height-map probing and auto-levelling for engraving on uneven stock (discussed Dec 2026, not started). Probe a
  grid with `G38.2`, interpolate bilinearly, add the height to Z while streaming (split long moves into 2–3 mm
  pieces, turn arcs into lines) so SwarfPath's files stay untouched. Needs a 3D touch probe or a conductive surface;
  refuse to run on a failed probe, a correction over ~2 mm, or outside the map, and drop the map when stock or Z
  zero changes. A quick flatness check (a few points, report the spread) would come first. Rough effort 4–5 days.
  SwarfPath's ROADMAP has the same notes.

## Done since 2.0

### Workflow features (from UGS and WorkBee)
- ✅ **Progress by time, not lines.** The % and time left follow the line the machine is cutting (not the
  lines GRBL has queued), weighted by each line's estimated time and how far along it the tool is.
- ✅ **Z probe with a touch plate** (`G38.2`): a fast touch then a slow one, with plate thickness in Settings.
- ✅ **Run a job group in order**, stopping for a bit change and a Z re-probe between files.
- ✅ **Probe X/Y/Z with the FoxAlien XYZ block** (simulator-tested): front side up on any of the four stock corners
  (Z, X, Y, X and Y, or all three) or reverse side up (Z only); the bit diameter is asked for every time X or Y is
  zeroed; offsets are set only when every touch succeeds. The Z plate is still an option in Settings.
- ✅ **Remember Z per file in a group.** Each file's bit is read from its header (a single `T1:` line or a
  `Cutter:`/`Bit:` comment). When the next file uses the same bit the bit-change stop says so: leave it in, Z stays as
  probed. With another bit, **Start next is refused** until Z is probed or zeroed again, unless "Z is right for the new
  bit" is ticked (for a tool setter or a collet stop). Checked on the hub too, so scripts can't skip it.
- ✅ **Continuous jog (Hold):** hold a jog button or arrow key to move, release to stop (`$J=` plus jog cancel).
  The Mac holding the button renews it every 0.15 s; if the renewals stop for 0.6 s (Wi-Fi drop, app hidden) the
  machine cancels the jog itself. Homed, it runs to the end of travel and no further.
- ✅ **Resume from line N** after a stop, with a safe preamble (modes, safe Z, XY, spindle on and spin-up, then down). Defaults to the line the cutter was on. Spindle stop/start while held. **Pause** stops at the current line and raises Z to the top (GRBL can't move in a feed hold, and the FoxAlien's firmware has no parking); Resume carries on from that line.
- ✅ **Test runs** from the Start dialog: **Test cut** (no deeper than a Z you set; deeper moves run at it), **Air cut**
  (every Z raised, 10 mm by default, spindle off by default) and **Check** (`$C`: GRBL parses every line without
  moving and lists every line it refuses, then resets itself, keeping position and homing). The program is rewritten
  as it's sent, so the file and work zero never change; programs with probing, G10/G92 or XZ/YZ arcs the limit would
  change are refused. Resume carries the same test on. **Trace outline** moves around the cut extents at safe Z,
  spindle off.
- ✅ **Block a start** when the toolpath goes outside the machine travel (homed): the Start dialog won't start it.
- ✅ **Settings editor:** Tools ▸ Settings lists every `$` setting; type a value and press Return. Values are checked
  first (numbers, on/off, masks, no zero steps), homing/limit/steps/travel settings ask first, and `$$` is re-read.

### Visualizer
- ✅ Exact line tracking where the firmware allows it: when `$I` shows "N" in `[OPT:]` (built with line numbers),
  each job line goes out with `N<its line in the file>` and `Ln:` gives the running line (progress, pause/resume line).
  Stock GRBL builds don't report `Ln:`, so there it's still estimated from acknowledged lines minus the planner queue.
  The FoxAlien's firmware reports `[OPT:VZ,…]` (no "N"), so on it tracking stays estimated unless it's reflashed.
- ✅ Depth-aware drawing: finished segments are drawn on top, and **Show down to** / **Follow cutter** hide the
  toolpath below a chosen depth or the cutter's.
- ✅ Very large files: checked with a 1M-line finishing pass (`SG_PERF=1 swift test -c release --filter LargeFileTests`).
  Parsing (1.8 s), library analysis and job start run off the main thread; drawing it takes 44 ms. The resume dialog
  worked out its plan on the main thread on every redraw (1 s deep in the file); it now does that in the background.
- ✅ **Stock view** (Stock, beside Toolpath in the 3D view): simulated material removal with playback, following the job
  live. Stock and bit come from SwarfPath's header, else assumed (the bit can be set). Group files start from what the
  earlier ones left; warns about rapids through uncut stock. About 0.5 s for a 1M-line file, off the main thread.

### Comfort and safety
- ✅ Home X, Y or Z on its own (`$HX`… where the firmware has it, else back to the last full home's position).
- ✅ **Go to XYZ0** asks first, naming where the file expects Z zero (spoilboard or top of the material).
- ✅ macOS notification and sound when a job finishes, needs a bit change, pauses on an error or alarms (also while
  SwarfGRBL is in front), and a Dock badge: N% running, Bit, ‖ held, ! alarm or error, ✓ done.
- ✅ **Macro buttons:** pin a macro ("Show as a button in the Position panel") to get a button under Probe…. The
  default Park macro is pinned.
- ✅ **Garage mode** (View ▸ Garage Mode, ⌃⌘G): big DRO, jog and job buttons, full screen, screen kept on while open;
  remembered per Mac.
- ✅ **Job history** (Tools ▸ History): what ran, when, how long, who started it, which Mac ran it, how it ended, and
  the line it stopped on. Recorded by the Mac with the machine and synced with the library (records are only added).
- ✅ Warn when hub and agent versions differ (2.0's update banner).
- ✅ **Start PIN** (Settings ▸ Start PIN, off by default): starting or resuming a job asks for it, checked by the Mac
  with the machine.

## How it got here

### Milestones to 1.0

| # | Milestone | Status |
|---|---|---|
| 1 | Scaffold: monorepo, README, roadmap, CI | ✅ |
| 2 | Shared library and GRBL simulator | ✅ |
| 3 | Agent: serial streamer, machine state, job control | ✅ |
| 4 | Hub: library, upload API, inbox, Bonjour, sync | ✅ |
| 5 | Web UI: DRO, jog, zero, 3D progress, library, console, overrides, macros | ✅ |
| 6 | Sync hardening: restart mid-job, multi-browser tests, double-click launchers, setup guide | ✅ |
| 6b | Mac app launched from Spotlight (hub / agent / simulator roles; quitting stops the server) | ✅ |
| 7 | "Send to GRBL Controller" in SwarfPath and Fretboard Modeller | ✅ merged into main in both apps |
| 7b | Z probe with a touch plate; run a file group in order with bit-change stops | ✅ (simulator-tested; check on the machine) |
| 7c | Library manager: project folders in `~/Documents/SwarfGRBL`, kept in step with Finder | ✅ |
| 7d | Version checks: an out-of-date agent is held until it's updated, with Update now | ✅ |
| 7e | Spoilboard surfacing: zero at the left edge on the centre line, ramp-in zigzag skim | ✅ (simulator-tested) |
| 8 | Real machine bring-up (FoxAlien XE-Pro Ultra) | ✅ homing, probing, spindle and surfacing on the machine |
| 9 | **1.0** (tag `v1.0`): pause/resume, time-based progress, travel limits, start-up settings check | ✅ |

### 2.0: one native Swift app

2.0 replaced 1.0 on 18 Nov 2026. It's a single app that asks on first launch
whether this Mac is the hub or the agent. Either Mac can drive the FoxAlien over USB, and the
library is kept fully in sync on both Macs, with conflicts resolved by asking. There's no browser.
The code is in `swift/`. Try the machine layer from the command line:

```sh
cd swift
swift run swarfgrbl-cli ports                                   # serial ports (* = looks like GRBL)
swift run swarfgrbl-cli stream --simulate ../samples/test-square.nc
swift run swarfgrbl-cli stream ../samples/test-square.nc        # USB, port auto-detected (or --port PATH)
```

`swarfgrbl-cli stream` prints the console and progress, and Ctrl-C stops the job (feed hold, then reset).

Install the app on each Mac with `scripts/build-app.sh` (about a minute; it installs
"SwarfGRBL" in `~/Applications`, and adds no login item). After that it
updates itself: it checks GitHub every few hours (or SwarfGRBL ▸ Check for Updates…),
and **Update now** pulls, rebuilds and restarts it. Either Mac can ask the other to update when it's
behind. Neither updates while a job runs on it. While a Mac has the machine on USB it's kept awake.

| Phase | What | Status |
|---|---|---|
| 1 | Core: G-code, GRBL protocol, state and commands, resume, progress, travel, surfacing, settings check (ported and checked identical to 1.0) | ✅ |
| 2 | Machine: serial port, simulator, streaming session (1.0's controller tests all ported), `swarfgrbl-cli` command-line streamer | ✅ |
| 3 | Library on disk: content blobs, SQLite with a per-field change log, Finder folder kept in step both ways (moves keep their id), 5 versions / 30 days of history, a 30-day Trash, 1.0 import | ✅ |
| 4 | Network and sync: hub API (SwarfPath/Fretboard unchanged), Bonjour, inbox, link between the Macs with either-Mac machine ownership and command relay, library sync and conflicts (log compaction deferred) | ✅ |
| 5 | App shell: role picker (with a trial mode that leaves 1.0 alone), main window with every panel except 3D, keyboard jog, menus, toasts, library manager (folders, version history, Trash), conflict badges and dialog. | ✅ |
| 6 | Metal 3D view and every dialog | ✅ |
| 7 | Build, install and self-update: `scripts/build-app.sh`, update from git (either Mac can update the other), keep-awake while it owns the machine | ✅ |
| 8 | Cut-over: both Macs run 2.0 (two-Mac rehearsal with the simulator, then on the FoxAlien: home, settings check, probe, surfacing, pause/resume, stop and resume from a line, self-update). 1.0's code removed (it's at tag `v1.0`). Tagged **v2.0** | ✅ |
| 9 | Signed releases: Developer ID signing, the app's final name, release builds on GitHub, updates from Releases (see below) | ✅ |

#### Phase 9: signed releases
- ✅ **Name** agreed: **KerfLine** (since renamed SwarfGRBL, see Phase 10), "a GRBL sender built for the FoxAlien XE-Ultra 8080 and other GRBL 1.1 machines",
  with a line saying it isn't affiliated with or endorsed by FoxAlien. No FoxAlien logo, colours or "official".
- ✅ Repo and docs renamed (`mouldiwarp/kerfline`). Releases were **KerfLine** (`io.github.mouldiwarp.kerfline`).
- ✅ **Developer ID signing** in `scripts/build-app.sh` (hardened runtime, timestamp, Sparkle signed inside out),
  falling back to ad-hoc without the certificate.
- ✅ **Release workflow** (`.github/workflows/release.yml`, `scripts/release.sh`): a `vX.Y` tag builds the universal
  app on the macOS 26 runner, signs, notarizes and staples it, and makes a GitHub Release with the `.dmg`, `.zip` and
  appcast. Unsigned or un-notarized builds stay drafts. See [docs/RELEASING.md](docs/RELEASING.md).
- ✅ **Updates from Releases** with Sparkle 2, driven by the app's own update banner: either Mac can tell the other to
  update, never mid-job, and "behind" means an older version. Tested end to end with a local feed (ad-hoc signed).
- ✅ The build-from-git updater stays for builds from the checkout.
- ✅ **Apple Developer membership** active, Developer ID and notary secrets set (docs/RELEASING.md).
- ✅ Released (v2.1–v2.3, signed and notarized); the website links to the download.

#### Phase 10: the Swarf Suite
KerfLine was already taken, so the apps are now a family under the
[Swarf-Suite](https://github.com/Swarf-Suite) GitHub organisation:

| App | Does | Repo |
|---|---|---|
| **SwarfPath** (was Swarf) | 3D CAM: STL/model to toolpaths and G-code | [Swarf-Suite/SwarfPath](https://github.com/Swarf-Suite/SwarfPath) |
| **SwarfEngrave** (planned) | V-carve design and G-code | [Swarf-Suite/SwarfEngrave](https://github.com/Swarf-Suite/SwarfEngrave) |
| **SwarfGRBL** (this app, was KerfLine) | Sends the G-code to the machine | [Swarf-Suite/SwarfGRBL](https://github.com/Swarf-Suite/SwarfGRBL) |

- ✅ Repo moved to `Swarf-Suite/SwarfGRBL` (GitHub redirects the old URLs, including the v2.3 update feed).
- ✅ Everything renamed: app and bundle id (`io.github.swarf-suite.swarfgrbl`, builds from git too), modules (`SG*`),
  the command-line tool (`swarfgrbl-cli`), library folder (`~/Documents/SwarfGRBL`), inbox, data folder, `swarfgrbl.*`
  settings and the Bonjour names (`_swarfgrbl._tcp`). The first launch moves the old folders and settings across, and
  a build from git replaces `GCode Controller 2.0.app` (old copy to the Trash).

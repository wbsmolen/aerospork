# Performance

## Status

**Only the "Measured" section below has a controlled measurement behind it.** The rest are defensible on
first principles. They remove work that provably happens, but their end-to-end effect has *not*
been demonstrated, because the benchmark available was too noisy to resolve it. See
"Why the benchmark is unreliable".

Do not cite these as measured wins without re-measuring under Instruments.

## How to measure properly

`OSSignposter` intervals already exist and are the right tool, no new instrumentation needed:

- `util/appBundleUtil.swift`: the signposter, `category: .pointsOfInterest`
- `layout/refresh.swift`: around `runRefreshSessionBlocking` and `runSession`
- `util/accessibility.swift`: around **every** AX `get`, `set` and `containingWindowId`, tagged
  with `axTaskLocalAppThreadToken`

Attach Instruments to the Points of Interest track for per-AX-attribute timing attributed by app
thread. Always warm the process first (switch workspaces a few times) so app registration is not
counted.

For a coarse view without Instruments, quit the running AeroSpork, then run the binary directly with
logging enabled and read the durations the code already computes. A second copy of the same build
exits at startup, so the binary must not run while the app runs:

```bash
AEROSPORK_DEBUG_LOG=1 /Applications/AeroSpork.app/Contents/MacOS/AeroSpork 2>&1 \
  | grep -oE 'SESSION: Completed in [0-9.]+ms'
```

## Measured

Test-suite wall clock, same tests, back-to-back on the same machine:

| build | duration (median of 5) |
|---|---|
| old `debugLog` | 0.255 s |
| new `debugLog`, gate OFF | 0.155 s |
| new `debugLog`, `AEROSPORK_DEBUG_LOG=1` (fully logging) | 0.156 s |

**Read the third row before you quote the first two.** It is what makes the result interpretable: the
win is ~99% from deleting the per-call `DateFormatter.localizedString` and `URL(fileURLWithPath:)`,
and ~0% from the env gate or the `@autoclosure`. Eager evaluation was not the bulk of the cost, which
is the opposite of the obvious guess.

**This is also not a user-facing number.** The suite makes ~10,000 `debugLog` calls/sec. The real
refresh path makes 2 per refresh plus 4–5 per `runSession` — roughly 40/sec at the debounce ceiling,
about **0.28% of one core**. Presenting a harness running 250× the app's real rate as "measured
performance" would be overstatement.

The genuinely user-visible win here is a different one: `printStderr` used to be
unconditional, so **every** `aerospork` CLI invocation printed 6+ `[DEBUG]` lines to stderr. That
broke anyone scripting the CLI.

### Workspace switch baseline, 1.4.0

Release build, warm process, one built-in display, `xctrace record --template Logging --attach`, Points
of Interest intervals per `runSession`. Workspace 1 had three tiled windows, workspace 2 one floating
window. The attribute names in release signposts are private, so only counts and durations are shown.

| scenario | switches | AX calls per switch (median) | switch (`runSession`) | refresh after it |
|---|---|---|---|---|
| plain | 27 | 15: 7.2 reads, 4.0 writes | 13.3 ms median, p90 17.1, max 21.4 | 11.3 ms median, about 27 reads |
| a two-tab Finder group open | 22 | 13.5: 7.5 reads, 5.4 writes | 13.0 ms median, p90 14.8 | 17.7 ms median, max 94, about 40 reads |

The same 30 switches after parked windows stopped being moved again on every refresh (debug build,
so if anything slower than the release): 0 AX writes per refresh instead of 2 or 3, switch 5.0 ms median
(p90 6.0), refresh 7.4 ms median. macOS keeps a window's title bar on screen, so a window parked at
the bottom edge settles 32 to 41 points above the spot, and the old check, against the spot alone,
never saw it as parked. `ParkedSpot` remembers where it settled.

A tab group adds about 13 reads and 6 ms to the background refresh, and nothing to the switch itself.
That is why the tab-grouping cache and the floating-window prefetch were not built.

**Parked windows and `kAXMoved`.** A throwaway accessory app parked through AX the way AeroSpork parks
moved and resized itself in each way AppKit offers (move, resize, an animated move, and a `setFrame`
that macOS constrains). Every frame change AX could see sent `kAXMoved` or `kAXResized` within about
40 ms, 9 out of 9. A constrained `setFrame` changed both position and size and sent only
`kAXResized`. Skipping the re-read of clean parked windows would save about one batched read per
parked window per refresh, so `isFrameSatisfied` keeps reading the actual frame. The
`Parked window moved without a notification` trace (`dev-docs/development.md`) re-measures it with
real apps.

## Changes

### Removed unconditional work

1. **`tree/Workspace.swift`.** two unconditional `print("[DEBUG]…")` inside `forceAssignedMonitor`,
   which is the first thing `workspaceMonitor` checks. `workspaceMonitor` is called from layout,
   focus, tray updates and `hideInCorner`, so for any user with
   `workspace-to-monitor-force-assignment` configured this was an unbuffered stdout write many
   times per refresh. Deleted.

2. **`Common/util/commonUtil.swift`.** `debugLog` now takes `@autoclosure`, uses `#fileID`
   (no `URL` parsing), drops the per-call `DateFormatter` (os_log timestamps its own records), and
   is gated on `AEROSPORK_DEBUG_LOG`.

   The gate is a **runtime env var, not `#if DEBUG`**, deliberately. `build-release.sh` builds the
   Release configuration, but a build that ships to users can still be compiled with `DEBUG`, and a
   compile-time gate would then turn the trace on for every user.

3. **`ui/TrayMenuModel.swift`.** `trayText`, `workspaces` and `trayItems` are now assigned only
   when the value actually changed (`setIfChanged`). Each `@Published` write invalidates
   `MenuBarExtra`, and `MenuBarLabel` then runs a full SwiftUI→CGImage `ImageRenderer` pass on the
   main thread. `updateTrayText()` runs every refresh, so this was a rasterization at up to 20 Hz
   producing a byte-identical image nearly every time.

### Not individually measured

4. **`normalizeLayoutReason.swift`.** `isMacosFullscreen` / `isMacosMinimized` are prefetched for
   all windows via `withThrowingTaskGroup` instead of two sequential `await`s inside the mutation
   loop. Was 2 serialized MainActor↔app-thread round trips per window per refresh, across every
   window of every workspace. Same fan-out pattern as `MacApp.refreshAllAndGetAliveWindowIds`.

   **A regression this introduced, now fixed.** The prefetched `states` array was captured *before*
   any mutation, and the mutation loop `await`s inside `relayoutWindow`, releasing the main actor —
   so a window un-minimized mid-loop was still acted on from the stale snapshot (e.g. bound into
   the minimized container). The fix keeps the parallel prefetch but adds a cheap `willMutate`
   precheck and **re-reads** AX state only for the few windows that are actually about to move, so
   the steady state pays no extra round trips. Per-workspace and per-window cancellation checks are
   restored too. The `.standard` branch was fully synchronous after the change, so a cancelled refresh
   mutated the whole tree and did not stop. Index/order pairing was verified correct throughout.

5. **`tree/MacApp.getOrRegister`.** replaced a `while true` / `Task.sleep(100ms)` poll with
   continuation-based waiters. The old loop published into `allAppsMap` from a hopped
   `Task { @MainActor }`, so the first re-poll always lost the race: registering one app cost 100 ms
   minimum, 200 ms typically.

   Note: session-duration histograms showed only 4 of 147 sessions in the 100/200 ms bands, so this
   was **not** the dominant cost, despite an apparent `200.5 ms` cluster.

   **Three caveats, all closed:**
   - **Negative cache added.** `bulkSubscribe` returning `[]` used to leave nothing in `allAppsMap`,
     so an unsubscribable app cost a fresh `Thread` + `AXObserverCreate` on *every* refresh forever.
     `failedPids` now backs off 1 s → ×2 → 30 s (≈1 probe/30 s instead of ≈20/s). Keyed with
     `launchDate` so pid reuse cannot hide a brand-new process behind a stale backoff.
   - **Cancellation fixed.** Waiters are keyed by id and wrapped in `withTaskCancellationHandler`,
     so a cancelled refresh unparks immediately. It no longer holds its whole task-group child set
     until the AX timeout. `AXUIElementSetMessagingTimeout(1.0)` also caps a wedged app at 1 s
     rather than the 6 s default (120 debounce windows).
   - **The fragile invariant is gone, not documented.** Correctness used to depend on there being
     *zero* suspension points between `wipPids.insert(pid)` and the continuation append: a single
     `await Task.yield()` there deadlocked the main actor. It is now non-load-bearing: the
     continuation body re-checks `!wipPids.contains(pid) || Task.isCancelled` and resumes itself.
     `wipPids` is cleared in the same synchronous drain that wakes waiters, so "not in flight"
     means exactly "already published": the state a suspension point would have produced.

6. **`tree/MacApp`.** the frame no-op guard was extracted to `isFrameSatisfied` and hoisted
   *above* `disableAnimations`, which costs a read plus two writes on the app element. Previously a
   fully skipped frame still paid that. The guard was also extended to `setAxTopLeftCorner`, which
   `hideInCorner` calls for every window of every invisible workspace on every refresh.

7. **`layout/refresh.swift`.** `aliveWindowIds` is a `Set`, not an `Array`. Was O(W²).

8. **`util/RefreshDebouncer.swift`** (since replaced by `RefreshScheduler`, where an event no longer
   cancels a running refresh). A 250 ms max-wait ceiling was added and then **reverted**.

   The intent was to stop a sustained event stream from starving the refresh. What it actually did,
   measured when the logic was ported into a harness and driven:

   | scenario | refreshes started (3 s) | refreshes **completed** |
   |---|---|---|
   | events @10 ms, refresh 5 ms | 12 | 12 |
   | events @10 ms, refresh 400 ms | 12 | **0** |
   | events @5 ms, refresh 300 ms | 12 | **1** |

   Every ceiling fire hit the unconditional `activeRefreshTask?.cancel()` and killed a refresh that
   still ran, which the next ceiling fire then repeated. The plain debounce does no work during the
   burst and then produces exactly one correct layout. The ceiling produced twelve
   refreshes' worth of AX traffic and no layout, with a risk of partial layout left behind from
   `setFrame` writes already issued. p90 refresh here is ~380 ms, so this was reachable in practice,
   not theoretical.

   Do not re-add without (a) fixing the unconditional cancel so an overdue fire never kills a live
   refresh, and (b) a measurement showing starvation actually occurs.

### 2026-08 Settings pass

These are mechanically verified work eliminations, not end-to-end timing claims:

9. **`RawTomlTab`.** validation now waits for 180 ms of quiet and uses SwiftUI task cancellation,
   so a typing burst validates only its final buffer. Apply is disabled while validation is pending.
   Syntax diagnostics retain TOMLKit's line and column instead of parsing them back out of display
   copy. Syntactically valid text takes a second parse for AeroSpork's semantic validation, once per
   settled burst. This replaces a semantic parse on every body evaluation.

10. **`RawTomlTab` metadata.** config-path resolution and backup-directory enumeration moved out of
    computed view properties and into window-lifetime state. Because `rawToml` publishes on every
    keystroke, both file-system operations previously reran while typing. The backup list refreshes
    after Apply, when it can actually change.

11. **Date formatters.** backup filename formatters in `ConfigurationWriter` and `RawTomlTab` are
    stable POSIX/Gregorian instances instead of fresh `DateFormatter`s per backup or menu label.

12. **Monitor settings.** `ConfigurationViewModel` reads `Monitor.fingerprint` directly. The old
    `as? LazyMonitor` cast discarded valid fingerprints from alternate implementations and paid a
    runtime cast for every connected display.

13. **Small no-op/allocation cleanup.** linked-gap setters return before they publish or schedule an
    autosave when all affected values already match; link-state detection compares four integers
    directly instead of allocating a temporary `Set`; the monitor picker builds its known-token set
    once per table construction and uses the row already supplied by `Table` instead of searching
    the assignments array again for every cell.

14. **Raw editor gutter.** Line starts are cached, and the cache rebuild rides the same 45 ms
    typing-quiet debounce as highlighting, so a keystroke burst costs one document scan, not one
    per key. Ruler redraws binary-search the first visible line and lay out only visible labels;
    scrolling near the end of a long config no longer rescans every preceding line on every frame.
    The Ln/Col readout counts newlines in place over the backing store — no substring copy of
    everything above the cursor on every keystroke and arrow key.

15. **Window-rule icons.** LaunchServices icon resolution waits for App ID typing to settle and
    caches hits and misses by bundle identifier. Table body evaluation never queries the on-disk
    application database directly. The cache is capped (dump-and-refill at 256 entries): its keys
    are whatever was typed into App ID, and a menu-bar app's lifetime is weeks, not minutes.

16. **Raw editor highlighting and navigation.** TOML styling waits for 45 ms of typing quiet, then
    applies one linear, quote-aware pass rather than restyling inside the keystroke callback.
    Section headers are collected with the already-debounced validation pass and reused by the jump
    menu. Syntax diagnostics feed the ruler's existing visible-line draw, so the error marker adds no
    second document scan while scrolling.

### 2026-11 runtime pass

Work eliminations counted through the mocks and pinned by tests, not timed. Each names what to measure.

17. **Parking a tiled window reads nothing.** `hideInCorner` used to await a frame read for every window
    leaving the screen, one window at a time, before `runSession` pushed focus, only to record a
    position that matters once a window turns floating. A tiled window that layout has placed, of an
    app that has answered this pass, now takes that position from `lastAppliedLayoutPhysicalRect`
    (`parkNeedsFrameRead`). Floating and never-laid-out windows still read, and a timed-out app's
    window is still left alone. Measure: `runSession` interval, and `get(_:)` intervals, per workspace
    switch away from a workspace of N tiled windows; expect N fewer awaited round trips before focus.

18. **The pre-layout parks only what is not parked yet.** App activation and mouse-up lay out twice
    (`optimisticallyPreLayoutWorkspaces`). The first pass re-queued a hide job for every parked window
    of every hidden workspace, ahead of the enumeration job `refresh()` sends next to the same app
    threads. It now passes `parkOnlyUnparked: true`; the second, full layout is unchanged and still
    re-checks every parked window. Measure: `runRefreshSessionBlocking` interval for a refresh caused
    by a cmd-tab, with several windows on hidden workspaces.

19. **Layout resolves the workspace's monitor once per pass.** `LayoutContext.monitor`, the same local
    hoist as `updateTrayText`, not the reverted global cache under "Known remaining items". Each
    `workspaceMonitor` of a visible workspace rebuilt `monitors` from `NSScreen.screens`, and a pass
    asked it per tiled window. Measure: Time Profiler samples under `layoutWorkspace` with many
    windows and two or more monitors; expected to be microseconds per window.

20. **Registration reads a new window's subrole once, and its title once per rule pass.**
    `getWindowType` hands one lazily read subrole to both heuristics, which each read it before. A
    window's title is read at most once per `onWindowDetected`, however many title rules there are.
    The parallel registration prefetch the same report proposed is deferred until a measurement of
    the first `REFRESH: Completed` after a restart, warm against cold, shows per-window registration
    reads dominate: it reorders AX reads against the commands rules run. Measure: `get(_:)` intervals
    tagged `AXSubrole` and `AXTitle` per new window.

21. **An established drag does not re-read the focused window.** `isManipulatedWithMouse` read it
    on every moved or resized event, about 60 a second. It now skips the read while the drag id
    names the window and the system's left mouse-down counter
    (`CGEventSource.counterForEventType`) is the one the check last passed with, so the same
    physical press. Not on the id alone: after a missed mouse-up it is stale. Measure: `get(_:)`
    intervals tagged `AXFocusedWindow` during a one-second drag; expect one instead of about 60.

22. **A listed window AeroSpork already knows costs no window id read.** Reading an app's
    `AXWindows` asked `_AXUIElementGetWindow` (about 71 µs, the whole `axMessagingTimeout` for a busy
    app) for every element, for every app, on every refresh, and the session focus read asked it
    again. `identifyWindows` looks each element up in the app's own windows first, by `CFHash` and
    `CFEqual`, and asks only on a miss; Finder's child walk asks a role only on a miss too. The
    record behind it is two read-only probes, `script/probes/probeA.swift` and
    `script/probes/probeB.swift` (the first line of each says how to build and run it): equality and hashing of `AXUIElement` cost about 47 ns and 27 ns, with no
    IPC, and were stable across reads in Finder, Discord, Messages, Edge and T3 Code; over 300
    create-and-close cycles AppKit never handed a new window a dead window's element, and no
    element's window id changed. The risk was an AX server that is not plain AppKit and recycles
    element tokens: a window closed and another opened with the old token within one refresh would
    show the new window as the dead one for as long as it stays open, since it is listed, so the dead
    id stays alive and the new window's own id is never registered. `script/probes/probeC.swift`
    polls another app's `AXWindows` every 5 ms and checks exactly that. Against a Swing app on
    OpenJDK 27 and a Qt 6.12 app, each closing one window and opening the next within a few ms every
    40 ms, framed and frameless, it saw about 2,100 windows with no element that named a second
    window, no new element for a known window, and no hash collision. A custom NSAccessibility
    server is still unmeasured: run `probeC` against it before trusting it. Otherwise liveness is
    untouched: a window off the list still goes through `isDestroyed()` (#39). Measure:
    `containingWindowId` intervals per refresh with no window opening; expect zero instead of one
    per listed window.

23. **A drag names its window by the observer refcon.** `movedObs` and `resizedObs` asked
    `_AXUIElementGetWindow` on every move or resize event while the button was down. A window's
    notifications now carry its id as the refcon (`axRefcon`): the number, never a pointer to the
    `AxWindow`, so a notification AX had queued before the subscription went away cannot reach a
    freed object. Parked windows are still re-read on every layout; skipping clean ones
    waits for a measurement that `kAXMoved` is reliable. Measure: `containingWindowId`
    intervals during a one-second drag; expect zero instead of about 60.

The runtime refresh cancellation policy was audited but deliberately left unchanged. It is a
correctness-sensitive tradeoff with a documented failed experiment above, not a safe micro-cleanup.
The Settings work is covered by the macOS-13 compile, render smoke tests, config diagnostic test, and
the complete suite. None of those establish a user-visible duration improvement.

## Why the benchmark is unreliable

The obvious benchmark — drive N workspace switches through the CLI and time them — does not work
here. Measured medians of session duration for **identical code**, same workload (24 switches):

| run | median | p90 |
|---|---|---|
| pre-change, run 1 | 143.3 ms | 383.6 ms |
| pre-change, run 2 | 11.7 ms | 43.1 ms |
| post-change | 21.5 ms | 46.5 ms |

Run-to-run variance on unchanged code is ~12×, far larger than any effect being measured. Causes:

- **Cold app registration dominates the first run after a restart.** Every app must get a thread and
  AX subscriptions. That cost lands entirely in the first few sessions and then disappears.
- AX round-trip latency depends on whether the target app is busy. One slow app serializes a refresh.
- Ambient system load (browsers, other tooling) moves the numbers more than the code does.
- CLI process spawn is ~27.6 ms of every measurement, independent of server work.

**Consequence:** a single before/after pair is worthless here. Anything claiming a win needs either
many alternating trials from a warm process, or Instruments.

## Known remaining items

- **`model/Monitor.swift`.** `monitors`/`sortedMonitors` rebuild from `NSScreen.screens` on every
  access, from around 30 call sites. `updateTrayText` hoists it into a local and reads that, so the
  hot path costs one rebuild per refresh rather than one per use. **Attempted and deliberately
  reverted.**
  A `@MainActor` cache cascades isolation into `MonitorEx.monitorId`, `MonitorResolution` and their
  callers (all currently non-isolated). A `nonisolated(unsafe)` cache would be an unsound data
  race. No measurement shows this path is hot, so neither price is justified yet. Profile first.
- **`util/RefreshScheduler.swift`.** A session still discards in-flight refresh work when it starts,
  on purpose. Events no longer do, so the reason the max-wait ceiling above could not be re-added is
  gone. Add it only with a measurement showing starvation actually happens.
- **Batching AX attribute reads.** `AXUIElementCopyMultipleAttributeValues` is the right primitive.
  A previous attempt (`AxBatchFetcher`) was deleted rather than wired in: it was broken (`as? CGPoint`
  on an `AXValue` is always nil) and its `.stopOnError` mode would have been a pessimization: one
  absent attribute such as `AXFullScreen` falls back to eight individual reads, slower than not
  batching at all. `normalizeLayoutReason` now takes one round trip per window rather than two,
  which captured most of the available win without the batching API.

  It is now used for position plus size: `AxUiElementMock.getFrame()` with options `[]`, never
  `.stopOnError`, behind the two-sided `isFrameSatisfied`, the parking guard (`parkAxWindow`) and
  `axRect`. A probe measured one batched read at the cost of one single read (41-131 µs against
  35-135 µs). A failed slot decodes to nil through the existing getters. `getFrame` must stay a
  protocol requirement, or the generic guards dispatch statically to the two-read default
  (`AxWriteTest.testGuardReadsTheFrameOnceThroughTheElementsOwnBatch`). The batch is signposted as
  `get(_:)`, so to measure it, count `get(_:)` intervals per workspace switch before and after: a
  parked window should go from two to one per layout. **Not measured end to end.**

  The native-state read is the second user: `getNativeFlags()` reads `AXFullScreen` and
  `AXMinimized` in one batch inside `readMacosNativeState`, still in item 4's one hop per window, a
  protocol requirement for the same reason
  (`AxNativeStateReadTest.testAnOrdinaryWindowIsAskedBothFlagsInOneRead`). Finder answers
  `AXFullScreen` with an error slot, which decodes to false as its single read did. The old
  short-circuit skipped the minimized read for a fullscreen window; the batch has no second IPC to
  skip, so only its answer stays (fullscreen is never minimized). Item 4's fresh re-read before a
  mutation is unchanged and is the same batched read. Measure: `get(_:)` intervals tagged
  `AXFullScreen+AXMinimized` per refresh; expect one per window where an ordinary window used to
  cost two. Moving the read into the enumeration job waits for a measurement that
  shows the per-window hops matter after this.
- **Regression coverage is structural, not timing-based.** `PerfInvariantsTest` pins the algorithmic
  properties (workspace GC, the tray publish guard, `aliveWindowIds` being a `Set`, the `debugLog`
  autoclosure) and `AxWriteTest` counts AX operations through the mock. Neither measures wall clock,
  deliberately: "Why the benchmark is unreliable" explains why. What is *not* covered: the real
  monitor and AX paths. `Monitor.testMonitors` lets a test inject an arrangement, so
  multi-monitor logic is reachable, but nothing drives a live `AXUIElement`.

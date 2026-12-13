# 096 — MilkDrop (projectM), GOOM and AVS in TuneMender

Design for review, based on ec65132. The request is to integrate the three visualizers
in [MacAmp 0.17](https://github.com/alexrel/macamp/tree/76a54046e90d14cee8db4651c9ac1cfa42317928).
Use the actual engines with TuneMender's player, controls, sound and panels. No separate
player, download manager, AVS editor, Winamp plug-in loader, GOOM cube or new keyboard layout.

## What the listener sees

- Existing installations keep their selected Metal scene and native settings.
  Keep `visualScene` as a native scene ID. Add a separate, persistent choice of
  TuneMender / MilkDrop (projectM) / GOOM / AVS, and remember a selection per engine.
  No synthetic .tmviz files. Use engine-qualified stable keys, including the origin
  (supplied or user) and relative path. Normalize to NFC and break collisions by raw
  UTF-8 bytes (retain exact URLs). A user file can share a supplied name. GOOM always
  starts in automatic mode. Never restore an effect command.
- In the player's existing **S** picker, put the four engine choices above the results.
  Browsing a choice shows its results without switching playback. The existing search
  filters the displayed list, including relative paths, case and accent insensitive.
  Selecting a result changes the engine and closes the picker. Closing without choosing
  changes nothing. A native choice (also from Settings or a confirmed scene import)
  goes back to Metal. Keep the existing moving Metal tiles. For external engines use
  a lazy list with names, origin or parent folder, and the current selection.
  Browsing, settings and import previews never run a second external engine.
- In Settings › Visualizations add a compact engine selector with a one-line description
  per engine (also the tooltip in **S**), current preset name, counts, truncation
  status, folder access and refresh.
  Choosing an engine restores its last good selection or its default. Browse external
  presets and trigger effects only in **S**. Keep 092's native search, preview, hide,
  edit and restore features. Also offer folder access and refresh from the external
  preset lists in the player. Make controls fit in French at minimum window size.
  Give buttons labels and keyboard access. All new interface text, including ordinary
  effect names, uses L() and the 27 catalogues. Keep proper names and filenames.
- Show the actual current name on the controls. Existing next/previous commands and
  timed, per-track and shuffled changes stay within the chosen engine. Wrap, avoid
  immediate repeats when possible and do nothing with only one choice. Do not lose the
  previous native selection. GOOM runs its automatic sequence by default. Also expose
  the eight one-shot effect commands in MacAmp order (Normal, Wave, Crystal Ball,
  Scrunch, Amulette, Water, Hypercos I and II). Forcing an effect sends 1…8 once,
  then 0, even on a repeated choice. Label it as a trigger. Next, previous and cycles
  step through these triggers. Automatic clears the last trigger and resumes GOOM's
  own sequence without forcing another effect. Label the engine GOOM throughout
  and flash the command name only when triggered.
- Show the same live image in the expanded player, the stage, and all panels following
  the player, with the existing overlays, fade to black, booth controls, double click
  and shortcuts. In Panels.swift both newPanel variants default to follow while an
  external engine is selected (including the booth's screen action). Preserve native
  defaults and restored modes. Switching to fixed or independent shows that panel's
  saved native scene or the player's last native choice. Their cycles and panel picker
  stay native. Choosing there while following pins just that panel. Update labels,
  selection marks and thumbnails in Panels, BoothExtras and the player to match the
  actual image. Thumbnails can reuse an existing frame when animation is enabled.
  Otherwise show a static engine tile. They never start or keep alive a worker.
  Keep the Classic spectrum's drawing, skins and track analysis unchanged.
- Hide unavailable choices in **S** and show a disabled status with a reason in
  Settings if the helper is missing (including a bare SwiftPM build). Use Metal
  without erasing preferences. If GL creation fails mark only MilkDrop unavailable
  until explicit retry in Settings. On GL failure, render error, crash or timeout
  stop the helper and persist TuneMender as active with the last usable native
  scene or Bars. Retain the last good key per engine. Flag the in-flight or active
  file on crash, render error or timeout as failed for the session, skipping it
  in automatic changes and restoration. Keep affected engines selectable in **S**
  and Settings except for missing helper or unavailable GL. Choosing again is an
  explicit retry. Never interrupt playback. Explain failures with the selection name
  in Settings and a brief localized overlay on the expanded player, stage and visible
  followers. Never overlay blackout.
- A rejected file is recoverable. Keep the last good picture and selection until
  the new preset renders successfully. While activation is deferred, a previously
  successful selection can be saved immediately. Show an untried selection as
  pending in Settings, keeping the previous preference until its first frame.
  New choices supersede pending ones. On rejection
  report the reason, mark the key failed for this session and allow an explicit retry
  or refresh. For stepping or cycling skip failed keys and try each candidate at most
  once, cancelling on a new choice. Stop cycling if exhausted. For a missing or bad
  restored choice try the first supplied preset, then Metal. A failed manual choice
  leaves the previous selection active. If switching engines required stopping the
  worker, restore the previous good selection once or fall back to Metal.

## Presets

- Usable offline on first launch. Write three original audio-reactive .milk files
  in Visualizations/MilkDrop/ under TuneMender's licence. Copy explicitly into
  Resources/MilkDrop in build-app.sh. Include all 35 distinct classic .avs files
  from MacAmp/Resources/AVS in Resources/AVS, keeping original names (some contain
  adult language) and the BSD notice. Verified byte for byte against the presets in
  avs/vis_avs/ of https://1014.org/code/nullsoft/avs/avs_src.zip (SHA-256
  b7714af84540e8ddd1d655373135415f39569555ff0e4208a4b230745b2c50d9).
  Its LICENSE.TXT matches AVS-LICENSE.txt modulo line endings. This is a provenance
  reference only. GOOM needs no files. No network from the app.
  Document how to add a pack such as Cream of the Crop locally. No redistribution of
  that pack or third-party texture packs.
- Discover additional .milk and legacy binary .avs files recursively under
  `LibraryIndex.supportDirectory/MilkDrop` and `LibraryIndex.supportDirectory/AVS`.
  Preserve originals and subfolders. Do not scan MacAmp's data, register Finder types
  or alter 095's file routing. Scan on explicit selection, opening a list or refresh.
  On restoration defer scanning until visible and playing. While loading retain
  only the latest manual step and suspend automatic changes. Discard stale results.
  Enumerate and filter off the main thread. Sort naturally with a
  stable tie break. Skip packages, hidden entries, symlinks, non-regular files and
  unreadable files. Limit each user tree to 100,000 directory entries, 20,000
  presets and depth 32. Report truncation. No eager parsing of the entire collection.
  If a saved choice disappears, fall back deterministically to a supplied preset.
- Load only the selected preset, with a 2 MiB limit enforced on the bytes read and
  checks for regular files and path containment at use time. Reject empty, wrong
  format and malformed inputs gracefully. For projectm_load_preset_data reject
  embedded NUL and append a terminating NUL. Allow legacy .avs 0.1 and 0.2. No native
  plug-ins or dynamic libraries from user folders. Use only internal textures and
  built-in effects in this version. Document that presets depending on external images,
  fonts, SVPs, Convolution, Texer II or Text may look different or fail. Only use
  presets from trusted sources. A child process limits crash impact without providing
  a security sandbox.

## One sound source, one picture

- MacAmp's FFTAnalyzer.swift uses VisualizerPCMFeed. TuneMender already has stereo
  Float32 samples before the existing 64-band reduction. In Visual.swift, share the
  input to Visual.tick(): the player's Analyser.window(at:count:) or, when on air,
  LiveSound.heard(_:) returning the booth's mix. Never install another mixer tap,
  decode again for an engine or do conversion or IPC in an audio callback. This is
  the player's analysis signal, before final EQ. The booth's output takes precedence
  even without a player track.
- Have Player supply the physical position (cueStart + currentTime) and cue bounds
  to every Analyser.window caller, including Visual.tick, ClassicPlayer.takeVis
  and DebugScript's window command. Keep the displayed time relative to the cue.
  Do not thrash the shared four-second cache between positions or repeatedly seek
  ffmpeg. In Visual.tick share one bounded stereo read between native and external
  rendering starting at that position. The booth instead ends at the
  latest heard frame. Keep the corresponding 2,048 native-rate frames for Metal and
  its existing levels, history and waveform. For external engines, read enough for
  2,048 frames at 44,100 Hz (ceil(2048 × sourceRate / 44100) plus filter padding,
  at least the native window). Use actual decoded sample rate, including piped
  sources and BoothAudio.rate (48 kHz). Validate before arithmetic, cover 8…192 kHz,
  zero-fill unavailable data and samples outside cue boundaries or past EOF for
  both paths before filtering. Resample off the audio thread with anti-aliasing. Keep only
  the latest interleaved Float32 LR snapshot. Duplicate mono, zero nonfinite samples,
  clamp to [-1,1]. Drop queued data and stale results on seek, track or source change.
- One controller shared by visible consumers. Drive Visual.tick and panel advancement
  even without a MTKView. One timer in common run-loop modes, maximum 60 Hz, one
  external renderer per app process and at most one request in flight. Drop intervening
  frames. Fan out one immutable image directly to registered surfaces without publishing
  pixels through Visual. Preserve orientation and channels. Use the largest visible
  player, stage or follower surface by pixel area (keep incumbent on ties).
  Pick the nearest aspect from 9:16, 3:4, 1:1, 4:3, 16:9. Use the largest valid
  geometry within each engine's working resolution cap. Tune this cap and the frame
  rate ceiling within the bounds below using measured cost. Centre-crop each view
  without distortion. Debounce size changes until live resize settles.
- Respect pause, stop, hiding, minimization/occlusion, a covering picker, panel
  blackout and teardown. A visible follower continues when another view is covered.
  Freeze on pause. Allow one still only for an explicit new choice with a visible
  surface. Otherwise defer activation until visible and playing, including at launch.
  Stop frame requests and automatic switches when nothing is playing or visible.
  Only external intervals and fades count active playing time. Preserve native
  player and independent panel cycle timing. Release the worker when
  there is no consumer or on engine change and quit. Browsing never launches a
  renderer. Invalidate stale replies on selection, surface or process changes.
  Do not block SwiftUI on renderer work.

## Rendering

- Build a C helper from scripts/visual-engines/ into Contents/Helpers. Only it links
  the libraries. One active engine, except for two AVS instances during a transition.
  Use posix_spawn with POSIX_SPAWN_CLOEXEC_DEFAULT and private pipes (commands on 3,
  responses on 4, stdio to /dev/null including GOOM prints). Use the exact bundled
  executable, a minimal environment, a private empty working directory and preset
  bytes only. No shell, song paths, library paths or user-provided executable paths.
- Use bounded, versioned binary messages with lengths checked before allocating
  either side, including geometry and pixel count. Distinguish preset rejection from
  fatal errors. Use asynchronous I/O, F_SETNOSIGPIPE on each writer before use
  (fail closed), write(2) loops handling EINTR, partial I/O, EPIPE, cancellation and
  EOF. An independent watchdog kills stuck workers after 10 s for init or switch,
  3 s for a frame. Serialize exit, kill, waitpid and cleanup by process generation,
  never signal a reaped PID. In the child monitor the expected parent via kqueue
  NOTE_EXIT on a separate thread, recheck getppid after registration and _exit on
  mismatch, monitoring failure or parent death even during a blocked render.
- GOOM 1.99.4 uses MacAmpGoom.c, one instance. Stay within the wrapper's 240…800
  by 160…600 limits. Use 512 stereo frames, no embedded title or FPS, copy the
  returned pixels before the next call. Shut down on exit.
- projectM 4.1.8 uses an accelerated macOS OpenGL 4.1 core context on the worker's
  rendering thread (kCGLPFAAllowOfflineRenderers and embedded Info.plist with
  NSSupportsAutomaticGraphicsSwitching). Keep it current through destruction.
  Render offscreen into an owned framebuffer (at most 1280 × 720). In this release
  src/libprojectM/ProjectM.cpp explicitly binds draw framebuffer zero before the final
  copy. Apply a narrow, checked and dated patch to restore the caller's draw binding
  there. Omit MacAmp's optional GL buffer orphaning optimization. Test a real .milk
  and a smooth preset transition. Read back in the correct orientation. Keep
  Metal unchanged. Lock projectM's rotation and use
  TuneMender's changes. Use the load failure callback to retain the old preset.
  Feed at most projectm_pcm_get_max_samples() stereo frames per call. No GL
  initialization for the other two engines.
- AVS uses MacAmp's patched libavs 2.81d, portable interpreted EEL2, external audio
  and beat, with avs_audio_set_legacy. Follow AVSVisData in MacAmp's AVSView.swift:
  per channel 1,024-sample Hann FFT mapped to 576 unsigned spectrum bytes at
  −60…0 dB and 576 signed waveform bytes, with the 2.81d running-peak beat detector.
  Load into a fresh handle, retaining the current one on rejection. Preserve the
  feedback buffer per preset. Render RGB0 at most 640 × 480, width
  divisible by 4 and height by 2, nearest-neighbour scaling. Dissolve between two
  AVS presets for two playing seconds, freeing any previous outgoing instance.
  Neither blending nor display must corrupt the feedback buffers. Before a third
  load drop the oldest handle. Disable SVP registration (e_svp.cpp), stub library_load
  in the included platform_linux.c and verify no dlopen import in libavs. Disable
  external resources and file access by effects including e_globalvariables.cpp,
  e_eeltrans.cpp and e_colormap.cpp. Test that presets cannot load modules, read
  external images or write files.

## Build and distribution

- Keep swift build/test, the CLI and the native renderer independent of these downloads.
  make build and make release require all three and fail if any cannot be built or
  verified. Document first build network access and CMake ≥ 3.21. Permit verified
  cached builds offline. Follow scripts/build-taglib.sh for
  verified downloads, cache invalidation including script/patch changes, SOURCES and
  offline ARCHIVES. Keep products under ignored vendor/. Build for the app's architecture
  and deployment target macOS 14. Use the MacAmp scripts as references. This Mac's
  lipo rejects their -verify_arch invocation, so check the list from lipo -archs.
  Fetch the following pins, failing closed on a mismatch.
  - https://codeload.github.com/alexrel/macamp/tar.gz/76a54046e90d14cee8db4651c9ac1cfa42317928
    SHA-256 e62dbad4a1e2b38001af2fef01cb22c1b27521d3a68cdae5cc91ff76fb464de2.
    Extract only LICENSE, MacAmp/Vendor/{GOOM,AVS}/ and MacAmp/Resources/AVS/.
    Generate and check in a per-file SHA-256 manifest for those 328 files from the
    pinned archive. Export only this subset. Accept the exported tree as offline
    input without the full archive. Verify both modes against the manifest before
    patching. Reject missing, extra, linked or altered files. No temporary clone.
  - https://github.com/projectM-visualizer/projectm/releases/download/v4.1.8/libprojectM-4.1.8.tar.gz
    SHA-256 f72135e8b8e5fd807f908537255b41ac7ba4830309265e830cb756535487239e.
    Ship the pristine archive and dated patches separately. Use CMake, bundled
    evaluation library, shared library, no playlist, tests or SDL. Exclude local
    installations via CMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local".
- Embed replaceable dylibs in Contents/Frameworks, use bundle-relative install names,
  sign libraries and helper before the app. Add scripts/check-visual-engines.sh
  to release checks for signatures, deployment target, architectures, symbols,
  resources and absence of developer-machine references. Keep the app's licence.
  Include credits and licence texts in Resources/licenses (MacAmp MIT, GOOM and
  projectM LGPL, AVS BSD and all compiled dependencies). Audit GLM, SOIL2, ETC1,
  HLSL parser, projectm-eval, WDL-EEL2, pevents, json, md_fft, stb_image and sse2neon.
  Keep the helper and new build machinery under MIT, explicitly listed in NOTICE.
  Extend scripts/third-party-sources.sh and correct the claim of unmodified builds.
  Add the verified sources as above, notices, manifest, patches, helper, scripts and
  instructions to rebuild offline and replace/re-sign. Verify the extracted archive
  builds with no repository or network.
- Update CONTRIBUTING, README, both player guides and CHANGELOG. Explain controls,
  folder locations, skipped symlinks including linked directories, supported formats,
  missing effects, trusted presets, optional packs, GL and the audio sources.

## Acceptance

1. Put the catalogue, selection logic, PCM conversion, sizing, message codec and
   generation checks in TuneMenderCore for its test target. Test restoration,
   namesakes, search, wrap, random selection, failed keys and exhaustion,
   missing files, tree and size limits, broken inputs, symlink escapes, finite stereo
   conversion, mono and 44.1/48/96/192 kHz tones, CUE offset and end, source changes,
   frame sizing, framing and stale replies.
   Exercise all 27 catalogues. Run swift build --build-tests && swift test --skip-build,
   python3 -B scripts/l10n/build.py --check and git diff --check.
2. Run the actual packaged helper with silence, left/right-only tones and pulses.
   Check dimensions, pixel variation and response to sound for each engine. Exercise
   all GOOM commands, all supplied presets, a user preset of each format, changes
   during AVS fades, projectM transitions and missing GL. Check bounded memory and
   no library text leaking into the frame stream. Test a malformed file, truncated
   IPC, worker death mid-write, a hung worker and parent death during startup and
   rendering. No stuck app, stale picture or orphan.
3. In an isolated DEBUG bundle/data folder, exercise the expanded player, stage and
   two followers (including one from the booth), a fixed panel, thumb only, picker,
   pause, minimized/hidden and restored windows, booth on air, native round trip
   and relaunch. Check one worker
   and one render per frame no matter how many followers. Check no work at rest.
   Capture the three engines in the actual player and the English and French chooser.
   Exercise MP3, piped, CUE and a seek. Play a late cue from a piped source with
   Classic and a follower visible together. Check the debug window command and
   both views agree on position, without ffmpeg restarts or cache churn. Test
   pending settings, crash, relaunch and explicit retry. Music and queue survive
   worker failure.
4. Add DEBUG-only TUNEMENDER_ENGINE and TUNEMENDER_PRESET (catalogue key, never
   an absolute path) and counters for frames, drops, response time and timeouts.
   Measure all engines on a 6K surface with two followers, or simulate that geometry
   and report it. Record app and helper CPU, frame rate, memory and UI latency.
   1280 × 720 × 4 at 60 Hz can move 221 MB/s through pipes. Reduce render size or
   cadence if necessary to keep interaction fluid and avoid audio dropouts.
5. Verify a standalone build, codesign, otool, resources, third-party notices and
   the source archive rebuild. Report any machine-specific gaps. Have Claude review
   implementation and tests after the design is approved.

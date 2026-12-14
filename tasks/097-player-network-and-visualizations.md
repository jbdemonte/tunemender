# 097 — Playback, local network, Classic windows and visualizations

Proposed for approval against c2729ab. Implement in the order below, in separately
testable commits. The reference for the features is [MacAmp 0.17](https://github.com/alexrel/macamp/tree/76a54046e90d14cee8db4651c9ac1cfa42317928).
Keep TuneMender's own interface, audio path, original artwork and keyboard bindings.
This plan describes future work. The README describes shipping features only.

## Baseline and boundaries

- Keep the first-launch choice, mini player above other windows by default, both
  toggles in General, Finder Open With and both Services (094–095). Opening media
  before choosing the launch window must still defer the question. Never reset a
  user's settings as part of an upgrade.
- Keep projectM, GOOM and AVS as built in 096. One TuneMenderVisual child at a time,
  even with the Studio open. No Windows DLLs, SVPs, arbitrary executable plug-ins,
  or changes to the audio thread to load resources. A preset is trusted data
  supplied by the listener. Keep failure recovery to Metal and the last usable key.
- No AVS editor in this scope. No radio directory or recorder, Subsonic, Last.fm,
  CD ripping, general purpose converter, plug-in SDK or web browser. Web links in
  bookmarks open in the system browser. DLNA playback is a separate explicit action.
- Changes to the library remain read-only during playback, analysis, sync and
  export. The sole new write to an original is a separately confirmed, manual
  local MP3 tag edit in section 4. Never run this operation on a scan or transfer.
- New network services and global keys are off initially. No request on initial
  launch. Explain what data leaves the Mac before enabling a feature. Each switch
  is independent. Local files, the CLI, the mini player and tests work offline.
- Put models, persistence and deterministic logic in TuneMenderCore, system services,
  windows and lifecycle in TuneMenderApp. Read old settings and sessions. Use L()
  and all 27 catalogues for new controls, errors and accessibility labels. Update
  both player guides, the English README and changelog as features ship.

## 1. Background controls and bookmarks

- Add a Settings › General switch and a list of global shortcuts. Use discrete
  macOS hot-key registrations while the app is running. Register only enabled
  combinations, report a conflict on the individual row, keep others working and
  unregister on change, disable and quit. No keyboard recording or event tap.
- Offer Control-Option plus X for play, C or Space for play/pause, V for stop,
  Z or Left for previous, B or Right for next, Up/Down for volume and M for mute.
  Show the actual layout, allow changing or clearing a binding and restoring
  defaults. Reject duplicates, bare typing keys and app-reserved combinations.
  Preserve media keys, the active app's focus and local shortcuts. Route commands
  once through the same Player actions as the UI. Respect blocked startup,
  an empty queue, the on-air booth and existing stop semantics.
- Add a Bookmarks menu and editable, reorderable list in Application Support.
  Store a name and a local track identity (including CUE or console song), an
  HTTP(S) link or a DLNA item from section 6. Offer bookmark current/selection,
  rename, remove, queue or play playable items. Keep unrelated favorites intact.
  Handle moved/missing media by showing unavailable and allowing relink. No
  automatic fetching of links or URLs supplied by a playlist.
- Test with another app active, a conflicting shortcut, two keyboard layouts,
  re-enabling, no double action, bookmark restoration and missing volumes.

## 2. Docked modules, lyrics and Classic skins

- Extend FlyingDock and FlyingPlayerController beyond reader, queue and equaliser.
  Add separately toggleable Artwork, Lyrics, Sleep Timer, Studio and Enhancer
  modules. Each opens independently, snaps on every side of a compatible module,
  follows the group, detaches and remembers its position, visibility and size.
  Preserve old dock keys, prevent cycles and overlap, recover off-screen frames,
  respect the player's window level, scale, hide and solo rules. Closing one
  module keeps playback and the other modules running. Use the same state as the
  existing controls. The timer shows remaining time, presets, custom minutes,
  cancel, end of track, pause, fade to pause and stop. Keep the existing default.
- Read .msz HD archives as data using ClassicArchive and ClassicHD. Inspect the
  [MacAmp HD format](https://github.com/alexrel/macamp-skins) and map its image
  names, logical coordinates, scale and transparency to the existing renderer.
  Support Finder, drop, picker, preview and report. Offer a link to the upstream
  MacAmp HD Skins pack and import a user-selected MacAmp-HD-Skins.zip or extracted
  pack folder in one operation. Read only the contained .msz archives, including
  those under a .macampplugin directory, without installing or running the plugin.
  Show names, conflicts and skipped entries before import. Apply the archive
  limits to the combined expansion. Test a mixed pack and duplicate names.
  Preserve .wsz and
  TUNEMENDER-HD.JSON. Keep same-name files distinct. Use skin-supplied generic
  frames for modules (GEN.BMP and AVS.BMP where available), with native fallback.
  Decode .cur and .ani including hotspot, transparency and per-frame timing.
  Animate only over matching visible controls. Fall back to the system cursor.
  Enforce the existing archive, pixel and memory limits. Generate test assets.
- Reuse Lyrics.read and LyricsViews. Embedded lyrics win, then a sibling .lrc.
  Offer manual lookup and a separate automatic fallback with consent through
  [LRCLIB](https://lrclib.net/docs). Send artist, title, album when available and
  duration, never the path. Skip insufficient metadata. Match by artist/title
  and duration, show candidates on ambiguity, honor instrumental results.
  Cancel stale requests on track change. Cache matched text locally with a
  clear command, honor service rules and handle no result, backoff and offline.
  Show attribution. Keep highlighting and click-to-seek in both views.
- Test the old three-window layout, every new module, scaling, monitor loss,
  sleep with the window closed, malformed pictures/cursors, response races,
  local lyrics precedence and zero network calls with the option off.

## 3. Complete the visualization controls

- The Studio is a dockable follower with engine/preset name, context menu,
  search by folder/name, previous/next, shuffle, full screen and independent
  close. Reuse PlayingScene and ExternalSurface. Cover, blackout and pause rules
  apply across all consumers. Shortcuts below apply only with visualization
  focus, outside search and text editing. Leave the main player's M, S, F,
  Space and all booth shortcuts unchanged. Supply menu equivalents.
- AVS supports F1–F12 and digits 0–9 to recall a preset, Control plus the key
  to assign the current confirmed preset. Confirm overwrites, allow clearing,
  persist stable IDs, flag missing entries. Add U/Y stepping, R shuffle,
  T name display and a configurable interval in playing seconds. Keep the
  two-second dissolve. GOOM F1–F8 send one-shot commands in the existing order.
- Add GOOM flat/cube, CinemaScope, zoom/camera reset and distance controls
  (Studio M and keypad +/−). Draw a depth-tested rotating cube from the current
  GOOM image using Metal, with a flat fallback. Share the result across
  followers. Do not start a second engine or use a second PCM feed. Offer
  automatic or manual working dimensions within 240–800 by 160–600 and a
  5–30 fps limit or the existing 60 Hz ceiling. Preserve aspect and square pixels.
- For AVS and MilkDrop offer Follow player (default), Never, On track change
  or After N seconds, with a separate shuffle override that defaults to the
  player's setting. Resolve these into one policy in ExternalVisual. Only this
  policy can advance the active engine. Neither a second timer nor the engine's
  internal playlist may advance it. Reset elapsed time on manual selection and
  policy change. Test a track boundary at an interval deadline, paused playback,
  returning to native cycles and independent panels.
- MilkDrop gets its own shuffle/interval and Sharp Retina switch. Default to the
  measured adaptive caps in VisualSize. For sharp mode render to backing pixels
  up to 2560 × 1440, with a lower cadence when needed. Change both sides of
  VisualFrame, renderer.c, milkdrop.c (including the scanline scratch storage)
  and their size and memory tests together. Never silently exceed the 096
  protocol's limits. Version the new protocol. Fall back to adaptive on pressure.
- Add Import Files/Folder and Install Pack with counts, progress, cancel and
  removal for the 9,795 MilkDrop Cream of the Crop and 112 Winamp 2.95 AVS
  collections. See the [pack guides](https://github.com/alexrel/macamp/tree/main/guide/plugins).
  Verify provenance and permission for each pack before offering downloads.
  Fetch only on explicit request from a pinned, verified source. Do not ship
  collections without redistribution rights. Allow user-selected local archives
  even when a download is unavailable. Extract data only, ignore executables,
  reject links, traversal and oversized expansions, enforce 096 catalogue bounds,
  stage atomically under a distinct pack folder and preserve edited files on removal.
- Support user-supplied MilkDrop textures by pack, limited to validated JPEG and
  PNG images. Resolve by logical name within that pack, reject ambiguous names,
  links and absolute paths. Decode within pixel and byte budgets away from the
  main thread. Provide bounded image data over the versioned helper protocol and
  an in-memory projectM texture resolver. Never hand a folder or arbitrary file
  path to the child. Keep AVS file access disabled. Missing images must degrade
  gracefully. Update build patches, notices and offline rebuild instructions.
- Exercise all slots, stale keys, repeated commands, pack collisions, cancelled
  installs, old IPC rejection, and texture changes across packs. Check one child
  with two followers. Compare frame rate, peak memory, UI latency and audio
  continuity for default, cube and Retina settings with 096's benchmark.

## 4. Sound and manual file information

- Preserve the current TrackGain attenuation by default. Offer Off, Track and
  Album, measure untagged files or leave unchanged, and an opt-in increase for
  quiet tracks only when a reliable peak permits it. Use ReplayGain/R128 album
  gain and peak when consistent. Otherwise measure the whole local album using
  integrated loudness and maximum peak, keyed by album identity and member
  fingerprints. One gain per album preserves track dynamics. Keep incomplete
  results out of the cache. Cap boosts at 12 dB and below clipping, smooth live
  changes, handle crossfades and avoid applying the correction twice in the booth.
- Add genre to the playback metadata where absent. Match normalized genre to a
  saved EQ curve. Explicit album EQ wins, then genre, then general. Keep Classic
  AUTO's existing meaning. Add a bypassable Enhancer with fidelity, ambience,
  stereo width/3D, dynamic boost, bass and speaker/headphone profiles. Use
  TuneMender DSP, original controls and gain protection, with no second gain
  stage on handoff. Test bypass equivalence, finite output, mono, peaks,
  sample-rate changes, no clicks, voice transitions and the on-air mix.
- Offer File Info from queue, library and Classic. Show file properties and
  ID3v1 and ID3v2 side by side for local MP3 files. Extend TagBridge to
  preserve both independently, including unknown frames and cover art. Preview
  differences, warn on lossy encodings or truncation, allow field copy between
  versions. Default to read-only. Editing an original requires an explicit Edit
  Original and confirmation of file and fields, with Save a Copy as the
  non-destructive alternative. Use Backup, a same-volume staged write, recheck
  identity, verify audio and unrelated metadata, atomic replacement and undo.
  Refresh the index and player after success. No writes through links, to a
  remote source, CUE segment or playing file. Test on generated copies including
  cancellation, changed input, backup failure, read-only media and recovery.

## 5. Direct remote control

- A Settings switch starts a local listener on a selected private LAN interface.
  Show the URL, a short-lived single-use pairing QR code, pending device approval,
  connected devices and revocation. Include a manual pairing route. Serve the
  mobile UI from the app. No relay, port mapping, external scripts or cloud account.
  Explain the local-network prompt and trusted-network requirement. Provide
  NSLocalNetworkUsageDescription and handle denial and network changes.
- Keep control traffic confidential and authenticated. Validate the pairing and
  transport design on iOS Safari and Android before shipping, including certificate
  trust on a LAN without public DNS. Do not instruct users to ignore certificate
  errors. Do not log pairing values or expose local paths. Restrict operations
  to approved devices and the explicit player controls. Stop listening and end
  connections on disable or quit. No uploads, audio streaming or file browsing.
- Mirror the current track, time, artwork, play/pause, stop, seek, previous/next,
  volume, balance, repeat, shuffle, searchable queue with play/reorder and
  ten-band EQ, preamp and presets. Use the same actions as the Mac. Publish
  changes from any controller and reconnect after sleep with a fresh snapshot.
  Reject stale queue mutations using entry identity and revision. Never take
  audio away from the booth unexpectedly. Test two devices, offline LAN,
  cancellation, revocation, conflicts, disable and reconnect.
- Add Library search alongside Queue on paired devices. Search the Mac's existing
  local index by title, artist and album, ignoring case and accents. Debounce input,
  bound and page results, and discard stale queries. Send display metadata and
  opaque references, never paths. Resolve each selection on the Mac and offer
  Play now or Add to queue. Test missing media, repeat titles and revocation.
  Use a standard search field compatible with keyboard dictation. Offer an
  optional microphone button only when local speech recognition is available
  in the browser, on explicit tap. Only text reaches the Mac. Let the listener
  correct it before playing anything. Keep typing available on denial or failure.

## 6. UPnP / DLNA music servers

- Add an optional Servers section alongside mounted folders. Discover local
  MediaServers with SSDP and expire missing devices. Browse ContentDirectory
  with pagination, artwork, metadata, optional server search and user refresh.
  Deduplicate by device UDN and object ID. Follow a returning server across IP
  changes. No remote renderer control or sharing the Mac library.
- Extend Track and Session.Entry with a backwards-compatible source descriptor
  for server items. Persist stable identities, not transient media URLs. Re-resolve
  on explicit playback, never start discovery while disabled. Show unavailable
  queue rows for missing servers. Keep local CUE and subtrack identity intact.
  Exclude remote items from file writes, drive transfer and local-path exports.
- Use a bounded network reader with cancellable buffering and range seeking
  when supported. Keep ffmpeg network-disabled. Decode once through a PlayerVoice
  adapter with stereo analysis for 096, EQ, volume and media keys. Handle a
  stalled source, unknown duration, loss of a server, retry and skip without
  blocking the UI. Limit XML, artwork and media reads to the selected local
  server and validate responses. Test simulated discovery, paging, reconnect,
  seekable and non-seekable streams, malformed responses, old sessions and a
  real NAS when available. Use fixtures in automated tests.

## 7. MIDI songs and video

- Support .mid, .midi, .kar and RIFF MIDI .rmi. Use macOS General MIDI and
  offline audio rendering to a bounded, cancellable stereo cache keyed by file
  fingerprint and renderer version. Keep track identity, metadata and duration
  separate from the cache. Support tempo changes, instrument programs, drums,
  seek, EQ, crossfade and visuals. No external MIDI messages. Preserve DJ
  controller mappings. Verify with original fixtures, tempo changes, broken
  chunks, excessive duration, cache eviction and repeated opens.
- Add local video playback in a resizable window with full screen, transport,
  selection of every audio track by stable ID (label with number, name, language
  and codec when known), embedded text subtitles and adjacent or selected
  SRT/WebVTT, including Off, offset and size. AVFoundation first, a separately
  bounded FFmpeg decode path for unsupported containers/codecs. Cover MP4/H.264,
  MKV/H.264, AVI/MPEG-4 Part 2, WebM/VP9 and WMV/WMV2. Document the tested
  matrix and report unsupported tracks. Retain the LGPL build, no network,
  no GPL or non-free options, source archive and binary checks.
- Use one audible path and playback clock, preserve sync on seek, pause,
  track change, sleep and output switch. Test two tracks in the same language
  and one with no language tag. Avoid overlapping video audio on
  advance. Close stops video and retains the queue. Test common frame rates,
  30 minutes of drift, rotated video, silent tracks and subtitle encodings.
  Probe streams so audio-only WebM keeps working and a cover image does not
  turn an audio file into a video. Exclude videos from automatic music scans,
  the booth and drive transfers. Wire explicit opens of both formats through
  OpenedFiles, OpenRequest, the bundle declarations and Services. Keep mixed
  audio/video queues in order. Update the session schema compatibly.

## 8. Distribution and updates

- Keep local ad hoc builds. Provide a separate Developer ID release path for
  distribution outside the Mac App Store. Preserve the existing bundle ID.
  Sign nested libraries, helpers and update components inside out, then the
  application with hardened runtime and secure timestamp. Avoid broad entitlements.
  Test microphone, local network, Metal, OpenGL, both helpers and replaceable
  libraries. Validate, notarize with notarytool, staple and verify the distributed
  artifacts on a clean Mac. Keep source archives and replacement instructions.
  Use the owner's signing identity only for an authorized release.
- Plan for [Sparkle 2](https://sparkle-project.org/documentation/) with a signed
  appcast and signed update archives on GitHub Releases. Supply the feed URL
  and public key at build time. Keep private keys outside source and binaries.
  During the private phase prepare packaging, signing and testing against a local
  feed. Defer live update checks until a public feed and downloadable assets
  exist. Disable checks in unconfigured builds including at startup. Never embed
  GitHub credentials. A public release-only repository may host the feed later
  while the source repository stays private. Publish the versioned archive and
  corresponding third-party sources before advertising an update in the feed.
  No publication or changes to repository visibility in this task.
- Allow manual checks and optional periodic checks, show version and notes,
  install on restart after consent, defer during playback, recording or writes.
  Enforce increasing build numbers and OS compatibility. Verify an upgrade with
  a local test feed, bad signatures, offline startup, cancelled installation and
  recovery. Recheck old preferences, the session and no repeat welcome.

## Acceptance for each delivery

Run `swift build --build-tests && swift test --skip-build`,
`python3 -B scripts/l10n/build.py --check` and `git diff --check`. Use a separate
debug bundle ID and temporary TUNEMENDER_DATA for UI tests in English and French.
Verify keyboard controls, VoiceOver labels, small screens and the prior feature's
regressions. Rebuild the standalone bundle when packaging changes. Run the
packaged visualization and ffmpeg checks after media changes. Record untested
hardware, permissions or services. Never use a real collection for write tests.

# Coverage of the skin format

This table says, for every field of a `.tmskin` file, where it is drawn in the application and which
test covers it. It is filled from the code and the tests, and it says **none** where a field has no
drawing or no test. The tests named are in `Tests/TuneMenderCoreTests/SkinFileTests.swift` unless
another file is given.

## Fields without a drawing

Read, kept and merged, but not drawn by this version:

- `$schema` — an editor hint; the parser accepts it and ignores it (test: `testTheSchemaKeyIsAcceptedAndIgnored`).
- `schema_version` — decides the “newer TuneMender” warning only.
- `based_on` — decides the merge only.
- `metadata.version`, `metadata.license`, `metadata.tags` — kept; the Look tile shows only the author and the description.
- `displays.roles.key` and `displays.roles.title` — parsed and resolved, but the deck display reads only the `time` and `bpm` roles.
- `controls.knob.states`, `controls.fader.states`, `controls.platter.states`, `controls.meter.states` — kept with the warning **Not drawn yet by this version**.
- `states.focused` — kept with the warning **Not drawn: TuneMender shows no focus ring.**
- `states.assigned` on any role but `pad` — kept with the warning **Only the pads have this state.**

## Fields without a test

- The drawing of every field is exercised only by hand; the tests below cover parsing, ranges,
  merging and the resolved values the drawing reads.
- `displays.roles.key`, `displays.roles.title` — no test.
- The role overrides `sync`, `loop`, `transport`, `record`, `toggle`, `navigation`, `eq_high`,
  `eq_mid`, `master`, `cue_mix`, `cue_level`, `tempo`, `cross` and `channel` have no test of their
  own; the role mechanism is tested with `play`, `cue`, `gain`, `eq_low` and `pad`.
- `metadata.tags` has a parsing test, but no drawing (see above).

## Colours and character (version 1)

| Field | Drawn in | Test |
|---|---|---|
| `backdrop` | `BoothViews.swift`, `BoothWindow` body (window background) | `testColours` |
| `plate` | `BoothControls.swift`, `BoothPlate.body` (version 1 gradient); `BoothSheets.swift`, `SkinTile` | `testColours`, `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `edge` | `BoothControls.swift`, `BoothPlate.body`, `BoothScreenSurface.body`, `BoothSurfaceBackground` | `testColours` |
| `corner` | `BoothControls.swift`, `BoothPlate.body`, `BoothScreenSurface.body`; `BoothViews.swift`, `DeckView` overlays | `testANumberAndASwitch` |
| `text` | `BoothControls.swift`, `BoothLabel`, `Pill`; `BoothViews.swift`, `info`, `top`; `BoothLibrary.swift`, `row` | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `dim` | `BoothControls.swift`, `Knob.legacyKnob`, `Fader`; `BoothViews.swift`, `states`, `firstSteps`; `BoothLibrary.swift`, `row` | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `deck_a` | `BoothSkin.tint(0)`; `BoothViews.swift`, `DeckView`; `BoothControls.swift`, `Platter`, `LevelMeter` | `testColours` |
| `deck_b` | `BoothSkin.tint(1)`; `BoothViews.swift`, `DeckView`; `BoothControls.swift`, `Platter`, `LevelMeter` | `testColours` |
| `accent` | `BoothControls.swift`, `Knob`, `Fader`, `Pad`, `Pill`; `BoothViews.swift`, `MixerView`, `transition` | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `knob` | `BoothControls.swift`, `Knob.legacyKnob` and `Knob.modernKnob` (body without `body_fill`) | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `knob_mark` | `BoothControls.swift`, `Knob.legacyKnob` (mark without `mark_color`) | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `cap` | `BoothControls.swift`, `Fader.body` (cap without `cap_fill`) | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `slot` | `BoothControls.swift`, `Knob.legacyKnob`, `Fader.body`, `LevelMeter` (track/off without a V2 colour) | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `button_face` | `BoothControls.swift`, `Pad.legacyBody` and `Pad.buttonFace`; `BoothViews.swift`, menus | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `screen` | `BoothControls.swift`, `BoothScreenSurface.body` (version 1 paths), `Platter.wheel`; `BoothViews.swift`, `info` | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `screen_text` | `BoothViews.swift`, `info` (artist, time, BPM); `BoothControls.swift`, `BoothDisplayGround` (LCD frame) | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `disc` | `BoothControls.swift`, `Platter.vinyl`, `Platter.wheel`, `Platter.flat` | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `groove` | `BoothControls.swift`, `Platter.vinyl`, `Platter.flat` | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `metal` | `BoothControls.swift`, `Platter.vinyl`, `Platter.wheel`, `BoothScrews` | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `wave_low` | `BoothControls.swift`, `ScrollingWave.draw` and `modernDraw` (spectrum) | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `wave_mid` | `BoothControls.swift`, `ScrollingWave.draw` and `modernDraw` (spectrum) | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `wave_high` | `BoothControls.swift`, `ScrollingWave.draw`, `OverviewWave.legacyDraw` and `modernDraw` | `testTheSkinsSuppliedAsFilesHoldTheFrozenValues` |
| `font` | `BoothControls.swift`, `BoothLabel`; `BoothViews.swift`, `info`, `top`; every `Text(design:)` | `testEveryChoice` |
| `glow` | `BoothControls.swift`, `Knob`, `Pad.buttonFace`, `Platter.wheel`, `ScrollingWave`; `BoothViews.swift`, `DeckView` | `testANumberAndASwitch` |
| `screws` | `BoothControls.swift`, `BoothPlate.body` and `BoothScrews` | `testANumberAndASwitch` |
| `scheme` | `BoothSkin.well`; `Pad.nativeText`; `BoothPlate` shadow colour | `testEveryChoice` |

## File, version and metadata

| Field | Drawn in | Test |
|---|---|---|
| `$schema` | none (editor hint) | `testTheSchemaKeyIsAcceptedAndIgnored` |
| `name` | `BoothSheets.swift`, `SkinTile`; `BoothSkin.title` | `testMinimalFile`, `testTheSuppliedSkinsAreNamedAndDrawnDifferently` |
| `based_on` | none directly (merge, `BoothSkins.swift`, `BoothSkins.make`) | `testBasedOn` |
| `schema_version` | none directly (warning in `SkinFile.parse`) | `testSchemaVersion` |
| `metadata.author` | `BoothSheets.swift`, `SkinTile.tooltip` | `testMetadata` |
| `metadata.description` | `BoothSheets.swift`, `SkinTile.tooltip` | `testMetadata` |
| `metadata.version` | none (kept) | `testMetadata` |
| `metadata.license` | none (kept) | `testMetadata` |
| `metadata.tags` | none (kept) | `testMetadata` |

## Style and size of the controls (version 1)

| Field | Drawn in | Test |
|---|---|---|
| `button_style` | `BoothControls.swift`, `Pad.legacyBody` and `Pad.buttonFace` | `testEveryChoice` |
| `button_corner` | `BoothControls.swift`, `BoothSkin.padCorner`, `Pad.legacyBody` and `Pad.modernBody` | `testEveryChoice` |
| `knob_style` | `BoothControls.swift`, `Knob.legacyKnob` and `Knob.modernKnob` | `testEveryChoice` |
| `fader_style` | `BoothControls.swift`, `Fader.body` | `testEveryChoice` |
| `platter_style` | `BoothControls.swift`, `Platter.body` and `modernPlatter` | `testEveryChoice` |
| `control_scale` | `BoothControls.swift`, `Knob`, `Fader`, `Pad` (`skin.controlScale`); `BoothViews.swift` | `testEveryChoice` |
| `label_size` | `BoothControls.swift`, `BoothLabel`; `BoothSkin.resolveLooks` (`typography.labelScale`) | `testEveryChoice` |

## `layout`

| Field | Drawn in | Test |
|---|---|---|
| `layout.mixer` | `BoothViews.swift`, `decksRow` | `testLayout` |
| `layout.waves` | `BoothViews.swift`, `BoothPlan` and the booth body | `testLayout` |
| `layout.platter` | `BoothViews.swift`, `DeckView.pairBody`, `largeBody`, `orderedBody` | `testLayout` |
| `layout.deck_order` | `BoothView`, `BoothSkin.orderedDeckRows`, `DeckView.orderedBody` | `testLayout` |
| `layout.lower` | `BoothViews.swift`, `applyLowerPlacement` | `testLayout` |
| `layout.gap` | `BoothViews.swift`, `BoothPlan.init`, `BoothGapKey`, `DeckView` | `testTheLayoutMeasures` |
| `layout.wave_height` | `BoothViews.swift`, `BoothPlan.init` | `testTheLayoutMeasures` |
| `layout.platter_scale` | `BoothViews.swift`, `BoothPlan.init`, `DeckView` | `testTheLayoutMeasures` |
| `layout.library_fraction` | `BoothViews.swift`, `BoothPlan.init` | `testTheLayoutMeasures` |

## `surfaces`

Every field is read for `panel` and for `screen`; the paths below name both.

| Field | Drawn in | Test |
|---|---|---|
| `surfaces.{panel,screen}.fill` | `BoothControls.swift`, `BoothSurfaceBackground` (via `BoothPlate` and `BoothScreenSurface`) | `testEverySurfaceField` |
| `surfaces.{panel,screen}.corner` | `BoothPlate.body`, `BoothScreenSurface.body` (`SkinShape`) | `testEverySurfaceField` |
| `surfaces.{panel,screen}.shape` | `BoothControls.swift`, `SkinShape.path`, used by both surfaces | `testEverySurfaceField` |
| `surfaces.{panel,screen}.chamfer` | `BoothControls.swift`, `SkinShape.path` (`chamfered`) | `testEverySurfaceField` |
| `surfaces.{panel,screen}.border_width` | `BoothSurfaceBackground`, `BoothScreenSurface.body` | `testEverySurfaceField` |
| `surfaces.{panel,screen}.border_color` | `BoothSurfaceBackground`, `BoothScreenSurface.body` | `testEverySurfaceField` |
| `surfaces.{panel,screen}.inner_border_width` | `BoothSurfaceBackground` | `testEverySurfaceField` |
| `surfaces.{panel,screen}.inner_border_color` | `BoothSurfaceBackground` | `testEverySurfaceField` |
| `surfaces.{panel,screen}.relief` | `BoothSurfaceBackground` (light top, dark bottom edge) | `testEverySurfaceField` |
| `surfaces.{panel,screen}.shadow` | `BoothPlate.body` and `BoothScreenSurface` | `testEverySurfaceField` |
| `surfaces.{panel,screen}.texture` | `BoothControls.swift`, `BoothTexture` and `BoothTextureCache.render` | `testEverySurfaceField` |
| `surfaces.{panel,screen}.texture_opacity` | `BoothControls.swift`, `BoothTexture.opacity` | `testEverySurfaceField` |
| `surfaces.{panel,screen}.texture_scale` | `BoothControls.swift`, `BoothTextureCache.render` | `testEverySurfaceField` |
| `surfaces.{panel,screen}.texture_color` | `BoothControls.swift`, `BoothTextureCache.render` | `testEverySurfaceField` |
| `surfaces.{panel,screen}.texture_angle` | `BoothControls.swift`, `BoothTextureCache.render` | `testEverySurfaceField` |

## `controls.button` and `states`

| Field | Drawn in | Test |
|---|---|---|
| `controls.button.style` | `BoothControls.swift`, `Pad.buttonFace` | `testEveryButtonField` |
| `controls.button.shape` | `BoothControls.swift`, `SkinShape` in `Pad.modernBody` | `testEveryButtonField` |
| `controls.button.chamfer` | `BoothControls.swift`, `SkinShape` in `Pad.modernBody` | `testEveryButtonField` |
| `controls.button.corner` | `BoothControls.swift`, `SkinShape` in `Pad.modernBody` | `testEveryButtonField` |
| `controls.button.border_width` | `BoothControls.swift`, `Pad.buttonFace` | `testEveryButtonField` |
| `controls.button.indicator` | `BoothControls.swift`, `Pad.indicator` | `testEveryButtonField` |
| `controls.button.indicator_color` | `BoothControls.swift`, `Pad.indicator` | `testEveryButtonField` |
| `controls.button.icon_scale` | `BoothControls.swift`, `Pad.modernBody` (symbol size) | `testEveryButtonField` |
| `controls.button.states.<name>.fill` | `BoothControls.swift`, `Pad.modernBody` (`faceFill`) | `testEveryButtonField` |
| `controls.button.states.<name>.text` | `BoothControls.swift`, `Pad.modernBody` (`stateText`) | `testEveryButtonField` |
| `controls.button.states.<name>.border` | `BoothControls.swift`, `Pad.buttonFace` | `testEveryButtonField` |
| `controls.button.states.<name>.glow` | `BoothControls.swift`, `Pad.buttonFace` | `testEveryButtonField` |
| `controls.button.states.<name>.opacity` | `BoothControls.swift`, `Pad.modernBody` (`stateOpacity`) | `testEveryButtonField` |
| `controls.button.states.assigned` | `BoothControls.swift`, `Pad.modernBody` (pads only) | `testTheAssignedStateOfThePads` |
| `controls.button.states.focused` | none (warned) | `testTheSixButtonStatesAreKeptAndOnlyFocusedWaits` |

## `controls.knob`

| Field | Drawn in | Test |
|---|---|---|
| `controls.knob.style` | `BoothControls.swift`, `Knob.modernKnob` and `Knob.legacyKnob` | `testEveryKnobField` |
| `controls.knob.ticks` | `BoothControls.swift`, `Knob.modernKnob` (tick loop) | `testEveryKnobField` |
| `controls.knob.tick_length` | `BoothControls.swift`, `Knob.modernKnob` | `testEveryKnobField` |
| `controls.knob.tick_color` | `BoothControls.swift`, `Knob.modernKnob` | `testEveryKnobField` |
| `controls.knob.indicator` | `BoothControls.swift`, `Knob.modernKnob` (line, dot, arc) | `testEveryKnobField` |
| `controls.knob.mark_color` | `BoothControls.swift`, `Knob.modernKnob` | `testEveryKnobField` |
| `controls.knob.mark_width` | `BoothControls.swift`, `Knob.modernKnob` | `testEveryKnobField` |
| `controls.knob.body_fill` | `BoothControls.swift`, `Knob.modernKnob` (`skin.shading`) | `testEveryKnobField` |
| `controls.knob.track_color` | `BoothControls.swift`, `Knob.modernKnob` | `testEveryKnobField` |
| `controls.knob.value_color` | `BoothControls.swift`, `Knob.modernKnob` | `testEveryKnobField` |
| `controls.knob.arc_width` | `BoothControls.swift`, `Knob.modernKnob` | `testEveryKnobField` |
| `controls.knob.center_mark` | `BoothControls.swift`, `Knob.modernKnob` | `testEveryKnobField` |
| `controls.knob.states` | none (warned) | `testAStylesObjectOnAKnobIsAWarning` |

## `controls.fader`

| Field | Drawn in | Test |
|---|---|---|
| `controls.fader.style` | `BoothControls.swift`, `Fader.body` | `testEveryFaderField` |
| `controls.fader.cap_shape` | `BoothControls.swift`, `Fader.customCap` | `testEveryFaderField` |
| `controls.fader.cap_fill` | `BoothControls.swift`, `Fader.customCap` | `testEveryFaderField` |
| `controls.fader.cap_mark` | `BoothControls.swift`, `Fader.customCap` | `testEveryFaderField` |
| `controls.fader.track_width` | `BoothControls.swift`, `Fader.body` | `testEveryFaderField` |
| `controls.fader.track_color` | `BoothControls.swift`, `Fader.body`, `Fader.segmentedTrack` | `testEveryFaderField` |
| `controls.fader.value_color` | `BoothControls.swift`, `Fader.body`, `Fader.segmentedTrack` | `testEveryFaderField` |
| `controls.fader.segments` | `BoothControls.swift`, `Fader.segmentedTrack` | `testEveryFaderField` |
| `controls.fader.segment_gap` | `BoothControls.swift`, `Fader.segmentedTrack` | `testEveryFaderField` |
| `controls.fader.center_mark` | `BoothControls.swift`, `Fader.body` | `testEveryFaderField` |
| `controls.fader.states` | none (warned) | `testAStylesObjectOnAKnobIsAWarning` (fader half) |

## `controls.platter`

| Field | Drawn in | Test |
|---|---|---|
| `controls.platter.style` | `BoothControls.swift`, `Platter.modernPlatter` | `testEveryPlatterField` |
| `controls.platter.rim_width` | `BoothControls.swift`, `modernRecord`, `modernWheel`, `modernFlat`, `modernJog`, `modernMechanical`, `modernSegmented` | `testEveryPlatterField` |
| `controls.platter.rim_fill` | same functions (`fillShading`) | `testEveryPlatterField` |
| `controls.platter.rim_ticks` | same functions (`rimTicks`, sector count) | `testEveryPlatterField` |
| `controls.platter.disc_fill` | same functions (`fillShading`) | `testEveryPlatterField` |
| `controls.platter.groove_color` | `BoothControls.swift`, `Platter.modernGrooves`, `modernFlat` | `testEveryPlatterField` |
| `controls.platter.groove_count` | `BoothControls.swift`, `Platter.modernGrooves` | `testEveryPlatterField` |
| `controls.platter.marker` | `BoothControls.swift`, `Platter.marker` | `testEveryPlatterField` |
| `controls.platter.marker_color` | `BoothControls.swift`, `Platter.marker` | `testEveryPlatterField` |
| `controls.platter.marker_size` | `BoothControls.swift`, `Platter.marker` | `testEveryPlatterField` |
| `controls.platter.center` | `BoothControls.swift`, `Platter.modernCentre` | `testEveryPlatterField` |
| `controls.platter.center_fraction` | `BoothControls.swift`, `Platter.modernCentre` | `testEveryPlatterField` |
| `controls.platter.states` | none (warned) | `testAStylesObjectOnAKnobIsAWarning` |

## `controls.meter`

| Field | Drawn in | Test |
|---|---|---|
| `controls.meter.style` | `BoothControls.swift`, `LevelMeter.modernMeter` | `testEveryMeterField` |
| `controls.meter.segments` | `BoothControls.swift`, `drawLamps`, `drawContinuous`, `drawAnalog` | `testEveryMeterField` |
| `controls.meter.segment_gap` | `BoothControls.swift`, `drawLamps` | `testEveryMeterField` |
| `controls.meter.low_color` | `BoothControls.swift`, `lowColour`, used by every style | `testEveryMeterField` |
| `controls.meter.mid_color` | `BoothControls.swift`, `midColour`, used by every style | `testEveryMeterField` |
| `controls.meter.high_color` | `BoothControls.swift`, `highColour`, used by every style | `testEveryMeterField` |
| `controls.meter.off_color` | `BoothControls.swift`, `offColour` | `testEveryMeterField` |
| `controls.meter.peak_hold` | `BoothControls.swift`, `drawLamps`, `drawContinuous`, `drawAnalog` | `testEveryMeterField` |
| `controls.meter.peak_color` | same functions | `testEveryMeterField` |
| `controls.meter.needle_color` | `BoothControls.swift`, `drawAnalog` | `testEveryMeterField` |
| `controls.meter.needle_width` | `BoothControls.swift`, `drawAnalog` | `testEveryMeterField` |
| `controls.meter.states` | none (warned) | `testAStylesObjectOnAKnobIsAWarning` |

## `controls.roles`

Each role overrides the family fields above. The role is chosen by the control drawn (`Pad`,
`Knob`, `Fader`, `LevelMeter`) and resolved once by `BoothSkin.resolveLooks`.

| Role | Where the role is drawn | Test |
|---|---|---|
| `default` | every control without a more precise role | `testFamilyBeforeRole` |
| `play` | `BoothViews.swift`, `DeckView.play` (`Pad` with `role: .play`) | `testRoleBeforeZoneFamily` |
| `cue` | `BoothViews.swift`, `DeckView.play` and `jumpsRow` | `testAPlayOverrideDoesNotChangeCue` |
| `sync` | `BoothViews.swift`, `DeckView.play` | none |
| `pad` | `BoothExtras.swift`, `BoothPads` | `testTheAssignedStateOfThePads` |
| `loop` | `BoothViews.swift`, `DeckView.loops` | none |
| `transport` | `BoothViews.swift`, `DeckView.transport` and the transition row | none |
| `record` | `BoothExtras.swift`, `RecordButton` | none |
| `toggle` | `BoothViews.swift`, the switches (`Room`, `Simple`, `Advanced`, tabs) | none |
| `navigation` | `BoothViews.swift`, `top` and the tabs | none |
| `gain` | `BoothViews.swift`, `MixerView` (`Knob(role: .gain)`) | `testAgainRoleDoesNotStyleEqLowAndAKnobRoleDoesNotStyleAButton` |
| `eq_high` | `BoothViews.swift`, `MixerView` and `SingleDeckArea` | none |
| `eq_mid` | same | none |
| `eq_low` | same | `testTheNewFamiliesCascade` |
| `filter` | same | none |
| `master` | `BoothViews.swift`, `MixerView` (`Knob` and `LevelMeter(role: .master)`); `BoothExtras.swift` | none |
| `cue_mix` | `BoothViews.swift`, `MixerView` | none |
| `cue_level` | `BoothViews.swift`, `MixerView` | none |
| `tempo` | `BoothViews.swift`, `DeckView.tempo` (`Fader(role: .tempo)`) | none |
| `channel` | `BoothViews.swift`, `MixerView` (`Fader` and `LevelMeter(role: .channel)`) | none |
| `cross` | `BoothViews.swift`, `MixerView` (`Fader(role: .cross)`) | none |

## `waveform`

| Field | Drawn in | Test |
|---|---|---|
| `waveform.style` | `BoothControls.swift`, `ScrollingWave.modernDraw` and `OverviewWave.modernDraw` | `testEveryWaveformField` |
| `waveform.mirror` | `BoothControls.swift`, `drawFilled`, `drawLine`, `drawBars`, `OverviewWave.modernDraw` | `testEveryWaveformField` |
| `waveform.color_mode` | `BoothControls.swift`, `modernDraw` (spectrum, deck, monochrome) | `testEveryWaveformField` |
| `waveform.line_color` | `BoothControls.swift`, `modernDraw` (monochrome) | `testEveryWaveformField` |
| `waveform.line_width` | `BoothControls.swift`, `drawLine` and `OverviewWave.modernDraw` | `testEveryWaveformField` |
| `waveform.bar_width` | `BoothControls.swift`, `drawBars` and `OverviewWave.modernDraw` | `testEveryWaveformField` |
| `waveform.bar_gap` | same | `testEveryWaveformField` |
| `waveform.background` | `BoothControls.swift`, `modernDraw` (both waves) | `testEveryWaveformField` |
| `waveform.grid` | `BoothControls.swift`, `modernDraw` (both waves) | `testEveryWaveformField` |
| `waveform.grid_color` | same | `testEveryWaveformField` |
| `waveform.grid_opacity` | same | `testEveryWaveformField` |
| `waveform.playhead_style` | `BoothControls.swift`, `modernDraw` (both waves) | `testEveryWaveformField` |
| `waveform.playhead_width` | same | `testEveryWaveformField` |
| `waveform.playhead_color` | same | `testEveryWaveformField` |
| `waveform.cue_color` | `BoothControls.swift`, `modernDraw` (cue flag) | `testEveryWaveformField` |
| `waveform.loop_color` | `BoothControls.swift`, `modernDraw` (loop band) | `testEveryWaveformField` |
| `waveform.played_opacity` | `BoothControls.swift`, `OverviewWave.modernDraw` | `testEveryWaveformField` |
| `waveform.unplayed_opacity` | `BoothControls.swift`, `OverviewWave.modernDraw` | `testEveryWaveformField` |
| `waveform.roles.scrolling` | `ScrollingWave` (`skin.waveformLook(role: .scrolling, deck:)`) | `testTheLotThreeCascade` |
| `waveform.roles.overview` | `OverviewWave` (`role: .overview`) | `testTheLotThreeCascade` |

## `displays`

| Field | Drawn in | Test |
|---|---|---|
| `displays.style` | `BoothControls.swift`, `BoothDisplayGround` | `testEveryDisplayField` |
| `displays.background` | `BoothScreenSurface.body` (`display.background` overrides the screen fill) | `testEveryDisplayField` |
| `displays.border_color` | `BoothScreenSurface.body` | `testEveryDisplayField` |
| `displays.padding` | `BoothViews.swift`, `info` (`padH`, `padV`) | `testEveryDisplayField` |
| `displays.scanline_opacity` | `BoothControls.swift`, `BoothDisplayGround` | `testEveryDisplayField` |
| `displays.numeric_color` | `BoothViews.swift`, `info` (BPM and time) | `testEveryDisplayField` |
| `displays.inactive_color` | `BoothViews.swift`, `info` (unlit digital segments) | `testEveryDisplayField` |
| `displays.time_emphasis` | `BoothViews.swift`, `info` (time size) | `testEveryDisplayField` |
| `displays.roles.time` | `BoothViews.swift`, `info` (`displayLook(role: .time)`) | `testTheLotThreeCascade` |
| `displays.roles.bpm` | `BoothViews.swift`, `info` (`displayLook(role: .bpm)`) | `testTheLotThreeCascade` |
| `displays.roles.key` | none (resolved, never read) | none |
| `displays.roles.title` | none (resolved, never read) | none |

## `typography`

| Field | Drawn in | Test |
|---|---|---|
| `typography.family` | `BoothControls.swift`, `BoothLabel`; `BoothViews.swift`, `info`, `top` | `testEveryTypographyField` |
| `typography.numeric_family` | `BoothViews.swift`, `info` (BPM and time, digital digits) | `testEveryTypographyField`, `testTheLitSegmentsOfTheDigits` |
| `typography.title_weight` | `BoothViews.swift`, `info` (track title) and `top` (“Mixing”) | `testEveryTypographyField` |
| `typography.label_weight` | `BoothControls.swift`, `BoothLabel` | `testEveryTypographyField` |
| `typography.numeric_scale` | `BoothViews.swift`, `info` (BPM and time sizes) | `testEveryTypographyField` |
| `typography.label_scale` | `BoothControls.swift`, `BoothLabel` | `testEveryTypographyField` |
| `typography.tracking` | `BoothControls.swift`, `BoothLabel`; `BoothViews.swift`, `info`, `top` | `testEveryTypographyField` |

## `library`

| Field | Drawn in | Test |
|---|---|---|
| `library.row_height` | `BoothLibrary.swift`, `BoothLibraryView.row` and `DeckList.row` (`34 * rowHeight`) | `testEveryLibraryField` |
| `library.row_fill` | `BoothLibrary.swift`, `rowBackground` and `DeckList.row` | `testEveryLibraryField` |
| `library.row_alternate` | `BoothLibrary.swift`, `rowBackground` and `DeckList.row` | `testEveryLibraryField` |
| `library.row_corner` | `BoothLibrary.swift`, `rowBackground`, `header`, `DeckList.row` | `testEveryLibraryField` |
| `library.selection_fill` | `BoothLibrary.swift`, `rowBackground` and `DeckList.row` | `testEveryLibraryField` |
| `library.selection_text` | `BoothLibrary.swift`, `selectionInk` and `DeckList.row` | `testEveryLibraryField` |
| `library.separator` | `BoothLibrary.swift`, `separator` and `DeckList.row` | `testEveryLibraryField` |
| `library.separator_color` | same | `testEveryLibraryField` |
| `library.header_fill` | `BoothLibrary.swift`, `header` and `DeckList.open` | `testEveryLibraryField` |
| `library.header_text` | `BoothLibrary.swift`, `heading` and `DeckList.open` | `testEveryLibraryField` |
| `library.text` | `BoothLibrary.swift`, `titleInk` and `DeckList.row` | `testEveryLibraryField` |
| `library.secondary_text` | `BoothLibrary.swift`, `secondaryInk`, `numberInk`, `DeckList.row` | `testEveryLibraryField` |

## Zones

Every family above is also accepted inside `zones.<zone>`, with the same shape; the zone is set on
the environment and the resolved looks are chosen from it.

| Zone | Set in | Test |
|---|---|---|
| `deck` | `BoothSkin.resolveLooks` (chain for `deck_a`/`deck_b`) | `testDeckBeforeDeckA` |
| `deck_a` | `BoothViews.swift`, `DeckView` | `testADeckAOverrideDoesNotChangeDeckB` |
| `deck_b` | `BoothViews.swift`, `DeckView` | `testADeckAOverrideDoesNotChangeDeckB` |
| `mixer` | `BoothViews.swift`, `MixerView` | `testTheResolutionCascade` |
| `waveform` | `BoothViews.swift`, `wavePair` | `testTheLotThreeCascade` |
| `library` | `BoothViews.swift`, `bottom` | `testTheLibraryZoneWinsOverTheGlobalLibrary` |
| `toolbar` | `BoothViews.swift`, `top` | none |
| `transition` | `BoothViews.swift`, the transition panel | none |

The zone object itself (`surfaces`, `controls`, `waveform`, `displays`, `typography`, `library`) is
accepted with these keys; `@native` removes it.

| Field | Drawn in | Test |
|---|---|---|
| `zones.<zone>.surfaces` | `BoothSkin.resolveLooks` (`surfaceLook`) | `testTheResolutionCascade` |
| `zones.<zone>.controls` | `BoothSkin.resolveLooks` (`buttonLook`, `knobLook`, `faderLook`, `platterLook`, `meterLook`) | `testTheNewFamiliesCascade` |
| `zones.<zone>.waveform` | `BoothSkin.resolveLooks` (`waveformLook`) | `testTheLotThreeCascade` |
| `zones.<zone>.displays` | `BoothSkin.resolveLooks` (`displayLook`, `displayGround`) | `testTheLotThreeCascade` |
| `zones.<zone>.typography` | `BoothSkin.resolveLooks` (`typography`) | `testTheLotThreeCascade` |
| `zones.<zone>.library` | `BoothSkin.resolveLooks` (`libraryLook`) | `testTheLibraryZoneWinsOverTheGlobalLibrary` |

## Paints, fills and `@native`

| Field | Drawn in | Test |
|---|---|---|
| colour (`#RRGGBB`, `#RRGGBBAA`) | every colour site above (`SkinColor.boothColor`) | `testColours` |
| token (`@deck`, `@deck_a`, `@deck_b`, `@accent`, `@text`, `@dim`, `@screen_text`) | `BoothSkin.colour` | `testTokensAreAcceptedInNewFieldsAndRefusedInV1Fields`, `testNativePaletteTokensInContext` |
| fill, one paint | `BoothSkin.style` / `BoothSkin.shading` | `testEverySurfaceField` |
| fill, two-paint gradient | `BoothSkin.style` (`LinearGradient`) / `BoothSkin.shading` | `testEverySurfaceField` |
| fill, `stops` and `angle` | `BoothSkin.linearGradient` / `BoothSkin.shading` | `testAGradientWithStopsAndAnAngle` |
| `@native` on a field | `SkinFile.mergeV2`, `SkinStyles.cleaned` | `testNativeOnAFieldRemovesTheInheritedValue` |
| `@native` on an object, role, state, zone | `SkinFile.merge*`, `SkinStyles` | `testNativeOnAStateRemovesIt`, `testNativeOnARoleRemovesIt`, `testNativeOnAZoneRemovesIt`, `testNativeOnAWholeFamilyRemovesIt` |

## Contrast and warnings

| Rule | Drawn / computed in | Test |
|---|---|---|
| text on panel, screen text on screen | `SkinFile.contrastWarnings` | `testASkinThatIsHardToReadWarnsButLoads` |
| button text on a flat `normal`/`active` fill | `SkinFile.contrastWarnings` | `testTokensAreResolvedBeforeTheContrastIsChecked` |
| library text on row fill | `SkinFile.contrastWarnings` | `testEveryLibraryField` (both set, no warning) |
| unknown keys | `SkinFile.inspect` and the schema table (`knownTopLevelKeys`, `knownStateNames`) | `testUnknownFieldsAreWarningsNotErrors` |

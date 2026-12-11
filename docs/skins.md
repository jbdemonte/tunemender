# Writing a skin for the mixing booth

A skin you write is one small text file. TuneMender ships with fourteen of them — Night club,
Brushed steel, Walnut & brass, Hi-Fi 1985, Grand Prix, Neon, Sorbet, Terminal, Nordic, Cargo,
Verre, Industrial, MP3 1999 and Studio Pro. The first three are drawn in code and cannot be
changed. The other eleven are files in [`Skins`](../Skins/) at the root of the repository,
installed into your folder the first time the application runs: complete, readable, and the best
starting point for your own. Everything in that folder is what the Look page offers; there is no
other place to look.

A skin changes what the booth looks like. It never changes what it does: the sound, the gestures,
the keys and the MIDI controller are the same under every skin.

## In two minutes

- **What it is.** A text file whose name ends in `.tmskin`, holding JSON: a few values, no code.
  Every field is optional except `name`. A field that is absent keeps the value of the skin named
  by `based_on` (Night club, Brushed steel, Walnut & brass, or any readable file of your folder;
  Night club when it is absent). Three lines are enough to change two colours.
- **Where it goes.** In the folder of the skins. Open it from
  **Settings of the booth › Look › Open the folder of skins**. It is
  `~/Library/Application Support/TuneMender/Skins`.
- **How it shows up.** As soon as its file is in the folder, the skin appears in the list of
  **Settings of the booth › Look**. Choose it; the booth changes at once. Save the file again
  and the booth changes again: keep the booth on one side and your editor on the other.
- **What it can do.** Choose colours and type, draw the buttons, knobs, faders, platters and level
  meters in another style, make the controls a little larger or smaller, and move the blocks of the
  booth: the mixer, the two large waveforms, the platters, the rows of a deck, the lower part.
- **What it cannot do.** Anything else. A skin holds values and runs nothing. It cannot read or
  write a file, reach the network, draw a picture or carry a font. It has no way to your music or
  your files.
- **Sharing one.** A skin is its one file: send it, and whoever receives it drops it on the window
  of TuneMender, or puts it in their folder of skins.

Any text editor will do: TextEdit (in plain text: **Format › Make Plain Text**), BBEdit, Visual
Studio Code… JSON is strict: a missing comma or a quote of the wrong kind makes the file
unreadable, and the Look page then shows it greyed with the reason.

## Your first skin

1. Open **Settings of the booth › Look** and click **Open the folder of skins**.
2. In the folder, create a file named `mine.tmskin` and paste this into it:

```json
{
  "name": "Mine",
  "based_on": "night",
  "deck_a": "#FF7A18",
  "deck_b": "#18C4FF"
}
```

3. Save. In **Look**, the list now shows **Mine**. Choose it: deck A is orange, deck B is
   blue, and everything else still looks like Night club.
4. Change `"#FF7A18"` to `"#B8FF3C"` and save again. The booth follows at the next read of the
   folder — within a couple of seconds — without reopening anything.

What you wrote:

- `name` is the name shown in the Look page. It is required.
- `based_on` names the skin every missing field is taken from. Here Night club provides all the
  other colours, the corners, the type, the glow and the layout.
- `deck_a` and `deck_b` are the two deck colours: the tint of a platter, the lamps of its volume,
  its play button, its cover, the header of its list, its waveform outline.
- A colour is written `"#RRGGBB"`, or `"#RRGGBBAA"` when it must be transparent. A gradient is a
  list of exactly two colours: the one at the top and the one at the bottom.

To start from a complete file instead, use **Duplicate this skin…**: it writes every field of the
chosen skin into `<name> copy.tmskin` and chooses the copy. Every value is then in front of you.

## The file

```json
{
  "name": "Mine",
  "based_on": "studio",
  "accent": "#7ED0A0",
  "button_style": "flat",
  "button_corner": 10,
  "control_scale": 1.15,
  "layout": {
    "mixer": "bottom",
    "waves": "top",
    "platter": "hidden",
    "deck_order": ["screen", "overview", "marks", "loops", "jumps", "transport"],
    "lower": "collapsed"
  }
}
```

### Colours and character

| Field | Value | What it colours |
|---|---|---|
| `backdrop` | gradient of two colours | The whole window behind the booth, from top to bottom. |
| `plate` | gradient of two colours | The plates the decks, the mixer, the transition bar and the pages are set in. |
| `edge` | colour | The thin border of a plate, of a screen, of the track table and of the panels. |
| `corner` | number, 0 to 28 | How round the plates and the panels are. 0 is a square corner. |
| `text` | colour | Titles and the writing of the controls. |
| `dim` | colour | Secondary writing: labels under the knobs and faders, empty states, the marks of a fader. |
| `deck_a` | colour | Deck A: its platter tint, its play button, its volume, its cover and its waveform. |
| `deck_b` | colour | Deck B, the same way. |
| `accent` | colour | What belongs to neither deck: Cue, the crossfader mark, the master volume, the transition bar, the guides. |
| `knob` | gradient of two colours | The body of the knobs, from top to bottom. |
| `knob_mark` | colour | The line that shows where a knob points. |
| `cap` | gradient of two colours | The cap of the faders, top to bottom (left to right when the fader lies down). |
| `slot` | colour | The groove of a fader, the track of a knob, the unlit lamps of a meter. |
| `button_face` | colour | The face of a button that is not lit, and the state of a list row at rest. |
| `screen` | colour | The ground of the little screens: the deck header, the waveforms, the track lists. |
| `screen_text` | colour | The writing on those screens. |
| `disc` | gradient of two colours | The record (or the wheel) and the track table header. |
| `groove` | colour | The grooves of the record, and the lines inside a platter. |
| `metal` | gradient of two colours | The platter under the record, the screws, the rim of the wheel. |
| `wave_low` | colour | The low end of each waveform (kick, bass). |
| `wave_mid` | colour | The middle of the waveform (voices, instruments). |
| `wave_high` | colour | The top of the waveform (cymbals, air). |
| `font` | `"default"`, `"rounded"`, `"monospaced"`, `"serif"` | The type of every piece of writing in the booth. |
| `glow` | number, 0 to 1 | How much lit things glow: buttons, arcs of a knob, the line of the playhead. |
| `screws` | `true` or `false` | Four screws in the corners of each plate. |
| `scheme` | `"dark"` or `"light"` | Tells the system whether the booth is a dark or a light surface, which chooses the ink of several small pieces. |

Where each colour lands:

```
┌──────────────────────────────────────────────────────────────┐
│ backdrop ─ the whole window                                  │
│  ┌────────────────────────────────────────────────────────┐  │
│  │ plate ─ a plate, edged with edge, cornered by corner    │  │
│  │  screen ─ a screen, its writing screen_text            │  │
│  │  deck_a ●────● deck_b    accent ■                       │  │
│  │  text: titles     dim: the small labels below           │  │
│  │  wave_low ▂▂  wave_mid ▅▅  wave_high ▇▇                │  │
│  │  button_face [ Play ]   slot ▭   cap ▮   knob ●        │  │
│  └────────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────────┘
```

### Style and size of the controls

These fields change how the shared controls are drawn. They are the same fields in every part of
the booth and in the guide's drawings: a button is a button everywhere.

| Field | Value | Effect |
|---|---|---|
| `button_style` | `"raised"` (default), `"flat"`, `"outlined"`, `"glass"` | `raised` is the drawing of the skins supplied with the application: a face, a gradient when lit, a shadow. `flat` is a plain fill with no relief. `outlined` keeps the ground transparent and draws the border in the button's colour. `glass` is a translucent flat fill. |
| `button_corner` | number, 0 to 16 | The rounding of the buttons, in the units of the booth. Absent, it follows `corner` as the built-in skins do. |
| `knob_style` | `"dial"` (default), `"flat"`, `"ring"`, `"vintage"`, `"segmented"`, `"pointer"` | `dial` is the gradient knob of the built-in skins. `flat` is a plain disc with its mark. `ring` puts the value as a ring around a plain centre. The three last are version 2 drawings; `controls.knob` below gives their fields. |
| `fader_style` | `"cap"` (default), `"bar"`, `"segmented"` | `cap` is a cap on a slot. `bar` is a full bar that fills from the end the value grows from. `segmented` lights segments in proportion to the position. |
| `platter_style` | `"record"` (default), `"flat"`, `"jog"`, `"mechanical"`, `"segmented"` | `record` is the record (or the CD wheel) of the built-in skins. `flat` is a plain disc, the cover in the middle and the mark that shows it turning. `jog` is a crown with graduations round a plain disc; `mechanical` a double-bevel crown with four screws; `segmented` a crown cut into sectors. |
| `control_scale` | number, 0.85 to 1.3 | The size of the buttons, knobs and faders. At 0.85 they are a little smaller; at 1.3 a little larger. The booth still folds its lower part when everything no longer fits the window: nothing overlaps or leaves the window. |
| `label_size` | number, 0.85 to 1.3 | The size of the small labels under the controls. |

The three drawings, side by side:

```
 raised        flat          outlined      glass
┌────────┐    ┌────────┐    ┌ ─ ─ ─ ─┐    ┌────────┐
│  Play  │    │  Play  │    │  Play  │    │  Play  │
└────────┘    └────────┘    └ ─ ─ ─ ─┘    └────────┘
 shadow        no relief     transparent    translucent

 dial          flat          ring
   ╭───╮         ╭───╮         ╭───╮
  │  ●  │        │  ●  │        │ ◯ │   value read as a ring
   ╰───╯         ╰───╯         ╰───╯

 cap           bar
  ▭             ▓
  ▯             ▓
  ▯             ░
```

### Version 2: surfaces, roles, states, zones

The objects below are read whatever `schema_version` says; the number tells which version wrote
the file, and nothing else.

| Field | Value | Effect |
|---|---|---|
| `schema_version` | integer, absent = 1 | `1` and `2` are read. A larger number loads with a warning: the tile says the file was written for a newer TuneMender. |
| `metadata` | object | Plain text about the file: `author` (128 characters), `description` (512), `version` (32), `license` (64), `tags` (12 tags of 32 characters). The description and the author are the tile's tooltip. |

Nested objects (the ones below, and `layout`) merge field by field along `based_on`: the parent
first, the child over it. Arrays such as `backdrop`, `deck_order` and a gradient replace the
parent's whole. `null` on a known field is an error. A field this version does not know is ignored,
and the tile carries a small mark: **Show what is wrong…** lists what was ignored, and what is not
drawn yet.

The version 1 and version 2 forms of one property are the same property: `button_style` is
`controls.button.style`, `button_corner` is `controls.button.corner`, and `corner` is
`surfaces.panel.corner`. Each file is first normalised (its version 1 fields become those version 2
properties, the version 2 form winning within the file), then the files are merged. A child written
in version 1 form therefore overrides a parent written in version 2 form, and conversely.

**`"@native"`** may be written in place of the value of any version 2 field, and in place of any
version 2 object (a surface role, `controls.button`, a role, a state, `states`, `surfaces`,
`controls`, `zones`, a zone). It means “nothing is said here”: what `based_on` said about that field
or object is removed, and the cascade goes on as if it had never been written — the value then comes
from a less specific level, and in the end from what version 1 draws. It does not mean “the value of
the parent”, and it is not zero. `"@native"` is refused in a version 1 field (a version 1 field is
reset by writing its value). A duplicated skin never contains `"@native"`: Duplicate writes the
merged result.

#### Colour tokens

The new colour fields (`fill`, `border_color`, `inner_border_color`, `texture_color`,
`indicator_color`, and the colours of `states`) accept a token as well as a colour:

| Token | Colour |
|---|---|
| `@deck_a` / `@deck_b` | The colour of deck A or B. |
| `@deck` | The colour of the deck the control or surface belongs to (`zones.deck_a`/`deck_b`, or the control's own tint when it has one); the accent elsewhere. |
| `@accent` / `@text` / `@dim` / `@screen_text` | The field of the same name. |

Tokens are resolved last, in context. They are refused in the version 1 colour fields (`deck_a`,
`edge`, `backdrop`…): those take a colour only.

#### `surfaces`

Roles: `panel` (the plates of the decks, the mixer, the panes and the pages) and `screen` (the
display of a deck behind its title and time, and the wells of the waveforms). The Look and other
windows of the booth are zone-less: they always take the global styles.

| Field | Values | Default (what was drawn before) |
|---|---|---|
| `fill` | paint, or a gradient of two paints from top to bottom | `plate` (panel) / `screen` (screen) |
| `corner` | 0 to 28 pt | version 1 `corner` (panel) / today's radius (screen) |
| `shape` | `rounded`, `rectangle`, `chamfered` | `rounded` |
| `chamfer` | 0 to 12 pt, for `chamfered`: four corners cut by `min(chamfer, w/4, h/4)` | 6 |
| `border_width` | 0 to 3 pt | 1 (panel) / today's (screen) |
| `border_color` | paint | `edge` |
| `inner_border_width` | 0 to 2 pt, drawn inside the border | 0 |
| `inner_border_color` | paint | `edge` |
| `relief` | 0 to 1: a light top edge and a dark bottom edge inside the shape | 0 |
| `shadow` | `none`, `soft`, `hard` | today's (panel: soft; screen: none) |
| `texture` | `none`, `grain`, `brushed`, `carbon`, `grid`, `scanlines` | `none` |
| `texture_opacity` | 0 to 0.25 | 0.08 |
| `texture_scale` | 0.5 to 3 | 1 |
| `texture_color` | paint | white on a dark scheme, black on a light one |
| `texture_angle` | 0 to 359 degrees, rotation of the pattern | 0 |

The texture is a small tile (at most 128×128 pt) drawn once by the application at the backing
scale, repeated behind the content and clipped to the shape; it is never clicked. The cache holds at
most 32 tiles and 16 MiB of pixel data (bytes per row × height, so a Retina tile counts four times),
evicting the least recently used first; it is emptied when the chosen skin changes. Screws
(`screws`) stay on any shape.

#### `controls`

`controls.button` draws every button of the booth, and is the parent of every role.

| Field | Values | Default |
|---|---|---|
| `style` | `raised`, `flat`, `outlined`, `glass`, `bevel` | the version 1 `button_style` |
| `shape` | `rounded`, `rectangle`, `capsule`, `chamfered`, `circle` | `rounded` |
| `chamfer` | 0 to 12 pt, for `chamfered` | 4 |
| `corner` | 0 to 16 pt | the version 1 `button_corner` |
| `border_width` | 0 to 3 pt | 1 |
| `indicator` | `none`, `dot`, `stripe`, `corner` — shown only when the button is lit | `none` |
| `indicator_color` | colour or token | `@deck` |
| `icon_scale` | 0.85 to 1.25 | 1 |

`circle` draws a circle of the button's smaller side, centred in its frame; frame and click area do
not change. A decorative shape never changes the size of a control. `bevel` is a face with a light
top-left and a dark bottom-right edge; while pressed the button keeps today's press effect (the
slight shrink), and the bevel is not redrawn inverted.

`controls.roles.<role>` is an object with the same fields, overriding `controls.button` field by
field. The roles are `default`, `play`, `cue`, `sync`, `pad`, `loop`, `transport`, `record`,
`toggle` and `navigation`. The booth sets them where it is obvious: Play/Pause, Cue and Sync; the
hot cues and the pads of the Pads tab; the loop buttons and their sizes; In, Out and Exit; the
brake, spin, jumps and nudges; Rec; the switches that stay lit; the back, tabs and panes. Any other
button keeps `default`, so a missed role draws as usual.

#### `states`

Every control style may hold a `states` object. Its keys are `normal`, `active`, `assigned`,
`pressed`, `hover`, `disabled` and `focused`; each holds `fill` (a paint or a gradient), `text`
(paint), `border` (paint), `glow` (0 to 1) and `opacity` (0 to 1). They inherit and merge like any
nested object: state by state, then field by field. Every field of a state is optional: absent, it
keeps the value it inherits, and then what the style draws natively for that state today
(`opacity` is 1).

**This version draws `normal`, `active`, `assigned`, `pressed`, `hover` and `disabled`**: `normal`
is the unlit button, `active` the lit one, `assigned` a hot-cue pad that holds a mark, and the
others are the states the pointer and a disabled control put it in. They apply in the order
**disabled, pressed, active, assigned, hover, normal**: a field a state does not name keeps what the
style draws natively for that state, and the press still shrinks the button slightly as it always
did. `assigned` belongs to the `pad` role alone: written on another role it is kept but gives the
warning **Only the pads have this state.** A pad with no `assigned` state keeps today's drawing of
an assigned pad, the lit one. `focused` is read, range-checked and kept, but it is never drawn:
**TuneMender shows no focus ring**, and no button shows an outline when it has the focus. The tile
says **Not drawn: TuneMender shows no focus ring.** When `states.active` makes the active face equal
to the normal one, set an `indicator`: an active state must not rest on colour alone.

```json
"controls": {
  "button": {"style": "bevel", "shape": "rectangle", "corner": 2,
             "indicator": "stripe", "indicator_color": "@accent"},
  "roles": {"play": {"shape": "circle", "indicator": "dot"}}
}
```

#### `controls.knob`, `controls.fader`, `controls.platter`, `controls.meter`

These four families are dressed like buttons, and follow the same cascade: the family object, then
`controls.roles.<role>`, then the family and the roles of the zone. A role name is read only by its
own family: `gain` dresses knobs, `tempo` faders, `master` meters, and none of them dresses a
button. A role name no family knows is ignored, and the tile says **Not understood, ignored**.

| Family | Roles |
|---|---|
| `knob` | `default`, `gain`, `eq_high`, `eq_mid`, `eq_low`, `filter`, `master`, `cue_mix`, `cue_level` |
| `fader` | `default`, `tempo`, `channel`, `cross` |
| `meter` | `default`, `channel`, `master` |
| `platter` | no role: `zones.deck_a` and `zones.deck_b` tell the two decks apart |

These families take no `states` in this version: a `states` object on one of them is kept, and the
tile says **Not drawn yet by this version**. A skin that says nothing about a family keeps the
drawing of version 1 to the pixel.

**`controls.knob`**

| Field | Values | Default |
|---|---|---|
| `style` | `dial`, `flat`, `ring`, `vintage`, `segmented`, `pointer` | the version 1 `knob_style` |
| `ticks` | 0 to 24: marks round the knob | 0 (a `segmented` knob uses 12 when 0) |
| `tick_length` | 1 to 6 pt | 3 |
| `tick_color` | paint | `@dim` |
| `indicator` | `line`, `dot`, `arc` | today's mark |
| `mark_color` | paint | the version 1 `knob_mark` |
| `mark_width` | 1 to 4 pt | today's |
| `body_fill` | paint, or a gradient of two paints from top to bottom | the version 1 `knob` |
| `track_color` | paint: the unlit part of the arc | today's |
| `value_color` | paint: the lit part of the arc | the knob's tint (`@deck`) |
| `arc_width` | 1 to 6 pt | today's (4 for a ring, 3.5 otherwise) |
| `center_mark` | `true` or `false`: a notch at the rest position | `false` |

`vintage` is a disc with a bevel and outer ticks, with a line mark. `pointer` is a long radial mark
over a plain body. `segmented` cuts the arc into `ticks` sectors, lit from the rest position to the
value (so from the centre for a knob whose rest is its middle, from the minimum otherwise). `ring`
keeps the continuous arc of version 1. The angle law is today's: three quarters of a turn, from
135° to 405°.

**`controls.fader`**

| Field | Values | Default |
|---|---|---|
| `style` | `cap`, `bar`, `segmented` | the version 1 `fader_style` |
| `cap_shape` | `rounded`, `rectangle`, `chamfered` | `rounded` |
| `cap_fill` | paint, or a gradient of two paints | the version 1 `cap` |
| `cap_mark` | `none`, `line`, `double` | today's |
| `track_width` | 2 to 12 pt | today's |
| `track_color` | paint | the version 1 `slot` |
| `value_color` | paint | today's |
| `segments` | 4 to 40, for `segmented` | 16 |
| `segment_gap` | 0 to 3 pt | 1 |
| `center_mark` | `true` or `false` | today's |

The size of the cap that is grabbed does not change. `segmented` lights the segments in proportion
to the position, and the last one may be partial. A horizontal fader with two ends (the crossfader)
keeps a visible position mark in `bar` and `segmented`.

**`controls.platter`**

| Field | Values | Default |
|---|---|---|
| `style` | `record`, `flat`, `jog`, `mechanical`, `segmented` | the version 1 `platter_style` |
| `rim_width` | 2 to 18 pt | today's |
| `rim_fill` | paint, or a gradient of two paints | the version 1 `metal` |
| `rim_ticks` | 0 to 72 | today's |
| `disc_fill` | paint, or a gradient of two paints | the version 1 `disc` |
| `groove_color` | paint | the version 1 `groove` |
| `groove_count` | 0 to 32 | today's |
| `marker` | `line`, `dot`, `triangle` | today's |
| `marker_color` | paint | today's |
| `marker_size` | 2 to 10 pt | today's |
| `center` | `artwork`, `label`, `plain` | today's |
| `center_fraction` | 0.20 to 0.65 | today's |

`jog` is a crown with graduations round a plain disc; `mechanical` a double-bevel crown with four
decorative screws; `segmented` a crown cut into `rim_ticks` sectors (24 when 0). Rotation, the mark
of the position, the gestures and the places that are clicked are those of version 1.

**`controls.meter`**

| Field | Values | Default |
|---|---|---|
| `style` | `led`, `segmented`, `continuous`, `analog` | `led` (today's lamps) |
| `segments` | 8 to 48 | the meter's own lamp count |
| `segment_gap` | 0 to 3 pt | today's |
| `low_color`, `mid_color`, `high_color` | paint | today's green, amber and red |
| `off_color` | paint | today's |
| `peak_hold` | `true` or `false`: the held peak the meter already computes | `true` |
| `peak_color` | paint | today's |
| `needle_color` | paint, for `analog` | `@text` |
| `needle_width` | 1 to 3 pt, for `analog` | 1.5 |

The decibel law, the thresholds and the clipping lamp are today's. `continuous` is one bar coloured
by the three zones. `analog` draws a static dial (arc, a few marks, a red zone) and a needle that
follows the same value. An analog meter needs a frame to turn in: when its frame is narrower than
24 pt, or flatter than 2:1 (height less than half the width), it falls back to `continuous` and
says so to no one. The red zone keeps a non-colour cue: the clipping lamp stays.

```json
"controls": {
  "knob": {"style": "vintage", "ticks": 16, "mark_color": "@accent"},
  "fader": {"style": "segmented", "segments": 24, "value_color": "@deck"},
  "meter": {"style": "segmented", "low_color": "#FFB347"},
  "roles": {"master": {"style": "analog"}}
}
```

#### `waveform`, `displays`, `typography`

These three families are not controls: their objects sit at the top level of the file, and in
`zones.<zone>` like the others. They merge field by field along `based_on`, accept `"@native"` on a
field and on the whole object, and follow the same cascade: the object, then its role, then the
object and the roles of the zone. A waveform is dressed for its deck wherever it is drawn: the
`waveform` zone comes first, then `deck`, then `deck_a` or `deck_b`.

A skin that says nothing about them keeps the drawing of version 1 exactly.

**`waveform`** — the two large curves. Roles: `scrolling` (the track around where it plays) and
`overview` (the whole track).

| Field | Values | Default |
|---|---|---|
| `style` | `filled`, `line`, `bars` | `filled` |
| `mirror` | `true` or `false`: the envelope reflected round the middle line | today's |
| `color_mode` | `spectrum` (the three bands), `deck` (`@deck`), `monochrome` (`line_color`) | `spectrum` |
| `line_color` | paint, for `monochrome` | `@text` |
| `line_width` | 1 to 3 pt, for `line` | 1.5 |
| `bar_width` | 1 to 6 pt, for `bars` | 2 |
| `bar_gap` | 0 to 4 pt, for `bars` | 1 |
| `background` | paint, or a gradient of two paints from top to bottom | the `screen` surface |
| `grid` | `none`, `beats` (a line per beat), `bars` (only every four) | today's (beats, stronger every four) |
| `grid_color` | paint | today's |
| `grid_opacity` | 0 to 0.5 | today's |
| `playhead_style` | `line`, `triangle`, `line_triangle` | `line` |
| `playhead_width` | 1 to 4 pt | today's |
| `playhead_color` | paint | today's |
| `cue_color`, `loop_color` | paint | today's |
| `played_opacity`, `unplayed_opacity` | 0.15 to 1: the part already played and the part still to play (`overview`) | today's |

`bars` takes the minimum and the maximum of each column of `bar_width + bar_gap` points from the
data already read, so a transient is not lost. The order of drawing is background, grid, signal,
loop, cue and marks, playhead. Cue, marks, the loop and the playhead can change colour or width,
but a skin can never hide them. The grid draws only the beats of the track, when its grid exists.

**`displays`** — the display of a deck. Roles: `time`, `bpm`, `key` and `title`: a role overrides
the family for what belongs to it.

| Field | Values | Default |
|---|---|---|
| `style` | `flat`, `inset`, `lcd`, `crt` | today's |
| `background` | paint, or a gradient of two paints | the `screen` surface |
| `border_color` | paint | today's |
| `padding` | 2 to 12 pt | today's |
| `scanline_opacity` | 0 to 0.15: static lines behind the text (`crt` defaults to 0.08) | 0 |
| `numeric_color` | paint: the time and the BPM | today's |
| `inactive_color` | paint: the unlit segments of the digital digits | `numeric_color` at 12 % |
| `time_emphasis` | `normal`, `large` | `normal` |

`inset` draws a dark inner top edge. `lcd` is a matt flat ground with no glow. `crt` is a dark
ground with static scan lines, drawn from the same small tile and cache as the surfaces. The scan
lines stay behind the text.

**`typography`** — the type of the booth. It has no roles.

| Field | Values | Default |
|---|---|---|
| `family` | `default`, `rounded`, `monospaced`, `serif` | the version 1 `font` |
| `numeric_family` | `default`, `monospaced`, `digital` | today's (`monospaced` for the time and the BPM) |
| `title_weight` | `regular`, `medium`, `semibold`, `bold`, `heavy` | today's |
| `label_weight` | `regular`, `medium`, `semibold`, `bold` | today's |
| `numeric_scale` | 0.85 to 1.5: the time and the BPM | 1 |
| `label_scale` | 0.85 to 1.3 | the version 1 `label_size` |
| `tracking` | −0.5 to 2 pt: labels and titles | 0 |

`family` is the same property as the version 1 `font`, and `label_scale` the same as `label_size`;
each file is normalised before the merge, and the version 2 form wins within the file.
`numeric_family: "digital"` draws the time left and the BPM of the deck display as seven-segment
digits, as vector paths with no font file: the digits, the colon, the point and the minus sign.
Any other character falls back to the monospaced system font. One character is 0.6 × the height
wide, so the display does not jump when the time changes, and the digits carry the same
accessibility label as the text they replace. The unlit segments take `inactive_color`.
`title_weight` applies to the track title of the deck display and the "Mixing" title;
`label_weight` and `tracking` apply to the small labels under the controls. The other texts of the
booth keep the skin's family and today's weights.

```json
"waveform": {"style": "line", "mirror": true, "color_mode": "deck",
             "grid": "none", "playhead_style": "line_triangle"},
"displays": {"style": "inset", "numeric_color": "#FFB347", "time_emphasis": "normal"},
"typography": {"family": "monospaced", "numeric_family": "digital",
               "label_weight": "semibold", "tracking": 0}
```

#### Gradients with stops

Everywhere a fill accepts a list of two colours, it also accepts an object with `stops` and an
optional `angle`:

```json
"fill": {"stops": [["#101827", 0], ["#344B66", 0.6], ["@deck", 1]], "angle": 90}
```

`stops` holds 2 to 6 pairs of a paint (a colour or a token) and a position from 0 to 1; the
positions do not go backwards. The first stop need not be at 0 and the last need not be at 1. The
`angle` goes from 0 to 360 degrees: 0 draws from left to right, 90 from top to bottom. The
two-colour list stays the top-to-bottom case. Surfaces, buttons, knobs, faders, platters,
waveforms and displays all draw it the same way.

#### `library`

The library tables: the track list of the booth and the queues beside the decks. It sits at the top
level and in `zones.library`; the zone wins, field by field. The fields are resolved once when the
skin is loaded.

| Field | Values | Default |
|---|---|---|
| `row_height` | 0.85 to 1.4: scale of today's row height | 1 |
| `row_fill` | paint: the normal row | today's |
| `row_alternate` | paint: every other row | today's |
| `row_corner` | 0 to 10 pt | today's |
| `selection_fill` | paint or gradient: the chosen or marked rows | today's |
| `selection_text` | paint: the text of those rows | today's |
| `separator` | `none`, `line` | today's (none) |
| `separator_color` | paint | `@dim` |
| `header_fill` | paint: the header of the table and of a queue | today's |
| `header_text` | paint | today's |
| `text` | paint: titles | the skin's `text` |
| `secondary_text` | paint: artist, album and numbers | the skin's `dim` |

#### `zones`

`zones.<zone>` may hold `surfaces`, `controls`, `waveform`, `displays`, `typography` and
`library`, with the same shapes as the global objects (roles included). The zones are `deck`,
`deck_a`, `deck_b`, `mixer`, `waveform`, `library`, `toolbar` and `transition`. A zone overrides the
global objects field by field; `deck_a` and `deck_b` override `deck`. The zones apply to
`surfaces.panel`, `surfaces.screen`, every family of controls, and the waveform, display, typography
and library families: a skin can set the decks in brushed metal, the mixer in carbon, the library
flat, each deck's knobs and platters different, and each deck's waveform and display different,
from its file alone.

```json
"zones": {
  "deck":  {"surfaces": {"panel": {"texture": "brushed", "texture_opacity": 0.14}}},
  "mixer": {"surfaces": {"panel": {"texture": "carbon", "border_color": "@accent"}}}
}
```

### Layout

A skin may arrange the blocks of the booth. There are no coordinates: each block is named, and
the booth still knows how to fit the window.

```json
"layout": {
  "mixer": "centre",
  "waves": "top",
  "platter": "outer",
  "deck_order": ["screen", "overview", "marks", "loops", "jumps", "transport"],
  "lower": "shown"
}
```

#### `layout.mixer`

```
 centre (default)            bottom
┌────────┬─────────┬──────┐  ┌──────────┬──────────┐
│ deck A │  mixer  │ deck B│ │  deck A  │  deck B  │
└────────┴─────────┴──────┘  ├──────────┴──────────┤
                             │       mixer         │
                             └─────────────────────┘

 left                        right
┌─────────┬────────┬──────┐  ┌──────┬────────┬─────────┐
│  mixer  │ deck A │ deck B│ │ deck A│ deck B │  mixer  │
└─────────┴────────┴──────┘  └──────┴────────┴─────────┘
```

`bottom` puts the two decks side by side and the mixer in a band under them. `left` and `right`
put the mixer beside the two decks.

#### `layout.waves`

```
 top (default)               bottom                     hidden
┌────────────────────┐      ┌────────────────────┐      ┌────────────────────┐
│  waveform A        │      │  deck A   deck B   │      │  deck A   deck B   │
│  waveform B        │      │  waveform A        │      │                    │
│  deck A   deck B   │      │  waveform B        │      │  the deck curves   │
│  the deck curves   │      │  the deck curves   │      │  stay              │
└────────────────────┘      └────────────────────┘      └────────────────────┘
```

`hidden` hides the two large waveforms only. The whole-track curve and the marks of each deck stay
where they are.

#### `layout.platter`

```
 outer (default)             inner                       hidden
┌────────────────────┐      ┌────────────────────┐      ┌────────────────────┐
│ tempo  ◉  controls │      │ tempo  controls ◉  │      │ tempo  controls    │
│  deck A: record    │      │  deck A: record    │      │  deck A: no record │
│ tempo  controls ◉  │      │ tempo  ◉ controls  │      │ tempo  controls    │
│  deck B: record    │      │  deck B: record    │      │  deck B: no record │
└────────────────────┘      └────────────────────┘      └────────────────────┘
```

`outer` is the drawing of the built-in skins. `inner` brings the record toward the table (the
mixer). `hidden` removes the record; its room goes to the whole-track curve and the marks.

#### `layout.deck_order`

The rows of a deck, in the order they are drawn:

| Row | What it is |
|---|---|
| `screen` | The header of the deck: title, artist, tempo, key, time, and the line of states. |
| `overview` | The whole track, from beginning to end. |
| `marks` | The eight marks. |
| `loops` | The loop and its lengths. |
| `jumps` | In and Out, the jump by beats, Slip. |
| `transport` | Cue, Play and Sync, always shown. |

A row left out of the list is not drawn. `transport` is the exception: if it is left out it is
still shown, last. An empty list therefore shows only the transport row.

```json
"deck_order": ["screen", "overview", "marks", "loops", "jumps", "transport"]
```

Giving the rows in that order is the same as leaving `deck_order` out. Any other order, or a
missing row, draws the deck row by row, in the order given.

#### `layout.lower`

- `"shown"` (default): the music, effects, pads and screens are open under the booth, as usual.
- `"collapsed"`: the lower part is folded when the skin arrives. The button that shows the music,
  at the top of the booth, reopens it as usual.

#### `layout.gap`, `layout.wave_height`, `layout.platter_scale`, `layout.library_fraction`

These four measures are wishes. The plan of the booth looks at the window, reduces a wish that
would not fit, and never clips or overlaps a control.

| Field | Values | Effect |
|---|---|---|
| `gap` | 0.6 to 1.6 | scale of the gaps between the plates and between the controls of a row |
| `wave_height` | 0.7 to 1.6 | scale of the height of the scrolling waveforms |
| `platter_scale` | 0.7 to 1.15 | scale of the records |
| `library_fraction` | 0.2 to 0.6 | share of the window's height given to the lower part (the library) |

```json
"layout": {"gap": 1.2, "wave_height": 1.3, "platter_scale": 1.1, "library_fraction": 0.35}
```

### What a skin never changes

A skin cannot take away what the booth needs to be played: Play/Pause and Cue of each deck, the
crossfader, the two volumes of the decks and the volume of the room, the recording, the guide and
the settings. It cannot remove the mixer or the transport row. **Simple** mode ignores `layout`
(the simple booth has its own page) but takes every colour and every style. The view of one deck
(Advanced, A or B) applies `deck_order`, `platter` and the styles; its mixer and its waveforms keep
the rule of version 056.

## Limits

- A file is at most **256 KB**.
- The folder holds at most **200 skins**. The others are left out, and the Look page says so.
- A gradient is a list of exactly **two** colours, or an object with **2 to 6** stops and an angle
  from 0 to 360 degrees.
- `corner` goes from 0 to 28, `button_corner` from 0 to 16, `glow` from 0 to 1,
  `control_scale` and `label_size` from 0.85 to 1.3.
- Surfaces: `corner` from 0 to 28, `chamfer` from 0 to 12, `border_width` from 0 to 3,
  `inner_border_width` from 0 to 2, `relief` from 0 to 1, `texture_opacity` from 0 to 0.25,
  `texture_scale` from 0.5 to 3, `texture_angle` from 0 to 359.
- Buttons: `chamfer` from 0 to 12, `corner` from 0 to 16, `border_width` from 0 to 3,
  `icon_scale` from 0.85 to 1.25; a state's `glow` and `opacity` from 0 to 1.
- Knobs: `ticks` from 0 to 24, `tick_length` from 1 to 6, `mark_width` from 1 to 4,
  `arc_width` from 1 to 6.
- Faders: `track_width` from 2 to 12, `segments` from 4 to 40, `segment_gap` from 0 to 3.
- Platters: `rim_width` from 2 to 18, `rim_ticks` from 0 to 72, `groove_count` from 0 to 32,
  `marker_size` from 2 to 10, `center_fraction` from 0.20 to 0.65.
- Meters: `segments` from 8 to 48, `segment_gap` from 0 to 3, `needle_width` from 1 to 3.
- Waveforms: `line_width` from 1 to 3, `bar_width` from 1 to 6, `bar_gap` from 0 to 4,
  `grid_opacity` from 0 to 0.5, `playhead_width` from 1 to 4, `played_opacity` and
  `unplayed_opacity` from 0.15 to 1.
- Displays: `padding` from 2 to 12, `scanline_opacity` from 0 to 0.15.
- Typography: `numeric_scale` from 0.85 to 1.5, `label_scale` from 0.85 to 1.3, `tracking` from
  −0.5 to 2.
- Library: `row_height` from 0.85 to 1.4, `row_corner` from 0 to 10.
- Layout measures: `gap` from 0.6 to 1.6, `wave_height` from 0.7 to 1.6, `platter_scale` from
  0.7 to 1.15, `library_fraction` from 0.2 to 0.6.
- A `fill`, like any gradient, is one paint, exactly two paints (top, then bottom), or an object of
  2 to 6 stops with an angle.
- At load, a pair of resolved colours under a contrast ratio of 3:1 gives a warning, never an
  error: the text of the skin on its panel, the screen text on its screen, a button's text on its
  fill for `normal` and `active` (flat fills only), and the library's `text` on its `row_fill` when
  both are set. The message says **Hard to read: text on panel (contrast 1.4, 3 wanted).** with the
  two JSON paths.
- Unknown fields are ignored, and the tile says **Not understood, ignored** with their names: a
  file written for a later version of TuneMender stays readable by this one.
- A field written for a later version is kept and named on the tile: **Not drawn yet by this
  version**. This is the case of a `states` object on a knob, a fader, a platter or a meter.
- The `focused` state of a button is kept, but no button shows a focus ring: the tile says
  **Not drawn: TuneMender shows no focus ring.** It is never an error.

## When a skin does not work

A file that cannot be read stays in the list, greyed, with its error under its name. It cannot be
chosen, and the booth keeps the skin that was chosen before it.

The error names the field and what was wrong with it:

| Message | Cause | Fix |
|---|---|---|
| Unreadable colour "bleu" in deck_a. | The colour is not `#RRGGBB` or `#RRGGBBAA`. | Write six or eight hexadecimal figures after the `#`. |
| A gradient needs two colours in backdrop. | One colour, or three. | Give exactly two: top, then bottom. |
| Out of range: 40 in corner (0 to 28). | A number beyond its limits. | Bring it inside the range. |
| Unknown value "wheel" in knob_style. | A word that is not one of the allowed values. | Use one of the values in the tables above. |
| Unknown base skin "plaid" in based_on. | The base is not drawn in code and no readable file of the folder has that name. | Use `night`, `steel`, `studio`, or the file name of another skin in the folder. |
| The skin has no name: the "name" field is missing or empty. | No name, or an empty one. | Give it a name. |
| The file is not valid JSON: … | A missing comma, a quote of the wrong kind, a trailing comma. | Correct the JSON. |
| The file is too large (at most 256 KB). | The file is heavier than a skin may be. | Remove what is not needed; a skin has no pictures. |

Once the file is saved, the list and the booth update by themselves.

## Naming, choosing, removing

- The name of the file is the identity of the skin: `mine.tmskin` is the skin `mine`. Two files
  cannot bear the same name in one folder; changing the `name` field changes what is shown, not
  the identity.
- A file named `night.tmskin`, `steel.tmskin` or `studio.tmskin` is shown with the error **This
  name is reserved by the application.** Those three are drawn in code and cannot be replaced.
- A skin may be based on another file of the folder, as long as the chain reaches one drawn in
  code: a missing base, a file based on itself, or a cycle between files cannot be read, and the
  error names the files.
- If the chosen file disappears, the booth returns to Night club without a blocking message. Put
  the file back and choose it again when you want it.
- **Duplicate this skin…** writes a complete `<name> copy.tmskin` and chooses it.
- **Import…** copies a `.tmskin` into the folder. A file of the same name is replaced after
  confirmation. A `.tmskin` dropped on the window of TuneMender is imported the same way.
- The menu of a skin of the folder offers **Show in the Finder**, **Duplicate** and **Delete**
  (its file goes to the Trash, after confirmation). If it was the chosen skin, the booth returns
  to Night club. Supplied files are ordinary files too: they can be changed, duplicated and
  deleted.
- **Restore the supplied skins** copies the supplied files back into the folder. If some files of
  the folder differ from the supplied content, one confirmation first: **Replace** writes every
  supplied file back; **Keep mine** restores only the missing ones.

## Examples to read

The eleven skins supplied as files are in [`Skins`](../Skins/) at the root of the repository. Each
is complete — every field is written — and installed into your folder, so they are the best
starting point: duplicate one and change the copy.

- [`neon.tmskin`](../Skins/neon.tmskin): saturated violet and mint, rounded and glowing.
- [`sorbet.tmskin`](../Skins/sorbet.tmskin): a pale, soft light booth.
- [`terminal.tmskin`](../Skins/terminal.tmskin): green phosphor on black, monospaced.
- [`hifi.tmskin`](../Skins/hifi.tmskin): rectangular, brushed and bevelled, with vintage knobs and an analog master meter.
- [`grand-prix.tmskin`](../Skins/grand-prix.tmskin): chamfered, carbon and gridded, with segmented knobs and jog platters.
- [`nordic.tmskin`](../Skins/nordic.tmskin): pale birch and off-white, flat and very round, with wide gaps, flat knobs, bar faders and line waveforms.
- [`cargo.tmskin`](../Skins/cargo.tmskin): a freight-deck console of rectangular plates, heavy borders and screws, amber and pale green, with crt screens and mechanical platters.
- [`verre.tmskin`](../Skins/verre.tmskin): glass, very round, multi-stop gradients with pale borders, ring knobs, rounded fader caps and jog platters.
- [`industrial.tmskin`](../Skins/industrial.tmskin): a heavy machine panel of brushed steel, double bevels and screws, hazard yellow, with pointer knobs and mechanical platters.
- [`mp3-1999.tmskin`](../Skins/mp3-1999.tmskin): a late-nineties software player, gun-metal, green digital digits on lcd, compact library rows.
- [`studio-pro.tmskin`](../Skins/studio-pro.tmskin): a sober mastering console, charcoal and neutral grey, with vintage knobs, an analog master meter and inset displays.

The two oldest version 2 files are described in more detail: `hifi` is rectangular, brushed and
bevelled, with a round Play, a square Cue, vintage knobs, rectangular fader caps, a record with a
wide brushed rim and an analog master meter; its time and BPM are amber seven-segment digits on an
inset display, over mirrored line waveforms in the deck colour with no grid, and a line-and-triangle
playhead. `grand-prix` is chamfered, carbon and gridded, with segmented knobs and faders, jog
platters, glowing pads, pressed and hover states, and a different border paint for each deck through
`zones.deck_a` and `zones.deck_b`; its bars waveform follows the beats grid, its LCD display has a
large time, and its monospaced numerals are set at 1.25 with a wider tracking on the labels.

Two complete skins are in [`docs/examples`](examples):

- [`daylight.tmskin`](examples/daylight.tmskin): a light booth, flat buttons, a ringed knob and a
  bar fader, based on Sorbet.
- [`low-table.tmskin`](examples/low-table.tmskin): the mixer in a band under the two decks, no
  record, the waveforms under the decks, based on Night club.

## The JSON Schema and the coverage table

The whole format is described by a JSON Schema, [tmskin.schema.json](tmskin.schema.json), written
for Draft 2020-12: every key, family, role, zone and state, with its type, its allowed values and
its range. To have your editor check a skin while you write it, put this line in the file:

```json
"$schema": "../docs/tmskin.schema.json"
```

The path is for the editor alone; adjust it if the file is elsewhere. TuneMender reads the
`$schema` key and ignores it without a warning. Unknown top-level keys stay allowed by the schema,
because TuneMender treats them as warnings, not as errors.

[skins-coverage.md](skins-coverage.md) lists every field of the format, where it is drawn in the
application and the test that covers it, and names honestly the fields with no drawing or no test.

Copy either example into your folder of skins and choose it. The French guide is
[skins.fr.md](skins.fr.md).

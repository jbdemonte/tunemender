# Writing a skin for the mixing booth

A skin you write is one small text file. TuneMender ships with six of them — Night club, Brushed steel,
Walnut & brass, Neon, Sorbet and Terminal. The first three are drawn in code and cannot be
changed. The other three are files in [`Skins`](../Skins/) at the root of the repository,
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
- **What it can do.** Choose colours and type, draw the buttons, knobs, faders and platters in
  another style, make the controls a little larger or smaller, and move the blocks of the booth:
  the mixer, the two large waveforms, the platters, the rows of a deck, the lower part.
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
| `knob_style` | `"dial"` (default), `"flat"`, `"ring"` | `dial` is the gradient knob of the built-in skins. `flat` is a plain disc with its mark. `ring` puts the value as a ring around a plain centre. |
| `fader_style` | `"cap"` (default), `"bar"` | `cap` is a cap on a slot. `bar` is a full bar that fills from the end the value grows from. |
| `platter_style` | `"record"` (default), `"flat"` | `record` is the record (or the CD wheel) of the built-in skins. `flat` is a plain disc, the cover in the middle and the mark that shows it turning. |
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
- A gradient is a list of exactly **two** colours.
- `corner` goes from 0 to 28, `button_corner` from 0 to 16, `glow` from 0 to 1,
  `control_scale` and `label_size` from 0.85 to 1.3.
- Unknown fields are ignored, so a file written for a later version of TuneMender stays readable
  by this one.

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

The three skins supplied as files are in [`Skins`](../Skins/) at the root of the repository:
[`neon.tmskin`](../Skins/neon.tmskin), [`sorbet.tmskin`](../Skins/sorbet.tmskin) and
[`terminal.tmskin`](../Skins/terminal.tmskin). Each is complete — every field is written — and
they are installed into your folder, so they are the best starting point: duplicate one and
change the copy.

Two complete skins are in [`docs/examples`](examples):

- [`daylight.tmskin`](examples/daylight.tmskin): a light booth, flat buttons, a ringed knob and a
  bar fader, based on Sorbet.
- [`low-table.tmskin`](examples/low-table.tmskin): the mixer in a band under the two decks, no
  record, the waveforms under the decks, based on Night club.

Copy either into your folder of skins and choose it. The French guide is
[skins.fr.md](skins.fr.md).

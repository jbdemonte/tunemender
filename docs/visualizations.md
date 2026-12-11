# Writing a visualization for TuneMender

A visualization is one small text file. TuneMender ships with a hundred and forty-one of them, and
they are made exactly like the one you are about to write: nothing here is reserved to the app.

You do not need to have written a line of graphics code before. Follow "Your first visualization" and
you will have something moving on the screen in ten minutes.

## In two minutes

- **What it is.** A text file whose name ends in `.tmviz`. It holds a few lines of header and
  one function, `scene`, that answers a single question: *what colour is this point of the
  picture?* The graphics card asks that question for every point, sixty times a second.
- **Where it goes.** In the one folder of visualizations. Open it from
  **Settings › Visualizations › Open the folder of visualizations**. It is
  `~/Library/Application Support/TuneMender/Visualizations`. The visualizations supplied with
  TuneMender are installed there the first time the application runs; what is in that folder is
  what Settings offers, and nothing is read from anywhere else.
- **The supplied ones are ordinary files.** They can be changed, duplicated and deleted like any
  other. **Restore the supplied visualizations** in Settings puts them back: if some differ from
  the supplied content, one confirmation first, **Replace** overwrites the ones you changed and
  **Keep mine** restores only the missing ones.
- **Visualizations someone gave you.** Drop the `.tmviz` files, or a `.zip` that holds some, on the
  window of TuneMender. Each one plays with the music before anything is added: untick those you
  do not want (the arrows at the corner of a picture show it in large, one visualization at a time), then **Add** copies the others into the folder. A visualization that bears the name of one you
  already have takes its place, unless you change its name there: it is then added beside it, in a file called after the new name. Capitals do not make another visualization: `Bars.tmviz` takes the place of `bars.tmviz`. Nor does what a browser adds to a second download: `bars (1).tmviz` is `bars.tmviz`, newer. A dropped visualization that says the same name by the same author as one you have takes its place too, whatever its file is called. In the choice of visualizations, the **?** that shows on a visualization under the pointer opens its card: who made it, its version, its date, its license, what it carries, and buttons to save a copy of its file, to show it in the Finder, or, for a visualization in the folder, to delete it (its file goes to the Trash). The menu of a visualization in Settings does the same. One that the graphics card refuses
  is shown with its error and left out. One drop brings at most 96 MB of visualizations: what is
  beyond is left out, and said so.
- **How it shows up.** As soon as the file is in the folder it appears in Settings and in the
  choice of visualizations (key `S` in full screen). Each time you save it, it is read again: keep
  TuneMender in full screen on one side, your editor on the other, and watch it change.
- **What it can do.** Draw. It receives the music (levels, spectrum, signal, beat), the time,
  the cover of the track, the pictures it carries in its own file and, if it asks, the picture
  it drew the frame before.
- **What it cannot do.** Anything else. A visualization runs on the graphics card: it cannot read or
  write a file, reach the network, or run a program. A visualization someone sent you has no way to
  your music or your files. What it can do is ask too much of the graphics card: TuneMender
  bounds what a visualization may carry, draws a slow one smaller, then sets it aside.

Any text editor will do: TextEdit (in plain text: **Format › Make Plain Text**), BBEdit, Visual
Studio Code…

## Your first visualization

Play a track in TuneMender first: without music there is nothing to react to.

### Step 1: a file that shows something

1. Open **Settings › Visualizations** and click **Open the folder of visualizations**.
2. In that folder, create a file named `hello.tmviz`.
3. Paste this into it and save:

```tmviz
// tmviz 1
// name: Hello

float4 scene(Scene s, float2 uv) {
    return float4(uv.x, uv.y, 0.5, 1.0);
}
```

4. Press `F` in TuneMender for the full screen, then `S`, and choose **Hello**.

![Step 1: a gradient](images/hello-1.jpg)

What you wrote:

- `// tmviz 1` says this file follows version 1 of the format. It must be the first line.
- `// name: Hello` is the name shown in TuneMender.
- `scene` returns a colour as four numbers between 0 and 1: red, green, blue, and a fourth one
  you leave at `1.0`.
- `uv` is where the point is: `uv.x` goes from 0 on the left to 1 on the right, `uv.y` from 0
  at the bottom to 1 at the top. So there is more red on the right and more green at the top.

### Step 2: make it move

Everything about the music and the time is in `s`. Replace the function with:

```tmviz
// tmviz 1
// name: Hello

float4 scene(Scene s, float2 uv) {
    float pulse = 0.5 + 0.5 * sin(s.time);
    return float4(uv.x * pulse, uv.y, 0.5, 1.0);
}
```

Save. The red now breathes: `s.time` is the number of seconds the visualization has been playing, and
`sin` swings between -1 and 1, so `pulse` swings between 0 and 1.

![Step 2: the red breathes](images/hello-2.jpg)

### Step 3: make it follow the music

```tmviz
// tmviz 1
// name: Hello

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float radius = 0.3 + 0.4 * s.bass;
    float disc = smoothstep(radius, radius - 0.02, length(p));
    float3 colour = hue(s.time * 0.05);
    return float4(colour * disc, 1.0);
}
```

A disc now pumps with the low end.

![Step 3: a disc that follows the low end](images/hello-3.jpg)

- `centered(s, uv)` gives the same point with the origin in the middle of the picture and
  square units, so that a circle stays round in a wide window.
- `s.bass` is the level of the low frequencies, from 0 to 1.
- `length(p)` is the distance to the centre. `smoothstep(a, b, x)` goes smoothly from 0 to 1
  as `x` goes from `a` to `b`: here it is 1 inside the disc and 0 outside, with a soft edge.
  `a` may be the larger of the two, as here: TuneMender makes that work the same on every Mac.
- `hue(h)` is a colour of the rainbow.

### Step 4: draw the spectrum

```tmviz
// tmviz 1
// name: Hello

float4 scene(Scene s, float2 uv) {
    float columns = 48.0;
    float middle = (floor(uv.x * columns) + 0.5) / columns;
    float bar = step(uv.y, spectrum(s, middle)) * step(0.2, fract(uv.x * columns));
    float3 colour = mix(float3(0.1, 0.4, 1.0), float3(1.0, 0.2, 0.6), uv.y);
    return float4(colour * bar, 1.0);
}
```

`spectrum(s, x)` is how loud the music is at each frequency: the low end at `x = 0`, the high
end at `x = 1`. The first two lines cut the width into 48 columns and find the middle of the one
the point is in. `step(uv.y, …)` is 1 when the point is under the level of its column, 0 above
it; the second `step` leaves a gap between two bars. `mix` goes from a blue at the bottom to a
pink at the top.

![Step 4: the spectrum](images/hello-4.jpg)

You have written a spectrum analyser in five lines. The rest of this guide is the list of what
you can read, and recipes to copy.

## The header

The header is the run of `//` lines at the top of the file, before the first line of code.

| Line | Required | Meaning |
|---|---|---|
| `// tmviz 1` | yes, first line | The version of the format. This guide describes version 1. |
| `// name: …` | yes | The name shown in TuneMender. |
| `// author: …` | no | Who made it; shown under the name. |
| `// about: …` | no | One sentence shown in Settings. |
| `// version: …` | no | The version of your visualization, as you number it: `1.0`, `2.3-beta`. Shown beside the author. |
| `// date: …` | no | The day of that version; `2026-12-07` sorts well and reads the same everywhere. |
| `// url: …` | no | A page about the visualization or about you. Only an `https://` or `http://` address is shown, as a link. |
| `// license: …` | no | The terms you share it under, in a few words: `CC BY 4.0`, `MIT`, `All rights reserved`. |
| `// feedback: true` | no | Gives the visualization the picture it drew the frame before, through `previous`. |

The name of the file is the identity of the visualization, not the name shown: `bars.tmviz` is the
visualization `bars`, whatever its `// name:` line says. There is one folder, so two files cannot
bear the same name: adding one under the name of a visualization in place replaces it. A supplied
file you leave untouched is marked **Supplied**; once you change it, it is yours and is marked
**Added**. You can also use **Duplicate to modify** in Settings to start from any visualization
under a new name.

After the header comes the code. It must contain this function, exactly:

```c
float4 scene(Scene s, float2 uv) { … }
```

You may write other functions above it and call them from `scene`; start them with `static`.

## What a visualization receives

### Coordinates

`uv` is the position of the point being coloured.

```
(0, 1) ───────────── (1, 1)          centered(s, uv):
   │                    │
   │        uv          │            (-aspect, 1) ──── (aspect, 1)
   │                    │                  │     (0, 0)     │
(0, 0) ───────────── (1, 0)          (-aspect, -1) ─── (aspect, -1)
```

`uv` is stretched with the window: a circle drawn with it becomes an oval in a wide window.
`centered(s, uv)` puts the origin in the middle and keeps units square: `y` runs from -1 to 1,
`x` from `-s.aspect` to `s.aspect`.

### Numbers: the fields of `s`

| Field | Type | Range | What it is |
|---|---|---|---|
| `s.time` | `float` | 0 and up | Seconds this visualization has been playing. It stops while the music is paused. |
| `s.resolution` | `float2` | pixels | Width and height of the picture being drawn: the pixels the graphics card really fills, which are fewer than those of the screen when the window is large or the visualization slow. |
| `s.aspect` | `float` | about 1.3 to 2.4 | Width divided by height. |
| `s.position` | `float` | 0 to `s.duration` | Where the track is, in seconds. |
| `s.duration` | `float` | seconds | Length of the track. |
| `s.playing` | `float` | 0 or 1 | 1 while the music plays, 0 while it is paused. |
| `s.level` | `float` | 0 to 1 | How loud the music is right now, smoothed. |
| `s.bass` | `float` | 0 to 1 | Level of the low third of the spectrum (kick, bass). |
| `s.mid` | `float` | 0 to 1 | Level of the middle third (voices, guitars). |
| `s.treble` | `float` | 0 to 1 | Level of the high third (cymbals, air). |
| `s.beat` | `float` | 0 to 1 | Jumps to 1 on each attack of the low end, then falls back to 0 in a fraction of a second. |
| `s.flow` | `float` | 0 and up | A clock that runs fast when the music is loud and slow when it is quiet. Use it instead of `s.time` to move *with* the music. |
| `s.delta` | `float` | 0 to 0.1 | Seconds since the picture before: about 0.017 on most screens, half that on a fast one. 0 while the music is paused. Use it for whatever must last the same on every screen. |
| `s.left`, `s.right` | `float` | 0 to 1 | How loud each of the two channels is, smoothed like `s.level`. The same on both sides for a track in mono. |
| `s.peakLeft`, `s.peakRight` | `float` | 0 to 1 | The crest of each channel: it rises at once to the loudest heard, then comes down slowly (a second and a half from 1 to 0). The lamp above a meter. |

While the music is paused, every level falls to 0, `s.time` and `s.flow` stop and `s.delta` is 0.

Why `s.flow`? Multiplying a speed by `s.level` makes a picture jump backwards and forwards.
A position must only ever grow: `s.flow` is that position, already added up for you.

### Functions

| Function | Returns | What it is |
|---|---|---|
| `spectrum(s, x)` | `float`, 0 to 1 | Level of the frequencies at `x`: 0 is the low end (40 Hz), 1 the high end (16 kHz). Rises at once, falls smoothly. |
| `peak(s, x)` | `float`, 0 to 1 | The same, with peaks that hold a moment then fall: the little cap above a bar. |
| `wave(s, x)` | `float2`, -1 to 1 | The signal being played, about 23 ms of it along `x` from 0 to 1. `.x` is the left channel, `.y` the right one. |
| `curve(s, x)` | `float2`, -1 to 1 | The same signal with its roughness smoothed away: a supple line where `wave` gives a jagged one. |
| `history(s, x, age)` | `float`, 0 to 1 | The spectrum of the recent past: `age` 0 is now, `age` 1 is about four seconds ago. |
| `cover(s, uv)` | `float4` | The cover of the track at `uv` (0 to 1). Its fourth number (`.a`) is 0 outside the cover or when the track has none. |
| `image(s, n, uv)` | `float4` | The picture number `n` that the visualization carries (0 for the first, or the constant of its name, `IMG_plate`) at `uv` (0 to 1). Its fourth number is how opaque the picture is there; 0 outside it, or when there is no such picture. See [Pictures](#pictures-carried-by-a-visualization). |
| `imageAspect(s, n)` | `float` | The width of that picture divided by its height; 1 when there is no such picture. |
| `title(s, uv)` | `float`, 0 to 1 | The name of the track, written by hand: how much ink there is at `uv`. `uv` goes from 0 to 1 across a strip eight times as wide as it is tall, with the writing in the middle of it; 0 outside it or when nothing plays. |
| `artist(s, uv)` | `float`, 0 to 1 | The name of who plays it, written the same way on a strip of the same shape. |
| `nameplate(s, uv)` | `float`, 0 to 1 | The name of the track in printed capitals, heavy and slanted, as on the front of a machine; on a strip of the same shape. |
| `previous(s, uv)` | `float4` | What this visualization drew the frame before, at `uv`. Needs `// feedback: true`. |
| `centered(s, uv)` | `float2` | `uv` with the origin in the middle and square units. |
| `hue(h)` | `float3` | A colour of the rainbow: 0 is red, 0.33 green, 0.66 blue, 1 red again. |
| `glow(distance, width)` | `float`, 0 to 1 | How bright a point is at that distance from a line of that width: a full core, then a halo that fades. Lines drawn with it look lit instead of cut out. |

Three lines for each:

```c
float low = spectrum(s, 0.05);             // the kick drum
float cap = peak(s, uv.x);                 // the falling cap of a bar
float2 signal = wave(s, uv.x);             // signal.x left, signal.y right
float2 supple = curve(s, uv.x);            // the same, smoothed
float before = history(s, uv.x, 0.5);      // the spectrum two seconds ago
float4 picture = cover(s, uv);             // picture.a is 0 when there is no cover
float3 old = previous(s, uv).rgb;          // the frame before
float2 p = centered(s, uv);                // origin in the middle
float3 colour = hue(0.6);                  // a blue
float line = glow(abs(uv.y - 0.5), 0.01);  // a lit horizontal line
```

### What you return

`float4(red, green, blue, 1.0)`, each between 0 and 1. Values above 1 are allowed and simply
shown as 1. The fourth number is never shown, but it is kept and comes back in
`previous(s, uv).a`: a visualization with feedback can use it to remember one number per point (the
supplied visualization *Fire* keeps its heat there).

What `previous` gives starts at zero everywhere, opacity included, when the visualization comes on, and
again each time the size it is drawn at changes: a window resized, or a slow visualization drawn
smaller. A change of track does not empty it. It keeps what you returned as it was, numbers
above 1 and below 0 included (16 bits a channel): fade it, or it adds up.

## The language on one page

Visualizations are written in the Metal Shading Language, a small dialect of C++. You need very little
of it.

**Types.** `float` (one number), `float2`, `float3`, `float4` (two, three, four numbers),
`int`, `bool`. Write numbers with a decimal point: `1.0`, not `1`.

```c
float2 p = float2(0.5, 0.2);
float3 colour = float3(1.0, 0.5, 0.0);
float red = colour.r;          // also .g .b, or .x .y .z
float2 flat = colour.rg;       // two of them at once
float3 dim = colour * 0.5;     // arithmetic applies to every number
```

**Functions you will use all the time.**

| Function | What it does |
|---|---|
| `sin(x)`, `cos(x)` | Waves between -1 and 1. |
| `abs(x)`, `min(a, b)`, `max(a, b)` | As in arithmetic. |
| `clamp(x, a, b)` | `x`, kept between `a` and `b`. |
| `fract(x)` | The part after the decimal point: repeats a pattern. |
| `floor(x)` | The whole number below `x`: cuts space into cells. |
| `mix(a, b, t)` | Goes from `a` to `b` as `t` goes from 0 to 1. |
| `step(edge, x)` | 0 when `x` is under `edge`, 1 otherwise: a hard edge. |
| `smoothstep(a, b, x)` | Goes smoothly from 0 to 1 as `x` goes from `a` to `b`: a soft edge. |
| `length(p)`, `distance(a, b)` | Distances. |
| `atan2(y, x)` | The angle of a point, from -π to π. |
| `pow(x, n)`, `sqrt(x)`, `exp(x)` | Powers. |

**Control.** `if`, `else`, and `for` loops with a fixed number of turns:

```c
for (int i = 0; i < 16; i++) { … }
```

Keep loops short: the whole function runs for every point of the picture.

**Your own functions and constants** go above `scene`:

```c
constant float TAU = 6.2831853;

static float ring(float2 p, float radius) {
    return smoothstep(0.02, 0.0, abs(length(p) - radius));
}
```

**Coming from Shadertoy or GLSL?**

| GLSL / Shadertoy | Here |
|---|---|
| `vec2`, `vec3`, `vec4` | `float2`, `float3`, `float4` |
| `mat2` | `float2x2` |
| `mod(a, b)` | `fmod(a, b)` when `a` is never negative and `b` is positive; otherwise `a - b * floor(a / b)`, which is what `mod` does (`fmod` keeps the sign of `a`) |
| `atan(y, x)` | `atan2(y, x)` |
| `void mainImage(out vec4 c, in vec2 fragCoord)` | `float4 scene(Scene s, float2 uv)`, and `return` the colour |
| `fragCoord` | `uv * s.resolution` |
| `iResolution.xy` | `s.resolution` |
| `iTime` | `s.time` |
| `texture(iChannel0, uv)` for audio | `spectrum(s, x)` and `wave(s, x)` |
| a second buffer for feedback | `// feedback: true` and `previous(s, uv)` |
| `const float X = …;` at the top of the file | `constant float X = …;` |

**Names to leave alone.** The language already has functions called `step`, `round`, `sign`,
`length`, `mix`, `clamp`, `fract`, `min`, `max`, `abs` and the like, and types called `half`,
`sampler`, `texture`: a variable of one of those names hides it, and the error shows up lines
further. `metal`, `kernel`, `thread`, `vertex` and `fragment` belong to the language too.
The functions of the table above (`spectrum`, `cover`, `image`…), `Scene`, `scene`, and every
name that starts with `tm_` or `IMG_` belong to TuneMender.

## Recipes

Each of these is a complete visualization: paste it in a `.tmviz` file and it works.

### Bars

```tmviz
// tmviz 1
// name: Recipe - bars

float4 scene(Scene s, float2 uv) {
    float columns = 32.0;
    float middle = (floor(uv.x * columns) + 0.5) / columns;
    float bar = step(uv.y, spectrum(s, middle));
    float cap = step(abs(uv.y - peak(s, middle)), 0.004);
    float gap = step(0.15, fract(uv.x * columns));
    return float4((hue(middle * 0.7) * bar + float3(cap)) * gap, 1.0);
}
```

### Around a circle

Turn a position into an angle and a distance, and use the angle where you used `uv.x`.

```tmviz
// tmviz 1
// name: Recipe - circle

constant float TAU = 6.2831853;

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float around = atan2(p.y, p.x) / TAU + 0.5;      // 0 to 1 around the circle
    float mirrored = abs(around - 0.5) * 2.0;        // the same on both sides
    float radius = 0.4 + 0.4 * spectrum(s, mirrored);
    float ring = smoothstep(0.03, 0.0, abs(length(p) - radius));
    return float4(hue(mirrored * 0.5) * ring, 1.0);
}
```

### A trail

Read the picture of the frame before, a little dimmer, and draw on top of it.

```tmviz
// tmviz 1
// name: Recipe - trail
// feedback: true

float4 scene(Scene s, float2 uv) {
    float2 from = (uv - 0.5) * 0.99 + 0.5;           // drift away from the centre
    float3 trail = previous(s, from).rgb * 0.94;     // and fade

    float y = 0.5 + curve(s, uv.x).x * 0.3;          // the signal as a line
    float line = glow(abs(uv.y - y), 0.005);
    return float4(max(trail, hue(s.time * 0.05) * line), 1.0);
}
```

Change `0.99` to `1.01` and the trail falls into the centre instead. Change `0.94` to make it
longer or shorter. Add a rotation to `from` and it swirls.

`* 0.94` fades once a picture: twice as fast on a screen that shows twice as many. For a
trail that lasts the same everywhere, write `* pow(0.94, s.delta * 60.0)`: the same fading on
a common screen, and the right one on the others. The trail then stops fading while the
music is paused.

### Two meters

One needle a channel, and a lamp for its crest. The levels go from 0 to 1 like every other;
for a scale in decibels, `20.0 * log10(max(level, 0.001))` gives about -60 to 0. It is a
picture of a meter, not a calibrated one.

```tmviz
// tmviz 1
// name: Recipe - two meters

static float3 meter(float2 p, float level, float crest) {
    float2 from = p - float2(0.0, -0.35);                       // the pivot of the needle
    float angle = mix(-0.8, 0.8, level);                         // where the needle points
    float needle = glow(abs(atan2(from.x, from.y) - angle) * length(from), 0.004) * step(length(from), 0.6);
    float lamp = glow(length(p - float2(0.3, 0.2)), 0.02) * step(0.8, crest);   // lit by a loud crest
    return float3(0.9, 0.8, 0.5) * needle + float3(1.0, 0.1, 0.05) * lamp;
}

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float3 colour = meter(p - float2(-0.6, 0.0), s.left, s.peakLeft)
                  + meter(p - float2(0.6, 0.0), s.right, s.peakRight);
    return float4(colour, 1.0);
}
```

### A flash on the beat

```tmviz
// tmviz 1
// name: Recipe - beat

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float radius = 0.2 + 0.6 * (1.0 - s.beat);       // a ring that opens after each beat
    float ring = smoothstep(0.05, 0.0, abs(length(p) - radius)) * s.beat;
    float3 base = float3(0.02, 0.03, 0.08) * (1.0 + 2.0 * s.level);
    return float4(base + float3(1.0, 0.8, 0.5) * ring, 1.0);
}
```

### Your own colours

`mix` between colours you chose, instead of `hue`.

```tmviz
// tmviz 1
// name: Recipe - palette

static float3 palette(float t) {
    float3 night = float3(0.05, 0.02, 0.20);
    float3 ember = float3(0.90, 0.25, 0.10);
    float3 gold = float3(1.00, 0.85, 0.40);
    return t < 0.5 ? mix(night, ember, t * 2.0) : mix(ember, gold, t * 2.0 - 1.0);
}

float4 scene(Scene s, float2 uv) {
    float level = history(s, uv.x, uv.y);            // the past scrolls upwards
    return float4(palette(level), 1.0);
}
```

### Mirrors

Fold the coordinates before drawing: whatever you draw is repeated.

```tmviz
// tmviz 1
// name: Recipe - mirror

float4 scene(Scene s, float2 uv) {
    float2 p = abs(centered(s, uv));                 // four copies, mirrored
    float level = spectrum(s, clamp(p.x / s.aspect, 0.0, 1.0));
    float shape = smoothstep(0.02, 0.0, abs(p.y - level * 0.8));
    return float4(hue(p.x * 0.3 + s.time * 0.02) * shape, 1.0);
}
```

### The cover

```tmviz
// tmviz 1
// name: Recipe - cover

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv) / (0.7 + 0.1 * s.beat);   // the cover pumps on the beat
    float4 picture = cover(s, p * 0.5 + 0.5);
    float3 back = float3(0.03) + hue(s.time * 0.02) * 0.2 * s.level;
    return float4(mix(back, picture.rgb, picture.a), 1.0);
}
```

### Light added as light

The colours you read and return are those of the screen (sRGB), and adding two of them is not
adding two lights: glows come out a little flat. For a lamp, a reflection or a glass, go to light, add there, and come back.
Nothing obliges you to: every supplied visualization mixes the colours of the screen directly.

```tmviz
// tmviz 1
// name: Recipe - light added as light

static float3 toLight(float3 c) { return pow(max(c, 0.0), float3(2.2)); }           // from the screen to light
static float3 toScreen(float3 c) { return pow(max(c, 0.0), float3(1.0 / 2.2)); }    // and back

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float3 wall = toLight(hue(0.6) * 0.35);
    float3 lamp = float3(1.0, 0.5, 0.1) * exp(-length(p) * 3.0) * (0.2 + s.bass);
    return float4(toScreen(wall + lamp), 1.0);
}
```

## When it does not work

**Where the error is shown.** Open **Settings › Visualizations**. A visualization with a mistake stays
in the list with an orange warning and the message under it. A file that TuneMender could not
even read as a visualization is listed under **Files set aside**. Fix the file and save: the list
updates by itself.

A message looks like this:

```
line 5:12: error: use of undeclared identifier 'nothing'
```

`5` is the line in your file, `12` the column.

**The usual mistakes.**

| Message | Cause | Fix |
|---|---|---|
| The first line must be “// tmviz 1”. | The file starts with something else, even an empty line of code or a title. | Put `// tmviz 1` on the very first line. |
| The line “// name: …” is missing from the header. | No name. | Add `// name: My visualization` under the first line. |
| A block at the end of the file is malformed. | A `/* tmviz …` block has no `*/`, a name with other signs than letters, figures and `_`, or something written after it. | Keep the blocks last in the file, each closed by `*/`; or take the picture out and put it back with **Add an image…**. |
| The image “…” cannot be read. | The Base64 is damaged, or the file is not a PNG, JPEG, WebP or HEIC image. | Put the picture in again from its original file. |
| The image “…” is too large (at most 4096 points a side and 4 MB). | The picture is beyond what a visualization may carry. | Make it smaller, or add it with **Add an image…**, which does it for you. |
| The image “…” is turned by a tag in its file: save it again upright. | A camera wrote the picture lying down, with a mark that says how to turn it; the graphics card reads no such mark. | Add it with **Add an image…**, which writes it upright, or export it again from an image editor. |
| `use of undeclared identifier 'IMG_…'` | The code names a picture the file no longer carries, or carries under another name. | Put the picture back, or change the name in the code. |
| A visualization holds at most 4 images. / Two images are named “…”. | Too many blocks, or the same name twice. | Remove one, or rename it. |
| The images of a visualization are too large together (at most 16,777,216 pixels in all). | Their widths times their heights add up to too much memory on the graphics card. | Make the largest ones smaller. |
| Too much at once: this visualization was left out. | The visualizations dropped together weigh more than 96 MB. | Drop the ones left out again, on their own. |
| The file is too large (at most 12 MB). | Code and pictures together are too heavy. | Use JPEG or WebP for the pictures that need no transparency. |
| `use of undeclared identifier 'vec3'` | A GLSL type. | Use `float3` (see the table above). |
| `use of undeclared identifier 'x'` | A name that was never declared, or a typo. | Declare it (`float x = …;`) or correct it. |
| `no matching function for call to 'mod'` / `'atan'` | A GLSL function. | `fmod(a, b)`, `atan2(y, x)`. |
| `expected ';'` | A missing semicolon, usually on the line *before* the one given. | Add it. |
| `cannot initialize a variable of type 'float' with … 'float2'` | Two numbers put where one was expected. | Take one of them: `.x` or `.y`. |
| The visualization is listed but the picture is black. | The colour returned is 0 everywhere, or `previous` is used without `// feedback: true`. | Return `float4(uv, 0.0, 1.0)` to check the visualization runs, then build up again. |

**The picture looks rough.** Three habits give the finish of the supplied visualizations. Draw lines with
`glow(distance, width)` instead of `step`: they get a soft edge and a halo. Follow the signal with
`curve` instead of `wave` when you want a line and not its every tremor. And in a visualization with
feedback, read `previous` a little blurred (the average of a few neighbouring points): trails stay
smooth as they stretch. `Visualizations/fluid.tmviz` shows all three.

**The visualization is slow.** TuneMender first draws a slow visualization at half the size; if that is not
enough it goes back to the bars and says so. The cost of a visualization is what `scene` does times
the number of points: shorten the loops (64 turns is already a lot), and call `previous`,
`history` and `cover` only as often as you need.

**Start again from something that works.** In **Settings › Visualizations**, the `…` menu of
any visualization offers **Duplicate to modify**: it copies the visualization into your folder under a new
name. **Show the file** reveals any visualization, supplied ones included, so that you can read it.

## Pictures carried by a visualization

Some things are better shown than computed: the body of a machine, a texture, a drawing. A
visualization may carry up to four pictures, and draw over them only what lives with the music.

A picture is written **after the code**, at the end of the file, as a block of comment:

```
/* tmviz image plate
iVBORw0KGgoAAAANSUhEUgAA…        (the image file, in Base64, on as many lines as you like)
*/
```

- `plate` is its name: letters, figures and `_`, 32 at most, each name once in a file.
- The body is the image file as it is — PNG, JPEG, WebP or HEIC — in Base64.
- You need not write it by hand: in **Settings › Visualizations**, the **…** menu of any
  visualization in the folder has **Add an image…**, which writes the block (and makes the picture
  smaller if it is beyond the limits), and **Remove the image**.
- The code reads pictures by number, in the order of the file: `image(s, 0, uv)` is the first.
  Each also has a constant of its name, `IMG_plate` here, so that `image(s, IMG_plate, uv)`
  keeps working when you change their order.
- Limits: four pictures; each image file at most 4 MB (4 × 1024 × 1024 bytes, before Base64,
  which makes it a third longer) and 4096 pixels a side; all the pictures of a visualization together
  at most 16 777 216 pixels, width times height summed (one of 4096 × 4096, or four of
  2048 × 2048: about 85 MB on the graphics card); the whole `.tmviz` at most 12 MB.
- Colours are those of the file, in sRGB: a picture saved with another colour profile is
  converted to it, one without a profile is taken as it is. A picture used as a mask (one light
  per channel, say), saved without a profile or in sRGB, comes out as painted. Opacity is apart
  from colour (not multiplied into it): `mix(behind, picture.rgb, picture.a)` lays a picture
  over what is behind, with no dark line around what is cut out. Where a picture is fully
  transparent it has no colour: do not hide numbers there. The numbers you read are the
  sRGB ones of the file, not made linear, and what you return is shown as it is, as sRGB:
  nothing is converted on the way in or out, and mixing is done on those numbers. A picture is read smoothly, with
  smaller copies of itself that keep it clean when drawn small. Its top is at `uv.y = 1`.
- A picture must be upright in its file. A photograph a camera marked as turned is refused
  when written by hand; **Add an image…** writes it upright for you.
- Nothing may follow the blocks. The compiler never sees them: the line numbers of errors do
  not change.

```tmviz
// tmviz 1
// name: Recipe - picture

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float2 inside = p / float2(0.8 * imageAspect(s, 0), 0.8) + 0.5;   // the picture keeps its shape
    float4 plate = image(s, 0, inside);
    float3 back = hue(s.time * 0.02) * 0.3 * s.level;
    float3 lamp = float3(1.0, 0.5, 0.1) * exp(-length(p) * 4.0) * s.bass;  // drawn over it
    return float4(mix(back, plate.rgb, plate.a) + lamp, 1.0);
}
```

The recipe above gives the picture a height of 0.8 in the units of `centered`, where the window
is 2 tall (so 40 % of its height), whatever its width: a very wide one goes past the edges. To show a whole picture, as large as the window allows:

```tmviz
// tmviz 1
// name: Recipe - whole picture

float4 scene(Scene s, float2 uv) {
    float a = imageAspect(s, 0);
    float h = min(1.0, s.aspect / a);      // max instead of min fills the window, and crops
    float4 plate = image(s, 0, centered(s, uv) / (2.0 * h * float2(a, 1.0)) + 0.5);
    return float4(plate.rgb * plate.a, 1.0);
}
```

The picture travels with the visualization: only put in pictures you have the right to share, and say
where they come from in the header (`// license: …`).

## Sharing a visualization

A visualization is its one file: send it, and whoever receives it drops it in their folder of
visualizations, or on the window of TuneMender. Nothing else is needed, and a visualization has no
way to their files or to the network.

`// tmviz 1` is a promise: everything in this guide keeps working in later versions of
TuneMender. Blocks `/* tmviz <kind> <name>` at the end of a file are how the format grows: a
kind that a TuneMender does not know is passed over, and the visualization still plays. That holds
for what a visualization carries, not for what its code calls: a visualization that calls a function a
TuneMender does not have is refused by it with the error of the compiler, and set aside. The line is this: an addition that an older TuneMender refuses by itself stays in `tmviz 1`.
A change that an older TuneMender would accept and draw wrong, or that would make a visualization of
today draw otherwise, is what `// tmviz 2` is for: an older TuneMender sets such visualizations aside
with a clear message.

## Examples to read

Four visualizations written to be read, each line explained, are in
[`docs/examples`](examples): `hello.tmviz`, `bars.tmviz`, `feedback.tmviz` and `picture.tmviz`. The hundred and forty-one
supplied visualizations come from [`Visualizations`](../Visualizations) at the root of the
repository, and are installed into your folder; the shortest ones to start with are
`waterfall.tmviz`, `bars.tmviz` and `scope.tmviz`.

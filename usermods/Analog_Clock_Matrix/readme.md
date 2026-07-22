# Analog Clock (2D effect)

A 2D analog clock face, provided as a custom **WLED effect** named `Analog Clock`.
Designed for a 64×64 HUB75 panel, but it adapts to any 2D segment.

Unlike the ring-based `Analog_Clock` usermod (which lights individual LEDs on a
60-LED ring), this renders a proper clock face with anti-aliased hands, an outer
ring and twelve 5-minute indicators.

Because it is a real effect rather than an overlay, it participates in **presets,
playlists, segments, palettes, transitions and brightness** like any built-in
effect. The usermod in this folder exists only to register the effect via
`strip.addEffect()`.

## Controls

Select the **Analog Clock** effect, then:

| Control | Default | Description |
| --- | --- | --- |
| Ring opacity (slider 2) | 64 | Opacity of the outer ring — **set to 0 to hide it** |
| Ticks opacity (slider 3) | 255 | Opacity of the twelve 5-minute indicators — set to 0 to hide them |
| Hand width (slider 4) | 128 | Thickness of all three hands (128 = 1.0×, range 0.4×–1.6×) |
| Size (slider 5) | 31 | Scales the face from 40% to 100% of the segment |
| Seconds | on | Show/hide the second hand |
| Smooth sweep | off | Sweep the second hand and let the minute hand creep with it. When off, the whole dial ticks in whole steps like a quartz movement |
| Hard edges | off | Disable anti-aliasing for a crisp, deliberately pixelated dial. Strokes are widened to a minimum of one pixel so hands cannot break up (see below) |
| Color 1 — *Hour* | — | Hour hand color |
| Color 2 — *Minute* | — | Minute hand color |
| Color 3 — *Second* | — | Second hand color |
| Palette | Default | Colors the outer ring and the tick marks |

### Colors

A segment has only three color slots, so they are assigned to the three hands.
The **ring and tick marks take their color from the palette**, sampled by angle —
so a gradient palette wraps a gradient around the dial. With the **Default**
palette there is no gradient to sample, so the ring and ticks fall back to
white, giving the classic white-on-black clock face.

The centre hub takes the color of the **topmost hand** — the second hand when
seconds are shown, otherwise the minute hand.

WLED's stock segment colors leave slots 2 and 3 black, which would make the
minute and second hands invisible. Any hand whose color is black therefore falls
back to a sensible default (hour `00A0FF`, minute `00FF60`, second `FF2020`).
Use the **Seconds** checkbox to hide the second hand rather than setting its
color to black.

### Layering over another effect

The effect fills its own segment with black. To put the clock on top of an
animation, run the animation on one segment and the clock on a second,
overlapping segment, then set the clock segment's **blend mode** (e.g. `add` or
`lighten`).

## Requirements

- A **2D matrix** configuration (LED Preferences → 2D setup) and a 2D segment.
  On a 1D strip the effect falls back to a solid fill.
- A valid **local time** (configure NTP / time zone in Time & Macros settings).
  Until time is synced the clock reads 00:00.

## Installation

Add the usermod to a build environment's `custom_usermods` list. Do **not** edit
`platformio.ini` directly if you plan to open a PR — use `platformio_override.ini`
instead. Example override for a HUB75 build:

```ini
[env:esp32dev_hub75]
extends = env:esp32dev
custom_usermods = ${env:esp32dev.custom_usermods} Analog_Clock_Matrix
build_flags = ${common.build_flags} ${esp32_idf_V4.build_flags} ${hub75.build_flags} ${hub75.i2s_disable_flags}
              -DARDUINO_USB_CDC_ON_BOOT=0
              -D WLED_RELEASE_NAME=\"ESP32_HUB75\"
lib_deps = ${esp32_idf_V4.lib_deps}
           ${hub75.lib_deps}
```

For a generic 2D build (non-HUB75), just add `Analog_Clock_Matrix` to the target
environment's `custom_usermods`.

Then build/flash, e.g.:

```bash
npm ci && npm run build
pio run -e esp32dev_hub75
```

## Implementation notes

- Rendering is anti-aliased using a signed distance field (coverage from the
  distance to the ideal geometry), so hands rotate smoothly on a coarse panel.
- The smooth sweep anchors its sub-second fraction to the moment
  `second(localTime)` changes. `localTime` is refreshed only once per second and
  lags toki's live millisecond counter, so mixing the two clocks made the hand
  jump backwards at each second boundary.
- All per-frame state fits in `SEGENV.aux0` (last second) and `SEGENV.step`
  (anchor timestamp), so the effect performs **no heap allocation**.
- **Hard edges and thin hands.** Hard-edge mode thresholds pixel coverage at
  50%. Stepping along a line, the nearest pixel centre can be half a pixel away
  perpendicularly, so a stroke's best coverage there is only its half-width —
  meaning strokes thinner than half a pixel drop below the threshold and break
  up, or vanish at 12 and 3 o'clock where the hand runs exactly between two
  pixel rows. Hard-edge mode therefore widens strokes to a half-width of 0.5,
  which guarantees at least one lit pixel per step. A consequence is that the
  Hand width slider has no visible effect below that floor when hard edges are
  on — you cannot draw thinner than one pixel without anti-aliasing.

# Analog Clock (2D matrix)

An analog clock **face** drawn as an overlay on a 2D matrix — designed for a
64×64 HUB75 panel, but it works on any square-ish 2D matrix WLED supports.

Unlike the ring-based `Analog_Clock` usermod (which lights individual LEDs on a
60-LED ring), this usermod renders a proper clock face with anti-aliased hands
and an outer ring directly onto the matrix.

![layout](https://kno.wled.ge) <!-- replace with a photo of your panel if contributing -->

## Features

- Outer ring, twelve **5-minute indicators**, and **hour / minute / second**
  hands — each with an independently configurable color.
- **Hideable seconds** (`Show seconds`), with an optional smooth sweep instead
  of a per-second tick (`Smooth second hand`).
- **Blank background** option: clear the matrix so the clock shows on black
  (default), or turn it off to paint the clock on top of the running effect.
- Anti-aliased rendering (signed-distance-field coverage) so hands and ring
  look clean on a low-resolution panel.

The clock is centered on the matrix and its radius is derived from the smaller
of the width/height, so it stays circular on non-square panels too.

## Requirements

- A **2D matrix** configuration (LED Preferences → 2D setup). On a 1D strip the
  usermod stays inactive.
- A valid **local time** (configure NTP / time zone in Time & Macros settings).
  Until time is synced the clock shows 00:00.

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

## Settings

All settings live under **Config → Usermod Settings → Analog Clock Matrix**:

| Setting | Default | Description |
|---|---|---|
| Overlay enabled | off | Master on/off for the clock overlay |
| Blank background | on | Clear the matrix to black before drawing the clock |
| Outer ring | on | Draw the outer ring |
| Outer ring color (RRGGBB) | `303030` | Ring color, hex |
| 5-minute indicators | on | Draw the twelve tick marks on the ring |
| 5-minute indicator color (RRGGBB) | `FFFFFF` | Tick color, hex (also used for the centre hub) |
| Hour hand color (RRGGBB) | `00A0FF` | Hour hand color, hex |
| Minute hand color (RRGGBB) | `00FF60` | Minute hand color, hex |
| Show seconds | on | Draw the second hand |
| Smooth second hand | off | Sweep the second hand instead of ticking |
| Second hand color (RRGGBB) | `FF2020` | Second hand color, hex |

Colors are entered as 6-digit `RRGGBB` hex values (no leading `#`).

## Notes

- When **Blank background** is off, the hands are alpha-blended over whatever
  effect is running, so you can layer the clock on top of an animation.
- The overlay refreshes a few times per second (faster when the smooth second
  hand is enabled) via `strip.trigger()`; when disabled it does nothing.

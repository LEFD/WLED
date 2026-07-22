# TextStream usermod

Streams text from an external data provider onto a 2D matrix, split into freely placed zones.

Each zone is a normal WLED segment running the `Text Stream` effect. The **segment name is the
addressing key**: the provider sends content for `"ticker"`, and whichever segment is named
`ticker` displays it. Layout stays where it belongs — in the WLED segment editor — while the
provider only supplies content.

## Why not just rename segments?

The widespread approach is to `POST /json/state` with `{"seg":[{"n":"some text"}]}` and let the
core *Scrolling Text* effect render the segment name. That works, but it uses a configuration
field as a data channel and pays for it:

| | Segment rename | TextStream |
|---|---|---|
| Text length | 64 bytes (`WLED_MAX_SEGNAME_LEN`) | `TEXTSTREAM_MAX_TEXT_LEN` (default 128) |
| Render loop | `strip.suspend()` + `waitForIt()` per request | not suspended |
| Per update | full segment copy for blending | pointer-free buffer swap |
| Stale data | shown forever | dropped after TTL |
| Provider feedback | none | zone geometry, font metrics, scroll state |

The suspend happens because `deserializeState()` must not modify segments while effects are
executing (`wled00/json.cpp`). This usermod's content channel is handled outside that block, so
it does not trigger it. The segment copy comes from `Segment::setName()`, which forces a
blending copy specifically for `FX_MODE_2DSCROLLTEXT` (`wled00/FX_fcn.cpp`); the `Text Stream`
effect is a different mode, so renaming a zone stays cheap.

## Installation

```ini
custom_usermods = text_stream
```

Requires a 2D matrix setup (`WLED_ENABLE_HUB75MATRIX` for HUB75 panels). There is no enable
switch: the usermod does nothing until a segment actually runs the `Text Stream` effect.
*Config → Usermods* only carries the default TTL.

## Setup

1. Create your segments in the 2D segment editor and place them where you want the zones.
2. Give each segment a name — that name is the key the provider will use. Optionally append
   `|` and fallback text (see below).
3. Set each segment's effect to **Text Stream**.
4. Point your provider at `POST /json/state`.

Segments may overlap; they are composited in segment ID order.

## Sending content

```jsonc
POST /json/state
{"TextStream":{"z":[
  {"k":"ticker", "t":"BTC 64210 +1.2%", "col":"00FF88", "ttl":30},
  {"k":"clock",  "t":"14:32"}
]}}
```

Only `k` is required. Any omitted field keeps its previous value, so an update that only
changes the text is just `{"k":"ticker","t":"..."}`.

| Field | Meaning | Values |
|---|---|---|
| `k` | zone key = segment name | string, required |
| `t` | text to display | UTF-8 string |
| `col` | text color, overrides the segment color | `"RRGGBB"` / `"RRGGBBWW"`, empty = inherit |
| `ttl` | seconds until the text is dropped | `0` = never expires |

### Fallback text: `key|fallback`

A segment name may carry a fallback after a `|`. It is shown whenever the provider has sent
nothing yet or its content expired, so a dead provider leaves a readable row instead of a
dark one:

```text
ticker|-- no signal --      key "ticker", falls back to "-- no signal --"
clock|#TIME0                key "clock",  falls back to a live clock
ticker                      key "ticker", no fallback: goes dark on expiry
|#TIME0                     no key: a clock nothing can address
```

The fallback lives in the segment name because that is the only per-segment string WLED
stores — which means presets carry key and fallback together, and both are right on the first
frame after a reboot, before the provider has connected. Fallbacks are token-expanded, so a
clock is just a fallback that happens to change every minute.

`limits.len` bounds provider text; a fallback shares the segment name's 64-byte budget with
its key.

### Date and time without streaming it

The same `#` tokens the core *Scrolling Text* effect understands work here — `#TIME`, `#HHMM`,
`#DATE`, `#DDMM`, `#MMDD`, `#YYYY`, `#YY`, `#HH`, `#MM`, `#SS`, `#MON`, `#MONL`, `#MO`, `#DAY`,
`#DDDD`, `#DD`. Append `0` for leading zeros (`#HHMM0` → `09:05`). They are expanded on every
frame, so the display stays live.

There are two places to put them, and the difference matters:

**In a segment's fallback** — `clock|#TIME0`, or just `#TIME0` as the whole name. The segment
becomes a self-contained clock that needs no provider at all, correct from the first frame
after a reboot and still running if the provider never connects.

**In provider content** — `{"k":"clock","t":"#HHMM"}` sent once. Useful when the provider
decides *what kind* of time to show, but it is lost on reboot until it sends again.

Provider content always wins; when it expires the segment falls back to its template, so a
clock keeps ticking after the provider dies.

### What the protocol deliberately does not carry

Alignment and scrolling behaviour are **segment controls**, not protocol fields. The dividing
line is: *does this have to be right before the provider ever connects?*

Everything in the protocol lives in RAM only, so after a reboot a zone is blank until the
provider sends again. For text, color and TTL that is correct — stale readings should not
survive a power cut. But where text sits in its zone is a property of the layout, and it has to
be right from the first frame. So it lives with the segment, where presets already store it.

A single object instead of an array is accepted too. `/json/state` also accepts the same
payload over the WebSocket at `/ws` — note that WLED only processes single-frame WebSocket
messages (~1428 bytes), so keep batched updates below that.

When a zone's TTL elapses it goes dark rather than showing stale data. This is the main reason
to set one: a provider that crashes should not leave yesterday's price on the wall.

## Discovering the display

The provider does not need to be configured against the panel — it can read the layout from
`GET /json/info`:

```jsonc
"TextStream": {
  "v": 1,
  "limits": {"zones": 8, "len": 128},
  "zones": [
    {"k":"ticker","bound":true,"w":64,"h":8,"tw":91,"fh":6,"fw":4,"sp":1,
     "chars":12,"scroll":true,"age":3,"exp":false}
  ]
}
```

| Field | Meaning |
|---|---|
| `bound` | a segment with this key exists and has rendered |
| `w`, `h` | zone size in pixels |
| `tw` | width of the currently displayed text in pixels |
| `fh`, `fw`, `sp` | font height, max glyph width, letter spacing |
| `chars` | characters that fit — exact for fixed-width fonts, a lower bound otherwise |
| `scroll` | whether the current text has to scroll |
| `al` | alignment in effect (`"l"`/`"c"`/`"r"`) — read-only, set on the segment |
| `fb` | zone has fallback text, so expiry leaves a readable row rather than darkness |
| `age` | seconds since the last update |
| `exp` | content has expired and is not being shown |

`limits.dropped` counts updates that were thrown away, with `limits.lastDropped` naming the
most recent key. Anything other than `0` means every slot is held by a zone that a segment
displays, and the provider is addressing more zones than the panel has — see below.

`chars` is a lower bound with variable-width fonts because the provider would need the full
glyph width table to compute the exact fit. Rather than replicating font data, use `chars` to
plan and `tw`/`scroll` to see what actually happened.

Matrix dimensions are already reported by WLED core under `leds.matrix`.

## Effect controls

| Control | Effect |
|---|---|
| Speed | scroll speed |
| **Align** | left / centered / right when the text is not scrolling |
| Trail | fade tail behind the glyphs |
| Font size | built-in font 0-4 |
| Rotate | letter orientation (0 = normal, ±90°, upside down) |
| Gradient | two-color gradient instead of a flat color |
| Custom Font | use a `.wbf` font from the filesystem instead of a built-in one |
| **Always Scroll** | keep the text moving even when it would fit |

Vertical placement is always centered — a zone is sized to its content, so the core effect's
Y offset had no job here and the slider went to alignment instead.

Two controls from the core *Scrolling Text* effect are gone: **Y offset** (see above) and
**Reverse** (scroll direction), whose slot now carries *Always Scroll*. A checkbox holds two
states, so the earlier third fit option — never scroll, clip oversized text — is not
reachable. It only ever differed from the default for text too wide for its zone, which for
zones with predictable content (a clock, a fixed-width reading) never happens.

Fonts are the five built-in WLED fonts, or up to five `.wbf` files uploaded to the
filesystem when *Custom Font* is enabled. For eight 8-pixel rows on a 64x64 panel, use
tom-thumb (6px) or TinyUnicode (8px).

## Limits

- `TEXTSTREAM_MAX_ZONES` (default 16) and `TEXTSTREAM_MAX_TEXT_LEN` (default 128) are
  compile-time overridable via build flags. Each zone slot costs roughly 350 bytes.
- A key the provider sends does not have to match a segment, so the table can collect keys
  that nothing displays — typos, renamed zones, decommissioned rows. Those **unbound** zones
  are evicted oldest-first once the table is full; zones a segment actually renders are never
  evicted. Only when every slot is held by a bound zone is an update rejected, and then
  `limits.dropped` counts it.
- WLED supports 32 segments (64 with PSRAM), so the zone count is the binding limit.
- The JSON API buffer is 32 KB on ESP32; batched updates must fit within it.

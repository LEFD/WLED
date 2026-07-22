#!/usr/bin/env bash
# Feature test for the TextStream usermod.
#
# Usage:  ./test_textstream.sh [host]        e.g. ./test_textstream.sh 192.168.1.42
#
# Requires curl and node (node is already a WLED build dependency; jq is not used).
#
# This reconfigures the device: it replaces segments 0-3 and overwrites preset 250. Segments
# are RAM-only in WLED, so the preset is what lets the layout survive a power cycle.

set -u
WLED="${1:-wled.local}"
BASE="http://${WLED}"
SETUP_PRESET=250   # highest normal preset slot, least likely to collide with real presets
PASS=0; FAIL=0

post() { curl -s -m 5 -X POST "${BASE}/json/state" -H "Content-Type: application/json" -d "$1"; }
info() { curl -s -m 5 "${BASE}/json/info"; }

# Extract a value from piped JSON using a JS expression, e.g. jsonval 'd.TextStream.v'
jsonval() { node -e '
  let raw="";
  process.stdin.on("data",c=>raw+=c).on("end",()=>{
    try { const d=JSON.parse(raw); const v=eval(process.argv[1]);
          console.log(v===undefined?"undefined":typeof v==="object"?JSON.stringify(v):v); }
    catch(e) { console.log("ERR:"+e.message); }
  });' "$1"; }

check() { # check <label> <actual> <expected>
  if [ "$2" = "$3" ]; then echo "  PASS  $1 ($2)"; PASS=$((PASS+1));
  else echo "  FAIL  $1 -> got '$2', expected '$3'"; FAIL=$((FAIL+1)); fi; }

# Polls an expression against a URL until it yields "true" or the timeout expires. Needed for
# anything the firmware does asynchronously - preset writes happen in the main loop, not in
# the request handler, so a fixed sleep is a bet on how busy the device is.
poll_true() { # poll_true <url> <expr> <timeout-seconds>
  local i=0 out="timeout"
  while [ "$i" -lt "$3" ]; do
    out=$(curl -s -m 5 "$1" | jsonval "$2")
    [ "$out" = "true" ] && break
    i=$((i+1)); sleep 1
  done
  echo "$out"
}

# --- original configuration is captured up front and put back on exit ---------------------
BACKUP="$(mktemp)"
CAPTURED=0
PRESET_WAS_FREE=0
MAX_TEST_SEG=3   # the script configures segments 0..3

restore_original() {
  echo
  if [ "$CAPTURED" != "1" ]; then echo "no snapshot taken, nothing to restore"; rm -f "$BACKUP"; return 0; fi
  echo "restoring the configuration from before the test..."
  # Segments the test added but the snapshot does not contain must be deleted explicitly
  # (stop:0), otherwise they would survive the restore.
  local payload
  payload=$(node -e '
    const fs=require("fs");
    const s=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));
    const maxTestId=Number(process.argv[2]);
    const segs=(s.seg||[]).slice();
    const present=new Set(segs.map(x=>x.id));
    for (let i=0;i<=maxTestId;i++) if(!present.has(i)) segs.push({id:i,stop:0});
    process.stdout.write(JSON.stringify({on:s.on,bri:s.bri,mainseg:s.mainseg,seg:segs}));
  ' "$BACKUP" "$MAX_TEST_SEG" 2>/dev/null)
  if [ -n "$payload" ]; then
    curl -s -m 8 -X POST "${BASE}/json/state" -H "Content-Type: application/json" -d "$payload" > /dev/null
    echo "  segments restored ($(node -e 'const s=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));console.log((s.seg||[]).length)' "$BACKUP") from snapshot)"
  else
    echo "  WARNING: could not rebuild the restore payload, segments left as the test set them"
  fi
  # Only remove the preset if the test created it; never touch one that was already there.
  if [ "$PRESET_WAS_FREE" = "1" ]; then
    curl -s -m 8 -X POST "${BASE}/json/state" -H "Content-Type: application/json" -d "{\"pdel\":${SETUP_PRESET}}" > /dev/null
    echo "  preset ${SETUP_PRESET} removed"
  fi
  echo "  note: zones live in RAM and are not restored - reboot to clear them entirely"
  rm -f "$BACKUP"
}
trap restore_original EXIT

echo "=== 0. Reachability and discovery ============================================"
MATRIX=$(info | jsonval 'd.leds.matrix ? d.leds.matrix.w+"x"+d.leds.matrix.h : "none"')
if [ "$MATRIX" = "none" ] || [ "${MATRIX:0:3}" = "ERR" ]; then
  echo "  ABORT: ${BASE} unreachable or not a 2D matrix setup (got: ${MATRIX})"; exit 1
fi
echo "  matrix: ${MATRIX}"

# The Text Stream effect gets its ID assigned at runtime by addEffect(255, ...),
# so it must be looked up rather than hardcoded.
FX=$(curl -s -m 5 "${BASE}/json/eff" | jsonval 'd.indexOf("Text Stream")')
if [ "$FX" = "-1" ] || [ "${FX:0:3}" = "ERR" ]; then
  echo "  ABORT: 'Text Stream' effect not found - is the usermod compiled in and enabled?"; exit 1
fi
echo "  Text Stream effect id: ${FX}"

PROTO=$(info | jsonval 'd.TextStream.v')
check "protocol version reported" "$PROTO" "1"
echo "  limits: $(info | jsonval 'd.TextStream.limits')"

# Snapshot before touching anything, so the trap can put it back.
if curl -s -m 8 "${BASE}/json/state" > "$BACKUP" && [ -s "$BACKUP" ]; then
  CAPTURED=1
  echo "  snapshot taken: $(jsonval 'd.seg.length' < "$BACKUP") segment(s) will be restored on exit"
else
  echo "  WARNING: could not snapshot the current state - it will NOT be restored"
fi

# Never overwrite a preset the user already has.
if [ "$(curl -s -m 5 "${BASE}/presets.json" | jsonval "Boolean(d['${SETUP_PRESET}'])")" = "false" ]; then
  PRESET_WAS_FREE=1
else
  echo "  NOTE: preset ${SETUP_PRESET} is occupied - the persistence test will be skipped"
fi

echo
echo "=== 1. Zone setup: three 64x8 segments, names are the keys ===================="
# Alignment ("ix") and fit policy ("o3" = Always Scroll) are segment controls, not protocol
# fields, so they are configured here once rather than sent with every message:
#   ticker: left aligned,  auto scroll   -> scrolls because its text is too long
#   clock:  centered,      auto scroll   -> stays still, its text fits
#   status: right aligned, always scroll -> scrolls although "ALARM" would fit
post "{\"seg\":[
  {\"id\":0,\"start\":0,\"stop\":64,\"startY\":0,\"stopY\":8,\"n\":\"ticker\",\"fx\":${FX},\"on\":true,\"bri\":255,\"ix\":0,\"o3\":false},
  {\"id\":1,\"start\":0,\"stop\":64,\"startY\":8,\"stopY\":16,\"n\":\"clock\",\"fx\":${FX},\"on\":true,\"bri\":255,\"ix\":128,\"o3\":false},
  {\"id\":2,\"start\":0,\"stop\":64,\"startY\":16,\"stopY\":24,\"n\":\"status\",\"fx\":${FX},\"on\":true,\"bri\":255,\"ix\":255,\"o3\":true}
]}" > /dev/null
sleep 1

echo
echo "=== 2. Full payload: every protocol field, against all three zone setups ======"
# Covers: array form, all four fields, ttl set and unset, text longer than the 64-byte
# segment-name limit, and a key that no segment carries.
post '{"TextStream":{"z":[
  {"k":"ticker","t":"BTC 64210 +1.2% -- ETH 3412 -0.4% -- GOLD 2387 +0.3% -- weit ueber 64 Zeichen","col":"00FF88","ttl":60},
  {"k":"clock","t":"14:32","col":"FF8800"},
  {"k":"status","t":"ALARM","col":"FF0000","ttl":600},
  {"k":"ghost","t":"no segment carries this name"}
]}}' > /dev/null
sleep 2

Z=$(info)
check "ticker is bound"             "$(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="ticker").bound')"  "true"
check "ticker scrolls (too long)"   "$(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="ticker").scroll')" "true"
check "clock does not scroll"       "$(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="clock").scroll')"  "false"
check "status scrolls (o3 toggle)"  "$(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="status").scroll')" "true"
check "ghost stays unbound"         "$(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="ghost").bound')"   "false"
# Alignment is reported read-only, so the segment slider is verifiable without eyeballing.
check "ticker aligned left"         "$(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="ticker").al')"     "l"
check "clock centered"              "$(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="clock").al')"      "c"
check "status aligned right"        "$(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="status").al')"     "r"
echo "  ticker metrics: $(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="ticker")')"

echo
echo "=== 3. Partial update: send only the text, color must survive ================="
W_BEFORE=$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="clock").tw')
post '{"TextStream":{"z":[{"k":"clock","t":"09:05"}]}}' > /dev/null
sleep 2
W_AFTER=$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="clock").tw')
check "text width changed"        "$([ "$W_BEFORE" != "$W_AFTER" ] && echo changed || echo same)" "changed"
check "zone still bound"          "$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="clock").bound')" "true"
echo "  (color persistence is visual: the clock must still be orange, not white)"

echo
echo "=== 4. Single-object form instead of an array ================================"
post '{"TextStream":{"z":{"k":"clock","t":"OBJ"}}}' > /dev/null
sleep 2
check "single object accepted"    "$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="clock").tw>0')" "true"

echo
echo "=== 5. Color inherit: empty col falls back to the segment color =============="
post '{"TextStream":{"z":[{"k":"clock","t":"INHERIT","col":""}]}}' > /dev/null
sleep 1
echo "  (visual: the clock must now use the segment's own color again)"

echo
echo "=== 6. Zone table overflow: junk keys must not lock out real zones ==========="
# Regression test: unbound keys used to occupy slots permanently, so once the table was
# full every later update to a *new* key was dropped without a trace. Flood the table with
# keys no segment carries, then prove the real zones still work and a new key still fits.
LIMIT=$(info | jsonval 'd.TextStream.limits.zones')
OVER=""
for i in $(seq 1 $((LIMIT + 4))); do
  [ -n "$OVER" ] && OVER="${OVER},"
  OVER="${OVER}{\"k\":\"junk${i}\",\"t\":\"x\"}"
done
post "{\"TextStream\":{\"z\":[${OVER}]}}" > /dev/null
sleep 2

COUNT=$(info | jsonval 'd.TextStream.zones.length')
check "zone count capped at limit"  "$([ "$COUNT" -le "$LIMIT" ] && echo ok || echo "over:$COUNT")" "ok"
# Bound zones are never evicted, no matter how much junk arrives.
check "bound zone survived flood"   "$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="ticker").bound')" "true"
check "clock survived flood"        "$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="clock").bound')"  "true"

# A brand new key must still get a slot - this is exactly what failed before.
post '{"TextStream":{"z":[{"k":"clock","t":"AFTER"},{"k":"newkey","t":"y"}]}}' > /dev/null
sleep 2
check "new key admitted after flood" "$(info | jsonval 'd.TextStream.zones.some(z=>z.k=="newkey")')" "true"
check "bound zone still updatable"   "$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="clock").tw>0')" "true"

# More distinct keys were sent than the table has slots, so some MUST be rejected - the
# point is that rejection is visible instead of silently cannibalising the zones created
# moments earlier in the same request.
check "over-capacity keys rejected"  "$(info | jsonval 'd.TextStream.limits.dropped>0')" "true"
check "rejected key is named"        "$(info | jsonval 'String(d.TextStream.limits.lastDropped||"").startsWith("junk")')" "true"

echo
echo "=== 7a. TTL expiry without a fallback: zone goes dark ========================"
post '{"TextStream":{"z":[{"k":"ticker","t":"EXPIRES IN 3s","ttl":3}]}}' > /dev/null
sleep 1
check "not expired yet"    "$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="ticker").exp')" "false"
check "ticker has no fallback" "$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="ticker").fb')" "false"
echo "  waiting 5s for the TTL to elapse..."
sleep 5
check "expired after TTL"  "$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="ticker").exp')" "true"
check "nothing rendered"   "$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="ticker").tw')"  "0"
echo "  (visual: the ticker row must be dark, not showing the old text)"

echo
echo "=== 7b. TTL expiry with a fallback: zone falls back instead of going dark ===="
# The fallback lives in the segment name after '|', so it is preset-persisted and needs no
# provider. Renaming the segment does not disturb the key in front of the separator.
post "{\"seg\":[{\"id\":2,\"n\":\"status|OFFLINE\"}]}" > /dev/null
sleep 1
check "key survives the split"  "$(info | jsonval 'd.TextStream.zones.some(z=>z.k=="status")')" "true"
check "fallback detected"       "$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="status").fb')" "true"
post '{"TextStream":{"z":[{"k":"status","t":"LIVE DATA","ttl":3}]}}' > /dev/null
sleep 2
TW_LIVE=$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="status").tw')
echo "  waiting 5s for the TTL to elapse..."
sleep 5
Z=$(info)
check "expired after TTL"       "$(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="status").exp')" "true"
check "fallback still renders"  "$(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="status").tw>0')" "true"
TW_FB=$(echo "$Z" | jsonval 'd.TextStream.zones.find(z=>z.k=="status").tw')
check "fallback differs from content" \
  "$([ "$TW_FB" != "$TW_LIVE" ] && echo differs || echo "same:${TW_FB}")" "differs"
echo "  (visual: row 3 must read OFFLINE, not LIVE DATA)"

echo
echo "=== 8. Date/time token expansion ============================================="
# Proving expansion happened without reading pixels: "#DATE" is 5 source characters but
# expands to 8-10 ("22.7.2026"), so its rendered width must exceed that of any 5-character
# literal. No font can draw 5 glyphs wider than 9.
post '{"TextStream":{"z":[{"k":"clock","t":"ABCDE","ttl":0}]}}' > /dev/null
sleep 2
TW_LITERAL=$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="clock").tw')
post '{"TextStream":{"z":[{"k":"clock","t":"#DATE","ttl":0}]}}' > /dev/null
sleep 2
TW_TOKEN=$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="clock").tw')
check "#DATE expands (wider than 5 chars)" \
  "$([ "$TW_TOKEN" -gt "$TW_LITERAL" ] && echo ok || echo "tok=${TW_TOKEN} lit=${TW_LITERAL}")" "ok"

# An unknown token must degrade to a literal '#' rather than break rendering.
post '{"TextStream":{"z":[{"k":"clock","t":"#NOPE"}]}}' > /dev/null
sleep 2
check "unknown token still renders"  "$(info | jsonval 'd.TextStream.zones.find(z=>z.k=="clock").tw>0')" "true"

# A segment whose NAME carries a token is a self-contained clock: no zone is created for it,
# so it is invisible to /json/info by design and can only be confirmed on the panel.
post "{\"seg\":[{\"id\":3,\"start\":0,\"stop\":64,\"startY\":24,\"stopY\":32,\"n\":\"#HHMM\",\"fx\":${FX},\"on\":true,\"bri\":255,\"ix\":128}]}" > /dev/null
sleep 1
echo "  visual: row 4 (y=24..32) must show the current time, with no provider content sent"

# Segments live in RAM: cfg.json holds no segment list, and boot runs makeAutoSegments()
# unless a boot preset is set (wled00/wled.cpp). Saving this layout to a preset is therefore
# the only way the power-cycle claim can be tested at all.
if [ "$PRESET_WAS_FREE" = "1" ]; then
  post "{\"psave\":${SETUP_PRESET},\"n\":\"TextStream test layout\",\"ib\":true,\"sb\":true}" > /dev/null
  # Preset writes are async, so poll instead of guessing a sleep. Checking that the slot
  # exists is not enough either - it would pass on an empty layout, so require the named
  # segments, since the names are the addressing keys.
  check "layout saved to preset" \
    "$(poll_true "${BASE}/presets.json" "Boolean((d['${SETUP_PRESET}']||{}).seg) && d['${SETUP_PRESET}'].seg.some(s=>s.n==='ticker')" 15)" "true"
  echo "  the layout is in preset ${SETUP_PRESET}, but this script deletes it again on exit."
  echo "  to keep it and test a real power cycle, run afterwards:"
  echo "    curl -s -X POST ${BASE}/json/state -H 'Content-Type: application/json' \\"
  echo "         -d '{\"psave\":${SETUP_PRESET},\"bootps\":${SETUP_PRESET}}'"
else
  echo "  skipped: preset ${SETUP_PRESET} is in use, not overwriting it"
fi

echo "=== 9. UTF-8 (needs a font with the glyphs; tom-thumb is ASCII only) ========="
post '{"TextStream":{"z":[{"k":"ticker","t":"Gruesse: Umlaute AeOeUe / UTF-8 test","ttl":0}]}}' > /dev/null
sleep 1
echo "  set 'Font size' to TinyUnicode on the ticker segment to check extended glyphs"

echo
echo "=============================================================================="
echo "  ${PASS} passed, ${FAIL} failed"
[ "$FAIL" -eq 0 ] || exit 1

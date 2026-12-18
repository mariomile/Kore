#!/bin/sh
# Silent push end to end on a simulator, against a test Kore Cloud
# (`wrangler dev`, its own owner key) and the simulator's own stand-in for
# APNs (`xcrun simctl push`). Never a real Cloud, key or vault.
#
#   apps/ios-native/ci/push-wake.sh <simulator udid> <path to Kore Native.app> <worker url> <owner key> <out dir>
#
# 1. The app, paired as its own device, syncs a synthetic vault, then goes
#    to the background.
# 2. The Mac (curl, owner key) writes a note; a phone-side note is written
#    to disk while the app is suspended.
# 3. Nothing moves without a push: the app is suspended, its live channel closed.
# 4. One silent push: the Mac's note is on disk and the phone's note is in
#    Kore Cloud within the time iOS gives a push (30 s).
# 5. A push for what the phone already has changes nothing.
set -eu
device="$1"; app="$2"; worker="$3"; key="$4"; out="$5"
bundle=app.kore.native.proto
mkdir -p "$out"
vault="$out/vault"
rm -rf "$vault"
python3 "$(dirname "$0")/make-vault.py" "$vault"

auth="authorization: Bearer $key"
fail() { echo "FAIL: $*"; exit 1; }
cursor() { curl -sf "$worker/sync/changes?since=0&limit=1000" -H "$auth" | python3 -c 'import json,sys; print(json.load(sys.stdin)["cursor"])'; }
inCloud() { curl -sf "$worker/sync/changes?since=0&limit=1000" -H "$auth" | python3 -c 'import json,sys; p=sys.argv[1]; print(any(c["path"]==p and c["source"] for c in json.load(sys.stdin)["changes"]))' "$1"; }
push() {
  printf '{"Simulator Target Bundle":"%s","aps":{"content-available":1},"kore":{"seq":%s}}\n' "$bundle" "$1" > "$out/push.apns"
  xcrun simctl push "$device" "$bundle" "$out/push.apns"
}

# The phone's own device key, as pairing gives it; the owner key is the Mac's.
phoneKey=$(curl -sf -X POST "$worker/devices" -H "$auth" -H 'content-type: application/json' \
  -d '{"name":"CI iPhone","kind":"iphone"}' | python3 -c 'import json,sys; print(json.load(sys.stdin)["key"])')
[ -n "$phoneKey" ] || fail "no device key from the test Cloud"

xcrun simctl install "$device" "$app"
xcrun simctl terminate "$device" "$bundle" 2>/dev/null || true
# The app's own prints ("[kore-native] …") go to app.log.
xcrun simctl launch --console-pty --terminate-running-process "$device" "$bundle" \
  -KoreVaultPath "$vault" -KoreDemoKoreCloud device \
  -KoreDemoKoreCloudURL "$worker" -KoreDemoKoreCloudKey "$phoneKey" > "$out/app.log" 2>&1 &

# 1. First sync: the vault goes up, and the feed stops growing.
last=-1; same=0
for i in $(seq 1 90); do
  now=$(cursor)
  if [ "$now" -gt 0 ] && [ "$now" = "$last" ]; then same=$((same + 1)); else same=0; fi
  [ $same -ge 3 ] && break
  last=$now; sleep 1
done
[ "$(cursor)" -gt 0 ] || fail "the app never synced its vault"
echo "first sync: feed at $(cursor)"

# To the background: Settings in front. Long enough for the flush iOS
# allows as the app leaves, then suspended.
xcrun simctl launch "$device" com.apple.Preferences >/dev/null
sleep 25

# 2. A write on the Mac, and one on the phone's disk.
mac="Pushed from the Mac.md"
phone="Written on the phone.md"
curl -sf -X POST "$worker/sync/push" -H "$auth" -H 'content-type: application/json' -H 'x-kore-client: ci-mac' \
  -d "{\"writes\":[{\"path\":\"$mac\",\"source\":\"# Pushed from the Mac\\n\\nArrived by silent push.\\n\",\"baseVersion\":0}]}" > /dev/null
printf '# Written on the phone\n\nWent up on the wake.\n' > "$vault/$phone"
seq=$(cursor)

# 3. No push, no sync.
sleep 10
[ ! -f "$vault/$mac" ] || fail "the Mac's note arrived without a push: the app was not suspended, the run proves nothing"
[ "$(inCloud "$phone")" = False ] || fail "the phone's note went up without a push"
echo "suspended: nothing moved in 10 s"

# 4. One silent push.
start=$(python3 -c 'import time; print(time.time())')
push "$seq"
arrived=""
for i in $(seq 1 60); do
  if [ -f "$vault/$mac" ] && [ "$(inCloud "$phone")" = True ]; then
    arrived=$(python3 -c "import time; print(round(time.time() - $start, 2))")
    break
  fi
  sleep 0.5
done
[ -n "$arrived" ] || fail "30 s after the push: Mac note on disk $( [ -f "$vault/$mac" ] && echo yes || echo no ), phone note in Kore Cloud $(inCloud "$phone")"
grep -q "Arrived by silent push." "$vault/$mac" || fail "the Mac's note arrived with other text"
grep -q "silent push: synced" "$out/app.log" || fail "the app did not report the wake as synced"
echo "PASS: one push, both ways in ${arrived} s"

# 5. A push for what the phone already has: no write anywhere.
before=$(cursor)
sleep 3
push "$before"
sleep 8
[ "$(cursor)" = "$before" ] || fail "a push for nothing new wrote to Kore Cloud"
[ "$(grep -c 'silent push: nothingNew' "$out/app.log")" -ge 1 ] || fail "the second push was not skipped as nothing new"
echo "PASS: a push for nothing new changes nothing"

echo "--- app log"
grep "kore-native" "$out/app.log" | tail -20 || true

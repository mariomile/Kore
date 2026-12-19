#!/bin/sh
# Silent push end to end on a simulator: a test Kore Cloud (`wrangler dev`,
# its own owner key and a throwaway APNs key, APNS_HOST pointing at
# ci/apns-stub.py) and the stub handing each push to `xcrun simctl push`.
# So the Worker's own sender wakes the app. Never a real Cloud, key or vault.
#
#   apps/ios-native/ci/push-wake.sh <simulator udid> <path to Kore Native.app> <worker url> <owner key> <stub port> <out dir>
#
# 1. The app, paired as its own device, syncs a synthetic vault, hands
#    Kore Cloud its APNs token, then goes to the background.
# 2. A note written on the phone's disk stays there: the app is suspended.
# 3. The Mac (curl, owner key) writes a note. Kore Cloud pushes the phone;
#    within the time iOS gives a push (30 s) the Mac's note is on disk and
#    the phone's note is in Kore Cloud.
# 4. A push for what the phone already has changes nothing.
set -eu
device="$1"; app="$2"; worker="$3"; key="$4"; stubPort="$5"; out="$6"
here="$(cd "$(dirname "$0")" && pwd)"
bundle=app.kore.native.proto
mkdir -p "$out"
vault="$out/vault"
pushes="$out/apns.jsonl"
rm -rf "$vault" "$pushes"
python3 "$here/make-vault.py" "$vault"

auth="authorization: Bearer $key"
fail() {
  echo "FAIL: $*"
  echo "--- system log about the app and push (last 3 min)"
  xcrun simctl spawn "$device" log show --last 3m --style compact \
    --predicate 'eventMessage CONTAINS[c] "kore.native" OR (process == "apsd") OR (eventMessage CONTAINS[c] "remote notification")' 2>/dev/null | tail -80 || true
  exit 1
}
now() { python3 -c 'import time; print(time.time())'; }
since() { python3 -c "import time; print(round(time.time() - $1, 2))"; }
cursor() { curl -sf "$worker/sync/changes?since=0&limit=1000" -H "$auth" | python3 -c 'import json,sys; print(json.load(sys.stdin)["cursor"])'; }
inCloud() { curl -sf "$worker/sync/changes?since=0&limit=1000" -H "$auth" | python3 -c 'import json,sys; p=sys.argv[1]; print(any(c["path"]==p and c["source"] for c in json.load(sys.stdin)["changes"]))' "$1"; }
pushCount() { if [ -f "$pushes" ]; then wc -l < "$pushes" | tr -d ' '; else echo 0; fi; }

curl -sf "$worker/info" | grep -q '"push":true' || fail "the test Cloud has no APNs key: /info says $(curl -s "$worker/info")"
python3 "$here/apns-stub.py" "$stubPort" "$device" "$bundle" "$pushes" &
stub=$!
trap 'kill $stub 2>/dev/null || true' EXIT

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
  at=$(cursor)
  if [ "$at" -gt 0 ] && [ "$at" = "$last" ]; then same=$((same + 1)); else same=0; fi
  [ $same -ge 3 ] && break
  last=$at; sleep 1
done
[ "$(cursor)" -gt 0 ] || fail "the app never synced its vault"
echo "first sync: feed at $(cursor)"

# A simulator may get no APNs token from iOS: then Kore Cloud gets a
# stand-in for this phone (the stub ignores tokens), and the run says so.
appToken=no
for i in $(seq 1 15); do
  if grep -q "push token given to Kore Cloud" "$out/app.log"; then appToken=yes; break; fi
  sleep 1
done
if [ $appToken = no ]; then
  echo "note: the app gave Kore Cloud no APNs token of its own (simulator); registering a stand-in"
  curl -sf -X POST "$worker/devices/push-token" -H "authorization: Bearer $phoneKey" -H 'content-type: application/json' \
    -d "{\"token\":\"$(python3 -c 'print("ab" * 32)')\",\"env\":\"sandbox\",\"topic\":\"$bundle\"}" > /dev/null
fi

# A push with the app in front reaches it (the live channel has the change).
printf '{"aps":{"content-available":1},"kore":{"seq":0}}\n' > "$out/front.apns"
xcrun simctl push "$device" "$bundle" "$out/front.apns"
front=no
for i in $(seq 1 10); do
  if grep -q "silent push: in front" "$out/app.log"; then front=yes; break; fi
  sleep 1
done
echo "a push with the app in front reached it: $front"

# To the background: Settings in front. Long enough for the flush iOS
# allows as the app leaves, then suspended.
xcrun simctl launch "$device" com.apple.Preferences >/dev/null
sleep 25

# 2. A note on the phone's disk, with the app suspended: it stays here.
phone="Written on the phone.md"
printf '# Written on the phone\n\nWent up on the wake.\n' > "$vault/$phone"
sleep 10
[ "$(inCloud "$phone")" = False ] || fail "the phone's note went up without a push: the app was not suspended, the run proves nothing"
echo "suspended: nothing moved in 10 s"

# 3. The Mac writes; Kore Cloud pushes the phone.
mac="Pushed from the Mac.md"
before=$(pushCount)
start=$(now)
curl -sf -X POST "$worker/sync/push" -H "$auth" -H 'content-type: application/json' -H 'x-kore-client: ci-mac' \
  -d "{\"writes\":[{\"path\":\"$mac\",\"source\":\"# Pushed from the Mac\\n\\nArrived by silent push.\\n\",\"baseVersion\":0}]}" > /dev/null
arrived=""; pushed=""
for i in $(seq 1 70); do
  if [ -z "$pushed" ] && [ "$(pushCount)" -gt "$before" ]; then pushed=$(since "$start"); fi
  if [ -f "$vault/$mac" ] && [ "$(inCloud "$phone")" = True ]; then arrived=$(since "$start"); break; fi
  sleep 0.5
done
[ -n "$pushed" ] || fail "Kore Cloud sent no push after the Mac's write"
tail -1 "$pushes" | python3 -c 'import json,sys; p=json.load(sys.stdin); h=p["headers"]; assert h["apns-push-type"]=="background" and h["apns-priority"]=="5" and h["apns-topic"]=="app.kore.native.proto", h; assert p["payload"]["aps"]=={"content-available":1} and p["payload"]["kore"]["seq"]>0, p' \
  || fail "the push Kore Cloud sent is not a background push for Kore Native"
echo "PASS: Kore Cloud sent a background push ${pushed} s after the Mac's write"
if [ -z "$arrived" ] && [ $front = no ] && ! grep -q "silent push:" "$out/app.log"; then
  # simctl push reaches no app at all here: this simulator has no APNs
  # connection (no token either). The app's side of the wake is covered by
  # PairingFlowTests against a Worker on this machine.
  echo "SKIP: this runner's simulator delivers no pushes to apps (not even in front); iOS's delivery is left to a device"
  exit 0
fi
[ -n "$arrived" ] || fail "35 s after the Mac's write: its note on disk $( [ -f "$vault/$mac" ] && echo yes || echo no ), phone note in Kore Cloud $(inCloud "$phone")"
grep -q "Arrived by silent push." "$vault/$mac" || fail "the Mac's note arrived with other text"
grep -q "silent push: synced" "$out/app.log" || fail "the app did not report the wake as synced"
echo "PASS: the app woke, both ways done ${arrived} s after the Mac's write (app's own APNs token: $appToken)"

# 4. A push for what the phone already has: no write anywhere.
at=$(cursor)
printf '{"aps":{"content-available":1},"kore":{"seq":%s}}\n' "$at" > "$out/old.apns"
xcrun simctl push "$device" "$bundle" "$out/old.apns"
sleep 8
[ "$(cursor)" = "$at" ] || fail "a push for nothing new wrote to Kore Cloud"
grep -q 'silent push: nothingNew' "$out/app.log" || fail "the push for nothing new was not skipped"
echo "PASS: a push for nothing new changes nothing"

echo "--- app log"
grep "kore-native" "$out/app.log" | tail -20 || true

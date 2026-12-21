#!/bin/bash
# Prints every shots/*.png of the current folder into the log as a small
# base64 JPEG between SHOT-BEGIN and SHOT-END lines, for readers that cannot
# reach the run's artifacts. Both Native apps use it.
#
#   log-shots.sh <longest side in pixels>
set -euo pipefail
side="${1:?usage: log-shots.sh <longest side in pixels>}"
mkdir -p small
for shot in shots/*.png; do
  [ -f "$shot" ] || continue
  name=$(basename "$shot" .png | tr ' ' '_')
  sips -Z "$side" -s format jpeg -s formatOptions 60 "$shot" --out "small/$name.jpg" > /dev/null
  echo "SHOT-BEGIN $name"; base64 -i "small/$name.jpg" | tr -d '\n'; echo; echo "SHOT-END $name"
done

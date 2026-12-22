#!/bin/bash
# Sets the runner's clock to a time zone where it is about 8 in the morning.
# The flows seed notes for "today" and read them minutes later: a run that
# crosses midnight shows another day than the one it seeded. Run it before
# anything starts the app or boots a simulator, which takes the Mac's zone.
#
#   scripts/native-ci-morning.sh
set -euo pipefail

hours=$((8 - 10#$(date -u +%H)))
[ "$hours" -ge -12 ] || hours=$((hours + 24))
# Etc zones read the other way round: Etc/GMT-3 is three hours ahead of UTC.
if [ "$hours" -ge 0 ]; then zone="Etc/GMT-$hours"; else zone="Etc/GMT+$((-hours))"; fi

sudo ln -sf "/var/db/timezone/zoneinfo/$zone" /etc/localtime
echo "$zone, now $(date '+%F %H:%M')"
[[ "$(date +%H)" == 0[89] ]] || { echo "::error::the runner's clock did not move to the morning"; exit 1; }

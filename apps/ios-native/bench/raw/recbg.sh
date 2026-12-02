#!/bin/bash
OUT=$1; SECS=$2; rm -f "$OUT"
xcrun simctl io 9C39DD6E-A4E2-4167-AF0B-FF90F3026110 recordVideo --codec h264 --force "$OUT" > /tmp/kbench/recbg.log 2>&1 &
R=$!; sleep $SECS; kill -INT $R; wait $R; ls -la "$OUT"

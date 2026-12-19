| | TextKit 2 (today) | TextKit 1 (new) |
|---|---:|---:|
| Note open, 5,000 lines (ms) | 126.7 | 118.9 |
| Keystroke work p95 (ms) | 8.5 | 8.9 |
| Typing frame p95 (ms) | 16.7 | 16.7 |
| Typing longest stall (ms) | 30.1 | 16.8 |
| Scroll frame p95 (ms) | 16.7 | 16.7 |
| Scroll dropped frames | 0.0 | 1.0 |
| Scroll longest stall (ms) | 11.4 | 14.3 |
| Scroll fps | 60.0 | 59.8 |

Editor branch b4fbcfc36, Release build, iPhone 17 Pro simulator on Mario's Mac,
3 rounds per engine, 5,000-line note. Medians; keystroke work is the p95 of all
keystrokes.

- The simulator drew at 60 Hz (scroll fps tops out at 60.0, frames at 16.7 ms),
  so this says nothing about 120 Hz: that needs a real iPhone.
- Round 1 also records the video and samples the process, and it is disturbed
  for both engines (scroll 50.3 fps on TextKit 2, 47.3 on TextKit 1). Rounds 2
  and 3 run clean: 60.0 and 60.0 against 60.0 and 59.8.
- The videos are scaled to 1280 points high and compressed.

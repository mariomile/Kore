# Typing only, TextKit 2 and TextKit 1

10 rounds each, no sampling, Release, iPhone simulator, code b9774269b, 2026-12-20 08:31 to 08:38. Scrolling was not measured.

| | TextKit 2 (today) | TextKit 1 (new) |
|---|---:|---:|
| Note open, 5,000 lines (ms) | 135.8 | 149.0 |
| Keystroke work p95 (ms) | 3.4 | 2.7 |
|   of it, styling p95 (ms) | 1.8 | 1.6 |
| Text view layout pass p95 (ms) | 0.2 | 0.1 |
| Typing frame p95 (ms) | 16.7 | 16.7 |
| Typing longest stall (ms) | 24.4 | 104.2 |

Each round:

- Longest stall, TextKit 2 (ms): 46, 37, 48, 12, 24, 24, 25, 12, 24, 37
- Longest stall, TextKit 1 (ms): 112, 96, 14, 111, 114, 97, 95, 114, 13, 128
- Dropped frames, TextKit 2: 0, 0, 0, 0, 1, 1, 0, 0, 0, 0
- Dropped frames, TextKit 1: 1, 2, 0, 2, 2, 0, 2, 0, 0, 3

TextKit 1 does less work per key, but stalls for 95 ms or more in 8 rounds of 10. TextKit 2 never passes 48 ms.

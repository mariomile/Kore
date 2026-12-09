# Block swipe left: frame-by-frame findings (0.2.9 → 0.2.10)

Mario, 0.2.9 on device: "Il bug dello swipe verso sinistra del blocco c'è ancora".

## How it was examined

`xcrun simctl io recordVideo` (h264) of a swipe left on a body line of
`Atlas Launch Plan` and on a Daily task, driven by `touch_path` so every run
is the same gesture. Frames pulled one by one with ffmpeg (`-fps_mode passthrough`),
laid out as contact sheets:

- `block-swipe-sheet.png`: select (swipe left on an unselected block), 0.2.9:
  the line springs back plain, the card turns up only after
- `block-swipe-dsheet.png`: swipe left on a block that is already selected, 0.2.9:
  the card's edges stay behind the sliding line, then the card is cut in one frame
- `block-swipe-esheet.png`: the same deselect with the one-rect fix: the card
  slides whole with the line
- `block-swipe-ysheet.png`: the same gesture on Daily (dark): the keyboard
  closes and the page jumps

## What the frames show (0.2.9)

1. **Strips left behind.** The selection card (the tint view) was 2 pt taller,
   top and bottom, than the snapshot and the cover that slide with the finger.
   Swiping a selected block left moved the snapshot but left the card's top and
   bottom edges in place: two thin accent strips framing the empty slot. That is
   the "glitch" seen on device.
2. **Card cut, not faded.** On deselect the card disappeared in one frame
   (removeFromSuperview), so the block flashed from tinted to plain.
3. **Card arrives late.** On select the card appears only once the 0.35 s spring
   has settled, so the line slides back first and turns tinted after.
4. **Daily jump.** On Daily, with the keyboard open on the day's last line,
   selecting a block closed the keyboard and the page snapped back by most of
   the keyboard's height: the block went from y 305 to y 474.
5. No text attribute highlight is involved: the selection is only the card view.

## Fix in 0.2.10

- One rect for everything: `cardRect(of:)` is used for the snapshot, the cover
  and the card, so the card slides as one piece and leaves nothing behind.
- The selection stays a single overlay; a removed card fades out with
  `Tokens.durationBase` and `Tokens.easeSwift` (opacity only) instead of vanishing.
- The keyboard going down no longer moves the page: while it slides away the
  selected block is held at the y the finger left it (the offset follows the
  block, with extra room at the bottom while the selection lasts).
  `DailyHeaderTests/testSelectWithKeyboardKeepsBlockStill` fails without this
  (block at y 474) and passes with it.
- Verified by touch in the simulator: swipe left selects, swipe left again
  deselects, a tap elsewhere deselects; the after sheet shows the card leaving
  whole, no strips (`block-swipe-esheet.png`), then fades
  (`block-swipe-after.png`, recorded on the 0.2.10 build).

"""Adds 40 notes with 900 open tasks to a bench vault.

    python3 ci/seed-tasks.py <vault>

Late ones, today's, the next weeks' and undated ones, with priorities, times,
links and tags. Every word is made up.
"""
import datetime
import pathlib
import random
import sys

WORDS = ("harbour tide lantern gravel orchard ferry copper meadow signal ladder pebble window river cedar "
         "basket thunder paper candle bridge winter saddle kettle marble anchor of the and with under past").split()
pick = random.Random(28)
today = datetime.date.today()


def task(number):
    text = " ".join(pick.choices(WORDS, k=pick.randint(4, 16)))
    if number % 5 == 0:
        text += f" [[Errands {pick.randint(1, 40):02}]]"
    if number % 7 == 0:
        text += " #harbour"
    if number % 6 == 0:
        text = "! " + text
    if number % 3:
        text += f" [[{today + datetime.timedelta(days=pick.randint(-20, 60))}]]"
        if number % 4 == 0:
            text += " @15:30"
    return f"- [ ] {text}"


vault = pathlib.Path(sys.argv[1]) / "Errands"
vault.mkdir(parents=True, exist_ok=True)
count = 0
for note in range(1, 41):
    lines = [task(count + line) for line in range(23)]
    count += len(lines)
    (vault / f"Errands {note:02}.md").write_text(f"# Errands {note:02}\n\n" + "\n".join(lines) + "\n")

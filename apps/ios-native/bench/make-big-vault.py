#!/usr/bin/env python3
"""A synthetic vault so large that its first read takes seconds, for what the
app does meanwhile (KoreNativeUITests/FirstReadLinkTests): 100,000 short notes
and a Start.md that links to one of them, in other capitals, and to a note that
does not exist. No real content.

    python3 bench/make-big-vault.py <empty dir>
"""
import os, sys

vault = sys.argv[1]
WORDS = "Growth Retention Atlas Garden Pricing Launch Reading Meeting Design Budget".split()
for folder in ["Knowledge"] + [f"Archive/{shelf:02}" for shelf in range(40)]:
    os.makedirs(os.path.join(vault, folder), exist_ok=True)


def write(path, text):
    with open(os.path.join(vault, path), "w") as file:
        file.write(text)


for number in range(100_000):
    first, second = WORDS[number % 10], WORDS[number // 10 % 10]
    write(f"Archive/{number % 40:02}/{first} {second} {number}.md", f"# {first} {second} {number}\n\nOne line about {first.lower()} and {second.lower()}.\n")
write("Knowledge/Growth Retention 19999.md", "# Growth Retention 19999\n\nWhat keeps people coming back.\n")
write("Start.md", "# Start\n\nSee [[growth retention 19999]], [[Brand New Idea]]\n")
print("100,002 notes in", vault)

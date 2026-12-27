#!/usr/bin/env python3
"""The synthetic 10,000-note vault the live pages' speed gate runs on.
Deterministic (seeded), every name and sentence made up: 400 people, two years
of daily notes, 2,000 meetings with attendees, 6,870 other notes, a few of
each private.

    python3 bench/make-live-page-vault.py <empty dir> [today, YYYY-MM-DD]
"""
import datetime, os, random, sys

V = sys.argv[1]
TODAY = datetime.date.fromisoformat(sys.argv[2]) if len(sys.argv) > 2 else datetime.date.today()
rng = random.Random(10000)
FIRST = "Ada Leo Nadia Tom Irene Paolo Zoe Marco Lena Hugo Sara Nils Emma Ivan Olga Dario Nicolò Zoë Ruth Karl".split()
LAST = ("Ferri Conti Romano Weber Sala Greco Vela Marsh Lind Novak Serra Holt Brandt Moro Ortiz Dahl Kern Pace Riva Storm "
        "Blum Costa Frey Gallo Hale Igna Joss Krall Lotti Mears").split()
WORDS = ("note idea project review plan draft meeting design build ship launch metric user agent sync vault link "
         "graph search folder type task daily focus write read learn system memory cloud editor quiet fast native "
         "layout scroll frame budget measure keep trust simple layer clear").split()


def write(path, text):
    full = os.path.join(V, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)


def sentence(low=6, high=22):
    s = " ".join(rng.choice(WORDS) for _ in range(rng.randint(low, high)))
    return s[0].upper() + s[1:] + "."


def private(odds):
    return "private: true\n" if rng.random() < odds else ""


people = rng.sample([f"{a} {b}" for a in FIRST for b in LAST], 400)
for name in people:
    write(f"People/{name}.md", f"---\ntags: [type/person]\nrole: {rng.choice(['Designer', 'Founder', 'Engineer', 'Investor'])}\n{private(.03)}---\n# {name}\n\n{sentence()}\n")

# Some are met often, most hardly ever, as in a real vault.
weights = [1 / (n + 3) for n in range(len(people))]


def day(back):
    return (TODAY - datetime.timedelta(days=back)).isoformat()


for back in range(730):
    lines = [f"- {sentence()}" for _ in range(rng.randint(2, 14))]
    for name in rng.choices(people, weights, k=rng.randint(0, 3)):
        lines.append(f"- {rng.choice(['Lunch with', 'Wrote to', 'Heard from'])} {name if rng.random() < .8 else f'[[{name}]]'}. {sentence()}")
    write(f"daily/{day(back)}.md", (f"---\n{p}---\n" if (p := private(.02)) else "") + "\n".join(lines) + "\n")

for n in range(2000):
    who = rng.choices(people, weights, k=rng.randint(1, 4))
    body = "\n\n".join(f"{sentence()} {who[0].split()[0]} said: {sentence()} {sentence()}" for _ in range(rng.randint(4, 25)))
    attendees = "".join(f"  - {name}\n" for name in who)
    write(f"Meetings/Call {n}.md", f"---\ndate: {day(rng.randrange(730))}\ntags: [type/meeting]\nattendees:\n{attendees}{private(.02)}---\n# Call with {who[0]} {n}\n\n{body}\n")

for n in range(10000 - 400 - 730 - 2000):
    body = "\n\n".join(sentence() for _ in range(rng.randint(1, 20)))
    write(f"Notes/{n % 20}/{rng.choice(WORDS).title()} {n}.md", f"---\n{private(.02)}status: active\n---\n# {rng.choice(WORDS).title()} {n}\n\n{body}\n\n[[{rng.choice(people)}]] #{rng.choice(WORDS)}\n")

print(f"{V}: 10,000 notes, 400 of them people")

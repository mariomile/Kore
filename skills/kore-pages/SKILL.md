---
name: kore-pages
description: Make a page in a Kore vault, a small live view of the user's notes (who to call, which projects went quiet, what is due) that opens in Kore on Mac and iPhone and follows the notes as they change. Use when the user asks for a page, a dashboard, a tracker or a view of their own over their notes, or wants one changed.
---

# Kore pages

A page is one HTML file that asks Kore for notes and draws them. It holds
instructions, never data: what it shows is read again each time a note
changes. It has no network and stores nothing.

Do four things, in order:

1. Look at the notes it will read: which type or folder, which properties
   they really have, how they are worded. Never guess a type or a property.
2. Decide the one question the page answers, and what the reader does next.
3. Write the file from the example below and hand it over. In Kore's chat,
   call `make_page` (or `read_page`, then `change_page`). Anywhere else,
   write it to `Pages/<Name>.html` in the vault.
4. Say in a sentence or two what the page shows now. Never paste its code.

## The mark

In the head, on one line, single quotes outside and JSON inside:

```html
<meta name="kore:page" content='{"name":"Quiet projects","icon":"pulse","author":"Claude","reads":{"types":["project"],"daily":true}}'>
```

- `name`: what the user calls it, a few words. It names the file too.
- `icon`: one of Kore's symbols, such as `pulse`, `users-two`, `clock`,
  `calendar`, `target`, `chart`, `wallet`, `book`, `checklist`.
- `author`: who made it: your name.
- `changes`: only for a page the user acts from: see Acting.
- `reads`: every note it asks about, and no more: `types`, `folders`, and
  `daily` for the daily notes. The user reads this list. A question about
  anything else is refused.

## Asking

Every question returns a promise and one shape of answer:

`{ items, total, next, missing, absent, reading }`

`items` holds up to `limit` (200, at most 500); `next` is the `after` of the
rest, when there is more. `missing`: properties no note has. `absent`: types
and folders of the mark that are not in the vault. `reading`: Kore is still
reading the vault, so there is more to come.

```js
kore.notes({ type: 'project', properties: ['status', 'client'], limit: 200, after: 0 })
// items: { id, title, properties: { status: 'Active' } }

kore.tasks({ type: 'project', done: false })
// items: { note, title, text, done, due: '2027-01-08' or none, at }

kore.mentions({ type: 'person', since: '2026-06-01', until: kore.today, days: 1, properties: [] })
// items: { note: { id, title, properties }, mentions: [{ day, note, title, daily, place, text, at }] }
```

- Ask with `type` or with `folder`, never both.
- A property is text, a number, true or false, or a list of texts; one the
  note does not have is not there at all.
- `mentions` finds the notes of a type where dated notes (daily notes,
  meetings: the ones the mark reads) name them: one a day, oldest first,
  with the sentence in `text`. `days` leaves out those named on fewer days.
  It is how "when did I last…" and "how often" are answered. A name of one
  word (`Orbit`) counts only where it is a link: when those matter, say on
  the page that it goes by links.
- `at` is a place in a note: `kore.open(note, at)` opens it there.

And the rest:

- `kore.open(id, at)`, only from a tap, click or key.
- `kore.onchange = draw`: notes changed, or the day did. Draw again.
- `kore.today`: `'2026-12-22'`.
- `kore.summary(text, rows)`: each time it draws, the page in a few words
  ("4 projects") and its first three rows, `{ title, detail, bars }`: a few
  words at the end of the row, or numbers over time, oldest first. The
  chat shows it on the page's card.

An error you do not catch is shown by Kore with the way to fix it. Do not
catch one to hide it.

## Acting

Only when the user asks to do something from the page. It can do two things
to the notes it reads: tick a task, and give a property another of its
values. The mark says which:

```json
"changes":{"tasks":true,"properties":["status"]}
```

The user is asked once whether it may. Until they say yes, `kore.acts` is
false: draw the same things as plain text. When it turns, Kore calls
`kore.onchange`.

```js
tick.hidden = !kore.acts
tick.setAttribute('aria-checked', task.done)
tick.onclick = async () => { if (await kore.tick(task.id, !task.done)) draw() }
status.onclick = async () => { if (await kore.choose(note.id, 'status')) draw() }
```

- `kore.tick(task.id)` ticks a task, `kore.tick(task.id, false)` opens it
  again. `kore.choose(note.id, property)` shows Kore's own menu of the
  values there, under what was tapped: never build one.
- Both answer `true` when the note changed. One change for each tap, click
  or key, first thing in its handler.
- Kore says what was done and offers Undo: add no message, no "are you
  sure" and no undo of your own.
- What was changed here comes back with `acted: true` until the page is
  opened again, a ticked task among the open ones too. Keep its row in its
  place whatever its new value is, drawn as settled: the task struck, the
  row fainter.
- A tick is a round button, a value a pill with a small chevron; both at
  least 44px to the finger. The last line of the page says "It changes a note
  only when you tap."

## Drawing

- Colours and type are Kore's: `var(--kore-surface)`, `--kore-text`,
  `--kore-text-secondary`, `--kore-text-muted`, `--kore-accent`,
  `--kore-accent-soft`, `--kore-hover`, `--kore-active`, `--kore-line`,
  `--kore-line-strong`; steps of space `--kore-space-1` to `-8` (4px each).
  Never a colour of your own: they follow light, dark and the user's accent.
  Text size and font are already set on the page: size the rest in `em`.
- One accent, on the one thing that matters. No borders between rows, no
  boxes in boxes, no emoji, no gradients, no shadows, no icons for show.
  Space and weight make the order. Sentence case.
- It opens on a phone (390 points wide) and beside a chat on a Mac: one
  column first, wider with `@container`. Whatever a finger taps is at least
  44px high.
- What a note says is text: `textContent`, never `innerHTML`.
- Draw as soon as the answer is there, never inside `requestAnimationFrame`
  or after a timer.
- Three states besides the full one: nothing to show (a sentence that says
  so, as good news when it is), still reading, and in the file itself a line
  for when it is opened outside Kore.
- Keep where the reader was: a redraw does not scroll, close or reorder
  what they are looking at without a reason.
- Never the name or the words of a note in the file. Not even as an example.

Kore tries the page before it keeps it: over the vault, and as if the vault
were empty. When it says what is wrong, fix that and send the page again.

## A whole page

```html
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="kore:page" content='{"name":"Quiet projects","icon":"pulse","author":"Claude","reads":{"types":["project","meeting"],"daily":true}}'>
<title>Quiet projects</title>
<style>
main{container-type:inline-size;max-width:760px;margin:0 auto}
h1{font-size:1.75em;line-height:1.2;letter-spacing:-.022em;font-weight:600;margin:0 0 .25em}
p{margin:0;color:var(--kore-text-secondary);font-size:.88em}
#status{margin-bottom:1.6em}
.by{margin-top:2em;color:var(--kore-text-muted);font-size:.77em}
.row{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:.3em .8em;width:100%;padding:.6em;margin:0 -.6em .4em;box-sizing:content-box;text-align:left;border-radius:.85em;cursor:pointer}
.row:active{background:var(--kore-active)}
strong{font-weight:600;overflow-wrap:anywhere}
.quiet{color:var(--kore-accent);font-weight:500;font-variant-numeric:tabular-nums}
.weeks{grid-column:1/3;display:flex;align-items:flex-end;gap:2px;height:1.6em}
.weeks i{flex:1;border-radius:1.5px;background:var(--kore-text-muted);opacity:.55}
.weeks i.none{height:3px;background:var(--kore-line-strong);opacity:1}
.weeks i.now{height:3px;background:var(--kore-accent);opacity:1}
.next{grid-column:1/3;font-size:.88em}
@container (min-width:34em){
.row{grid-template-columns:11em minmax(0,1fr) 5em}
.weeks{grid-area:1/2}.quiet{grid-area:1/3;text-align:right}.next{grid-area:2/2/3/4}
}
@container (max-width:12em){strong,.quiet{grid-column:1/3}}
@media (hover:hover){.row:hover strong{text-decoration:underline;text-underline-offset:3px;text-decoration-thickness:1px}}
</style>
</head>
<body>
<main>
<h1>Quiet projects</h1>
<p id="status">This page reads your notes. Open it in Kore to see it.</p>
<div id="rows"></div>
<p class="by" id="by" hidden>Made by Claude. It only reads your notes.</p>
</main>
<template id="row"><button class="row"><strong></strong><span class="quiet"></span><span class="weeks" aria-hidden="true"></span><p class="next"></p></button></template>
<script>
// A project is quiet when no dated note has named it for three weeks.
const WEEKS = 26, QUIET = 3
const $ = (selector, from = document) => from.querySelector(selector)
const number = (day) => Date.parse(day + 'T12:00:00Z') / 864e5
const dayBefore = (day, days) => new Date((number(day) - days) * 864e5).toISOString().slice(0, 10)
const words = (weeks) => (weeks < 10 ? `${weeks} weeks` : `${Math.round(weeks / 4.35)} months`)

async function all(ask, question) {
  const items = []
  let answer
  do {
    answer = await ask({ ...question, limit: 500, after: answer?.next ?? 0 })
    items.push(...answer.items)
  } while (answer.next)
  return { items, reading: answer.reading }
}

async function draw() {
  const today = kore.today
  const [named, tasks] = await Promise.all([
    all(kore.mentions, { type: 'project', since: dayBefore(today, WEEKS * 7), until: today }),
    all(kore.tasks, { type: 'project' }),
  ])
  const next = new Map(tasks.items.toReversed().map((task) => [task.note, task.text]))
  const quiet = named.items.map(({ note, mentions }) => {
    const bars = Array(WEEKS).fill(0)
    for (const { day } of mentions) bars[WEEKS - 1 - Math.min(WEEKS - 1, Math.floor((number(today) - number(day)) / 7))]++
    return { id: note.id, title: note.title, bars, weeks: Math.floor((number(today) - number(mentions.at(-1).day)) / 7) }
  }).filter((project) => project.weeks >= QUIET).sort((a, b) => a.weeks - b.weeks)

  $('#rows').replaceChildren(...quiet.map((project) => {
    const row = $('#row').content.cloneNode(true).firstElementChild, most = Math.max(...project.bars)
    $('strong', row).textContent = project.title
    $('.quiet', row).textContent = words(project.weeks)
    $('.next', row).textContent = next.has(project.id) ? 'Next: ' + next.get(project.id) : ''
    $('.weeks', row).append(...project.bars.map((count, week) => {
      const bar = document.createElement('i')
      if (count) bar.style.height = 25 + (75 * count) / most + '%'
      else bar.className = week >= WEEKS - project.weeks ? 'now' : 'none'
      return bar
    }))
    row.onclick = () => kore.open(project.id)
    return row
  }))
  const count = quiet.length === 1 ? 'One project' : `${quiet.length} projects`
  $('#status').textContent = named.reading ? 'Still reading your notes.' : quiet.length ? `${count} quiet for three weeks or more.` : 'You are up to date with every project.'
  $('#by').hidden = false
  kore.summary(quiet.length ? count : 'Up to date', quiet.slice(0, 3).map(({ title, bars }) => ({ title, bars })))
}

if (window.kore) {
  kore.onchange = draw
  draw()
}
</script>
</body>
</html>
```

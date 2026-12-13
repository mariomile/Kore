// Temporary probe: notes shaped like a real working vault (long, many headings, tables and code blocks).
const WORDS = 'product agent memory vault note daily plan review metric growth onboarding activation retention pricing customer interview signal decision context system prompt model output latency budget release branch merge deploy rollout checklist owner deadline scope risk assumption evidence experiment result'.split(' ')
const word = (i) => WORDS[(i * 7919 + 13) % WORDS.length]
const sentence = (seed, n) => Array.from({ length: n }, (_, i) => word(seed * 31 + i)).join(' ')
const paragraph = (seed) => `${sentence(seed, 38)} [[Note ${seed % 40}]] ${sentence(seed + 1, 30)} https://example.com/${seed} ${sentence(seed + 2, 24)}.`
const table = (seed, rows) => ['| Area | Owner | Status | Notes |', '| --- | --- | --- | --- |', ...Array.from({ length: rows }, (_, r) => `| ${sentence(seed + r, 2)} | ${word(seed + r)} | ${r % 3 === 0 ? 'done' : 'open'} | ${sentence(seed + r * 3, 9)} |`)].join('\n')
const code = (seed) => ['```ts', ...Array.from({ length: 12 }, (_, l) => `const ${word(seed + l)}${l} = ${word(seed + l + 3)}(${l}, '${sentence(seed + l, 3)}')`), '```'].join('\n')

/** A note of about `sections` sections: heading, prose, sometimes a table, a code block, a task list. */
export function workNote(title, sections) {
  const out = [`# ${title}`, '']
  for (let s = 0; s < sections; s++) {
    out.push(`${s % 5 === 0 ? '##' : '###'} ${sentence(s, 5)}`, '', paragraph(s * 3), '', paragraph(s * 3 + 1), '')
    if (s % 2 === 0) out.push(table(s, 8), '')
    if (s % 4 === 1) out.push(code(s), '')
    if (s % 6 === 2) out.push(...Array.from({ length: 5 }, (_, t) => `- [${t % 2 ? 'x' : ' '}] ${sentence(s + t, 8)}`), '')
    if (s % 3 === 0) out.push(...Array.from({ length: 6 }, (_, b) => `- ${sentence(s * 5 + b, 12)}`), '')
  }
  return out.join('\n')
}

/** Plain prose only, the same length class: tells apart "long" from "tables and code". */
export function proseNote(title, paragraphs) {
  const out = [`# ${title}`, '']
  for (let p = 0; p < paragraphs; p++) {
    if (p % 8 === 0) out.push(`## ${sentence(p, 5)}`, '')
    out.push(paragraph(p), '')
  }
  return out.join('\n')
}

export const SYNTH = [
  { path: 'Active/Probe work note 120k.md', text: workNote('Probe work note 120k', 50) },
  { path: 'Active/Probe work note 30k.md', text: workNote('Probe work note 30k', 13) },
  { path: 'Active/Probe prose note 120k.md', text: proseNote('Probe prose note 120k', 160) },
]

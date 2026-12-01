/**
 * The cyber-brain brief (SPEC 4.9) and fact lines, pure and safe for both
 * `@kore/core` and the Kore Cloud Worker. Mirrors `buildBrief`, `parseEpisode`
 * and the `facts` matching of `cyber-brain/scripts/core.mjs` (v0.4) line for
 * line: `brief.test.ts` runs the kit's shared vectors, so the Worker gives an
 * agent the exact brief `brain.mjs brief` gives on the Mac.
 */
import { parseFrontmatter, splitFrontmatter } from '../markdown/frontmatter'
import { collapseOneLine } from './format'

/** Tokens a text costs, estimated at four characters per token (SPEC 4.9). */
export function estimateBriefTokens(text: string): number {
  return Math.ceil(text.length / 4)
}

export const BRIEF_DEFAULT_TOKENS = 2000
const BRIEF_SUMMARY_MAX = 600

/** How many recent episodes a brief reads: the last one in full, the rest as one line. */
export const BRIEF_EPISODES = 6

/** Fact keys in their required order. */
const FACT_KEYS = ['source', 'since', 'until', 'was', 'confidence'] as const
const FACT_RE = /^(\s*[-*]\s+)(.*?)\s*\[(source:[^\]]*)\]\s*$/
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/

/** One fact line true on a date, as `facts` returns it. */
export interface BriefFact {
  readonly file: string
  readonly line: number
  readonly fact: string
  readonly since: string | null
}

export interface BriefInput {
  readonly today: string
  readonly agent?: string | undefined
  readonly topic?: string | undefined
  readonly budget?: number | undefined
  readonly system?: string | undefined
  readonly episodesPath?: string | undefined
  /** `identity/NOW.md` source. */
  readonly now?: string | undefined
  /** `identity/USER.md` source. */
  readonly user?: string | undefined
  /** `memory/loops.md` source. */
  readonly loops?: string | undefined
  readonly episodes?: readonly { readonly path: string; readonly text: string }[] | undefined
  readonly facts?: readonly BriefFact[] | undefined
}

export interface BriefSection {
  readonly name: string
  readonly shown: number
  readonly dropped: number
}

export interface Brief {
  readonly text: string
  readonly tokens: number
  readonly budget: number
  readonly sections: readonly BriefSection[]
}

interface ParsedFact {
  readonly text: string
  readonly meta: Readonly<Record<string, string>>
}

/** A well-formed bracketed fact line, or null (malformed lines are skipped like the kit). */
function parseFactLine(line: string): ParsedFact | null {
  const match = FACT_RE.exec(line)
  if (match === null) return null
  const meta: Record<string, string> = {}
  const order: number[] = []
  for (const part of match[3]!.split(/;\s*/)) {
    const pair = /^([a-z_]+):\s*(.*)$/.exec(part.trim())
    if (pair === null) return null
    const index = FACT_KEYS.indexOf(pair[1] as (typeof FACT_KEYS)[number])
    if (index < 0 || (order.length > 0 && index < order.at(-1)!)) return null
    meta[pair[1]!] = pair[2]!.trim()
    order.push(index)
  }
  for (const key of ['since', 'until']) {
    if (meta[key] && !DATE_RE.test(meta[key])) return null
  }
  return { text: match[2]!, meta }
}

function trueOn(fact: ParsedFact, date: string): boolean {
  const { since, until } = fact.meta
  if (since && since > date) return false
  if (until && until <= date) return false
  return true
}

/** The fact lines of one note true on `at` whose path plus line contain every query word. */
export function factsInNote(path: string, source: string, query: string, at: string): BriefFact[] {
  const terms = query.toLowerCase().split(/\s+/).filter(Boolean)
  const out: BriefFact[] = []
  for (const [index, line] of source.split(/\r?\n/).entries()) {
    if (!line.includes('[source:')) continue
    const fact = parseFactLine(line)
    if (fact === null) continue
    const hay = `${path} ${line}`.toLowerCase()
    if (!terms.every((term) => hay.includes(term)) || !trueOn(fact, at)) continue
    out.push({ file: path, line: index + 1, fact: fact.text, since: fact.meta['since'] ?? null })
  }
  return out
}

interface BriefEpisode {
  readonly path: string
  readonly data: Readonly<Record<string, unknown>>
  readonly title: string
  readonly summary: string
  readonly next: readonly string[]
}

function text(value: unknown): string {
  return typeof value === 'string' || typeof value === 'number' ? String(value) : ''
}

function parseEpisode(path: string, source: string): BriefEpisode {
  const split = splitFrontmatter(source)
  const data = parseFrontmatter(split.raw).data as Record<string, unknown>
  const lines = split.body.split(/\r?\n/)
  const h1 = lines.findIndex((line) => line.startsWith('# '))
  const title = h1 >= 0 ? lines[h1]!.slice(2).trim() : collapseOneLine(text(data['description']))
  const rest = lines.slice(h1 + 1)
  const firstSection = rest.findIndex((line) => line.startsWith('## '))
  const summary = collapseOneLine(
    rest.slice(0, firstSection < 0 ? rest.length : firstSection).join(' '),
  )
  const next: string[] = []
  const at = rest.findIndex((line) => line.trim() === '## Next')
  if (at >= 0) {
    for (const line of rest.slice(at + 1)) {
      if (line.startsWith('## ')) break
      const item = /^\s*[-*]\s+(.*)$/.exec(line)
      if (item !== null && item[1]!.trim()) next.push(collapseOneLine(item[1]!))
    }
  }
  return { path, data, title, summary, next }
}

function body(source: string | undefined): string {
  return source === undefined ? '' : splitFrontmatter(source).body.trim()
}

function clip(value: string, max: number): string {
  return value.length > max ? `${value.slice(0, max - 1).trimEnd()}…` : value
}

function loopFields(part: string): { id: string; fields: Record<string, string> } {
  const lines = part.split(/\r?\n/)
  const fields: Record<string, string> = {}
  for (const line of lines.slice(1)) {
    const pair = /^- ([a-z-]+):\s*(.*)$/.exec(line)
    if (pair !== null) fields[pair[1]!] = pair[2]!.trim()
  }
  return { id: lines[0]!.trim(), fields }
}

/**
 * The start-of-session pack for any agent: the last session and what it left
 * to do, NOW, open loops, facts on the topic, earlier sessions and USER,
 * inside a token budget. Same inputs, same text, as the kit's `buildBrief`.
 */
export function buildBrief(input: BriefInput): Brief {
  const today = input.today
  const budget = Number(input.budget) > 0 ? Math.floor(Number(input.budget)) : BRIEF_DEFAULT_TOKENS
  const topic = collapseOneLine(input.topic ?? '')
  const terms = topic.toLowerCase().split(/\s+/).filter(Boolean)
  const agent = collapseOneLine(input.agent ?? '')
  const system = collapseOneLine(input.system ?? 'System')

  const episodes = (input.episodes ?? [])
    .map((episode) => parseEpisode(episode.path, episode.text))
    .filter((episode) => episode.data['type'] === 'episode' && episode.data['private'] !== true)
    .sort((left, right) =>
      text(right.data['ended'] || right.data['date']).localeCompare(
        text(left.data['ended'] || left.data['date']),
      ),
    )

  const sections: BriefSection[] = []
  const head = `# Brief ${today}${agent ? ` for ${agent}` : ''}${topic ? `: ${topic}` : ''}`
  let used = estimateBriefTokens(head)
  const out = [head]

  const add = (name: string, items: readonly string[], more?: string): void => {
    const shown: string[] = []
    let dropped = 0
    const heading = `\n## ${name}`
    for (const item of items) {
      const cost =
        estimateBriefTokens(`\n${item}`) + (shown.length > 0 ? 0 : estimateBriefTokens(heading))
      const reserve = more ? estimateBriefTokens(`\n- (999 more: ${more})`) : 0
      if (dropped || used + cost + reserve > budget) {
        dropped++
        continue
      }
      shown.push(item)
      used += cost
    }
    if (shown.length > 0) {
      out.push(heading, ...shown)
      if (dropped && more) {
        const tail = `- (${dropped} more: ${more})`
        out.push(tail)
        used += estimateBriefTokens(`\n${tail}`)
      }
    } else if (dropped && more) {
      const tail = `- (${dropped} not shown: ${more})`
      const cost = estimateBriefTokens(`${heading}\n${tail}`)
      if (used + cost <= budget) {
        out.push(heading, tail)
        used += cost
      }
    }
    sections.push({ name, shown: shown.length, dropped })
  }

  const last = episodes[0]
  if (last !== undefined) {
    const by = last.data['agent'] ? text(last.data['agent']) : 'an agent'
    const when = text(last.data['ended'] || last.data['date'])
      .replace('T', ' ')
      .replace(/:\d{2}Z$/, 'Z')
    const name = last.path.replace(/^.*\//, '').replace(/\.md$/, '')
    const lines = [`**${last.title}**: ${by}, ${when} ([[${name}]])`]
    if (last.summary) lines.push(clip(last.summary, BRIEF_SUMMARY_MAX))
    for (const item of last.next) lines.push(`- next: ${item}`)
    add('Last session', [lines.join('\n')])
  }

  const now = body(input.now)
  if (now) add('Now', [now.replace(/^# .*\n+/, '').trim()], `${system}/identity/NOW.md`)

  const loops = (input.loops ?? '')
    .split(/^## (?=loop-)/m)
    .slice(1)
    .map(loopFields)
    .filter((loop) => (loop.fields['status'] || 'open') !== 'closed')
    .map((loop) => {
      const hay =
        `${loop.id} ${loop.fields['title'] || ''} ${loop.fields['state'] || ''}`.toLowerCase()
      return { loop, onTopic: terms.length > 0 && terms.every((term) => hay.includes(term)) }
    })
    .sort(
      (left, right) =>
        Number(right.onTopic) - Number(left.onTopic) ||
        (left.loop.fields['resurface'] || '9999').localeCompare(
          right.loop.fields['resurface'] || '9999',
        ) ||
        left.loop.id.localeCompare(right.loop.id),
    )
    .map(({ loop }) => {
      const { status, owner, resurface, title, state } = loop.fields
      const tags = [
        status === 'waiting-user' ? 'waiting for the user' : null,
        owner ? `owner ${owner}` : null,
        resurface ? `${resurface <= today ? 'due' : 'resurface'} ${resurface}` : null,
      ].filter(Boolean)
      return `- ${loop.id}: ${title || loop.id}${state ? `: ${state}` : ''}${tags.length > 0 ? ` (${tags.join(', ')})` : ''}`
    })
  if (loops.length > 0) add('Open loops', loops, `${system}/memory/loops.md`)

  if (topic) {
    const facts = [...(input.facts ?? [])]
      .sort(
        (left, right) =>
          (right.since ?? '').localeCompare(left.since ?? '') ||
          left.file.localeCompare(right.file),
      )
      .map(
        (fact) =>
          `- ${collapseOneLine(fact.fact)} (${fact.file.replace(/\.md$/, '')}${fact.since ? `, since ${fact.since}` : ''})`,
      )
    if (facts.length > 0) add(`Facts on ${topic}`, facts, `facts "${topic}"`)
  }

  const earlier = episodes
    .slice(1)
    .map(
      (episode) =>
        `- ${text(episode.data['date'])} ${text(episode.data['agent']) || 'agent'}: ${episode.title}${episode.next.length > 0 ? ` (${episode.next.length} next)` : ''}`,
    )
  if (earlier.length > 0) {
    const where = input.episodesPath
      ? `${collapseOneLine(input.episodesPath)}/`
      : `${system}/memory/episodes/`
    add('Earlier sessions', earlier, where)
  }

  const user = body(input.user)
    .replace(/^# .*\n+/, '')
    .trim()
  if (user) add('User', [user], `${system}/identity/USER.md`)

  const result = `${out.join('\n')}\n`
  return { text: result, tokens: estimateBriefTokens(result), budget, sections }
}

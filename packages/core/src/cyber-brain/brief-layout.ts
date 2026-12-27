/**
 * How a brief fits its budget (SPEC 4.9): whole items, a share for each
 * section, and a count of what is left out. Mirrors `cyber-brain/scripts/core.mjs`.
 */
import { clipText } from './format'

/** Tokens a text costs, estimated at four characters per token. */
export function estimateBriefTokens(text: string): number {
  return Math.ceil(text.length / 4)
}

/** A section before it is cut to the budget. */
export interface DraftSection {
  readonly name: string
  /** The part of the budget it is sure of; what all of them leave goes to those cut short. */
  readonly share: number
  /** One item each, the most useful first. */
  readonly items: readonly string[]
  /** How many more there are that `items` leaves out. */
  readonly others?: number
  /** What to say of `left` items not shown: how many, and where they are. */
  readonly more: (left: number) => string
}

/** What a brief shows of a section, and how much it leaves out. */
export interface BriefSection {
  readonly name: string
  readonly shown: number
  readonly dropped: number
}

export interface FittedText {
  readonly text: string
  readonly sections: readonly BriefSection[]
}

interface FittedSection {
  readonly lines: readonly string[]
  readonly cost: number
  readonly shown: number
  readonly dropped: number
}

/** Stands for any count when room is kept for the line that tells it. */
const ANY_COUNT = 9999

/** The fewest tokens worth a part of an item too long to go in whole. */
const MIN_PART = 40

function lineCost(line: string): number {
  return estimateBriefTokens(`\n${line}`)
}

/**
 * As much of a section as `room` tokens hold: whole items in their order, or
 * the start of the first when not even that fits, then a line on what is left
 * out. Nothing when its heading and that line don't fit.
 */
function fitSection({ name, items, others = 0, more }: DraftSection, room: number): FittedSection {
  const total = items.length + others
  const heading = `\n## ${name}`
  const lines = [heading]
  const tailCost = lineCost(more(ANY_COUNT))
  let cost = estimateBriefTokens(heading) + 1
  let shown = 0
  for (const item of items) {
    const reserve = shown + 1 < total ? tailCost : 0
    if (cost + lineCost(item) + reserve > room) {
      break
    }
    lines.push(item)
    cost += lineCost(item)
    shown += 1
  }
  const [first] = items
  const left = room - cost - tailCost - 1
  if (shown === 0 && first !== undefined && left >= MIN_PART) {
    const part = clipText(first, left * 4)
    lines.push(part)
    cost += lineCost(part)
  }
  const dropped = total - shown
  if (dropped > 0) {
    lines.push(more(dropped))
    cost += lineCost(more(dropped))
  }
  return cost > room
    ? { lines: [], cost: 0, shown: 0, dropped: total }
    : { lines, cost, shown, dropped }
}

/**
 * `head` and then `sections` in their order, within `budget`: each has its
 * share, or at least room to say that it is there, and what all of them leave
 * goes to those cut short.
 */
export function fitSections(
  head: string,
  sections: readonly DraftSection[],
  budget: number,
): FittedText {
  let used = estimateBriefTokens(head) + 1
  const sure = sections.map((section) => {
    const least = fitSection({ ...section, items: [], others: 1 }, Infinity).cost
    const room = Math.max(Math.floor(budget * section.share), least)
    const fitted = fitSection(section, Math.min(room, budget - used))
    used += fitted.cost
    return { section, fitted }
  })
  const final = sure.map(({ section, fitted }) => {
    if (fitted.dropped === 0) {
      return { name: section.name, ...fitted }
    }
    const again = fitSection(section, budget - used + fitted.cost)
    used += again.cost - fitted.cost
    return { name: section.name, ...again }
  })
  return {
    text: `${[head, ...final.flatMap(({ lines }) => lines)].join('\n')}\n`,
    sections: final.map(({ name, shown, dropped }) => ({ name, shown, dropped })),
  }
}

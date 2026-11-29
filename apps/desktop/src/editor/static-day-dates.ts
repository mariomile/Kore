import {
  docToMarkdown,
  getMarkBuilders,
  inlineTextToMarkChunks,
  markdownToDoc,
} from '@meowdown/core'
import type { Mark, Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Transform } from '@prosekit/pm/transform'
import { bareDateRanges, PLAIN_MARKS } from './date-chip-plugin'

/**
 * A static day's plain dates written as date links, so the read-only view
 * draws them as the chip the editor draws for a plain date
 * (`date-chip-plugin`). Both chips are the same pill in the same place: the
 * plain date's source and the link's source hide behind it the same way.
 *
 * The dates picked are the editor's: free-standing, in a run of text that
 * carries no mark beyond emphasis (meowdown's own unit mark on emphasized
 * text means an emphasized date stays text in the editor, and so here). A
 * date in a link, code, or a tag stays text in both views. Null when the
 * static view cannot draw a date exactly as the editor does: one in a run
 * with only emphasis marks (a link chip inside the emphasis would be styled
 * by it, the editor's chip is not), or one whose link brackets would merge
 * with brackets around it.
 */
export function withDateLinks(body: string): string | null {
  if (!/\d{4}-\d{2}-\d{2}/.test(body)) {
    return body
  }
  const doc = markdownToDoc(body)
  const spans = dateSpans(doc)
  if (spans === null) {
    return null
  }
  if (spans.length === 0) {
    return body
  }
  const transform = new Transform(doc)
  for (const [from, to] of spans.toReversed()) {
    transform.insert(to, doc.type.schema.text(']]'))
    transform.insert(from, doc.type.schema.text('[['))
  }
  return docToMarkdown(transform.doc)
}

/** Where each date the editor chips sits in `doc`, or null for one the static view can't match. */
function dateSpans(doc: ProseMirrorNode): Array<readonly [number, number]> | null {
  const marks = getMarkBuilders()
  const spans: Array<readonly [number, number]> = []
  let drawable = true
  doc.descendants((block, pos) => {
    if (!drawable || !block.isTextblock) {
      return drawable
    }
    if (block.type.spec.code === true) {
      return false
    }
    const text = block.textContent
    for (const run of markRuns(inlineTextToMarkChunks(marks, text))) {
      if (!run.marks.every((mark) => PLAIN_MARKS.has(mark.type.name))) {
        continue
      }
      for (const range of bareDateRanges(text.slice(run.from, run.to))) {
        const start = run.from + range.start
        const end = run.from + range.end
        const before = text[start - 1]
        const after = text[end]
        if (run.marks.length > 0 || before === '[' || before === '!' || after === ']') {
          drawable = false
          return false
        }
        spans.push([pos + 1 + start, pos + 1 + end])
      }
    }
    return false
  })
  return drawable ? spans : null
}

interface MarkRun {
  from: number
  to: number
  marks: readonly Mark[]
}

/**
 * The chunks joined where their marks agree: the text nodes the editor holds,
 * since ProseMirror merges neighbours with the same marks.
 */
function markRuns(chunks: ReadonlyArray<readonly [number, number, readonly Mark[]]>): MarkRun[] {
  const runs: MarkRun[] = []
  for (const [from, to, marks] of chunks) {
    const last = runs.at(-1)
    if (last !== undefined && last.to === from && sameMarks(last.marks, marks)) {
      last.to = to
    } else {
      runs.push({ from, to, marks })
    }
  }
  return runs
}

function sameMarks(left: readonly Mark[], right: readonly Mark[]): boolean {
  return left.length === right.length && left.every((mark, index) => mark.eq(right[index]!))
}

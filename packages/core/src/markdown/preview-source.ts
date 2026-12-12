/**
 * How far past the budget a block may run before it is cut mid-block: a
 * paragraph a little over the line still ends where its author ended it.
 */
const BLOCK_OVERRUN = 200

/**
 * The head of a note body a read-only preview can actually show: everything
 * up to the first blank line past `budget` characters, or, when the block
 * there runs on past {@link BLOCK_OVERRUN}, up to the last block or line that
 * ended before it, so a cut never splits a link or a word. A preview clamped to a card, a hover card or
 * one scrolling pane gains nothing from parsing and drawing the rest of a
 * long note: rendering a 280k-character body costs hundreds of milliseconds
 * of parse, DOM and layout for text nobody sees. A code fence left open by
 * the cut is closed, so the tail renders as the code it was, not as a fence
 * swallowing nothing.
 */
export function clipToPreviewSource(body: string, budget: number): string {
  if (body.length <= budget + BLOCK_OVERRUN) {
    return body
  }
  const reach = body.slice(0, budget + BLOCK_OVERRUN)
  // The first end that exists wins: a block past the budget, the last block
  // before it, the last line, the last word, and only then a hard cut.
  const cut = [
    reach.indexOf('\n\n', budget),
    reach.lastIndexOf('\n\n'),
    reach.lastIndexOf('\n'),
    reach.lastIndexOf(' '),
  ].find((index) => index > 0)
  const head = body.slice(0, cut ?? reach.length)
  const fences = head.match(/^ {0,3}(?:```|~~~)/gm)?.length ?? 0
  return fences % 2 === 1 ? `${head}\n\`\`\`` : head
}

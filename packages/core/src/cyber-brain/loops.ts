/** The loops of a memory (SPEC 4.4): work or promises with a state, in `memory/loops.md`. */

/** One loop of `<system>/memory/loops.md` (`## loop-…` plus `- key: value`). */
export interface MemoryLoop {
  readonly id: string
  readonly title: string
  readonly status: string
  readonly opened: string | null
  readonly resurface: string | null
  readonly owner: string | null
  readonly state: string | null
}

/** Whether a loop still waits for someone. */
export function isOpenLoop({ status }: MemoryLoop): boolean {
  return !/^closed\b/i.test(status)
}

/** Parse loops like the kit's `parseLoops` (the kit stays the writer). */
export function parseMemoryLoops(text: string): MemoryLoop[] {
  return text
    .split(/^## (?=loop-)/m)
    .slice(1)
    .map((part) => {
      const [heading = '', ...lines] = part.split(/\r?\n/)
      const id = heading.trim()
      const fields = new Map(
        lines.flatMap((line) => {
          const [, key, value] = /^- ([a-z-]+):\s*(.*)$/.exec(line) ?? []
          return key === undefined || value === undefined ? [] : [[key, value.trim()] as const]
        }),
      )
      return {
        id,
        title: fields.get('title') || id,
        status: fields.get('status') || 'open',
        opened: fields.get('opened') ?? null,
        resurface: fields.get('resurface') ?? null,
        owner: fields.get('owner') ?? null,
        state: fields.get('state') ?? null,
      }
    })
}

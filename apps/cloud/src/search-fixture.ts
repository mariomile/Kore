import type { SearchRequest } from './note-finder'
import { searchNotes } from './note-search'
import type { NoteStore } from './store'

/*
 * For tests: an invented vault where one subject is told by what the owner
 * knows of it, by raw sources, by transcripts and by passing words in dailies,
 * and what an agent should find in it.
 */

interface Subject {
  readonly name: string
  /** What the owner's own note says. */
  readonly known: string
  /** The words of it others use in passing. */
  readonly words: string
}

const SUBJECTS: readonly Subject[] = [
  {
    name: 'Customer discovery',
    known:
      'Talk to ten customers before you build. An early startup learns more from interviews about past behaviour than from opinions.',
    words: 'customer interviews and discovery calls',
  },
  {
    name: 'Product market fit',
    known: 'Retention that flattens is the sign of fit. Ask who would be very disappointed.',
    words: 'the market and whether our product is a fit',
  },
  {
    name: 'Growth channels',
    known: 'Test one acquisition channel at a time and keep the cost per customer in sight.',
    words: 'a channel that brings growth',
  },
  {
    name: 'Fundraising',
    known: 'A round takes three months. Investors look at the team, the market and the slope.',
    words: 'raising a round from investors',
  },
  {
    name: 'Launch checklist',
    known: 'Before a launch: the page, the video, the emails to early users, the support shift.',
    words: 'the launch of the new script',
  },
  {
    name: 'Pricing',
    known: 'Charge for the value, not the cost. Three plans, the middle one is the one to sell.',
    words: 'the price of the tickets',
  },
  {
    name: 'Onboarding utenti',
    known: 'La prima sessione deve portare al valore in cinque minuti. Togli ogni passo inutile.',
    words: 'un nuovo utente e la sua attività',
  },
  {
    name: 'Agenti vocali',
    known: 'Un agente vocale risponde in meno di un secondo e passa la chiamata a una persona.',
    words: 'la voce e gli agenti',
  },
]

/** What an agent asks, and the notes that answer: the owner's own first. */
export const QUESTIONS: readonly { readonly query: string; readonly subject: string }[] = [
  { query: 'customer discovery', subject: 'Customer discovery' },
  { query: 'customer discovery early stage startup', subject: 'Customer discovery' },
  { query: 'product market fit', subject: 'Product market fit' },
  { query: 'growth channel', subject: 'Growth channels' },
  { query: 'acquisition channel cost', subject: 'Growth channels' },
  { query: 'fundraising', subject: 'Fundraising' },
  { query: 'investor round', subject: 'Fundraising' },
  { query: 'launch', subject: 'Launch checklist' },
  { query: 'pricing plans', subject: 'Pricing' },
  { query: 'onboarding degli utenti', subject: 'Onboarding utenti' },
  { query: 'agenti vocali', subject: 'Agenti vocali' },
  { query: 'AGENTE VOCALE', subject: 'Agenti vocali' },
]

/** Where the owner's note on `subject` is. */
export function knownNote(subject: string): string {
  return `Knowledge/${subject}.md`
}

/** Where the notes that bear on `subject` are, the source and the talk about it included. */
export function notesOn(subject: string): string[] {
  return [knownNote(subject), `Input/${subject} (book).md`, `Meetings/On ${subject}.md`]
}

const FILLER = 'We spoke of the week, the plan and who does what next. '

/** Writes the vault into `store`. */
export async function writeSearchVault(store: NoteStore): Promise<void> {
  const notes = SUBJECTS.flatMap(({ name, known, words }, index) => {
    const date = `2026-11-${String(index + 10)}`
    return [
      [
        knownNote(name),
        `---\ntags: [Concept, domain/product]\nstatus: ${index % 2 === 0 ? 'solid' : 'draft'}\nreviewed: ${date}\n---\n# ${name}\n\n${known}\n`,
      ],
      [
        `Input/${name} (book).md`,
        `---\ntags: [Source]\nabout: "[[${name}]]"\n---\n# ${name} (book)\n\n## Highlights\n\n${`- ${known} And more on ${words}.\n`.repeat(6)}`,
      ],
      [
        `Meetings/On ${name}.md`,
        `---\ntags: [Meeting]\n---\n# On ${name}\n\n${FILLER.repeat(80)}\n\n## ${name} so far\n\n${known} Then we went on.\n`,
      ],
      [`daily/${date}.md`, `# ${date}\n\nMorning run. A word on ${words}. #Concept\n`],
      [`Input/Course ${index}.md`, `# Course ${index}\n\n${FILLER.repeat(20)}Lesson: ${words}.\n`],
      [`Scripts/README ${index}.md`, `# Script ${index}\n\nRun it by hand. It logs ${words}.\n`],
    ] as const
  })
  await store.writeMany(
    [
      ...notes,
      ['tags/concept.md', '---\nkore: tag\n---\n# Concept\n\nA thing I know.\n'] as const,
      ['tags/meeting.md', '---\nkore: tag\n---\n# Meeting\n'] as const,
      [
        'System/runs/2026-11.md',
        `# Runs\n\n${SUBJECTS.map(({ name }) => `- wrote ${name}\n`).join('')}`,
      ] as const,
      ['System/memory/inbox/ada/2026-11-10.md', '- fact: fundraising starts in May\n'] as const,
    ].map(([path, source]) => ({ path, source, baseVersion: 0 })),
  )
}

/** `query` as a search without filters. */
export function plainSearch(query: string): SearchRequest {
  return {
    query,
    in: [],
    notIn: [],
    types: [],
    tags: [],
    properties: [],
    daily: 'any',
    updated: { from: null, to: null },
  }
}

/** The paths `query` finds in `store`, best first. */
export async function pathsFound(store: NoteStore, query: string, limit = 10): Promise<string[]> {
  const { results } = await searchNotes(store, new Map(), plainSearch(query), limit, null)
  return results.map(({ path }) => path)
}

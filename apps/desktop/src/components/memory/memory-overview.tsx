import { createContext, use, type ReactElement, type ReactNode } from 'react'
import type { MemoryOverview } from '@kore/core'
import { Note } from '@/components/icons'
import { Badge } from '@/components/ui/badge'
import { cn } from '@/lib/utils'

/**
 * The Memory overview (Plan 35, slice 3), on Mac and iPhone alike: NOW,
 * what is in transit, the open loops, the decisions, the exclusions and the
 * recent run records of every agent that wrote memory. Every row opens the
 * file it came from, so a wrong memory is fixed where it lives.
 */
export function MemoryOverviewSections({
  data,
  open,
  phone = false,
}: SectionProps & { phone?: boolean }): ReactElement {
  return (
    <PhoneContext value={phone}>
      <NowSection data={data} open={open} />
      {data.transit.length > 0 ? <TransitSection data={data} open={open} /> : null}
      <LoopsSection data={data} open={open} />
      <DecisionsSection data={data} open={open} />
      {data.exclusions.length > 0 ? <ExclusionsSection data={data} open={open} /> : null}
      <RunsSection data={data} open={open} />
    </PhoneContext>
  )
}

export type MemoryView = 'episodes' | 'overview'

/** Memory opens on Episodes once there is one, else on the Overview. */
export function defaultMemoryView(episodes: number): MemoryView {
  return episodes > 0 ? 'episodes' : 'overview'
}

/**
 * Episodes / Overview, the same segmented pill as the Tasks views; on the
 * phone it grows to a 44pt touch target.
 */
export function MemoryViewTabs({
  view,
  episodes,
  onSelect,
  phone = false,
}: {
  view: MemoryView
  episodes: number
  onSelect: (view: MemoryView) => void
  phone?: boolean
}): ReactElement {
  return (
    <div
      role="tablist"
      aria-label="Memory views"
      className={cn(
        'flex flex-none items-center gap-0.5 rounded-full bg-surface-hover p-0.5',
        phone && 'p-1',
      )}
    >
      {(['episodes', 'overview'] as const).map((entry) => {
        const selected = entry === view
        return (
          <button
            key={entry}
            type="button"
            role="tab"
            aria-selected={selected}
            onClick={() => onSelect(entry)}
            className={cn(
              'flex flex-none items-baseline gap-1.5 rounded-full font-medium transition-colors duration-100',
              phone
                ? 'h-9 flex-1 justify-center px-4 text-[15px] leading-9'
                : 'h-6 px-2.5 text-[13px] leading-6',
              selected
                ? 'bg-surface text-text shadow-sm'
                : 'text-text-muted hover:text-text-secondary',
            )}
          >
            {entry === 'episodes' ? 'Episodes' : 'Overview'}
            {entry === 'episodes' ? (
              <span className="text-xs font-normal tabular-nums text-text-muted">{episodes}</span>
            ) : null}
          </button>
        )
      })}
    </div>
  )
}

interface SectionProps {
  data: MemoryOverview
  open: (path: string) => void
}

/** Whether the sections draw for the phone: bigger type and 44pt rows. */
const PhoneContext = createContext(false)

/** Body and meta type: the Mac's compact sizes, iOS's 15/13 on the phone. */
const MAC_TYPE = { body: 'text-sm', meta: 'text-xs', inset: 'px-2.5' }
const PHONE_TYPE = { body: 'text-[15px]', meta: 'text-[13px]', inset: 'px-3' }

function useType(): typeof MAC_TYPE {
  return use(PhoneContext) ? PHONE_TYPE : MAC_TYPE
}

export function Section({ label, children }: { label: string; children: ReactNode }): ReactElement {
  const phone = use(PhoneContext)
  return (
    <section aria-label={label} className={phone ? 'mt-7' : 'mt-10'}>
      <h2
        className={cn(
          'font-medium tracking-wide text-text-muted',
          phone ? 'px-3 text-[13px]' : 'text-2xs',
        )}
      >
        {label}
      </h2>
      {children}
    </section>
  )
}

function Row({ onClick, children }: { onClick: () => void; children: ReactNode }): ReactElement {
  const phone = use(PhoneContext)
  return (
    <button
      type="button"
      onClick={onClick}
      className={cn(
        'flex w-full items-start gap-3 text-left transition-colors duration-100',
        phone
          ? 'min-h-11 rounded-xl px-3 py-2.5 active:bg-surface-hover'
          : 'rounded-md px-2.5 py-1.5 hover:bg-surface-hover',
      )}
    >
      {children}
    </button>
  )
}

function Empty({ children }: { children: ReactNode }): ReactElement {
  const type = useType()
  return <p className={`mt-2 ${type.inset} ${type.body} text-text-muted`}>{children}</p>
}

function NowSection({ data, open }: SectionProps): ReactElement {
  const type = useType()
  return (
    <Section label="Now">
      {data.now === null ? (
        <Empty>NOW.md is empty.</Empty>
      ) : (
        <Row onClick={() => open(data.now!.path)}>
          <span className={`line-clamp-6 whitespace-pre-wrap ${type.body} text-text`}>
            {data.now.body}
          </span>
        </Row>
      )}
    </Section>
  )
}

function TransitSection({ data, open }: SectionProps): ReactElement {
  const type = useType()
  return (
    <Section label={`In transit (${data.transit.length})`}>
      <ul className="mt-2 flex flex-col">
        {data.transit.slice(0, 20).map((entry, index) => (
          <li key={`${entry.path}-${index}`}>
            <Row onClick={() => open(entry.path)}>
              <Badge variant="secondary" className="mt-0.5 shrink-0">
                {entry.kind}
              </Badge>
              <span className="min-w-0 flex-1">
                <span className={`block truncate ${type.body} text-text`}>{entry.text}</span>
                <span className={`block truncate ${type.meta} text-text-muted`}>
                  {entry.agent}
                  {entry.target !== '?' ? ` → ${entry.target}` : ''}
                </span>
              </span>
              <span className={`shrink-0 ${type.meta} tabular-nums text-text-muted`}>
                {entry.since ?? ''}
              </span>
            </Row>
          </li>
        ))}
      </ul>
    </Section>
  )
}

function ExclusionsSection({ data, open }: SectionProps): ReactElement {
  const type = useType()
  return (
    <Section label={`Exclusions (${data.exclusions.length})`}>
      <ul className="mt-2 flex flex-col">
        {data.exclusions.map((exclusion) => (
          <li key={exclusion.topic}>
            <Row onClick={() => open(data.exclusionsPath)}>
              <span className="min-w-0 flex-1">
                <span className={`block truncate ${type.body} text-text`}>{exclusion.topic}</span>
                {exclusion.reason !== null ? (
                  <span className={`block truncate ${type.meta} text-text-muted`}>
                    {exclusion.reason}
                  </span>
                ) : null}
              </span>
              <span className={`shrink-0 ${type.meta} tabular-nums text-text-muted`}>
                {exclusion.since ?? ''}
              </span>
            </Row>
          </li>
        ))}
      </ul>
    </Section>
  )
}

function LoopsSection({ data, open }: SectionProps): ReactElement {
  const type = useType()
  return (
    <Section label={`Open loops (${data.openLoops.length})`}>
      {data.openLoops.length === 0 ? (
        <Empty>No open loops.</Empty>
      ) : (
        <ul className="mt-2 flex flex-col">
          {data.openLoops.map((loop) => (
            <li key={loop.id}>
              <Row onClick={() => open(data.loopsPath)}>
                <span className="min-w-0 flex-1">
                  <span className={`block truncate ${type.body} text-text`}>{loop.title}</span>
                  {loop.state !== null && loop.state !== 'open' ? (
                    <span className={`block truncate ${type.meta} text-text-muted`}>
                      {loop.state}
                    </span>
                  ) : null}
                </span>
                <span className={`shrink-0 text-right ${type.meta} tabular-nums text-text-muted`}>
                  {loop.status === 'waiting-user' ? 'waiting on you · ' : ''}
                  {loop.owner !== null && loop.owner !== 'user' ? `${loop.owner} · ` : ''}
                  {loop.resurface ?? loop.opened ?? ''}
                </span>
              </Row>
            </li>
          ))}
        </ul>
      )}
      {data.closedLoops > 0 ? (
        <p className={`mt-1 ${type.inset} ${type.meta} text-text-muted`}>
          {data.closedLoops} closed, not archived yet
        </p>
      ) : null}
    </Section>
  )
}

function DecisionsSection({ data, open }: SectionProps): ReactElement {
  const type = useType()
  return (
    <Section label={`Decisions (${data.decisions.length})`}>
      {data.decisions.length === 0 ? (
        <Empty>No decisions recorded.</Empty>
      ) : (
        <ul className="mt-2 flex flex-col">
          {data.decisions.slice(0, 20).map((decision) => (
            <li key={decision.path}>
              <Row onClick={() => open(decision.path)}>
                <span className="min-w-0 flex-1">
                  <span className={`block truncate ${type.body} text-text`}>{decision.title}</span>
                  {decision.description !== '' ? (
                    <span className={`block truncate ${type.meta} text-text-muted`}>
                      {decision.description}
                    </span>
                  ) : null}
                </span>
                <span className={`shrink-0 ${type.meta} tabular-nums text-text-muted`}>
                  {decision.date ?? ''}
                </span>
              </Row>
            </li>
          ))}
        </ul>
      )}
    </Section>
  )
}

function RunsSection({ data, open }: SectionProps): ReactElement {
  const type = useType()
  const phone = use(PhoneContext)
  return (
    <Section label="Recent memory writes">
      {data.runs.length === 0 ? (
        <Empty>No agent has written memory yet.</Empty>
      ) : (
        <ul className="mt-2 flex flex-col gap-1">
          {data.runs.map((run) => (
            <li key={`${run.at}-${run.agent}-${run.summary}`} className="py-1.5">
              <div
                className={`flex items-baseline gap-2 ${type.inset} ${type.meta} text-text-muted`}
              >
                <span className="min-w-0 truncate">
                  <span className="font-medium text-text-secondary">{run.agent}</span> {run.skill}
                </span>
                <span className="ml-auto shrink-0 tabular-nums">
                  {run.at.slice(0, 16).replace('T', ' ')}
                  {run.commit === null ? '' : ` · ${run.commit.slice(0, 7)}`}
                </span>
              </div>
              <p className={`${type.inset} ${type.body} text-text`}>{run.summary}</p>
              {run.writes.length === 0 ? null : phone ? (
                <div className="mt-1 flex flex-col">
                  {run.writes.map((write) => (
                    <Row key={`${write.path}-${write.after}`} onClick={() => open(write.path)}>
                      <Note aria-hidden className="mt-0.5 size-4 flex-none text-text-muted" />
                      <span className="min-w-0 truncate text-[15px] text-text-secondary">
                        {noteName(write.path)}
                      </span>
                    </Row>
                  ))}
                </div>
              ) : (
                <div className={`mt-0.5 flex flex-wrap gap-x-2 ${type.inset}`}>
                  {run.writes.map((write) => (
                    <button
                      key={`${write.path}-${write.after}`}
                      type="button"
                      onClick={() => open(write.path)}
                      title={write.after}
                      className="truncate font-mono text-2xs text-text-muted underline-offset-2 hover:text-text hover:underline"
                    >
                      {write.path}
                    </button>
                  ))}
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
    </Section>
  )
}

/** `CRM/People/Alice.md` → `Alice`: on the phone a write reads as the note it touched. */
function noteName(path: string): string {
  return path.replace(/^.*\//, '').replace(/\.md$/, '')
}

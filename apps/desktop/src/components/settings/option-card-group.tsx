import type { ReactElement } from 'react'
import { cn } from '@/lib/utils'
import { SettingsOptionCard } from './option-card'

/** One choice of a {@link SettingsOptionCardGroup}. */
export interface SettingsOptionCardChoice<Value extends string> {
  value: Value
  label: string
  description: string
}

interface SettingsOptionCardGroupProps<Value extends string> {
  /** The radio group's form name, unique on the screen. */
  name: string
  options: readonly SettingsOptionCardChoice<Value>[]
  selected: Value
  onSelect: (value: Value) => void
  /** Cards per row once the field is wide enough. */
  columns: 2 | 3 | 4
}

const WIDE_COLUMNS = {
  2: '@xl:grid-cols-2',
  3: '@xl:grid-cols-3',
  4: '@xl:grid-cols-4',
} as const

/**
 * A settings radio group drawn as a row of option cards, each a label and a
 * one-line description: one card per row in a narrow field, `columns` once
 * it is wide.
 */
export function SettingsOptionCardGroup<Value extends string>({
  name,
  options,
  selected,
  onSelect,
  columns,
}: SettingsOptionCardGroupProps<Value>): ReactElement {
  return (
    <div className="mt-3 @container">
      <div className={cn('grid grid-cols-1 gap-2', WIDE_COLUMNS[columns])}>
        {options.map((option) => {
          const isSelected = selected === option.value
          return (
            <SettingsOptionCard
              key={option.value}
              selected={isSelected}
              className="items-start justify-between gap-3 px-3 py-2.5"
            >
              <span className="min-w-0 flex-1">
                <span
                  className={cn('block text-sm font-medium', isSelected && 'text-accent-soft-text')}
                >
                  {option.label}
                </span>
                <span className="mt-0.5 block text-xs text-text-muted">{option.description}</span>
              </span>
              <input
                type="radio"
                name={name}
                value={option.value}
                checked={isSelected}
                onChange={() => onSelect(option.value)}
                className="mt-0.5 shrink-0 accent-accent"
              />
            </SettingsOptionCard>
          )
        })}
      </div>
    </div>
  )
}

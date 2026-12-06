import type { ReactElement } from 'react'
import type {
  DailyLayout,
  EditorFontFamily,
  EditorLineSpacing,
  EditorMarkdownSyntax,
  EditorTextSize,
} from '@kore/core'
import { useSettings } from '@/providers/settings-provider'
import { SettingsField } from './field'
import { KeyboardShortcutsField } from './keyboard-shortcuts-field'
import { SettingsOptionCardGroup, type SettingsOptionCardChoice } from './option-card-group'
import { QuickEntryShortcutField } from './quick-entry-shortcut-field'
import { SettingsSection } from './section'
import { SettingsSwitchField } from './switch-field'

const MARKDOWN_SYNTAX_OPTIONS: SettingsOptionCardChoice<EditorMarkdownSyntax>[] = [
  {
    value: 'hide',
    label: 'Hide',
    description: 'Always hidden',
  },
  {
    value: 'hybrid',
    label: 'Hybrid',
    description: 'Only around the cursor',
  },
  {
    value: 'show',
    label: 'Show',
    description: 'Always visible',
  },
]

const TEXT_SIZE_OPTIONS: SettingsOptionCardChoice<EditorTextSize>[] = [
  {
    value: 'small',
    label: 'Small',
    description: 'Compact',
  },
  {
    value: 'medium',
    label: 'Medium',
    description: 'Default',
  },
  {
    value: 'large',
    label: 'Large',
    description: 'Comfortable',
  },
]

const FONT_FAMILY_OPTIONS: SettingsOptionCardChoice<EditorFontFamily>[] = [
  {
    value: 'sans',
    label: 'Sans',
    description: 'Inter, the app default',
  },
  {
    value: 'serif',
    label: 'Serif',
    description: 'A book-style serif',
  },
  {
    value: 'system',
    label: 'System',
    description: 'Your OS interface font',
  },
  {
    value: 'mono',
    label: 'Mono',
    description: 'Fixed-width type',
  },
]

const DAILY_LAYOUT_OPTIONS: SettingsOptionCardChoice<DailyLayout>[] = [
  {
    value: 'page',
    label: 'One day per page',
    description: 'Move between days with ‹ ›',
  },
  {
    value: 'stream',
    label: 'Continuous',
    description: 'Every day in one scroll',
  },
]

const LINE_SPACING_OPTIONS: SettingsOptionCardChoice<EditorLineSpacing>[] = [
  {
    value: 'compact',
    label: 'Compact',
    description: 'Tighter lines',
  },
  {
    value: 'normal',
    label: 'Normal',
    description: 'Default',
  },
  {
    value: 'relaxed',
    label: 'Relaxed',
    description: 'More air',
  },
]

export function EditorSection(): ReactElement {
  const { settings, updateSettings } = useSettings()

  return (
    <SettingsSection id="editor">
      <SettingsField
        legend="Markdown syntax"
        description="How literal markdown characters (**, `, etc.) are displayed while editing."
      >
        <SettingsOptionCardGroup
          name="editor-markdown-syntax"
          options={MARKDOWN_SYNTAX_OPTIONS}
          selected={settings.editorMarkdownSyntax}
          onSelect={(value) => updateSettings({ editorMarkdownSyntax: value })}
          columns={3}
        />
      </SettingsField>

      <SettingsField legend="Text size" description="The reading size of the note editor.">
        <SettingsOptionCardGroup
          name="editor-text-size"
          options={TEXT_SIZE_OPTIONS}
          selected={settings.editorTextSize}
          onSelect={(value) => updateSettings({ editorTextSize: value })}
          columns={3}
        />
      </SettingsField>

      <SettingsField legend="Font" description="The typeface notes are written in.">
        <SettingsOptionCardGroup
          name="editor-font-family"
          options={FONT_FAMILY_OPTIONS}
          selected={settings.editorFontFamily}
          onSelect={(value) => updateSettings({ editorFontFamily: value })}
          columns={4}
        />
      </SettingsField>

      <SettingsField legend="Line spacing" description="The vertical rhythm of note text.">
        <SettingsOptionCardGroup
          name="editor-line-spacing"
          options={LINE_SPACING_OPTIONS}
          selected={settings.editorLineSpacing}
          onSelect={(value) => updateSettings({ editorLineSpacing: value })}
          columns={3}
        />
      </SettingsField>

      <SettingsField
        legend="Daily notes"
        description="How the daily notes are laid out on the Mac."
      >
        <SettingsOptionCardGroup
          name="daily-layout"
          options={DAILY_LAYOUT_OPTIONS}
          selected={settings.dailyLayout}
          onSelect={(value) => updateSettings({ dailyLayout: value })}
          columns={2}
        />
      </SettingsField>

      <SettingsSwitchField
        legend="Full-width notes"
        description="Stretch note text across the window with a small edge margin."
        checked={settings.editorFullWidth}
        onCheckedChange={(checked) => updateSettings({ editorFullWidth: checked })}
      />

      <SettingsSwitchField
        legend="Show who wrote each line"
        description="Shade the lines an agent or the Kore host last changed, from the vault's backup history."
        checked={settings.editorLineAuthors}
        onCheckedChange={(checked) => updateSettings({ editorLineAuthors: checked })}
      />

      <SettingsSwitchField
        legend="Spell check"
        description="Underline misspelled words while you type."
        checked={settings.editorSpellCheck}
        onCheckedChange={(checked) => updateSettings({ editorSpellCheck: checked })}
      />

      <SettingsSwitchField
        legend="Start with a bullet"
        description="New and empty notes open with a single bullet point, ready to type."
        checked={settings.editorDefaultBullet}
        onCheckedChange={(checked) => updateSettings({ editorDefaultBullet: checked })}
      />

      <SettingsSwitchField
        legend="Bullet after a heading"
        description="Pressing Return at the end of a heading starts a new bullet."
        checked={settings.editorBulletAfterHeading}
        onCheckedChange={(checked) => updateSettings({ editorBulletAfterHeading: checked })}
      />

      <SettingsSwitchField
        legend="Smooth caret animation"
        description="Animate the text cursor as it moves while editing."
        checked={settings.editorSmoothCaretAnimation}
        onCheckedChange={(checked) => updateSettings({ editorSmoothCaretAnimation: checked })}
      />

      <SettingsSwitchField
        legend="Quick Entry"
        description="Open a focused window from anywhere and add a line to today's note."
        checked={settings.quickCaptureEnabled}
        onCheckedChange={(checked) => updateSettings({ quickCaptureEnabled: checked })}
      />

      <QuickEntryShortcutField />

      <KeyboardShortcutsField />
    </SettingsSection>
  )
}

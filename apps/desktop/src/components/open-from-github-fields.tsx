import { useId, type KeyboardEvent, type ReactElement } from 'react'
import { newSyncTokenUrl } from '@kore/core'
import { getIsComposing } from '@meowdown/core'
import { Input } from '@/components/ui/input'
import type { OpenFromGithubForm } from '@/hooks/use-open-from-github-form'
import { openUrlSync } from '@/lib/open-url'

const FIELD_LABEL_CLASS = 'text-xs font-medium text-text-secondary'

/**
 * The repository and token fields both "Open from GitHub" surfaces ask for:
 * the Mac chooser card and the iPhone onboarding sheet. Enter in either
 * field submits; on iPhone the controls keep 44pt touch targets and the
 * keyboard's return key reads next / go.
 */
export function OpenFromGithubFields({
  form,
  mobile,
}: {
  form: OpenFromGithubForm
  mobile: boolean
}): ReactElement {
  const repoId = useId()
  const tokenId = useId()

  function onEnter(event: KeyboardEvent): void {
    if (!getIsComposing() && event.key === 'Enter') {
      form.submit()
    }
  }

  return (
    <>
      <div className="flex flex-col gap-1.5">
        <label htmlFor={repoId} className={FIELD_LABEL_CLASS}>
          Repository
        </label>
        <Input
          id={repoId}
          value={form.repo}
          placeholder="owner/repo"
          autoCapitalize="none"
          autoCorrect="off"
          spellCheck={false}
          enterKeyHint={mobile ? 'next' : undefined}
          disabled={form.pending}
          onChange={(event) => form.setRepo(event.target.value)}
          onKeyDown={onEnter}
        />
      </div>

      {form.usingSavedToken ? (
        <p className="text-xs text-text-muted">
          Uses the GitHub token saved on this {mobile ? 'iPhone' : 'Mac'}.{' '}
          <button
            type="button"
            className={
              mobile
                ? 'min-h-11 font-medium text-text-secondary'
                : 'font-medium text-text-secondary transition-colors hover:text-text'
            }
            onClick={form.pasteAnotherToken}
            disabled={form.pending}
          >
            Use another
          </button>
        </p>
      ) : (
        <div className="flex flex-col gap-1.5">
          <div
            className={
              mobile
                ? 'flex items-center justify-between gap-2'
                : 'flex items-baseline justify-between gap-2'
            }
          >
            <label htmlFor={tokenId} className={FIELD_LABEL_CLASS}>
              Token
            </label>
            <button
              type="button"
              className={
                mobile
                  ? '-my-3 py-3 text-xs text-text-muted'
                  : 'text-xs text-text-muted transition-colors hover:text-text-secondary'
              }
              onClick={() => openUrlSync(newSyncTokenUrl(form.ref ?? {}))}
            >
              Get a token
            </button>
          </div>
          <Input
            id={tokenId}
            type="password"
            value={form.token}
            placeholder="github_pat_…"
            autoCapitalize="none"
            autoCorrect="off"
            autoComplete="off"
            spellCheck={false}
            enterKeyHint={mobile ? 'go' : undefined}
            disabled={form.pending}
            onChange={(event) => form.setToken(event.target.value)}
            onKeyDown={onEnter}
          />
          <p className="text-xs text-text-muted">Fine-grained, with Contents read and write.</p>
        </div>
      )}
    </>
  )
}

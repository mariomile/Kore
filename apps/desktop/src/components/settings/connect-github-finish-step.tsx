import type { ReactElement, ReactNode } from 'react'
import { InlineAlert } from '@/components/inline-alert'
import { Button } from '@/components/ui/button'
import type { ConnectGithubWizard } from '@/hooks/use-connect-github-wizard'

interface ConnectGithubFinishStepProps {
  wizard: ConnectGithubWizard
  /**
   * `row`: desktop dialog — small buttons side by side, escape hatches
   * leading. `stack`: mobile sheet — full-width buttons, primary action
   * first (the platform's bottom-sheet convention).
   */
  layout: 'row' | 'stack'
}

/**
 * The connect wizard's finish step, shared by the desktop dialog and the
 * mobile drawer so the view precedence and every user-facing string live
 * once. Renders whatever {@link ConnectGithubWizard.finishView} says —
 * the public-repo consent gate, the create/grant handoffs (whose polls the
 * hook owns), the in-flight state, or a failure's inline error with its
 * escape back to the repo step. Only button sizing/stacking varies by
 * `layout`.
 */
export function ConnectGithubFinishStep({
  wizard,
  layout,
}: ConnectGithubFinishStepProps): ReactElement {
  const view = wizard.finishView
  const buttonSize = layout === 'row' ? ('sm' as const) : undefined
  const groupClass = layout === 'row' ? 'flex gap-2' : 'flex flex-col gap-2'

  function changeRepository(label = 'Change repository'): ReactNode {
    return (
      <Button variant="outline" size={buttonSize} onClick={wizard.backToRepo}>
        {label}
      </Button>
    )
  }

  /**
   * The way out of the GitHub App path. Installing the app can fail for
   * reasons Kore can't fix from here (an organization that blocks third-party
   * apps, an app GitHub won't offer to this account), so the token path is
   * always one click away from a handoff that would otherwise only wait.
   */
  function tokenEscape(): ReactNode {
    return (
      <p className="text-xs text-text-muted">
        Can’t grant access?{' '}
        <button
          type="button"
          className="underline"
          disabled={wizard.pending}
          onClick={wizard.switchToken}
        >
          Use a personal access token instead
        </button>
        .
      </p>
    )
  }

  return (
    <div className="flex flex-col gap-3">
      {wizard.user !== null ? (
        <p className="text-xs text-text-muted">
          Signed in as <strong className="text-text">{wizard.user.login}</strong>
        </p>
      ) : null}

      {view.kind === 'publicConfirm' ? (
        <>
          <InlineAlert tone="error">
            <strong>
              {view.repo.owner}/{view.repo.name} is public.
            </strong>{' '}
            Anyone on the internet can read everything in this vault, including notes marked
            private.
          </InlineAlert>
          <div className={groupClass}>
            {layout === 'row' ? changeRepository('Choose another repo') : null}
            <Button
              variant="destructive"
              size={buttonSize}
              disabled={wizard.pending || wizard.user === null}
              onClick={wizard.confirmPublic}
            >
              Sync to a public repo
            </Button>
            {layout === 'stack' ? changeRepository('Choose another repo') : null}
          </div>
        </>
      ) : null}

      {view.kind === 'createGuide' ? (
        <>
          <p className="text-sm text-text">
            Create{' '}
            <strong>
              {view.owner}/{view.name}
            </strong>{' '}
            on GitHub. Kore will connect it as soon as it exists.
          </p>
          <div className={groupClass}>
            <Button size={buttonSize} onClick={wizard.openCreatePage}>
              Create on GitHub…
            </Button>
            {changeRepository()}
          </div>
          <p className="text-xs text-text-muted">Waiting for the repository…</p>
          {wizard.authKind === 'app' ? (
            <>
              <p className="text-xs text-text-muted">
                If it doesn’t connect,{' '}
                <button type="button" className="underline" onClick={wizard.openInstallPage}>
                  grant the Kore app access
                </button>{' '}
                to just this repository.
              </p>
              {tokenEscape()}
            </>
          ) : (
            <p className="text-xs text-text-muted">
              If it doesn’t connect, add it to your token’s repository access:{' '}
              <button type="button" className="underline" onClick={wizard.openTokensPage}>
                edit the token
              </button>
              .
            </p>
          )}
        </>
      ) : null}

      {view.kind === 'grantAccess' ? (
        wizard.authKind === 'app' ? (
          <>
            <p className="text-sm text-text">
              Give Kore access to{' '}
              <strong>
                {view.repo.owner}/{view.repo.name}
              </strong>{' '}
              so it can sync here.
            </p>
            <div className={groupClass}>
              <Button size={buttonSize} onClick={wizard.openInstallPage}>
                Grant access on GitHub…
              </Button>
              {changeRepository()}
            </div>
            {/* Steer to per-repo selection: the backup needs exactly one repo,
                so "All repositories" is needless account-wide risk. */}
            <p className="text-xs text-text-muted">
              On GitHub, choose <strong>Only select repositories</strong> — Kore only needs this
              one.
            </p>
            <p className="text-xs text-text-muted">Waiting for access…</p>
            {tokenEscape()}
          </>
        ) : (
          <>
            <p className="text-sm text-text">
              Your saved token can’t see{' '}
              <strong>
                {view.repo.owner}/{view.repo.name}
              </strong>
              .
            </p>
            <p className="text-xs text-text-muted">
              Add the repository to the token on GitHub (open the token, then Repository access), or
              paste a different token. Check the name too.
            </p>
            <div className={groupClass}>
              <Button size={buttonSize} onClick={wizard.openTokensPage}>
                Edit token on GitHub…
              </Button>
              <Button
                variant="outline"
                size={buttonSize}
                disabled={wizard.pending}
                onClick={wizard.switchToken}
              >
                Use a different token
              </Button>
              {changeRepository()}
            </div>
            <p className="text-xs text-text-muted">Waiting for access…</p>
          </>
        )
      ) : null}

      {view.kind === 'connecting' ? <p className="text-sm text-text-muted">Connecting…</p> : null}

      {!wizard.pending && wizard.error !== null ? (
        <>
          <InlineAlert tone="error">{wizard.error}</InlineAlert>
          {view.kind === 'idle'
            ? // A failed connect must never strand the user here — offer the
              // way back to a different repository. (The parked handoffs render
              // their own escapes.)
              changeRepository()
            : null}
        </>
      ) : null}
    </div>
  )
}

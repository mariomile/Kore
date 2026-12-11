import type { ReactElement } from 'react'
import { GithubMark } from '@/components/icons'
import { InlineAlert } from '@/components/inline-alert'
import { OpenFromGithubFields } from '@/components/open-from-github-fields'
import { PublicRepoNotice } from '@/components/public-repo-notice'
import { Button } from '@/components/ui/button'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { Spinner } from '@/components/ui/spinner'
import { useOpenFromGithubForm } from '@/hooks/use-open-from-github-form'
import { useGraph } from '@/providers/graph-provider'

interface OpenFromGithubDrawerProps {
  open: boolean
  onOpenChange: (open: boolean) => void
}

/**
 * Onboarding's "Open from GitHub" sheet: the same two fields as the desktop
 * chooser card (repository, token), one button. The vault is cloned onto
 * this iPhone and opened; it keeps syncing with the repository. The body
 * mounts per open, so a dismissed attempt never leaks into the next one.
 */
export function OpenFromGithubDrawer({
  open,
  onOpenChange,
}: OpenFromGithubDrawerProps): ReactElement {
  return (
    <Drawer open={open} onOpenChange={onOpenChange}>
      <DrawerContent aria-label="Open from GitHub">
        {open ? <OpenFromGithubSheet /> : null}
      </DrawerContent>
    </Drawer>
  )
}

function OpenFromGithubSheet(): ReactElement {
  const { completeOnboardingFromGithub } = useGraph()
  const form = useOpenFromGithubForm(completeOnboardingFromGithub)

  return (
    <>
      <DrawerTitle>Open from GitHub</DrawerTitle>
      <DrawerBody>
        <p className="text-sm leading-6 text-text-secondary">
          Bring a vault you keep in a GitHub repository onto this iPhone. It stays in sync.
        </p>

        <OpenFromGithubFields form={form} mobile />

        <Button size="lg" disabled={!form.canSubmit} onClick={form.submit}>
          {form.pending ? <Spinner /> : <GithubMark aria-hidden />}
          {form.pending ? 'Downloading your vault…' : 'Open'}
        </Button>

        <PublicRepoNotice form={form} />
        {form.error !== null ? <InlineAlert tone="error">{form.error}</InlineAlert> : null}
      </DrawerBody>
    </>
  )
}

import type { ReactElement } from 'react'
import { Dialog, DialogContent, DialogTitle } from '@/components/ui/dialog'
import { WhatsNewContent } from './whats-new-releases'
import { onWhatsNewOpenChange, useWhatsNew } from './whats-new-store'

/** "What's new" on Mac: the release list in a tall dialog, mounted once at the root. */
export function WhatsNewDialog(): ReactElement {
  const { open, since } = useWhatsNew()
  return (
    <Dialog open={open} onOpenChange={onWhatsNewOpenChange}>
      <DialogContent className="flex max-h-[min(44rem,calc(100vh-4rem))] w-[34rem] flex-col gap-0 p-0">
        <DialogTitle className="px-5 pt-5 pb-3">What’s new</DialogTitle>
        <div className="min-h-0 flex-1 scroll-fade-t overflow-y-auto px-5 pb-5">
          {open ? <WhatsNewContent since={since} /> : null}
        </div>
      </DialogContent>
    </Dialog>
  )
}

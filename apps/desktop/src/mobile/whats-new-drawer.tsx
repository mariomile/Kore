import type { ReactElement } from 'react'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { WhatsNewContent } from '@/components/whats-new/whats-new-releases'
import { onWhatsNewOpenChange, useWhatsNew } from '@/components/whats-new/whats-new-store'

/** "What's new" on iPhone: the same release list in a sheet, mounted once at the root. */
export function WhatsNewDrawer(): ReactElement {
  const { open, since } = useWhatsNew()
  return (
    <Drawer open={open} onOpenChange={onWhatsNewOpenChange}>
      <DrawerContent aria-label="What’s new">
        <DrawerTitle className="px-5">What’s new</DrawerTitle>
        <DrawerBody className="px-5">{open ? <WhatsNewContent since={since} /> : null}</DrawerBody>
      </DrawerContent>
    </Drawer>
  )
}

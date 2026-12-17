import type { ReactElement } from 'react'
import { TRASH_PROMISE, TrashList } from '@/components/trash/trash-list'
import { MobileScreenHeader } from '@/mobile/screen-header'
import { useBarHeightVar } from '@/mobile/use-bar-height'
import { useRouter } from '@/routing/router'

/** Recently deleted on iPhone, pushed from the Notes home. */
export function MobileTrash(): ReactElement {
  const { back, canBack, navigate } = useRouter()
  const { scopeRef, barRef } = useBarHeightVar('--mobile-header-height')
  return (
    <div ref={scopeRef} className="relative flex h-full w-screen flex-col">
      <MobileScreenHeader
        ref={barRef}
        title="Recently deleted"
        onBack={() => (canBack ? back() : navigate({ kind: 'notes' }))}
      />
      <main
        className="min-h-0 flex-1 overflow-y-auto px-4"
        style={{
          paddingTop: 'calc(var(--mobile-header-height, 0px) + 0.5rem)',
          paddingBottom: 'var(--mobile-tab-bar-height, env(safe-area-inset-bottom))',
        }}
      >
        <p className="px-3 pb-3 text-sm text-text-muted">{TRASH_PROMISE}</p>
        <TrashList touch />
      </main>
    </div>
  )
}

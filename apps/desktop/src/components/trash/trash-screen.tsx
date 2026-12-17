import type { ReactElement } from 'react'
import { PageBody, PageHeader } from '@/components/ui/page-header'
import { TRASH_PROMISE, TrashList } from './trash-list'

/** Recently deleted on the Mac: a page of its own, opened from the sidebar's foot. */
export function TrashScreen(): ReactElement {
  return (
    <>
      <PageHeader title="Recently deleted" description={TRASH_PROMISE} />
      <PageBody className="pt-2">
        <TrashList touch={false} />
      </PageBody>
    </>
  )
}

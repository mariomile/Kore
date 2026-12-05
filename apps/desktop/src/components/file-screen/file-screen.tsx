import type { ReactElement } from 'react'
import { isPdfPath } from '@kore/core'
import { HtmlFileScreen } from '@/components/html-file/html-file-screen'
import { PdfFileScreen } from './pdf-file-screen'

/**
 * A vault file read as a page of its own (the `file` route): a PDF, or an
 * HTML page. `fileScreenRoute` decides which files get one.
 */
export function FileScreen({ path }: { path: string }): ReactElement {
  return isPdfPath(path) ? <PdfFileScreen path={path} /> : <HtmlFileScreen path={path} />
}

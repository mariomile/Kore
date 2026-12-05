import { z } from 'zod'
import { call } from '../ipc/invoke'

/**
 * PDFs from the vault: a PDF is read as a page of its own (a tab on the
 * Mac, a pushed screen on iPhone), the way an HTML page is.
 */

/** Whether `path` names a PDF (a `#page=3` fragment is ignored). */
export function isPdfPath(path: string): boolean {
  return /\.pdf$/i.test((path.split('#')[0] ?? path).trim())
}

/** Display name of a PDF: its file name without folder or extension. */
export function pdfDisplayName(path: string): string {
  const name = path.split('/').at(-1) ?? path
  return name.replace(/\.pdf$/i, '') || name
}

const pdfPageSizeSchema = z.object({ width: z.number(), height: z.number() })

/** One page's upright size in points: the shape its picture has. */
export type PdfPageSize = z.infer<typeof pdfPageSizeSchema>

/**
 * The pages of a vault PDF, in order. Empty when it can't be drawn here (a
 * locked PDF, a system without Core Graphics). Pinned to `generation` like
 * every vault read that can race a graph switch.
 */
export async function pdfPages(path: string, generation: number): Promise<PdfPageSize[]> {
  return await call('asset_pdf_pages', { path, generation }, z.array(pdfPageSizeSchema))
}

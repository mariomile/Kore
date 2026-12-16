// Regenerates graph-path-classification.json for Rust, TypeScript and Swift.
//
//   node fixtures/gen-path-classification.mjs
//
// The generator describes the policy independently of the classifiers.
// Hand-picked seeds cover regressions. The matrix adds case variants,
// Unicode confusables and malformed separators.

// The one Markdown that is not a note: an asset's description (Plan 20),
// written beside the asset under `assets/`.
const DESCRIPTION_SUFFIXES = ['.kore.md', '.reflect.md']
const ATTACHMENTS = new Set([
  '3gp',
  '7z',
  'avif',
  'base',
  'bmp',
  'canvas',
  'csv',
  'doc',
  'docx',
  'epub',
  'flac',
  'gif',
  'gz',
  'heic',
  'htm',
  'html',
  'ics',
  'jpeg',
  'jpg',
  'json',
  'key',
  'log',
  'm4a',
  'mkv',
  'mov',
  'mp3',
  'mp4',
  'numbers',
  'odp',
  'ods',
  'odt',
  'ogg',
  'ogv',
  'pages',
  'pdf',
  'png',
  'ppt',
  'pptx',
  'rtf',
  'svg',
  'tar',
  'tif',
  'tiff',
  'tsv',
  'txt',
  'wav',
  'webm',
  'webp',
  'xls',
  'xlsx',
  'xml',
  'yaml',
  'yml',
  'zip',
])

// ASCII-only lowering — the shared policy never folds beyond ASCII.
const asciiLower = (s) => s.replace(/[A-Z]/g, (c) => String.fromCharCode(c.charCodeAt(0) + 32))

function expected(path) {
  if (path === '' || path.startsWith('/') || path.includes('\\') || /^[A-Za-z]:/.test(path)) {
    return null
  }
  const components = path.split('/')
  if (!components.every((c) => c !== '' && !c.startsWith('.'))) {
    return null
  }
  const first = components[0]
  const filename = components.at(-1)
  const dot = filename.lastIndexOf('.')
  if (dot < 0 || dot === filename.length - 1) {
    return null
  }
  const extension = filename.slice(dot + 1)
  if (extension === 'md') {
    const description =
      asciiLower(first) === 'assets' &&
      DESCRIPTION_SUFFIXES.some((suffix) => filename.endsWith(suffix))
    return description ? null : 'note'
  }
  return ATTACHMENTS.has(asciiLower(extension)) ? 'attachment' : null
}

/** Hand-picked regressions, kept verbatim for readability in review. */
const SEEDS = [
  'README.md',
  'Projects/Plan.md',
  'Projects/Deep/Unicode-台北.md',
  'Projects/İstanbul.md',
  'Projects/Encoded%20Name.md',
  'daily/2026-07-14.md',
  'templates/Meeting.md',
  'Notes/Sub/deep.md',
  'UPPER.MD',
  'note.markdown',
  '.hidden.md',
  'Projects/.plan.md.icloud',
  '.obsidian/note.md',
  'Projects/.private/note.md',
  'assets/caption.md',
  'Assets/caption.md',
  'assets/scans/receipt.md',
  'audio-memos/transcript.md',
  'AUDIO-MEMOS/transcript.md',
  'assets/photo.png.kore.md',
  'Assets/photo.png.kore.md',
  'assets/scans/lease.pdf.kore.md',
  'assets/photo.png.reflect.md',
  'assets/photo.png.KORE.md',
  'notes/plan.kore.md',
  'audio-memos/memo.m4a.kore.md',
  '../outside.md',
  'Projects/../outside.md',
  'Projects/./note.md',
  'Projects//note.md',
  'Projects/note.md/',
  'Projects\\note.md',
  '/absolute.md',
  'C:/absolute.md',
  'C:relative.md',
  'assets/photo.png',
  'Media/PHOTO.JPEG',
  'Media/clip.MP4',
  'Media/clip.m\u212Av',
  'audio-memos/memo.m4a',
  'Documents/reference.pdf',
  'Documents/archive.zip',
  'Documents/report.docx',
  'Documents/dashboard.html',
  'Documents/legacy.HTM',
  'Documents/data.JSON',
  'assets/archive.7z',
  'tools/script.sh',
  'tools/binary.exe',
  '.assets/photo.png',
  'Media/.private/photo.png',
]

/** The generated sweep: directories × stems × extension mutations. */
const DIRS = [
  '',
  'notes/',
  'daily/',
  'templates/',
  'Projects/deep/',
  'assets/',
  'Assets/',
  'aSSets/',
  'audio-memos/',
  '.hidden/',
  'notes/.private/',
]
const STEMS = ['note', 'İstanbul', 'K-kelvin', 'trailing.', 'no', 'photo.png.kore']
const EXTS = [
  'md',
  'MD',
  'mD',
  'md ',
  'markdown',
  'txt',
  'docx',
  '',
  'png',
  'PNG',
  'jPeG',
  'm\u212Av',
  'mkv',
  'M4A',
  'pdf',
  'svg',
  'zip',
]

const paths = new Set(SEEDS)
for (const dir of DIRS) {
  for (const stem of STEMS) {
    for (const ext of EXTS) {
      paths.add(`${dir}${stem}.${ext}`)
    }
  }
}

// Swift already follows #984. This branch's Rust and TypeScript still
// reserve both trees. Keep the same cases for all three until they converge.
const rows = [...paths].map((path) => {
  const kind = expected(path)
  const root = asciiLower(path.split('/')[0])
  if (kind === 'note' && (root === 'assets' || root === 'audio-memos')) {
    return { path, kind: null, swiftKind: kind }
  }
  return { path, kind }
})
const json = `[\n${rows
  .map(({ path, kind, swiftKind }) => {
    const swift = swiftKind ? `, "swiftKind": ${JSON.stringify(swiftKind)}` : ''
    return `  { "path": ${JSON.stringify(path)}, "kind": ${JSON.stringify(kind)}${swift} }`
  })
  .join(',\n')}\n]\n`

const { writeFileSync } = await import('node:fs')
const target = new URL('./graph-path-classification.json', import.meta.url)
writeFileSync(target, json)
console.log(`wrote ${rows.length} cases to ${target.pathname}`)

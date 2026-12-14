/**
 * Where a note's title sits in the editor DOM, for the document outline
 * (`use-document-outline`), the DOM twin of `titleLineEnd` in
 * `inline-title-plugin`. The title is the first H1, allowed to follow
 * blank paragraphs only: a blank line after the frontmatter parses as an
 * empty paragraph, and Obsidian writes one after every frontmatter block. Any
 * other leading block (prose, a list) means the note has no title line.
 */
export function findNoteTitle(root: HTMLElement): HTMLElement | null {
  for (const child of root.children) {
    if (!(child instanceof HTMLElement)) {
      continue
    }
    if (child.tagName === 'H1') {
      return child
    }
    if (child.tagName === 'P' && isBlankParagraph(child)) {
      continue
    }
    return null
  }
  return null
}

function isBlankParagraph(paragraph: HTMLElement): boolean {
  if ((paragraph.textContent ?? '').trim() !== '') {
    return false
  }
  // Only line breaks (ProseMirror's trailing break) inside: an image or an
  // embed has no text but is still content.
  for (const node of paragraph.children) {
    if (node.tagName !== 'BR') {
      return false
    }
  }
  return true
}

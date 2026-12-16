import {
  RESERVED_FRONTMATTER_KEYS,
  TAG_DEFINITION_MARKER,
  TAG_EXTENDS_KEY,
  TAG_VIEWS_KEY,
  tagViewsToYaml,
  type GistFrontmatter,
  type SavedCollectionView,
  type TagProperty,
} from '@kore/core'

export interface FrontmatterPatch {
  /**
   * The durable note identity (Plan 17's ULID). Only ever *minted* — written
   * once for a note that predates ids or was created outside Kore (the
   * deep-link copy path) — never changed or removed: links and the index key
   * on it.
   */
  id?: string
  /**
   * The note's name as frontmatter `title:` (typed into its drawn title).
   * Changed only where the note already carries one.
   */
  title?: string
  /** Alternative wiki-link titles for this note (the Plan 07b auto-alias). */
  aliases?: string[]
  /**
   * Sidebar pin. `true` pins; a number pins with an explicit order (what the
   * pinned shelf reorder writes); `false` deletes the key rather than writing
   * `pinned: false` — unpinned is the absence of the flag, and a note whose
   * only metadata was the pin returns to having no frontmatter at all.
   */
  pinned?: boolean | number
  /**
   * The hard privacy flag (`private: true`): the note's content must never be
   * sent to AI or any other external service. `false` deletes the key — like
   * the pin, not-private is the absence of the flag.
   */
  private?: boolean
  /**
   * The published GitHub Gist block (id, url, file, hash of the published
   * body) — written whole after every publish. `false` removes the block when
   * the user unpublishes the link.
   */
  gist?: GistFrontmatter | false
  /**
   * Contact names whose suggested-contact card was dismissed on this note —
   * written whole, like `aliases`. The empty list deletes the key: with no
   * dismissals the frontmatter carries nothing.
   */
  ignoredContacts?: string[]
  /**
   * Tag-type property values (TDR 0005): arbitrary non-reserved frontmatter
   * keys, written per entry (`undefined` deletes a key). Reserved keys are
   * dropped here — no property write can ever clobber the app's own metadata,
   * whichever surface built the patch.
   */
  properties?: Record<string, unknown>
  /**
   * A tag definition's schema write (TDR 0005): sets the `kore: tag` marker
   * (dropping the older `lore: tag`)
   * and replaces the `properties` list whole. A typed field, not part of the
   * `properties` bag above — the reserved-key guard keeps *value* writes away
   * from these keys, while this write is deliberately about them. Routing it
   * through the patch means a definition note open with unsaved edits takes
   * the schema into its live header instead of a disk write clobbering the
   * buffer (or the buffer's next save reverting the schema).
   */
  tagSchema?: readonly TagProperty[]
  /**
   * Bound note template for new collection rows (`template:` on the
   * definition). `null` deletes the key; omitted leaves whatever is there.
   */
  tagTemplate?: string | null
  /**
   * A type's home folder (`folder:` on the definition): where its new notes
   * are born. `null` deletes the key; omitted leaves whatever is there.
   */
  tagFolder?: string | null
  /**
   * The note's icon (`icon:`: an emoji, `icon:<name>`, or an image), which
   * is also a tag definition's icon. `null` deletes the key; omitted leaves
   * whatever is there.
   */
  icon?: string | null
  /**
   * The note's cover image (`cover:`: a vault-relative image path or an
   * https link). `null` deletes the key; omitted leaves whatever is there.
   */
  cover?: string | null
  /**
   * The cover's vertical position (`cover_y:`, 0 top to 100 bottom). `null`
   * deletes the key, back to centered; omitted leaves whatever is there.
   */
  coverY?: number | null
  /**
   * The tags this one builds on (`extends:` on the definition, Plan 33 B2),
   * folded keys. An empty list deletes the key; omitted leaves it alone.
   */
  tagExtends?: readonly string[]
  /**
   * A type's saved database views (`views:` on the definition, organization
   * point 3), in tab order. An empty list deletes the key; omitted leaves it.
   */
  tagViews?: readonly SavedCollectionView[]
}

/**
 * Translate the typed patch into the YAML write (`undefined` deletes a key).
 * Exported so the disk-fallback write (`commitNoteFrontmatter`) encodes a flag
 * byte-for-byte the same way the live session does — one translation, no drift.
 */
export function frontmatterPatchToYaml(patch: FrontmatterPatch): Record<string, unknown> {
  const yaml: Record<string, unknown> = {}
  if (patch.properties !== undefined) {
    // Properties first, typed keys after: a (dropped) reserved entry can
    // never shadow the typed fields below, which always win their keys.
    for (const [key, value] of Object.entries(patch.properties)) {
      if (!RESERVED_FRONTMATTER_KEYS.has(key)) {
        yaml[key] = value
      }
    }
  }
  if (patch.tagSchema !== undefined) {
    Object.assign(yaml, TAG_DEFINITION_MARKER)
    // Spelled out key-by-key so the YAML block's shape (and key order) is
    // this module's contract, not whatever object the caller happened to hold.
    yaml['properties'] = patch.tagSchema.map((property) => ({
      name: property.name,
      key: property.key,
      type: property.type,
      ...(property.options === undefined ? {} : { options: property.options }),
      ...(property.colors === undefined ? {} : { colors: property.colors }),
      ...(property.target === undefined ? {} : { target: property.target }),
      ...(property.rollup === undefined ? {} : { rollup: property.rollup }),
      ...(property.reverse === undefined ? {} : { reverse: property.reverse }),
      ...(property.formula === undefined ? {} : { formula: property.formula }),
      ...(property.default === undefined ? {} : { default: property.default }),
    }))
  }
  if (patch.tagTemplate !== undefined) {
    yaml['template'] = patch.tagTemplate === null ? undefined : patch.tagTemplate
  }
  if (patch.tagFolder !== undefined) {
    yaml['folder'] = patch.tagFolder === null ? undefined : patch.tagFolder
  }
  if (patch.icon !== undefined) {
    yaml['icon'] = patch.icon === null ? undefined : patch.icon
  }
  if (patch.cover !== undefined) {
    yaml['cover'] = patch.cover === null ? undefined : patch.cover
  }
  if (patch.coverY !== undefined) {
    yaml['cover_y'] = patch.coverY === null ? undefined : patch.coverY
  }
  if (patch.tagExtends !== undefined) {
    yaml[TAG_EXTENDS_KEY] = patch.tagExtends.length === 0 ? undefined : [...patch.tagExtends]
  }
  if (patch.tagViews !== undefined) {
    yaml[TAG_VIEWS_KEY] = patch.tagViews.length === 0 ? undefined : tagViewsToYaml(patch.tagViews)
  }
  if (patch.id !== undefined) {
    yaml['id'] = patch.id
  }
  if (patch.title !== undefined) {
    yaml['title'] = patch.title
  }
  if (patch.aliases !== undefined) {
    yaml['aliases'] = patch.aliases
  }
  if (patch.pinned !== undefined) {
    yaml['pinned'] = patch.pinned === false ? undefined : patch.pinned
  }
  if (patch.private !== undefined) {
    yaml['private'] = patch.private === false ? undefined : true
  }
  if (patch.ignoredContacts !== undefined) {
    yaml['ignoredContacts'] = patch.ignoredContacts.length === 0 ? undefined : patch.ignoredContacts
  }
  if (patch.gist !== undefined) {
    if (patch.gist === false) {
      yaml['gist'] = undefined
    } else {
      // Spelled out key-by-key so the YAML block's shape (and key order) is
      // this module's contract, not whatever object the caller happened to hold.
      yaml['gist'] = {
        id: patch.gist.id,
        url: patch.gist.url,
        file: patch.gist.file,
        hash: patch.gist.hash,
      }
    }
  }
  return yaml
}

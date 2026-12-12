import { useCallback } from "react";
import { drawnNameSource, errorMessage, noteFileStem } from "@kore/core";
import { commitNoteFrontmatter } from "@/lib/note-frontmatter";
import { startOperation } from "@/lib/operations";

/**
 * What typing a new name into a note's drawn title does
 * (`NoteInlineTitle`'s `rename`), decided by what names the note
 * (`drawnNameSource`): its file name is renamed in place with its links, its
 * frontmatter `title:` is rewritten (the settled-title rename then follows
 * the links), or the name becomes the note's `#` title line. `null` while
 * the note cannot be written.
 */
export function useInlineTitleRename(
  path: string,
  generation: number | null,
  header: string,
  renameFile: (from: string, to: string) => Promise<boolean>,
): ((to: string) => Promise<boolean>) | "titleLine" | null {
  const source = drawnNameSource(header, path);
  const rename = useCallback(
    async (to: string): Promise<boolean> => {
      if (source === "fileName") {
        return await renameFile(noteFileStem(path), to);
      }
      if (generation === null) {
        return false;
      }
      try {
        await commitNoteFrontmatter(path, { title: to }, generation);
        return true;
      } catch (cause) {
        startOperation(`Renaming "${to}"`).fail(errorMessage(cause));
        return false;
      }
    },
    [generation, path, renameFile, source],
  );
  if (generation === null) {
    return null;
  }
  return source === "titleLine" ? "titleLine" : rename;
}

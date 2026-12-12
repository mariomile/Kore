import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { definePlugin } from "@prosekit/core";
import type { Node as ProseMirrorNode } from "@prosekit/pm/model";
import { Selection } from "@prosekit/pm/state";
import type { EditorView } from "@prosekit/pm/view";
import { useEditor, useExtension } from "@meowdown/react";
import { getVaultLayout } from "@kore/core";
import {
  createInlineTitlePlugin,
  refreshInlineTitle,
} from "./inline-title-plugin";
import { whenEditorMounted } from "./when-editor-mounted";

interface NoteInlineTitleProps {
  /** The note's name as a reader sees it (frontmatter `title:`, else the file name). */
  title: string;
  /**
   * The note's indexed name, once its row has loaded (`null` before). In a
   * vault that names files after titles, a title line that says something
   * else is a heading, so the name is drawn above it too.
   */
  indexedName: string | null;
  /**
   * Rename the note to a name typed into its title: its file name or its
   * frontmatter `title:`, whichever names it. `'titleLine'` when nothing
   * names it yet, so the typed name becomes its `#` title line; `null` keeps
   * the title read-only (a note that cannot be written). Resolves `false`
   * when the note keeps its old name.
   */
  rename: ((to: string) => Promise<boolean>) | "titleLine" | null;
}

/** Show `name` in the title field. */
function showName(field: HTMLElement, name: string): void {
  field.textContent = name;
}

/** The typed name, on one line and trimmed (a paste can carry line breaks). */
function typedName(element: HTMLElement): string {
  return (element.textContent ?? "").replaceAll(/\s+/g, " ").trim();
}

/** Write `name` as the note's `#` title line and put the caret after it. */
function writeTitleLine(view: EditorView, name: string): void {
  const { state } = view;
  const heading = state.schema.nodes["heading"];
  if (heading === undefined) {
    return;
  }
  const line: ProseMirrorNode = heading.create(
    { level: 1 },
    state.schema.text(name),
  );
  const tr = state.tr.insert(0, line);
  view.dispatch(
    tr
      .setSelection(Selection.near(tr.doc.resolve(line.nodeSize)))
      .scrollIntoView(),
  );
}

/**
 * Draws the note's name as its title when the Markdown has no `#` line, or
 * one that says something else in an Obsidian vault (`inline-title-plugin`
 * decides when). Mounted as a NoteEditor child. The title is an `<h1>` in
 * the editor's root, so it takes the title's type, spacing and the typed
 * fields slot under it like a written title does.
 *
 * The name is edited in place, as in Obsidian: Return or leaving the title
 * renames the note ({@link NoteInlineTitleProps.rename}), Escape puts the
 * name back.
 */
export function NoteInlineTitle({
  title,
  indexedName,
  rename,
}: NoteInlineTitleProps): null {
  const editor = useEditor();
  // The `<h1>` is a widget the document never edits; the name inside it is
  // its own editing host (an editable inside a non-editable island), so
  // typing there neither reaches the Markdown nor moves the editor's caret.
  const [{ mount, field }] = useState(() => {
    const element = document.createElement("h1");
    element.className = "kore-inline-title";
    element.contentEditable = "false";
    const input = document.createElement("span");
    input.className = "kore-inline-title-field";
    input.spellcheck = false;
    input.setAttribute("role", "textbox");
    input.setAttribute("aria-label", "Note name");
    element.append(input);
    return { mount: element, field: input };
  });
  // Read by the plugin when it starts, which can be after the effect below.
  const name = useRef<string | null>(null);
  useExtension(
    useMemo(
      () => definePlugin(createInlineTitlePlugin({ mount, name })),
      [mount, name],
    ),
  );

  useEffect(() => {
    name.current =
      getVaultLayout().noteFileNames === "title" ? indexedName : null;
    return whenEditorMounted(editor, () => refreshInlineTitle(editor.view));
  }, [editor, indexedName, name]);

  // The shown name, put back whenever the title is not being typed in (a
  // rename that landed, or one that failed and keeps the old name).
  useEffect(() => {
    if (document.activeElement !== field) {
      showName(field, title);
    }
  }, [field, title]);

  // Latest props for the listeners below, which live as long as the element.
  const latest = useRef({ title, rename });
  useLayoutEffect(() => {
    latest.current = { title, rename };
  });

  useEffect(() => {
    field.setAttribute(
      "contenteditable",
      rename === null ? "false" : "plaintext-only",
    );
    field.setAttribute("aria-readonly", rename === null ? "true" : "false");
  }, [field, rename]);

  useEffect(() => {
    /**
     * Rename to the typed name; an empty or unchanged one puts the name back.
     * True when the caret already moved (onto the written title line).
     */
    function commit(): boolean {
      const { title: current, rename: commitRename } = latest.current;
      const next = typedName(field);
      if (commitRename === null || next === "" || next === current) {
        showName(field, current);
        return false;
      }
      if (commitRename === "titleLine") {
        showName(field, current);
        writeTitleLine(editor.view, next);
        editor.view.focus();
        return true;
      }
      // The typed name stays while the rename runs; a refused one puts the
      // old name back, and the rename's own report says why.
      showName(field, next);
      void commitRename(next).then(
        (renamed) => {
          if (!renamed && document.activeElement !== field) {
            showName(field, latest.current.title);
          }
        },
        () => {
          showName(field, latest.current.title);
        },
      );
      return false;
    }

    function bodyStart(): void {
      const { view } = editor;
      view.dispatch(
        view.state.tr.setSelection(Selection.atStart(view.state.doc)),
      );
      view.focus();
    }

    /** Leave the title by keyboard: commit (or put the name back), then the body. */
    let leaving = false;
    function leave(rename: boolean): void {
      leaving = true;
      if (!rename) {
        showName(field, latest.current.title);
      }
      const placed = rename && commit();
      field.blur();
      leaving = false;
      if (!placed) {
        bodyStart();
      }
    }

    function onBlur(): void {
      if (!leaving) {
        commit();
      }
    }

    function onKeyDown(event: KeyboardEvent): void {
      if (event.isComposing) {
        return;
      }
      if (
        event.key === "Enter" ||
        (event.key === "ArrowDown" && caretAtEnd(field))
      ) {
        event.preventDefault();
        leave(true);
      } else if (event.key === "Escape") {
        event.preventDefault();
        leave(false);
      }
    }

    // Read-only, a click on the title lands in the body like a click on the
    // page.
    function onMouseDown(event: MouseEvent): void {
      if (latest.current.rename === null) {
        event.preventDefault();
        bodyStart();
      }
    }

    field.addEventListener("blur", onBlur);
    field.addEventListener("keydown", onKeyDown);
    mount.addEventListener("mousedown", onMouseDown);
    return () => {
      field.removeEventListener("blur", onBlur);
      field.removeEventListener("keydown", onKeyDown);
      mount.removeEventListener("mousedown", onMouseDown);
    };
  }, [editor, field, mount]);

  return null;
}

/** Is the caret collapsed at the end of `element`'s text? */
function caretAtEnd(element: HTMLElement): boolean {
  const selection = element.ownerDocument.getSelection();
  if (
    selection === null ||
    !selection.isCollapsed ||
    selection.rangeCount === 0
  ) {
    return false;
  }
  const caret = selection.getRangeAt(0);
  const range = element.ownerDocument.createRange();
  range.selectNodeContents(element);
  range.setStart(caret.endContainer, caret.endOffset);
  return range.toString() === "";
}

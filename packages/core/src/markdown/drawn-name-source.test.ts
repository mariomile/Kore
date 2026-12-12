import { afterEach, describe, expect, it } from "vitest";
import { DEFAULT_VAULT_LAYOUT, setVaultLayout } from "../graph/vault-layout";
import { drawnNameSource } from "./extract";

describe("drawnNameSource", () => {
  afterEach(() => setVaultLayout(DEFAULT_VAULT_LAYOUT));

  it("is the frontmatter title wherever the note carries one", () => {
    const source = "---\ntitle: Weekly sync\n---\nBody\n";
    expect(drawnNameSource(source, "notes/weekly-sync.md")).toBe("frontmatter");
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, noteFileNames: "title" });
    expect(drawnNameSource(source, "Meetings/Weekly sync.md")).toBe(
      "frontmatter",
    );
  });

  it("is the file name in a vault that names files after titles", () => {
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, noteFileNames: "title" });
    // The note Mario could not rename: an Obsidian note whose `#` line is a
    // heading, named by its file.
    expect(
      drawnNameSource(
        "---\ntags: [application]\n---\n",
        "Active/Projects/Job Search 2026/Application Trade Republic - Product Manager.md",
      ),
    ).toBe("fileName");
    expect(drawnNameSource('---\ntitle: "  "\n---\n', "Inbox/Idea.md")).toBe(
      "fileName",
    );
  });

  it("is a title line to write in a slug vault, and for a day", () => {
    expect(
      drawnNameSource("Body\n", "notes/01hv3xq7c2dm8k4t9w5e6r1n98.md"),
    ).toBe("titleLine");
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, noteFileNames: "title" });
    expect(drawnNameSource("", "daily/2026-12-12.md")).toBe("titleLine");
  });
});

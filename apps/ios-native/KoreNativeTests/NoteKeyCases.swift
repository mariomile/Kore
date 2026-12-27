import Foundation
@testable import Kore_Native

/// What each key must leave, one table for the rules themselves and for both
/// editors on their real text views, so the iPhone and the Mac can't drift
/// apart. `‸` is the caret, `⟦ ⟧` a selection. The expected text is the matrix
/// in Kore's editor use cases (Tauri first, Craft where it is silent), never
/// what the code happens to do.
struct NoteKeyCase {
    /// A paste: what it leaves, and what one Undo gives back, the words as
    /// they came. No `gives` when nothing more is made of them.
    struct Paste {
        let id: String, start: String, pasted: String, lands: String, gives: String?
    }

    /// Numbers written in the words of what is pasted become real ones.
    static let pastes = [
        Paste(id: "PST-30 an answer", start: "a\n\n‸", pasted: "**1. Pack**\n\nA coat.\n\n**2. Go**\n\nBy train.",
              lands: "a\n\n**1. Pack**\n\nA coat.\n\n**2. Go**\n\nBy train.‸", gives: "a\n\n1. **Pack**\n\n   A coat.\n\n2. **Go**\n\n   By train.‸"),
        Paste(id: "PST-30 only its first number is real", start: "a\n\n‸", pasted: "1. **Pack**\n\nA coat.\n\n**2. Go**",
              lands: "a\n\n1. **Pack**\n\nA coat.\n\n**2. Go**‸", gives: "a\n\n1. **Pack**\n\n   A coat.\n\n2. **Go**‸"),
        Paste(id: "PST-30 in an empty bullet", start: "- Trip\n  - ‸\n- Next", pasted: "**1. Pack**\n\nA coat.\n\n**2. Go**",
              lands: "- Trip\n  - **1. Pack**\n\n    A coat.\n\n    **2. Go**‸\n- Next", gives: "- Trip\n  1. **Pack**\n\n     A coat.\n\n  2. **Go**‸\n- Next"),
        Paste(id: "PST-30 in an empty numbered item", start: "1. a\n2. ‸", pasted: "**1. Pack**\n\nA coat.\n\n**2. Go**",
              lands: "1. a\n2. **1. Pack**\n\n   A coat.\n\n   **2. Go**‸", gives: "1. a\n2. **Pack**\n\n   A coat.\n\n3. **Go**‸"),
        Paste(id: "PST-30 between two items", start: "1. a\n2. ‸\n3. b", pasted: "1) c\n2) d",
              lands: "1. a\n2. 1) c\n   2) d‸\n3. b", gives: "1. a\n2. c\n3. d‸\n4. b"),
        Paste(id: "PST-30 with brackets", start: "a\n‸", pasted: "1) b\n2) c\n", lands: "a\n1) b\n2) c\n‸", gives: "a\n1. b\n2. c\n‸"),
        Paste(id: "PST-31 what was there stays", start: "- Trip\n  - ‸\n\n    Old words", pasted: "1) b\n2) c",
              lands: "- Trip\n  - 1) b\n    2) c‸\n\n    Old words", gives: "- Trip\n  1. b\n  2. c‸\n\n    Old words"),
        Paste(id: "PST-30 over a whole block", start: "- a\n⟦- b\n⟧- c", pasted: "1) x\n2) y",
              lands: "- a\n- 1) x\n  2) y‸\n- c", gives: "- a\n1. x\n2. y‸\n- c"),
        Paste(id: "PST-31 one number is no count", start: "a\n\n‸", pasted: "1) b\nc", lands: "a\n\n1) b\nc‸", gives: nil),
        Paste(id: "PST-31 nor is one that starts later", start: "1. a\n\n‸", pasted: "2) b\n3) c", lands: "1. a\n\n2) b\n3) c‸", gives: nil),
        Paste(id: "PST-31 numbered titles stay titles", start: "a\n\n‸", pasted: "## 1. Pack\n\nA coat.\n\n## 2. Go", lands: "a\n\n## 1. Pack\n\nA coat.\n\n## 2. Go‸", gives: nil),
        Paste(id: "PST-31 so do tasks and quotes", start: "a\n\n‸", pasted: "- [ ] 1) b\n- [ ] 2) c\n\n> 1) d\n> 2) e", lands: "a\n\n- [ ] 1) b\n- [ ] 2) c\n\n> 1) d\n> 2) e‸", gives: nil),
        Paste(id: "PST-31 code is code", start: "a\n\n‸", pasted: "```\n1) b\n2) c\n```", lands: "a\n\n```\n1) b\n2) c\n```‸", gives: nil),
        Paste(id: "PST-31 after words the first line is theirs", start: "See ‸", pasted: "1) b\n2) c", lands: "See 1) b\n2) c‸", gives: nil),
        Paste(id: "PST-31 a real list is one already", start: "a\n\n‸", pasted: "1. b\n2. c", lands: "a\n\n1. b\n2. c‸", gives: nil),
    ]

    /// What a mark over the words selected leaves in the file.
    static let marks: [(start: String, kind: InlineFormat, gives: String)] = [
        ("- on⟦e\n- two\n\nthr⟧ee\n", .bold, "- on**e**\n- **two**\n\n**thr**ee\n"),
        ("on**⟦e**\n\n**thr⟧**ee\n", .bold, "one\n\nthree\n"),
        ("a ⟦b\n\n```\nlet x\n```\n\nc⟧ d\n", .italic, "a *b*\n\n```\nlet x\n```\n\n*c* d\n"),
        ("a\n\n| ⟦b | c⟧ |\n| - | - |\n\nd\n", .highlight, "a\n\n| ==b== | ==c== |\n| - | - |\n\nd\n"),
    ]

    enum Key: Equatable {
        case enter, lineBreak, backspace, forwardDelete, tab, backtab, numbers
        case type(String)
        /// Picked in the slash menu, its `/query` typed already.
        case pick(SlashCommand)
    }

    let id: String, start: String, keys: [Key], expect: String

    init(_ id: String, _ start: String, _ keys: Key..., gives expect: String) {
        self.id = id; self.start = start; self.keys = keys; self.expect = expect
    }

    static func parse(_ marked: String) -> (text: String, selection: NSRange) {
        let text = NSMutableString(string: marked)
        let caret = text.range(of: "‸"), open = text.range(of: "⟦")
        if open.location != NSNotFound {
            text.deleteCharacters(in: open)
            let close = text.range(of: "⟧")
            text.deleteCharacters(in: close)
            return (text as String, NSRange(location: open.location, length: close.location - open.location))
        }
        text.deleteCharacters(in: caret)
        return (text as String, NSRange(location: caret.location, length: 0))
    }

    static func mark(_ text: String, _ selection: NSRange) -> String {
        let marked = NSMutableString(string: text)
        guard selection.length > 0 else { marked.insert("‸", at: selection.location); return marked as String }
        marked.insert("⟧", at: NSMaxRange(selection))
        marked.insert("⟦", at: selection.location)
        return marked as String
    }

    private static let table = "| a | b |\n|---|---|\n| 1 | 2 |"

    static let all = [enter, leaving, backspace, besideTables, itemText, numbers, tab, typing, over, quotes, ids, code, windows, picks].flatMap { $0 }

    static let enter = [
        NoteKeyCase("RET-01", "abc‸", .enter, gives: "abc\n‸"),
        NoteKeyCase("RET-02", "ab‸c", .enter, gives: "ab\n‸c"),
        NoteKeyCase("RET-03", "‸abc", .enter, gives: "\n‸abc"),
        NoteKeyCase("RET-04", "‸", .enter, gives: "\n‸"),
        NoteKeyCase("RET-05", "- a‸", .enter, gives: "- a\n- ‸"),
        NoteKeyCase("RET-06", "- a‸b", .enter, gives: "- a\n- ‸b"),
        NoteKeyCase("RET-07", "- ‸a", .enter, gives: "- \n- ‸a"),
        NoteKeyCase("RET-10", "* a‸", .enter, gives: "* a\n* ‸"),
        NoteKeyCase("RET-11", "+ a‸", .enter, gives: "+ a\n+ ‸"),
        NoteKeyCase("RET-12", "- [ ] a‸", .enter, gives: "- [ ] a\n- [ ] ‸"),
        NoteKeyCase("RET-13", "- [x] a‸", .enter, gives: "- [x] a\n- [ ] ‸"),
        NoteKeyCase("RET-13 in progress", "- [/] a‸", .enter, gives: "- [/] a\n- [ ] ‸"),
        NoteKeyCase("RET-13 cancelled", "- [-] a‸", .enter, gives: "- [-] a\n- [ ] ‸"),
        NoteKeyCase("RET-13 deferred", "- [>] a‸", .enter, gives: "- [>] a\n- [ ] ‸"),
        NoteKeyCase("RET-16", "+ [ ] a‸", .enter, gives: "+ [ ] a\n+ [ ] ‸"),
        NoteKeyCase("RET-17", "1. a‸", .enter, gives: "1. a\n2. ‸"),
        NoteKeyCase("RET-18", "1. a‸\n2. b", .enter, gives: "1. a\n2. ‸\n3. b"),
        NoteKeyCase("RET-18 past nine", "8. a‸\n9. b\n10. c", .enter, gives: "8. a\n9. ‸\n10. b\n11. c"),
        NoteKeyCase("RET-19", "1. ‸a", .enter, gives: "1. \n2. ‸a"),
        NoteKeyCase("RET-22", "1) a‸", .enter, gives: "1) a\n‸"),
        NoteKeyCase("RET-23", "## Plan‸", .enter, gives: "## Plan\n- ‸"),
        NoteKeyCase("RET-25", "## Pl‸an", .enter, gives: "## Pl\n‸an"),
        NoteKeyCase("RET-26", "## ‸Plan", .enter, gives: "\n## ‸Plan"),
        NoteKeyCase("RET-26 under words", "a\n\n## ‸Plan", .enter, gives: "a\n\n\n## ‸Plan"),
        NoteKeyCase("RET-26 the title under its properties", "---\nstatus: open\n---\n# ‸Plan\n\n- a", .enter,
                    gives: "---\nstatus: open\n---\n\n\n# ‸Plan\n\n- a"),
        NoteKeyCase("RET-28-h1", "# Plan‸", .enter, gives: "# Plan\n- ‸"),
        NoteKeyCase("RET-28-h6", "###### Plan‸", .enter, gives: "###### Plan\n- ‸"),
        NoteKeyCase("RET-28-h7", "####### Plan‸", .enter, gives: "####### Plan\n‸"),
        NoteKeyCase("RET-33", "```swift‸", .enter, gives: "```swift\n‸"),
        NoteKeyCase("RET-34", "```\nlet a = 1‸", .enter, gives: "```\nlet a = 1\n‸"),
        NoteKeyCase("RET-34 a list", "```\n- x‸", .enter, gives: "```\n- x\n‸"),
        NoteKeyCase("RET-34 a table", "```\n\(table)‸\n```", .enter, gives: "```\n\(table)\n‸\n```"),
        NoteKeyCase("RET-36", "```\ncode\n```‸", .enter, gives: "```\ncode\n```\n‸"),
        NoteKeyCase("RET-37 at a row's end", "\(table)‸", .enter, gives: "\(table)\n‸"),
        NoteKeyCase("RET-37 over the empty last line", "\(table)‸\n", .enter, gives: "\(table)\n‸"),
        NoteKeyCase("RET-37 in a row", "| a ‸| b |\n|---|---|\n| 1 | 2 |", .enter, gives: "\(table)\n‸"),
        NoteKeyCase("RET-37 in its dashes", "| a | b |\n|--‸-|---|\n| 1 | 2 |", .enter, gives: "\(table)\n‸"),
        NoteKeyCase("RET-37 over words", "| a ‸| b |\n|---|---|\n| 1 | 2 |\n\nx", .enter, gives: "\(table)\n\n‸\nx"),
        NoteKeyCase("RET-40", "text\n\n---‸", .enter, gives: "text\n\n---\n‸"),
        NoteKeyCase("RET-41", "- a‸", .lineBreak, gives: "- a\n  ‸"),
        NoteKeyCase("RET-41 a task", "- [ ] a‸b", .lineBreak, gives: "- [ ] a\n      ‸b"),
        NoteKeyCase("RET-41 twice", "- a‸", .lineBreak, .type("b"), .lineBreak, gives: "- a\n  b\n  ‸"),
        NoteKeyCase("RET-41 a heading", "a\n\n# ‸Plan", .lineBreak, gives: "a\n\n\n# ‸Plan"),
        NoteKeyCase("RET-41 words", "a‸", .lineBreak, gives: "a\n‸"),
        NoteKeyCase("RET-42", "- ⟦a⟧b", .enter, gives: "- \n- ‸b"),
        NoteKeyCase("LST-04", "5. a‸", .enter, gives: "5. a\n6. ‸"),
        NoteKeyCase("LST-05", "1. a\n3. b‸", .enter, gives: "1. a\n2. b\n3. ‸"),
        NoteKeyCase("LST-19 over a blank line", "1. a‸\n\n2. b\n\n3. c", .enter, gives: "1. a\n2. ‸\n\n3. b\n\n4. c"),
        NoteKeyCase("LST-19 over an item's text", "- t\n  1. a‸\n\n     text\n\n  2. b\n\n  3. c", .enter,
                    gives: "- t\n  1. a\n  2. ‸\n\n     text\n\n  3. b\n\n  4. c"),
        NoteKeyCase("LST-19 over code in it", "1. a‸\n   ```\n\n1. x\n   ```\n\n2. b", .enter, gives: "1. a\n2. ‸\n   ```\n\n1. x\n   ```\n\n3. b"),
        NoteKeyCase("LST-21 a year is a word", "- a\n\n  1999. b\n- c‸", .enter, gives: "- a\n\n  1999. b\n- c\n- ‸"),
        NoteKeyCase("LST-20 whatever the first one starts at", "5. a‸\n\n1. b\n2. c", .enter, gives: "5. a\n6. ‸\n\n1. b\n2. c"),
        NoteKeyCase("LST-21 a number in an item far away", "- a\n\n  12. b\n- c‸", .enter, gives: "- a\n\n  12. b\n- c\n- ‸"),
        NoteKeyCase("LST-21 an answer further down", "- a‸\n  - x\n\n    p\n\n    2. b\n\n    q\n\n    3. c", .enter, gives: "- a\n- ‸\n  - x\n\n    p\n\n    2. b\n\n    q\n\n    3. c"),
        NoteKeyCase("LST-20 one that starts again", "1. a\n2. b‸\n\n1. c\n2. d", .enter, gives: "1. a\n2. b\n3. ‸\n\n1. c\n2. d"),
        NoteKeyCase("LST-20 words at the margin end it", "1. a‸\n\nText\n\n2. b", .enter, gives: "1. a\n2. ‸\n\nText\n\n2. b"),
        NoteKeyCase("LST-14", "- a\n* b\n+ c‸", .enter, gives: "- a\n* b\n+ c\n+ ‸"),
    ]

    static let leaving = [
        NoteKeyCase("RET-08", "- ‸", .enter, gives: "‸"),
        NoteKeyCase("RET-09", "- a\n\t- ‸", .enter, gives: "- a\n- ‸"),
        NoteKeyCase("RET-14", "- [ ] ‸", .enter, gives: "‸"),
        NoteKeyCase("RET-15", "- [ ] a\n\t- [ ] ‸", .enter, gives: "- [ ] a\n- [ ] ‸"),
        NoteKeyCase("RET-20", "1. a\n2. ‸", .enter, gives: "1. a\n\n‸"),
        NoteKeyCase("RET-21", "1. a\n\t1. ‸", .enter, gives: "1. a\n2. ‸"),
        NoteKeyCase("RET-27", "## ‸", .enter, gives: "‸"),
        NoteKeyCase("RET-35", "```\na‸\n```\nb", .enter, .enter, .enter, gives: "```\na\n```\n\n‸\nb"),
        NoteKeyCase("RET-34 in an item", "- a\n  ```\n  x‸\n  ```", .enter, gives: "- a\n  ```\n  x\n  ‸\n  ```"),
        NoteKeyCase("RET-34 in an item, before its first letter", "- a\n  ```\n  ‸x\n  ```", .enter, gives: "- a\n  ```\n\n  ‸x\n  ```"),
        NoteKeyCase("RET-34 in an item, a new block", "- a\n  ```‸", .enter, gives: "- a\n  ```\n  ‸"),
        NoteKeyCase("RET-35 in an item", "- a\n  ```\n  x‸\n  ```\n- b", .enter, .enter, .enter, gives: "- a\n  ```\n  x\n  ```\n\n  ‸\n- b"),
        NoteKeyCase("RET-36 in an item", "- a\n  ```\n  x\n  ```‸", .enter, gives: "- a\n  ```\n  x\n  ```\n  ‸"),
        NoteKeyCase("RET-35 two stay in it", "```\na‸\n```\nb", .enter, .enter, gives: "```\na\n\n‸\n```\nb"),
    ]

    static let backspace = [
        NoteKeyCase("BSP-01", "ab‸", .backspace, gives: "a‸"),
        NoteKeyCase("BSP-02", "a\n‸b", .backspace, gives: "a‸b"),
        NoteKeyCase("BSP-03", "- ‸a", .backspace, gives: "‸a"),
        NoteKeyCase("BSP-04", "- ‸", .backspace, gives: "‸"),
        NoteKeyCase("BSP-05", "- a\n\t- ‸b", .backspace, gives: "- a\n- ‸b"),
        NoteKeyCase("BSP-05 with what is under it", "- a\n  - ‸b\n    - c", .backspace, gives: "- a\n- ‸b\n  - c"),
        NoteKeyCase("BSP-06", "- [ ] ‸a", .backspace, gives: "‸a"),
        NoteKeyCase("BSP-07", "- [x] ‸a", .backspace, gives: "‸a"),
        NoteKeyCase("BSP-08", "2. ‸b", .backspace, gives: "‸b"),
        NoteKeyCase("BSP-09", "1. a\n2. ‸b\n3. c", .backspace, gives: "1. a\n‸b\n3. c"),
        NoteKeyCase("BSP-10", "## ‸Plan", .backspace, gives: "‸Plan"),
        NoteKeyCase("BSP-11", "#‸# Plan", .backspace, gives: "‸# Plan"),
        NoteKeyCase("BSP-12", "> ‸a", .backspace, gives: "‸a"),
        NoteKeyCase("BSP-13", "> [!note]\n> ‸a", .backspace, gives: "> [!note]\n‸a"),
        NoteKeyCase("BSP-14", "```\n‸x\n```", .backspace, gives: "```\n‸x\n```"),
        NoteKeyCase("BSP-14 in it", "```\nx\n‸y\n```", .backspace, gives: "```\nx‸y\n```"),
        NoteKeyCase("BSP-14 in an item", "- a\n  ```\n  x\n  ‸y\n  ```", .backspace, gives: "- a\n  ```\n  x‸y\n  ```"),
        NoteKeyCase("BSP-14 in an item, the first line", "- a\n  ```\n  ‸x\n  ```", .backspace, gives: "- a\n  ```\n  ‸x\n  ```"),
        NoteKeyCase("BSP-14 in an item, the code's own spaces", "- a\n  ```\n    ‸x\n  ```", .backspace, gives: "- a\n  ```\n   ‸x\n  ```"),
        NoteKeyCase("BSP-15 in an item", "- a\n  ```\n  ‸\n  ```", .backspace, gives: "- a\n  ‸"),
        NoteKeyCase("BSP-14 forward, in an item", "- a\n  ```\n  x‸\n  y\n  ```", .forwardDelete, gives: "- a\n  ```\n  x‸y\n  ```"),
        NoteKeyCase("BSP-14 a dash", "```\n- ‸x\n```", .backspace, gives: "```\n-‸x\n```"),
        NoteKeyCase("BSP-14 under it", "```\nx\n```\n‸y", .backspace, gives: "```\nx\n```\n‸y"),
        NoteKeyCase("BSP-15", "```\n‸\n```", .backspace, gives: "‸"),
        NoteKeyCase("BSP-18", "‸a", .backspace, gives: "‸a"),
        NoteKeyCase("BSP-22", "a😀‸", .backspace, gives: "a‸"),
        NoteKeyCase("BSP-25", "a‸\n- b", .forwardDelete, gives: "a‸b"),
        NoteKeyCase("BSP-25 a number", "1. a‸\n2. b\n3. c", .forwardDelete, gives: "1. a‸b\n2. c"),
        NoteKeyCase("LST-01", "1. a\n⟦2. b\n⟧3. c", .backspace, gives: "1. a\n‸2. c"),
    ]

    /// A table's rows and cells stay whole under every delete, and a letter
    /// typed after one is where the caret shows: in a cell, or out of the table.
    static let besideTables = [
        NoteKeyCase("BSP-29 the note's empty last line", "\(table)\n‸", .backspace, gives: inLastCell),
        NoteKeyCase("BSP-29 then a letter", "\(table)\n‸", .backspace, .type("x"), gives: "| a | b |\n|---|---|\n| 1 | 2x‸ |"),
        NoteKeyCase("BSP-29 past the break", "\(table)\n\n‸", .backspace, gives: inLastCell),
        NoteKeyCase("BSP-29 over words", "\(table)\n\n‸\nx", .backspace, gives: "\(inLastCell)\n\nx"),
        NoteKeyCase("BSP-29 on the break", "\(table)\n‸\nx", .backspace, gives: "\(inLastCell)\n\nx"),
        NoteKeyCase("BSP-29 takes Return back", "| a‸ | b |\n|---|---|\n| 1 | 2 |\n\nx", .enter, .backspace, gives: "\(inLastCell)\n\nx"),
        NoteKeyCase("BSP-29 an empty last cell", "| a | b |\n|---|---|\n|  |  |\n‸", .backspace, gives: "| a | b |\n|---|---|\n|  | ‸ |"),
        NoteKeyCase("BSP-29 a table with only its header", "| a | b |\n|---|---|\n‸", .backspace, gives: "| a | b‸ |\n|---|---|"),
        NoteKeyCase("BSP-29 in an item", "- x\n\n  | a |\n  |---|\n  | 1 |\n  ‸", .backspace, gives: "- x\n\n  | a |\n  |---|\n  | 1‸ |"),
        NoteKeyCase("BSP-29 no closing pipe", "| a | b\n|---|---\n| 1 | 2\n‸", .backspace, gives: "| a | b\n|---|---\n| 1 | 2‸"),
        NoteKeyCase("BSP-29 a row with an id", "\(table) ^ab12cd\n\n‸\nx", .backspace, .type("y"), gives: "| a | b |\n|---|---|\n| 1 | 2y‸ | ^ab12cd\n\nx"),
        NoteKeyCase("BSP-29 the first of two empty lines", "\(table)\n‸\n\n- x", .backspace, .backspace, gives: "| a | b |\n|---|---|\n| 1 | ‸ |\n\n- x"),
        NoteKeyCase("BSP-29 the first of two at the end", "\(table)\n‸\n", .backspace, gives: "\(inLastCell)\n"),
        NoteKeyCase("BSP-29 the only empty line", "\(table)\n‸\nx", .backspace, gives: "\(inLastCell)\n\nx"),
        NoteKeyCase("BSP-30 words under a table", "\(table)\n\n‸x", .backspace, gives: "\(inLastCell)\n\nx"),
        NoteKeyCase("BSP-30 right under it", "\(table)\n‸x", .backspace, gives: "\(inLastCell)\nx"),
        NoteKeyCase("BSP-30 an empty line goes first", "\(table)\n\n\n‸x", .backspace, gives: "\(table)\n\n‸x"),
        NoteKeyCase("BSP-30 an item under a table", "\(table)\n\n- ‸x", .backspace, .backspace, gives: "\(inLastCell)\n\nx"),
        NoteKeyCase("BSP-30 two tables", "\(table)\n\n| ‸c |\n|---|", .backspace, gives: "\(table)\n\n| ‸c |\n|---|"),
        NoteKeyCase("BSP-31 a table in code is code", "```\n\(table)\n‸\n```", .backspace, gives: "```\n\(table)‸\n```"),
        NoteKeyCase("BSP-19", "| a |‸ b |\n|---|---|\n| 1 | 2 |", .backspace, gives: "| a‸ | b |\n|---|---|\n| 1 | 2 |"),
        NoteKeyCase("BSP-19 at the words", "| a | ‸b |\n|---|---|\n| 1 | 2 |", .backspace, .type("x"), gives: "| ax‸ | b |\n|---|---|\n| 1 | 2 |"),
        NoteKeyCase("BSP-19 a row's first cell", "| a | b |\n|---|---|\n| ‸1 | 2 |", .backspace, gives: "| a | b‸ |\n|---|---|\n| 1 | 2 |"),
        NoteKeyCase("BSP-19 the table's first cell", "x\n\n| ‸a | b |\n|---|---|\n| 1 | 2 |", .backspace, .backspace, gives: "x\n\n| ‸a | b |\n|---|---|\n| 1 | 2 |"),
        NoteKeyCase("BSP-19 an empty line over the table", "x\n\n\n| ‸a |\n|---|", .backspace, gives: "x\n\n| ‸a |\n|---|"),
        NoteKeyCase("BSP-19 at words set to the right", "| a | b |\n|---|--:|\n| 1 |    ‸2 |", .backspace, gives: "| a | b |\n|---|--:|\n| 1‸ |    2 |"),
        NoteKeyCase("BSP-19 a space in an empty cell", "| ‸ |\n|---|", .type(" "), .backspace, gives: "| ‸ |\n|---|"),
        NoteKeyCase("BSP-19 a pipe after a backslash that is a letter", "|a\\\\‸|b|\n|---|---|", .backspace, gives: "|a‸|b|\n|---|---|"),
        NoteKeyCase("BSP-19 the words after a backslash", "|a\\x‸|b|\n|---|---|", .backspace, gives: "|a‸|b|\n|---|---|"),
        NoteKeyCase("BSP-19 under a row of one pipe", "| a |\n|---|\n|\n| ‸1 |", .backspace, .backspace, gives: "| a |\n|---|\n|\n| ‸1 |"),
        NoteKeyCase("BSP-19 the last dash", "| a |\n|-‸|", .backspace, gives: "| a |\n|‸-|"),
        NoteKeyCase("BSP-19 a pipe that is a letter", "| a\\|‸ | b |\n|---|---|", .backspace, gives: "| a‸ | b |\n|---|---|"),
        NoteKeyCase("BSP-19 a row begun by hand", "\(table)\n|‸", .backspace, gives: "\(table)\n‸"),
        NoteKeyCase("BSP-32 Delete at a cell's end", "| a‸ | b |\n|---|---|\n| 1 | 2 |", .forwardDelete, .forwardDelete, .forwardDelete, gives: "| a‸ | b |\n|---|---|\n| 1 | 2 |"),
        NoteKeyCase("BSP-32 at a row's end", "| a | b‸ |\n|---|---|\n| 1 | 2 |", .forwardDelete, .forwardDelete, .forwardDelete, gives: "| a | b‸ |\n|---|---|\n| 1 | 2 |"),
        NoteKeyCase("BSP-32 after the last pipe", "\(table)‸\n\nx", .forwardDelete, gives: "\(table)‸\n\nx"),
        NoteKeyCase("BSP-32 in a cell's words", "| ‸ab | b |\n|---|---|", .forwardDelete, gives: "| ‸b | b |\n|---|---|"),
        NoteKeyCase("BSP-32 before the first pipe", "‸| ab | b |\n|---|---|", .forwardDelete, gives: "| ‸b | b |\n|---|---|"),
        NoteKeyCase("BSP-32 a pipe that is a letter", "| a‸\\| | b |\n|---|---|", .forwardDelete, gives: "| a‸ | b |\n|---|---|"),
        NoteKeyCase("BSP-33 Delete over a table", "x‸\n\n\(table)", .forwardDelete, .forwardDelete, gives: "x‸\n\n\(table)"),
        NoteKeyCase("BSP-33 right over it", "x‸\n\(table)", .forwardDelete, gives: "x‸\n\(table)"),
        NoteKeyCase("BSP-33 an empty line goes first", "x‸\n\n\n\(table)", .forwardDelete, .forwardDelete, gives: "x‸\n\n\(table)"),
        NoteKeyCase("BSP-33 on an empty line", "x\n\n‸\n\(table)", .forwardDelete, gives: "x\n\n| ‸a | b |\n|---|---|\n| 1 | 2 |"),
        NoteKeyCase("BSP-33 the note's empty first line", "‸\n\(table)", .forwardDelete, gives: "| ‸a | b |\n|---|---|\n| 1 | 2 |"),
        NoteKeyCase("BSP-33 an empty line in an item", "- x\n\n  y\n\n\n  ‸\n  | a |\n  |---|", .forwardDelete, gives: "- x\n\n  y\n\n\n  | ‸a |\n  |---|"),
        NoteKeyCase("BSP-33 over a table, words with an id", "x‸ ^ab12cd\n\n| a |\n|---|", .forwardDelete, .forwardDelete, gives: "x‸ ^ab12cd\n\n| a |\n|---|"),
    ]

    private static let inLastCell = "| a | b |\n|---|---|\n| 1 | 2‸ |"

    /// An item's own text, set in under its first line, is in the item for every key.
    static let itemText = [
        NoteKeyCase("ITM-01 Return at its end", "- a\n\n  b‸", .enter, gives: "- a\n\n  b\n  ‸"),
        NoteKeyCase("ITM-01 over more of it", "- a\n\n  b‸\n\n  c", .enter, gives: "- a\n\n  b\n\n  ‸\n  c"),
        NoteKeyCase("ITM-01 over the next item", "1. a\n\n   b‸\n2. c", .enter, gives: "1. a\n\n   b\n\n   ‸\n2. c"),
        NoteKeyCase("ITM-02 Return in its words", "- a\n\n  b‸c", .enter, gives: "- a\n\n  b\n  ‸c"),
        NoteKeyCase("ITM-03 Return at its start", "- a\n\n  ‸b", .enter, gives: "- a\n\n\n  ‸b"),
        NoteKeyCase("ITM-04 Return on an empty line", "- a\n\n  b\n  ‸", .enter, gives: "- a\n\n  b\n\n‸"),
        NoteKeyCase("ITM-04 one level at a time", "- a\n  1. b\n\n     c\n     ‸", .enter, gives: "- a\n  1. b\n\n     c\n\n  ‸"),
        NoteKeyCase("ITM-04 twice", "- a\n  1. b\n\n     c‸", .enter, .enter, .enter, .type("d"), gives: "- a\n  1. b\n\n     c\n\nd‸"),
        NoteKeyCase("ITM-05 Backspace takes Return back", "- a\n\n  b‸\n\n  c", .enter, .backspace, gives: "- a\n\n  b‸\n\n  c"),
        NoteKeyCase("ITM-05 at the note's end", "- a\n\n  b‸", .enter, .backspace, gives: "- a\n\n  b‸"),
        NoteKeyCase("ITM-06 Backspace, the item's last text", "- a\n\n    ‸b\n- c", .backspace, gives: "- a\n\n‸b\n- c"),
        NoteKeyCase("ITM-06 out of a nested item", "- a\n  - b\n\n    ‸c", .backspace, gives: "- a\n  - b\n\n  ‸c"),
        NoteKeyCase("ITM-06 then up to the words above", "- a\n\n  ‸b", .backspace, .backspace, gives: "- a‸b"),
        NoteKeyCase("ITM-07 Backspace over more text", "- a\n\n  ‸b\n\n  c", .backspace, gives: "- a‸b\n\n  c"),
        NoteKeyCase("ITM-07 right under the item", "- a\n  ‸b", .backspace, gives: "- a‸b"),
        NoteKeyCase("ITM-07 an empty line above it", "- a\n\n\n  ‸b", .backspace, gives: "- a\n\n  ‸b"),
        NoteKeyCase("ITM-07 never into code", "- a\n  ```\n  x\n  ```\n\n  ‸b\n\n  c", .backspace, gives: "- a\n  ```\n  x\n  ```\n\n‸b\n\nc"),
        NoteKeyCase("ITM-07 a Windows newline", "- a\r\n  ‸b", .backspace, gives: "- a‸b"),
        NoteKeyCase("ITM-08 Backspace in its words", "- a\n\n  b‸c", .backspace, gives: "- a\n\n  ‸c"),
        NoteKeyCase("ITM-09 Tab into the item above", "- a\n\nb‸", .tab, gives: "- a\n\n  b‸"),
        NoteKeyCase("ITM-09 into a numbered one", "10. a\n\nb‸\n\n11. c", .tab, gives: "10. a\n\n    b‸\n\n11. c"),
        NoteKeyCase("ITM-09 into a nested one", "- a\n\t- b\n\n\tc‸", .tab, gives: "- a\n\t- b\n\n\t  c‸"),
        NoteKeyCase("ITM-09 into a task, under its box", "- [ ] a\n\nb‸", .tab, gives: "- [ ] a\n\n  b‸"),
        NoteKeyCase("ITM-09 the lines right under it too", "- a\n\nb‸\nc\n\nd", .tab, gives: "- a\n\n  b‸\n  c\n\nd"),
        NoteKeyCase("ITM-09 the list counts on", "1. a\n\nb‸\n\n3. c\n\n4. d", .tab, gives: "1. a\n\n   b‸\n\n2. c\n\n3. d"),
        NoteKeyCase("ITM-09 every line selected", "- a\n\n⟦b\n\nc⟧\n\nd", .tab, gives: "- a\n\n⟦  b\n\n  c⟧\n\nd"),
        NoteKeyCase("ITM-10 no item right above", "- a\n\nb\n\nc‸", .tab, gives: "- a\n\nb\n\nc‸"),
        NoteKeyCase("ITM-10 right under an item, its text already", "- a\nb‸", .tab, gives: "- a\nb‸"),
        NoteKeyCase("ITM-10 in already", "- a\n\n  b‸", .tab, gives: "- a\n\n  b‸"),
        NoteKeyCase("ITM-11 Shift-Tab takes it out", "- a\n\n  b‸\n- c", .backtab, gives: "- a\n\nb‸\n- c"),
        NoteKeyCase("ITM-11 with the text after it", "- a\n\n  b‸\n\n  c\n  - d\n    e\n- f", .backtab, gives: "- a\n\nb‸\n\nc\n- d\n  e\n- f"),
        NoteKeyCase("ITM-11 right under the item", "- a\n  b‸", .backtab, gives: "- a\n\nb‸"),
        NoteKeyCase("ITM-11 one level", "- a\n\t- b\n\n\t    ⟦c⟧", .backtab, gives: "- a\n\t- b\n\n\t⟦c⟧"),
        NoteKeyCase("ITM-11 tabs and spaces mixed", "- a\n\n  b‸\n\t- c\n\t\t- d", .backtab, gives: "- a\n\nb‸\n- c\n\t- d"),
        NoteKeyCase("ITM-12 words set in under no item", "a\n\n  b‸", .backtab, gives: "a\n\n  b‸"),
        NoteKeyCase("ITM-13 in and out", "- a\n\nb‸", .tab, .backtab, gives: "- a\n\nb‸"),
        NoteKeyCase("ITM-13 several lines", "- a\n\n⟦b\n\nc⟧", .tab, .backtab, gives: "- a\n\n⟦b\n\nc⟧"),
        NoteKeyCase("ITM-14 a title goes in", "- a\n\n## b‸", .tab, gives: "- a\n\n  ## b‸"),
        NoteKeyCase("ITM-14 right under the item", "- a\n## b‸\n\nc", .tab, gives: "- a\n  ## b‸\n\nc"),
        NoteKeyCase("ITM-14 under a numbered one", "1. a\n\n## b‸", .tab, gives: "1. a\n\n   ## b‸"),
        NoteKeyCase("ITM-14 under a nested one", "- a\n\t- b\n\n\t## c‸", .tab, gives: "- a\n\t- b\n\n\t  ## c‸"),
        NoteKeyCase("ITM-14 over what is in already", "- a\n\n  b\n\n## c‸", .tab, gives: "- a\n\n  b\n\n  ## c‸"),
        NoteKeyCase("ITM-14 in already", "- a\n\n  ## b‸", .tab, gives: "- a\n\n  ## b‸"),
        NoteKeyCase("ITM-14 words between", "- a\n\nb\n\n## c‸", .tab, gives: "- a\n\nb\n\n## c‸"),
        NoteKeyCase("ITM-15 a quote, all its lines", "- a\n\n> b‸\n> c\n\nd", .tab, gives: "- a\n\n  > b‸\n  > c\n\nd"),
        NoteKeyCase("ITM-15 from its last line", "- a\n\n> b\n> c‸", .tab, gives: "- a\n\n  > b\n  > c‸"),
        NoteKeyCase("ITM-16 words right under an item that is a title", "- ## a\nb‸", .tab, gives: "- ## a\n  b‸"),
        NoteKeyCase("ITM-17 titles, words and quotes together", "- ## a\n⟦b\n\n### c\n\n> d\n\n### e\n\n> f⟧\n\n## g", .tab,
                    gives: "- ## a\n⟦  b\n\n  ### c\n\n  > d\n\n  ### e\n\n  > f⟧\n\n## g"),
        NoteKeyCase("ITM-17 the first one in already", "- a\n\n⟦  b\n\n### c\n\n> d⟧", .tab, gives: "- a\n\n⟦  b\n\n  ### c\n\n  > d⟧"),
        NoteKeyCase("ITM-17 items among them", "- a\n\n⟦## b\n\n- c\n- d\n\ne⟧", .tab, gives: "- a\n\n⟦  ## b\n\n  - c\n  - d\n\n  e⟧"),
        NoteKeyCase("ITM-17 after an item that goes in", "- a\n⟦- b\n\n## c⟧", .tab, gives: "- a\n⟦  - b\n\n  ## c⟧"),
        NoteKeyCase("ITM-17 code, a table and a line", "- a\n\n⟦```\n## x\n```\n\n| b | c |\n|---|---|\n\n---⟧", .tab,
                    gives: "- a\n\n⟦  ```\n  ## x\n  ```\n\n  | b | c |\n  |---|---|\n\n  ---⟧"),
        NoteKeyCase("ITM-17 no item above", "a\n\n⟦## b\n\nc⟧", .tab, gives: "a\n\n⟦## b\n\nc⟧"),
        NoteKeyCase("ITM-18 a title comes out, with what follows it", "- a\n\n  ## b‸\n\n  c\n\nd", .backtab, gives: "- a\n\n## b‸\n\nc\n\nd"),
        NoteKeyCase("ITM-18 a quote, from its last line", "- a\n\n  > b\n  > c‸", .backtab, gives: "- a\n\n> b\n> c‸"),
        NoteKeyCase("ITM-18 words under an item that is a title", "- ## a\n  b‸", .backtab, gives: "- ## a\nb‸"),
        NoteKeyCase("ITM-18 several, items among them", "- a\n\n⟦  ## b\n\n  - c\n\n  d⟧", .backtab, gives: "- a\n\n⟦## b\n\n- c\n\nd⟧"),
        NoteKeyCase("ITM-18 an item keeps its own", "⟦- a\n\n  ## b⟧", .backtab, gives: "⟦- a\n\n  ## b⟧"),
        NoteKeyCase("ITM-19 there and back", "- ## a\n⟦b\n\n### c\n\n> d⟧", .tab, .backtab, gives: "- ## a\n⟦b\n\n### c\n\n> d⟧"),
        NoteKeyCase("ITM-20 Backspace takes a title's mark, not its place", "- a\n\n  ## ‸b", .backspace, gives: "- a\n\n  ‸b"),
        NoteKeyCase("ITM-20 Return after it", "- a\n\n  ## b‸", .enter, gives: "- a\n\n  ## b\n  - ‸"),
        NoteKeyCase("ITM-20 Return in it", "- a\n\n  ## b‸c", .enter, gives: "- a\n\n  ## b\n  ‸c"),
        NoteKeyCase("ITM-20 Return before it", "- a\n\n  ## ‸b", .enter, gives: "- a\n\n\n  ## ‸b"),
        NoteKeyCase("ITM-20 Return on an empty one", "- a\n\n  ## ‸", .enter, gives: "- a\n\n  ‸"),
        NoteKeyCase("ITM-21 an item that is a title: Backspace", "- ## ‸a", .backspace, gives: "- ‸a"),
        NoteKeyCase("ITM-21 Return after it", "- ## a‸", .enter, gives: "- ## a\n- ‸"),
        NoteKeyCase("ITM-21 Return before it", "- ## ‸a", .enter, gives: "- \n- ## ‸a"),
        NoteKeyCase("ITM-21 Return on an empty one", "- ## ‸", .enter, gives: "- ‸"),
    ]

    /// Numbered list, by a button or its shortcut.
    static let numbers = [
        NoteKeyCase("NUM-01 words", "a‸b", .numbers, gives: "1. a‸b"),
        NoteKeyCase("NUM-01 an empty line", "a\n\n‸", .numbers, gives: "a\n\n1. ‸"),
        NoteKeyCase("NUM-01 a number again", "1. a\n2. b‸\n3. c", .numbers, gives: "1. a\nb‸\n3. c"),
        NoteKeyCase("NUM-02 a bullet in a list", "1. a\n- b‸\n2. c", .numbers, gives: "1. a\n2. b‸\n3. c"),
        NoteKeyCase("NUM-02 on over an item's text", "1. a\n\n   text\n\nb‸", .numbers, gives: "1. a\n\n   text\n\n2. b‸"),
        NoteKeyCase("NUM-03 an item's text", "- a\n\n  b‸", .numbers, gives: "- a\n  1. b‸"),
        NoteKeyCase("NUM-04 several lines", "⟦a\n\n- b\nc⟧", .numbers, gives: "⟦1. a\n\n2. b\n3. c⟧"),
        NoteKeyCase("NUM-04 back", "⟦1. a\n2. b⟧", .numbers, gives: "⟦a\nb⟧"),
        NoteKeyCase("NUM-05 never in code", "```\na‸\n```", .numbers, gives: "```\na‸\n```"),
        NoteKeyCase("NUM-05 nor in a table", "| a‸ | b |\n|---|---|\n| 1 | 2 |", .numbers, gives: "| a‸ | b |\n|---|---|\n| 1 | 2 |"),
        NoteKeyCase("NUM-06 a number written in the words", "- t\n  - **1. One‸**\n\n    text", .numbers, gives: "- t\n  1. **One‸**\n\n     text"),
        NoteKeyCase("NUM-06 a number in bold", "**2.** Two‸", .numbers, gives: "2. Two‸"),
        NoteKeyCase("NUM-06 with a bracket", "3) Three‸", .numbers, gives: "3. Three‸"),
        NoteKeyCase("NUM-06 a title", "### 1. One‸", .numbers, gives: "1. One‸"),
        NoteKeyCase("NUM-07 it goes on from the item it is under", "- t\n  1. **One**\n\n     text\n\n     **2. Two‸**\n\n     more\n\n     **3. Three**\n- u", .numbers,
                    gives: "- t\n  1. **One**\n\n     text\n\n  2. **Two‸**\n\n     more\n\n     **3. Three**\n- u"),
        NoteKeyCase("NUM-07 and takes that one along", "- t\n  - **1. One**\n\n    text\n\n    **2. Two‸**\n\n    more", .numbers,
                    gives: "- t\n  1. **One**\n\n     text\n\n  2. **Two‸**\n\n     more"),
        NoteKeyCase("NUM-07 another number is a list of its own", "- t\n  1. One\n\n     5. Five‸", .numbers, gives: "- t\n  1. One\n\n     Five‸"),
        NoteKeyCase("NUM-08 all of a pasted answer", "- t\n⟦  - **1. One**\n\n    text\n\n    **2. Two**\n\n    more\n    - x\n\n    **3. Three**\n\n    end⟧", .numbers,
                    gives: "- t\n⟦  1. **One**\n\n     text\n\n  2. **Two**\n\n     more\n     - x\n\n  3. **Three**\n\n     end⟧"),
        NoteKeyCase("NUM-08 at the margin", "⟦**1. One**\n\ntext\n\n1. x\n2. y\n\n**2. Two**\n\nmore⟧", .numbers,
                    gives: "⟦1. **One**\n\n   text\n\n   1. x\n   2. y\n\n2. **Two**\n\n   more⟧"),
        NoteKeyCase("NUM-08 real numbers in the text", "- t\n⟦  - 1. One\n\n    p\n\n    2. Two\n\n    q\n\n    3. Three⟧", .numbers, gives: "- t\n⟦  1. One\n\n     p\n\n  2. Two\n\n     q\n\n  3. Three⟧"),
        NoteKeyCase("NUM-08 a table in between", "- t\n⟦  - **1. One**\n\n    | a | b |\n    |---|---|\n    | 1 | 2 |\n\n    **2. Two**\n\n    more⟧", .numbers, gives: "- t\n⟦  1. **One**\n\n     | a | b |\n     |---|---|\n     | 1 | 2 |\n\n  2. **Two**\n\n     more⟧"),
        NoteKeyCase("NUM-08 a callout in between", "⟦**1. One**\n\n> [!note] x\n> y\n\n**2. Two**⟧", .numbers, gives: "⟦1. **One**\n\n   > [!note] x\n   > y\n\n2. **Two**⟧"),
        NoteKeyCase("NUM-08 numbered titles", "⟦### 1. One\n\ntext\n\n### 2. Two\n\nmore⟧", .numbers, gives: "⟦1. One\n\n   text\n\n2. Two\n\n   more⟧"),
        NoteKeyCase("NUM-08 bullets among them", "⟦- 1) a\n- b\n  - x\n- c⟧", .numbers, gives: "⟦1. a\n2. b\n   - x\n3. c⟧"),
        NoteKeyCase("NUM-08 one left out", "⟦1) One\n\ntext\n\n3) Three⟧", .numbers, gives: "⟦1. One\n\n   text\n\n2. Three⟧"),
        NoteKeyCase("NUM-04 a number halfway", "⟦a\n2) b\nc⟧", .numbers, gives: "⟦1. a\n2. b\n3. c⟧"),
        NoteKeyCase("NUM-08 a title ends an item", "⟦1) One\n\n## T\n\ntext\n\n2) Two⟧", .numbers, gives: "⟦1. One\n\n## T\n\ntext\n\n2. Two⟧"),
        NoteKeyCase("NUM-08 a year is no number", "⟦1) One\n\n1999. It was\n\n2) Two⟧", .numbers, gives: "⟦1. One\n\n   1999. It was\n\n2. Two⟧"),
        NoteKeyCase("NUM-09 the text under a bullet stays under its words", "- a‸\n\n  b\n  - c", .numbers, gives: "1. a‸\n\n   b\n   - c"),
        NoteKeyCase("NUM-09 so does the text in a selection", "⟦- a\n\n  b\n  - c\n\n    d\n- e⟧", .numbers, gives: "⟦1. a\n\n   b\n   1. c\n\n      d\n2. e⟧"),
        NoteKeyCase("NUM-09 text whose item isn't selected", "- a\n\n⟦  b\n\n  c⟧", .numbers, gives: "- a\n⟦  1. b\n\n  2. c⟧"),
        NoteKeyCase("NUM-08 with its first number an item already", "- t\n⟦  1. **One**\n\n     text\n\n     **2. Two**⟧", .numbers, gives: "- t\n⟦  1. **One**\n\n     text\n\n  2. **Two**⟧"),
        NoteKeyCase("NUM-08 pressed again", "⟦1. **One**\n\n   text\n\n2. **Two**⟧", .numbers, gives: "⟦**One**\n\n   text\n\n**Two**⟧"),
        NoteKeyCase("NUM-10 words selected in a line", "a ⟦b⟧ c", .numbers, gives: "1. a ⟦b⟧ c"),
        NoteKeyCase("NUM-10 the rest of a selection with code in it", "⟦a\n```\nx\n```\nb⟧", .numbers, gives: "⟦1. a\n```\nx\n```\n2. b⟧"),
        NoteKeyCase("NUM-10 a page keeps its kind", "- a ^page-abc123‸", .numbers, gives: "- a ^page-abc123‸"),
        NoteKeyCase("NUM-09 a typed number takes its text along", "- 1.‸a\n\n  b\n  - c", .type(" "), gives: "1. ‸a\n\n   b\n   - c"),
    ]

    static let tab = [
        NoteKeyCase("TAB-01", "- a‸", .tab, gives: "- a‸"),
        NoteKeyCase("TAB-02", "- a\n\t- b‸", .backtab, gives: "- a\n- b‸"),
        NoteKeyCase("TAB-04", "- a\n- b‸", .tab, gives: "- a\n  - b‸"),
        NoteKeyCase("TAB-05", "- a\n- b‸\n\t- c", .tab, gives: "- a\n\t- b‸\n\t\t- c"),
        NoteKeyCase("TAB-06", "- a‸", .backtab, gives: "- a‸"),
        NoteKeyCase("TAB-07", "- [ ] a\n- [ ] b‸", .tab, gives: "- [ ] a\n  - [ ] b‸"),
        NoteKeyCase("TAB-08", "1. a\n2. b‸\n3. c", .tab, gives: "1. a\n  1. b‸\n2. c"),
        NoteKeyCase("TAB-09", "abc‸", .tab, gives: "abc‸"),
        NoteKeyCase("TAB-10", "## a‸", .tab, gives: "## a‸"),
        NoteKeyCase("TAB-11", "```\nlet a‸\n```", .tab, gives: "```\nlet a\t‸\n```"),
        NoteKeyCase("TAB-11 back", "```\n\tlet a‸\n```", .backtab, gives: "```\nlet a‸\n```"),
        NoteKeyCase("TAB-12", "| a‸ | b |\n|---|---|\n| 1 | 2 |", .tab, gives: "| a | ‸b |\n|---|---|\n| 1 | 2 |"),
        NoteKeyCase("TAB-12 over the dashes", "| a | b‸ |\n|---|---|\n| 1 | 2 |", .tab, gives: "| a | b |\n|---|---|\n| ‸1 | 2 |"),
        NoteKeyCase("TAB-12 back", "| a | b |\n|---|---|\n| ‸1 | 2 |", .backtab, gives: "| a | ‸b |\n|---|---|\n| 1 | 2 |"),
        NoteKeyCase("TAB-13", "- a\n⟦- b\n- c⟧", .tab, gives: "- a\n⟦  - b\n  - c⟧"),
        NoteKeyCase("TAB-13 back", "- a\n⟦\t- b\n\t- c⟧\n- d", .backtab, gives: "- a\n⟦- b\n- c⟧\n- d"),
        NoteKeyCase("TAB-19 everything, words between two lists", "⟦# Day\n\nWords\n- a\n- b\n\n## Then\n1. c\n2. d⟧", .tab,
                    gives: "⟦# Day\n\nWords\n  - a\n  - b\n\n## Then\n  1. c\n  2. d⟧"),
        NoteKeyCase("TAB-19 back", "⟦Words\n\t- a\n\t\t- b\n\nMore\n\t- c⟧", .backtab, gives: "⟦Words\n- a\n\t- b\n\nMore\n- c⟧"),
        NoteKeyCase("TAB-19 there and back", "⟦- a\n- b\n  - c⟧", .tab, .backtab, gives: "⟦- a\n- b\n  - c⟧"),
        NoteKeyCase("TAB-19 each item's own lines go with it", "⟦- a\n  words of a\n\n  more\n- b⟧\n  words of b\n  - c\n- d", .tab,
                    gives: "⟦  - a\n    words of a\n\n    more\n  - b⟧\n    words of b\n    - c\n- d"),
        NoteKeyCase("TAB-19 code under an item goes with it", "⟦- a\n  ```\n  - x\n  ```\n- b⟧", .tab, gives: "⟦  - a\n    ```\n    - x\n    ```\n  - b⟧"),
        NoteKeyCase("TAB-19 code at the margin stays", "⟦- a\n\n```\n- x\n```\n\n- b⟧", .tab, gives: "⟦  - a\n\n```\n- x\n```\n\n  - b⟧"),
        NoteKeyCase("TAB-19 from code to a list", "```\nle⟦t a\n```\n- b\n- c⟧", .tab, gives: "```\n⟦let a\n```\n  - b\n  - c⟧"),
        NoteKeyCase("TAB-19 from a table to a list", "| a⟦ | b |\n|---|---|\n| 1 | 2 |\n\n- c\n- d⟧", .tab, gives: "⟦| a | b |\n|---|---|\n| 1 | 2 |\n\n  - c\n  - d⟧"),
        NoteKeyCase("TAB-19 lines of code", "```\n⟦let a\nlet b⟧\n```", .tab, gives: "```\n⟦\tlet a\n\tlet b⟧\n```"),
        NoteKeyCase("TAB-19 lines of code, back", "```\n⟦\tlet a\n\tlet b⟧\n```", .backtab, gives: "```\n⟦let a\nlet b⟧\n```"),
        NoteKeyCase("TAB-19 no list to move", "⟦one\n\ntwo⟧", .tab, gives: "⟦one\n\ntwo⟧"),
        NoteKeyCase("TAB-19 the list counts on", "1. a\n⟦2. b\n3. c⟧\n4. d", .tab, gives: "1. a\n⟦  1. b\n  2. c⟧\n2. d"),
        NoteKeyCase("TAB-19 every list counts on", "1. a\n⟦\t1. b\n\nWords\n\n1. c\n\t1. d⟧", .backtab, gives: "1. a\n⟦2. b\n\nWords\n\n1. c\n2. d⟧"),
        NoteKeyCase("TAB-18 the indentation selected too", "- a\n⟦\t- b⟧\n- c", .backtab, gives: "- a\n⟦- b⟧\n- c"),
        NoteKeyCase("TAB-18 to the note's end", "- a\n⟦\t- b⟧", .backtab, gives: "- a\n⟦- b⟧"),
        NoteKeyCase("TAB-18 the words alone", "- a\n\t- ⟦b⟧\n- c", .backtab, gives: "- a\n- ⟦b⟧\n- c"),
        NoteKeyCase("TAB-18 in", "- a\n- ⟦b⟧\n\t- c", .tab, gives: "- a\n\t- ⟦b⟧\n\t\t- c"),
        NoteKeyCase("TAB-14", "- a\n  - b‸", .tab, gives: "- a\n  - b‸"),
        NoteKeyCase("TAB-21 out of a numbered list, among bullets", "- t\n  1. a\n  2. b\n  3. c‸", .backtab, gives: "- t\n  1. a\n  2. b\n1. c‸"),
        NoteKeyCase("TAB-21 and in again", "- t\n  1. a\n  2. b‸", .backtab, .tab, gives: "- t\n  1. a\n  2. b‸"),
        NoteKeyCase("TAB-21 what follows it counts on", "- t\n  1. a\n  2. b‸\n  3. c\n- d", .backtab, gives: "- t\n  1. a\n1. b‸\n  1. c\n- d"),
        NoteKeyCase("TAB-21 several at once", "- t\n  1. a\n  2. ⟦b\n  3. c⟧", .backtab, gives: "- t\n  1. a\n⟦1. b\n2. c⟧"),
        NoteKeyCase("TAB-21 words that start with a year stay", "- t\n  1999. It rained‸", .backtab, gives: "- t\n1999. It rained‸"),
        NoteKeyCase("TAB-21 by Return on an empty one", "- t\n  1. a\n  2. ‸", .enter, gives: "- t\n  1. a\n1. ‸"),
        NoteKeyCase("TAB-21 by Backspace", "- t\n  1. a\n  2. ‸b", .backspace, gives: "- t\n  1. a\n1. ‸b"),
        NoteKeyCase("TAB-21 a list that starts at 5 stays", "- t\n\n5. a\n6. b‸", .enter, gives: "- t\n\n5. a\n6. b\n7. ‸"),
        NoteKeyCase("TAB-21 a number typed there too", "- t\n5.‸", .type(" "), gives: "- t\n5. ‸"),
        NoteKeyCase("TAB-20 over the text of the item above", "1. a\n\n   text\n\n2. b‸", .tab, gives: "1. a\n\n   text\n\n  1. b‸"),
        NoteKeyCase("TAB-20 in a nested list", "- t\n  1. a\n\n     text\n\n  2. b‸\n\n     more\n\n  3. c", .tab, gives: "- t\n  1. a\n\n     text\n\n    1. b‸\n\n       more\n\n  2. c"),
        NoteKeyCase("TAB-20 over code in it", "- a\n  ```\n  x\n  ```\n- b‸", .tab, gives: "- a\n  ```\n  x\n  ```\n  - b‸"),
        NoteKeyCase("TAB-20 the first item under a text", "- a\n\n  text\n\n  - b‸", .tab, gives: "- a\n\n  text\n\n  - b‸"),
        NoteKeyCase("TAB-20 words at its level end the list", "- a\n\ntext\n\n- b‸", .tab, gives: "- a\n\ntext\n\n- b‸"),
        NoteKeyCase("TAB-16 spaces", "- a\n  - b\n- c‸", .tab, gives: "- a\n  - b\n  - c‸"),
        NoteKeyCase("TAB-16 tabs", "- a\n\t- b\n- c‸", .tab, gives: "- a\n\t- b\n\t- c‸"),
    ]

    static let typing = [
        NoteKeyCase("TYP-08", "‸\nafter", .type("`"), .type("`"), .type("`"), .enter, gives: "```\n‸\nafter"),
        NoteKeyCase("TYP-08 words still", "‸\nafter", .type("`"), .type("`"), gives: "``‸\n\nafter"),
        NoteKeyCase("TYP-08 a mark less", "‸\nafter", .type("`"), .type("`"), .type("`"), .backspace, gives: "``‸\n\nafter"),
        NoteKeyCase("TYP-14", "a ->‸", .type(" "), gives: "a → ‸"),
        NoteKeyCase("TYP-14 Return", "a ->‸", .enter, gives: "a →\n‸"),
        NoteKeyCase("TYP-14 Backspace undoes it", "a ->‸", .type(" "), .backspace, gives: "a -> ‸"),
        NoteKeyCase("TYP-14 then Backspace deletes", "a ->‸", .type(" "), .backspace, .backspace, gives: "a ->‸"),
        NoteKeyCase("TYP-14 never in code", "```\na ->‸\n```\n", .type(" "), gives: "```\na -> ‸\n```\n"),
        NoteKeyCase("TYP-14 never in a table's dashes", "| a | b |\n|--‸-|---|\n| 1 | 2 |", .type(" "), gives: "| a | b |\n|-- ‸-|---|\n| 1 | 2 |"),
        NoteKeyCase("TYP-15", "[]‸", .type(" "), gives: "- [ ] ‸"),
        NoteKeyCase("TYP-15 ticked", "[x]‸", .type(" "), gives: "- [x] ‸"),
        NoteKeyCase("TYP-15 in a bullet", "- []‸", .type(" "), gives: "- [ ] ‸"),
        NoteKeyCase("GAP-01 a word under a table", "\(table)\n‸", .type("x"), gives: "\(table)\n\nx‸"),
        NoteKeyCase("GAP-01 its next row", "\(table)\n‸", .type("|"), gives: "\(table)\n|‸"),
        NoteKeyCase("GAP-02 a divider under words", "a\n--‸", .type("-"), gives: "a\n\n---‸"),
        NoteKeyCase("GAP-02 the properties' last line", "---\ntitle: a\n--‸", .type("-"), gives: "---\ntitle: a\n---‸"),
        NoteKeyCase("TYP-15 under a list", "- a\n\n[]‸", .type(" "), gives: "- a\n- [ ] ‸"),
        NoteKeyCase("TYP-16", "+‸", .type(" "), gives: "+ [ ] ‸"),
        NoteKeyCase("TYP-17 a number in a bullet", "- 1.‸", .type(" "), gives: "1. ‸"),
        NoteKeyCase("TYP-17 nested, before its words", "- a\n  - 1.‸b", .type(" "), gives: "- a\n  1. ‸b"),
        NoteKeyCase("TYP-17 on from the item above", "- a\n  1. b\n  - 1.‸\n  2. c", .type(" "), gives: "- a\n  1. b\n  2. ‸\n  3. c"),
        NoteKeyCase("TYP-17 in a task", "- [x] 1.‸a", .type(" "), gives: "1. ‸a"),
        NoteKeyCase("TYP-17 a dash in a number", "1. a\n2. -‸\n3. c", .type(" "), gives: "1. a\n- ‸\n3. c"),
        NoteKeyCase("TYP-17 a year in a bullet", "- 2024.‸", .type(" "), gives: "- 2024. ‸"),
        NoteKeyCase("TYP-17 the same kind", "- -‸", .type(" "), gives: "- - ‸"),
        NoteKeyCase("TYP-17 a number in a number", "1. 2.‸", .type(" "), gives: "1. 2. ‸"),
        NoteKeyCase("TYP-17 never in code", "```\n- 1.‸\n```", .type(" "), gives: "```\n- 1. ‸\n```"),
        NoteKeyCase("TYP-05 right under another", "1. a\n1.‸\n2. b", .type(" "), gives: "1. a\n2. ‸\n3. b"),
    ]

    /// Typed over whole blocks: the words go, and the first block keeps its
    /// marker and its line, so the line under it never joins it. Pasted, a
    /// block (SEL-44) takes the first one's place.
    static let over = [
        NoteKeyCase("SEL-41 an item", "- a\n⟦- b\n⟧- c", .type("x"), gives: "- a\n- x‸\n- c"),
        NoteKeyCase("SEL-41 a word", "- a\n⟦- b\n⟧- c", .type("x"), .type("y"), .type(" "), .type("z"), gives: "- a\n- xy z‸\n- c"),
        NoteKeyCase("SEL-41 the last one", "- a\n⟦- b⟧", .type("x"), gives: "- a\n- x‸"),
        NoteKeyCase("SEL-41 nested, with what is under it", "- a\n⟦  - b\n    - c\n⟧- d", .type("x"), gives: "- a\n  - x‸\n- d"),
        NoteKeyCase("SEL-41 a task", "⟦- [x] a\n⟧- [ ] b", .type("x"), gives: "- [x] x‸\n- [ ] b"),
        NoteKeyCase("SEL-41 the list counts on", "1. a\n⟦2. b\n3. c\n⟧4. d", .type("x"), gives: "1. a\n2. x‸\n3. d"),
        NoteKeyCase("SEL-41 a heading", "⟦## Plan\n⟧a", .type("x"), gives: "## x‸\na"),
        NoteKeyCase("SEL-41 a quote", "⟦> a\n> b\n⟧\nc", .type("x"), gives: "> x‸\n\nc"),
        NoteKeyCase("SEL-41 a callout", "⟦> [!note] Tide\n> low\n⟧\nc", .type("x"), gives: "> [!note] x‸\n\nc"),
        NoteKeyCase("SEL-41 words", "a\n\n⟦b\n⟧\nc", .type("x"), gives: "a\n\nx‸\n\nc"),
        NoteKeyCase("SEL-41 blocks and the empty lines between", "a\n\n⟦b\n\n- c\n⟧\nd", .type("x"), gives: "a\n\nx‸\n\nd"),
        NoteKeyCase("SEL-41 the empty lines under them stay", "⟦a\n\n⟧b", .type("x"), gives: "x‸\n\nb"),
        NoteKeyCase("SEL-41 code", "a\n\n⟦```\nlet a\n```\n⟧\nb", .type("x"), gives: "a\n\nx‸\n\nb"),
        NoteKeyCase("SEL-41 code between two lines", "- a\n⟦```\nlet a\n```\n⟧b", .type("x"), gives: "- a\n\nx‸\n\nb"),
        NoteKeyCase("SEL-41 words set in", "- a\n⟦  b\n⟧- c", .type("x"), gives: "- a\n  x‸\n- c"),
        NoteKeyCase("SEL-41 a table", "a\n\n⟦\(table)\n⟧\nb", .type("x"), gives: "a\n\nx‸\n\nb"),
        NoteKeyCase("SEL-41 a divider", "a\n\n⟦---\n⟧\nb", .type("x"), gives: "a\n\nx‸\n\nb"),
        NoteKeyCase("SEL-41 its id stays", "- a\n⟦- b ^ab12cd\n⟧- c", .type("x"), gives: "- a\n- x‸ ^ab12cd\n- c"),
        NoteKeyCase("SEL-41 the whole note", "⟦# Plan\n\n- a\n- b\n⟧", .type("x"), gives: "# x‸\n"),
        NoteKeyCase("SEL-41 a file written on Windows", "- a\r\n⟦- b\r\n⟧- c", .type("x"), gives: "- a\r\n- x‸\r\n- c"),
        NoteKeyCase("SEL-41 code in an item", "- a\n⟦  ```\n  let a\n  ```\n⟧- c", .type("x"), gives: "- a\n\n  x‸\n- c"),
        NoteKeyCase("SEL-41 a page goes with its lines", "⟦- a ^page-ab12cd\n  - b\n⟧- c", .type("x"), .type("y"), gives: "- xy‸\n- c"),
        NoteKeyCase("SEL-42 Return over an item", "- a\n⟦- b\n⟧- c", .enter, gives: "- a\n\n‸\n- c"),
        NoteKeyCase("SEL-42 a soft one", "- a\n⟦- b\n⟧- c", .lineBreak, gives: "- a\n- \n  ‸\n- c"),
        NoteKeyCase("SEL-44 lines of words", "- a\n⟦- b\n⟧- c", .type("x\ny\n"), gives: "- a\n- x\n  y‸\n- c"),
        NoteKeyCase("SEL-44 an item", "- a\n⟦- b\n⟧- c", .type("- x\n"), gives: "- a\n- x‸\n- c"),
        NoteKeyCase("SEL-44 items under it", "- a\n⟦- b\n⟧- c", .type("- [ ] x\n  - y\n"), gives: "- a\n- [ ] x\n  - y‸\n- c"),
        NoteKeyCase("SEL-44 items as deep", "- a\n⟦  - b\n⟧- c", .type("- x\n- y\n"), gives: "- a\n  - x\n  - y‸\n- c"),
        NoteKeyCase("SEL-44 code as deep", "- a\n⟦  - b\n⟧- c", .type("```\nlet a\n\nlet b\n```\n"), gives: "- a\n  ```\n  let a\n\n  let b\n  ```‸\n- c"),
        NoteKeyCase("SEL-44 paragraphs", "a\n\n⟦b\n⟧\nc", .type("x\n\ny\n"), gives: "a\n\nx\n\ny‸\n\nc"),
        NoteKeyCase("SEL-44 words in a heading", "a\n\n⟦## b\n⟧\nc", .type("x"), gives: "a\n\n## x‸\n\nc"),
        NoteKeyCase("SEL-44 an item over a heading", "a\n\n⟦## b\n⟧\nc", .type("- x\n"), gives: "a\n\n- x‸\n\nc"),
        NoteKeyCase("SEL-44 words over code", "a\n\n⟦```\nb\n```\n⟧c", .type("x"), gives: "a\n\nx‸\n\nc"),
        NoteKeyCase("SEL-44 an id stays with words", "⟦- b ^ab12cd\n⟧- c", .type("x\ny"), gives: "- x ^ab12cd\n  y‸\n- c"),
        NoteKeyCase("SEL-44 an id goes with its item", "⟦- b ^ab12cd\n⟧- c", .type("- x ^ef34gh\n"), gives: "- x‸ ^ef34gh\n- c"),
        NoteKeyCase("SEL-44 items in a quote", "⟦> - a\n⟧> - b", .type("- x\n- y\n"), gives: "> - x\n> - y‸\n> - b"),
        NoteKeyCase("SEL-44 the list counts on", "1. a\n⟦2. b\n⟧3. c", .type("1. x\n2. y\n"), gives: "1. a\n2. x\n3. y‸\n4. c"),
        NoteKeyCase("SEL-44 a nested item", "- a\n⟦- b\n⟧- c", .type("  - x\n    - y\n"), gives: "- a\n- x\n  - y‸\n- c"),
        NoteKeyCase("SEL-44 a nested item, as deep", "- a\n⟦  - b\n⟧- c", .type("\t- x\n"), gives: "- a\n  - x‸\n- c"),
        NoteKeyCase("SEL-44 lines in a quote", "⟦> a\n⟧b", .type("x\ny"), gives: "> x\n> y‸\nb"),
        NoteKeyCase("SEL-44 lines in a callout", "⟦> [!note] a\n⟧b", .type("x\ny"), gives: "> [!note] x\n> y‸\nb"),
        NoteKeyCase("SEL-44 an item over a heading, words under it", "⟦## b\n⟧c", .type("- x\n"), gives: "- x‸\n\nc"),
        NoteKeyCase("SEL-44 lines in a heading, words under it", "⟦## b\n⟧c", .type("x\ny"), gives: "## x\ny‸\n\nc"),
        NoteKeyCase("SEL-44 code over code", "- a\n⟦```\nb\n```\n⟧c", .type("```\nx\n```\n"), gives: "- a\n```\nx\n```‸\nc"),
        NoteKeyCase("SEL-43 a line of code is only a line", "```\n⟦let a\n⟧let b\n```", .enter, gives: "```\n\n‸let b\n```"),
    ]

    /// A line's `^id` stays on the words it names.
    static let ids = [
        NoteKeyCase("MD-19 Return", "- a‸ ^ab12cd", .enter, gives: "- a ^ab12cd\n- ‸"),
        NoteKeyCase("MD-19 Return in the words", "- a‸b ^ab12cd", .enter, gives: "- a\n- ‸b ^ab12cd"),
        NoteKeyCase("MD-19 Return in an empty page", "- ‸^page-ab12cd", .enter, gives: "- ^page-ab12cd\n- ‸"),
        NoteKeyCase("MD-19 Backspace", "a ^ab12cd\n‸b", .backspace, gives: "a‸b ^ab12cd"),
        NoteKeyCase("MD-19 Delete", "- a‸ ^ab12cd\n- b", .forwardDelete, gives: "- a‸b ^ab12cd"),
        NoteKeyCase("MD-19 Delete over two", "- a‸ ^ab12cd\n- b ^ef34gh", .forwardDelete, gives: "- a‸b ^ab12cd"),
        NoteKeyCase("MD-19 Delete at the note's end", "- a‸ ^ab12cd", .forwardDelete, gives: "- a‸ ^ab12cd"),
        NoteKeyCase("MD-19 Delete before an id alone", "a‸ ^ab12cd\n## ^ef34gh", .forwardDelete, gives: "a‸ ^ab12cd"),
        NoteKeyCase("MD-19 Backspace on the break", "a ^ab12cd\n‸\nb", .backspace, gives: "a‸ ^ab12cd\n\nb"),
        NoteKeyCase("MD-19 Backspace on the last line", "a ^ab12cd\n‸", .backspace, gives: "a‸ ^ab12cd"),
        NoteKeyCase("MD-19 Backspace on an empty line", "a ^ab12cd\n\n‸\nb", .backspace, gives: "a‸ ^ab12cd\n\nb"),
        NoteKeyCase("MD-19 Backspace over the break", "a ^ab12cd\n\n‸b", .backspace, gives: "a‸b ^ab12cd"),
    ]

    /// Code takes its own characters, whichever mark opens it, closed or not.
    static let code = [
        NoteKeyCase("RET-34 in ~~~", "~~~\n- x‸\n~~~", .enter, gives: "~~~\n- x\n‸\n~~~"),
        NoteKeyCase("RET-34 ``` in ~~~", "~~~\n```\n- x‸\n~~~", .enter, gives: "~~~\n```\n- x\n‸\n~~~"),
        NoteKeyCase("RET-34 a number in an item's code", "1. a‸\n   ```\n   5. x\n   ```\n2. b", .enter,
                    gives: "1. a\n2. ‸\n   ```\n   5. x\n   ```\n3. b"),
        NoteKeyCase("BSP-15 still open", "```\n‸", .backspace, gives: "‸"),
        NoteKeyCase("BSP-19 in code", "```\n| a |‸\n|---|\n```", .backspace, gives: "```\n| a ‸\n|---|\n```"),
        NoteKeyCase("TAB-11 on the last line, still open", "```\ncode\n‸", .tab, gives: "```\ncode\n\t‸"),
    ]

    private static let grid = "| ⟦Column 1⟧ | Column 2 |\n| --- | --- |\n|  |  |"

    /// The slash menu. A block keeps the one it was asked in whole, and the
    /// line under it out of it.
    static let picks = [
        NoteKeyCase("PCK-03", "/heading 1‸", .pick(.heading1), gives: "# ‸"),
        NoteKeyCase("PCK-03 for an item", "- a /heading 2‸", .pick(.heading2), gives: "## a ‸"),
        NoteKeyCase("PCK-04", "/todo‸", .pick(.todo), gives: "- [ ] ‸"),
        NoteKeyCase("PCK-04 under a list", "- a\n\n/todo‸", .pick(.todo), gives: "- a\n- [ ] ‸"),
        NoteKeyCase("PCK-05", "abc /todo‸", .pick(.todo), gives: "- [ ] abc ‸"),
        NoteKeyCase("PCK-05 in a callout", "> [!note] T\n> a /todo‸\n> b", .pick(.todo), gives: "> [!note] T\n> - [ ] a ‸\n> b"),
        NoteKeyCase("PCK-05 a callout's title", "> [!note] T /todo‸\n> b", .pick(.todo), gives: "> [!note] T ‸\n> b"),
        NoteKeyCase("PCK-05 an item in a quote", "> - a\n> - b /todo‸", .pick(.todo), gives: "> - a\n> - [ ] b ‸"),
        NoteKeyCase("PCK-05 a quote over a callout", "a /quote‸\n> [!note] T\n> b", .pick(.quote), gives: "> a ‸\n\n> [!note] T\n> b"),
        NoteKeyCase("PCK-06", "1. a\n/numbered‸", .pick(.numbered), gives: "1. a\n2. ‸"),
        NoteKeyCase("PCK-06 the rest counts on", "1. a\nb /numbered‸\n2. c", .pick(.numbered), gives: "1. a\n2. b ‸\n3. c"),
        NoteKeyCase("PCK-07", "intro\n/code‸", .pick(.code), gives: "intro\n```\n‸\n```"),
        NoteKeyCase("PCK-07 over words", "/code‸\nb", .pick(.code), gives: "```\n‸\n```\n\nb"),
        NoteKeyCase("PCK-07 in an empty bullet", "- /code‸", .pick(.code), gives: "```\n‸\n```"),
        NoteKeyCase("PCK-08", "/table‸", .pick(.table), gives: grid),
        NoteKeyCase("PCK-08 under words", "a\n/table‸", .pick(.table), gives: "a\n\n\(grid)"),
        NoteKeyCase("PCK-08 after words, over words", "a /table‸\nb", .pick(.table), gives: "a \n\n\(grid)\n\nb"),
        NoteKeyCase("PCK-08 in an empty bullet", "- a\n- /table‸\n- b", .pick(.table), gives: "- a\n\n\(grid)\n\n- b"),
        NoteKeyCase("PCK-08 in an item with lines under it", "- a /table‸\n  - b\n- c", .pick(.table), gives: "- a \n  - b\n\n\(grid)\n\n- c"),
        NoteKeyCase("PCK-08 in a callout", "> [!note] T\n> a /table‸\n> b", .pick(.table), gives: "> [!note] T\n> a \n> b\n\n\(grid)"),
        NoteKeyCase("PCK-08 on a callout's empty last line", "> [!note] T\n> a\n> /table‸", .pick(.table), gives: "> [!note] T\n> a\n\n\(grid)"),
        NoteKeyCase("PCK-09", "/warning‸", .pick(.callout("warning")), gives: "> [!WARNING]\n> ‸"),
        NoteKeyCase("PCK-09 over words", "/warning‸\nb", .pick(.callout("warning")), gives: "> [!WARNING]\n> ‸\n\nb"),
        NoteKeyCase("PCK-09 under a quote", "> a\n> /warning‸", .pick(.callout("warning")), gives: "> a\n\n> [!WARNING]\n> ‸"),
        NoteKeyCase("PCK-10 a link", "a /link‸", .pick(.link), gives: "a [[‸]]"),
        NoteKeyCase("PCK-12", "/embed a‸", .pick(.embedLink), gives: "```embed\nhttps://‸\n```\n"),
        NoteKeyCase("PCK-12 over words", "/embed a‸\n\nb", .pick(.embedLink), gives: "```embed\nhttps://‸\n```\n\nb"),
        NoteKeyCase("PCK-42", "/divider‸", .pick(.divider), gives: "---\n‸"),
        NoteKeyCase("PCK-42 under words", "a\n/divider‸", .pick(.divider), gives: "a\n\n---\n‸"),
        NoteKeyCase("PCK-42 over words", "a /divider‸\n\nb", .pick(.divider), gives: "a \n\n---\n\n‸\nb"),
    ]

    /// A file written on Windows: `\r\n` ends its lines.
    static let windows = [
        NoteKeyCase("RET-08 in a Windows file", "- a\r\n- ‸\r\n", .enter, gives: "- a\r\n\n‸\r\n"),
        NoteKeyCase("RET-23 in a Windows file", "## Plan‸\r\n", .enter, gives: "## Plan\n- ‸\r\n"),
        NoteKeyCase("BSP-25 in a Windows file", "a‸\r\n- b", .forwardDelete, gives: "a‸b"),
    ]

    /// A quote and a callout hold lists: a key acts on the item, inside the quote.
    static let quotes = [
        NoteKeyCase("RET-29", "> a‸", .enter, gives: "> a\n> ‸"),
        NoteKeyCase("RET-29 in the middle", "> a‸b", .enter, gives: "> a\n> ‸b"),
        NoteKeyCase("RET-30", "> ‸", .enter, gives: "‸"),
        NoteKeyCase("RET-31", "> [!note] Title‸", .enter, gives: "> [!note] Title\n> ‸"),
        NoteKeyCase("RET-32", "> [!note]\n> ‸", .enter, gives: "> [!note]\n\n‸"),
        NoteKeyCase("RET-46", "> > a‸", .enter, gives: "> > a\n> > ‸"),
        NoteKeyCase("RET-46 empty", "> > a\n> > ‸", .enter, gives: "> > a\n> ‸"),
        NoteKeyCase("RET-47", "> - a‸", .enter, gives: "> - a\n> - ‸"),
        NoteKeyCase("RET-47 a task", "> - [x] a‸", .enter, gives: "> - [x] a\n> - [ ] ‸"),
        NoteKeyCase("RET-47 a number", "> 1. a‸", .enter, gives: "> 1. a\n> 2. ‸"),
        NoteKeyCase("RET-47 empty", "> - a\n> - ‸", .enter, gives: "> - a\n> ‸"),
        NoteKeyCase("RET-47 empty and nested", "> - a\n>   - ‸", .enter, gives: "> - a\n> - ‸"),
        NoteKeyCase("RET-41 a quote", "> a‸", .lineBreak, gives: "> a\n> ‸"),
        NoteKeyCase("RET-41 a quoted item", "> - a‸", .lineBreak, gives: "> - a\n>   ‸"),
        NoteKeyCase("BSP-27", "> > ‸a", .backspace, gives: "> ‸a"),
        NoteKeyCase("BSP-28", "> - ‸a", .backspace, gives: "> ‸a"),
        NoteKeyCase("TAB-17", "> - a\n> - b‸", .tab, gives: "> - a\n>   - b‸"),
        NoteKeyCase("TAB-17 the first", "> - a‸", .tab, gives: "> - a‸"),
        NoteKeyCase("TAB-17 back", "> - a\n>   - b‸", .backtab, gives: "> - a\n> - b‸"),
    ]
}

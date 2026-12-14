import Foundation

/// Per-language colouring for a line of a fenced code block, as the Tauri
/// editor colours its code blocks: keywords, strings, comments and numbers.
/// One line at a time (the styler restyles lines), so a block comment or a
/// string that spans lines colours only where its markers are on the line.
enum CodeHighlight {
    enum Kind: Equatable { case keyword, string, comment, number }

    struct Span: Equatable {
        let range: NSRange
        let kind: Kind
    }

    /// The language a fence opener names (` ```swift ` reads "swift"), lowercased.
    static func language(ofOpener line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") else { return "" }
        return String(trimmed.dropFirst(3)).split(whereSeparator: { $0 == " " || $0 == "{" }).first.map { String($0).lowercased() } ?? ""
    }

    static func spans(_ line: String, language: String) -> [Span] {
        guard let grammar = grammar(for: language) else { return [] }
        let ns = line as NSString
        var spans: [Span] = []
        var taken = IndexSet()
        func add(_ pattern: NSRegularExpression, _ kind: Kind, group: Int = 0) {
            for match in pattern.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                let range = match.range(at: group)
                guard range.location != NSNotFound, range.length > 0 else { continue }
                let span = IndexSet(integersIn: range.location..<NSMaxRange(range))
                guard taken.intersection(span).isEmpty else { continue }
                taken.formUnion(span)
                spans.append(Span(range: range, kind: kind))
            }
        }
        // Comments and strings first: a keyword inside either stays plain.
        grammar.comments.forEach { add($0, .comment) }
        add(grammar.strings, .string)
        add(numbers, .number)
        if let keywords = grammar.keywords { add(keywords, .keyword) }
        return spans.sorted { $0.range.location < $1.range.location }
    }

    // MARK: Grammars

    private struct Grammar {
        let comments: [NSRegularExpression]
        let strings: NSRegularExpression
        let keywords: NSRegularExpression?
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants; a typo fails every test at once.
        try! NSRegularExpression(pattern: pattern)
    }

    private static func words(_ list: String) -> NSRegularExpression {
        regex("\\b(?:" + list.split(separator: " ").joined(separator: "|") + ")\\b")
    }

    private static let numbers = regex("\\b(?:0x[0-9a-fA-F_]+|\\d[\\d_]*(?:\\.\\d+)?(?:[eE][+-]?\\d+)?)\\b")
    private static let quoted = regex("\"(?:[^\"\\\\]|\\\\.)*\"?|'(?:[^'\\\\]|\\\\.)*'?|`(?:[^`\\\\]|\\\\.)*`?")
    private static let doubleQuoted = regex("\"(?:[^\"\\\\]|\\\\.)*\"?")
    private static let slashComment = regex("//.*$")
    private static let blockComment = regex("/\\*.*?(?:\\*/|$)")
    private static let hashComment = regex("(?:^|\\s)#.*$")
    private static let dashComment = regex("--.*$")

    private static let cFamily = Grammar(comments: [slashComment, blockComment], strings: quoted, keywords: words(
        "if else for while do switch case default break continue return func function fn let var const val class struct enum interface type impl trait protocol extension import export from package use mod pub public private protected internal static final async await yield throw throws try catch finally new delete this self super nil null undefined true false in of is as guard where defer go chan select map range match loop mut ref crate dyn void int long short char float double bool boolean string String Int Bool Double override init deinit some any typeof instanceof extends implements namespace module"
    ))

    private static let python = Grammar(comments: [hashComment], strings: quoted, keywords: words(
        "def class if elif else for while return import from as with try except finally raise pass break continue lambda yield async await global nonlocal in is not and or None True False self assert del print"
    ))

    private static let shell = Grammar(comments: [hashComment], strings: quoted, keywords: words(
        "if then else elif fi for while do done case esac function return in local export echo cd exit set unset source sudo"
    ))

    private static let sql = Grammar(comments: [dashComment, blockComment], strings: quoted, keywords: regex(
        "(?i)\\b(?:select|from|where|and|or|not|insert|into|values|update|set|delete|create|table|drop|alter|index|join|left|right|inner|outer|on|group|by|order|having|limit|offset|as|distinct|union|null|is|in|like|primary|key|references|default|begin|commit|with)\\b"
    ))

    private static let json = Grammar(comments: [], strings: doubleQuoted, keywords: words("true false null"))

    private static let css = Grammar(comments: [blockComment], strings: quoted, keywords: regex("@[a-z-]+|![a-z]+"))

    private static func grammar(for language: String) -> Grammar? {
        switch language {
        case "swift", "js", "javascript", "jsx", "ts", "typescript", "tsx", "java", "kotlin", "kt", "c", "h", "cpp", "c++", "cs", "csharp", "go", "rust", "rs", "dart", "scala", "php", "objc", "objective-c", "zig":
            return cFamily
        case "python", "py":
            return python
        case "bash", "sh", "shell", "zsh", "console":
            return shell
        case "sql", "sqlite", "postgres", "postgresql":
            return sql
        case "json", "jsonc":
            return json
        case "css", "scss", "less":
            return css
        default:
            return nil
        }
    }
}

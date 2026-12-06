//! Token budgets for reading notes: an agent asks for at most so many
//! tokens of a note and pages through the rest by line, instead of taking
//! a long note (a year of daily log, an imported transcript) whole.
//!
//! Tokens are estimated at four characters each, the usual rule of thumb
//! for English Markdown; the cut falls on a line boundary, and a page holds
//! at least one line so paging always moves forward.

/// Characters counted as one token.
const CHARS_PER_TOKEN: usize = 4;

/// One page of a note's lines.
#[derive(Debug, PartialEq, Eq)]
pub struct Page<'a> {
    pub text: &'a str,
    /// The 1-based line the next page starts at, when the note goes on.
    pub next_line: Option<usize>,
}

/// The lines of `content` from `from_line` (1-based) that fit in
/// `max_tokens`; the rest of the note when there is no budget.
pub fn page(content: &str, from_line: usize, max_tokens: Option<usize>) -> Page<'_> {
    let start = byte_of_line(content, from_line.max(1));
    let rest = &content[start..];
    let Some(max_tokens) = max_tokens else {
        return Page {
            text: rest,
            next_line: None,
        };
    };
    let budget = max_tokens.saturating_mul(CHARS_PER_TOKEN);
    let mut end = 0;
    let mut chars = 0;
    let mut lines = 0;
    for line in rest.split_inclusive('\n') {
        chars += line.chars().count();
        if lines > 0 && chars > budget {
            break;
        }
        end += line.len();
        lines += 1;
    }
    Page {
        text: &rest[..end],
        next_line: (end < rest.len()).then(|| from_line.max(1) + lines),
    }
}

/// Where 1-based `line` begins in `content` (its end past the last line).
fn byte_of_line(content: &str, line: usize) -> usize {
    content
        .split_inclusive('\n')
        .take(line - 1)
        .map(str::len)
        .sum()
}

#[cfg(test)]
mod tests {
    use super::*;

    const NOTE: &str = "# Title\nline two\nline three\n";

    #[test]
    fn a_budget_cuts_on_a_line_and_says_where_to_go_on() {
        // 5 tokens = 20 characters: the first two lines (17) fit, not the third.
        let first = page(NOTE, 1, Some(5));
        assert_eq!(first.text, "# Title\nline two\n");
        assert_eq!(first.next_line, Some(3));
        let second = page(NOTE, 3, Some(5));
        assert_eq!(second.text, "line three\n");
        assert_eq!(second.next_line, None);
    }

    #[test]
    fn a_page_always_moves_forward_and_no_budget_reads_the_rest() {
        assert_eq!(page(NOTE, 1, Some(0)).text, "# Title\n");
        assert_eq!(page(NOTE, 2, None).text, "line two\nline three\n");
        assert_eq!(
            page(NOTE, 9, Some(5)),
            Page {
                text: "",
                next_line: None
            }
        );
    }
}

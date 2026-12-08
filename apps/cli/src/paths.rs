//! Kore-authored path conventions — the Rust mirror of
//! `packages/core/src/graph/paths.ts` and `vault-layout.ts`. Dailies live at
//! `daily/YYYY-MM-DD.md` unless the graph is an Obsidian vault whose
//! `.obsidian/daily-notes.json` names its own folder and format; new regular
//! notes under `notes/`; templates under `templates/`. Adopted Markdown may
//! remain anywhere eligible in the graph.

use std::path::Path;
use std::sync::OnceLock;

pub const DAILY_DIR: &str = "daily";
pub const NOTES_DIR: &str = "notes";
pub const TEMPLATES_DIR: &str = "templates";
/// Tag definition notes (TDR 0005): `tags/<name>.md` marked `kore: tag` (or the older `lore: tag`).
pub const TAGS_DIR: &str = "tags";

/// One piece of a daily filename format: a date field or literal text.
/// Names are moment's English defaults, as in the TS `DailyFormatPart`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum MonthStyle {
    Padded,
    Plain,
    Long,
    Short,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum DayStyle {
    Padded,
    Plain,
    Ordinal,
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum FormatPart {
    Year,
    Month(MonthStyle),
    Day(DayStyle),
    Weekday { short: bool },
    Literal(String),
}

const MONTH_NAMES: [&str; 12] = [
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
];

/// Sunday first, as `jiff`'s `to_sunday_zero_offset` counts.
const WEEKDAY_NAMES: [&str; 7] = [
    "Sunday",
    "Monday",
    "Tuesday",
    "Wednesday",
    "Thursday",
    "Friday",
    "Saturday",
];

/// Format tokens in the TS tokenizer's order (longest first, so `MMMM`
/// never reads as `MM` twice).
const FORMAT_TOKENS: [(&str, FormatPart); 10] = [
    ("YYYY", FormatPart::Year),
    ("MMMM", FormatPart::Month(MonthStyle::Long)),
    ("MMM", FormatPart::Month(MonthStyle::Short)),
    ("MM", FormatPart::Month(MonthStyle::Padded)),
    ("M", FormatPart::Month(MonthStyle::Plain)),
    ("Do", FormatPart::Day(DayStyle::Ordinal)),
    ("DD", FormatPart::Day(DayStyle::Padded)),
    ("D", FormatPart::Day(DayStyle::Plain)),
    ("dddd", FormatPart::Weekday { short: false }),
    ("ddd", FormatPart::Weekday { short: true }),
];

/// Moment's English short form of a month or weekday name (`Dec`, `Thu`).
fn short_name(name: &str) -> &str {
    &name[..3]
}

/// The ordinal suffix moment's English locale gives a day (`1st`, `12th`).
fn ordinal_suffix(day: u32) -> &'static str {
    match (day % 100, day % 10) {
        (11..=13, _) => "th",
        (_, 1) => "st",
        (_, 2) => "nd",
        (_, 3) => "rd",
        _ => "th",
    }
}

/// Where a graph keeps its daily notes: folder (`""` is the root) plus a
/// moment-style filename format, parsed. Mirrors the TS `VaultLayout` daily
/// fields; formats Kore can't round-trip fall back to the default there and
/// here alike.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DailyLayout {
    folder: String,
    parts: Vec<FormatPart>,
}

impl Default for DailyLayout {
    fn default() -> Self {
        Self {
            folder: DAILY_DIR.to_string(),
            parts: parse_daily_format("YYYY-MM-DD").unwrap_or_default(),
        }
    }
}

/// Parse a moment-style format (the tokens in [`FORMAT_TOKENS`], `[literal]`,
/// punctuation). `None` for any other token or a missing field. A field may
/// repeat (`YYYY/MM/YYYY-MM-DD`); reading a path back checks they agree.
fn parse_daily_format(format: &str) -> Option<Vec<FormatPart>> {
    let mut parts = Vec::new();
    let mut rest = format;
    'next: while !rest.is_empty() {
        if let Some(after) = rest.strip_prefix('[') {
            let end = after.find(']')?;
            parts.push(FormatPart::Literal(after[..end].to_string()));
            rest = &after[end + 1..];
            continue;
        }
        // First token in table order wins, as in the TS tokenizer's
        // alternation; any other letter is a token Kore can't round-trip.
        for (token, part) in &FORMAT_TOKENS {
            if let Some(after) = rest.strip_prefix(token) {
                parts.push(part.clone());
                rest = after;
                continue 'next;
            }
        }
        let ch = rest.chars().next()?;
        if ch.is_ascii_alphabetic() {
            return None;
        }
        match parts.last_mut() {
            Some(FormatPart::Literal(text)) => text.push(ch),
            _ => parts.push(FormatPart::Literal(ch.to_string())),
        }
        rest = &rest[ch.len_utf8()..];
    }
    let has = |want: fn(&FormatPart) -> bool| parts.iter().any(want);
    let complete = has(|part| matches!(part, FormatPart::Year))
        && has(|part| matches!(part, FormatPart::Month(_)))
        && has(|part| matches!(part, FormatPart::Day(_)));
    complete.then_some(parts)
}

/// A vault-relative folder, trimmed of slashes; `None` when it would escape
/// the graph or name a hidden folder.
fn normalize_folder(folder: &str) -> Option<String> {
    let trimmed = folder.trim().trim_matches('/');
    if trimmed.is_empty() {
        return Some(String::new());
    }
    let safe = !trimmed.contains('\\')
        && trimmed
            .split('/')
            .all(|segment| !segment.is_empty() && segment != ".." && !segment.starts_with('.'));
    safe.then(|| trimmed.to_string())
}

impl DailyLayout {
    /// The layout `.obsidian/daily-notes.json` declares (`folder`, `format`,
    /// Obsidian's defaults for omitted keys), or Kore's default when the file
    /// is absent, malformed, or unusable.
    pub fn from_obsidian_json(json: &str) -> Self {
        let Ok(value) = serde_json::from_str::<serde_json::Value>(json) else {
            return Self::default();
        };
        let text = |key: &str| value.get(key).and_then(|v| v.as_str()).unwrap_or("").trim();
        let format = match text("format") {
            "" => "YYYY-MM-DD",
            format => format,
        };
        match (normalize_folder(text("folder")), parse_daily_format(format)) {
            (Some(folder), Some(parts)) if value.is_object() => {
                let layout = Self { folder, parts };
                // The format's literals can spell path segments too
                // (`[../]YYYY`); the formatted path must stay as safe as the
                // folder, or the layout is refused whole. Digits never add
                // a segment, so one sample date checks every date.
                let sample = layout.path_for("2024-01-01");
                if normalize_folder(&sample).as_deref() == Some(sample.as_str()) {
                    layout
                } else {
                    Self::default()
                }
            }
            _ => Self::default(),
        }
    }

    /// The layout for the graph at `root`, in the apps' order (TS
    /// `daily-setup.ts`): the `daily` entry of `.kore.json` (the user's
    /// choice, or what the app found among the files), then the Periodic
    /// Notes plugin's daily settings when it runs the vault's dailies, then
    /// `daily-notes.json`, then Kore's default.
    pub fn for_graph(root: &Path) -> Self {
        let stored = read_vault_settings(root).and_then(|text| kore_daily_json(&text));
        let periodic = || {
            kore_graph_paths::read_obsidian_file(root, "community-plugins.json").and_then(
                |enabled| {
                    kore_graph_paths::read_obsidian_plugin_data(root, "periodic-notes")
                        .and_then(|data| periodic_daily_json(&enabled, &data))
                },
            )
        };
        let json = stored
            .or_else(periodic)
            .or_else(|| kore_graph_paths::read_obsidian_file(root, "daily-notes.json"));
        json.map_or_else(Self::default, |json| Self::from_obsidian_json(&json))
    }

    fn format(&self, year: &str, month: &str, day: &str) -> String {
        let unpadded = |value: &str| value.trim_start_matches('0').to_string();
        let month_name = month
            .parse::<usize>()
            .ok()
            .and_then(|number| MONTH_NAMES.get(number.wrapping_sub(1)))
            .copied()
            .unwrap_or(month);
        let weekday = || -> &str {
            let date = (year.parse(), month.parse(), day.parse());
            let (Ok(y), Ok(m), Ok(d)) = date else {
                return "";
            };
            jiff::civil::Date::new(y, m, d).map_or("", |date| {
                WEEKDAY_NAMES[date.weekday().to_sunday_zero_offset() as usize]
            })
        };
        let mut out = String::new();
        if !self.folder.is_empty() {
            out.push_str(&self.folder);
            out.push('/');
        }
        for part in &self.parts {
            match part {
                FormatPart::Year => out.push_str(year),
                FormatPart::Month(MonthStyle::Padded) => out.push_str(month),
                FormatPart::Month(MonthStyle::Plain) => out.push_str(&unpadded(month)),
                FormatPart::Month(MonthStyle::Long) => out.push_str(month_name),
                FormatPart::Month(MonthStyle::Short) => out.push_str(short_name(month_name)),
                FormatPart::Day(DayStyle::Padded) => out.push_str(day),
                FormatPart::Day(DayStyle::Plain) => out.push_str(&unpadded(day)),
                FormatPart::Day(DayStyle::Ordinal) => {
                    out.push_str(&unpadded(day));
                    out.push_str(ordinal_suffix(day.parse().unwrap_or(0)));
                }
                FormatPart::Weekday { short: false } => out.push_str(weekday()),
                FormatPart::Weekday { short: true } => {
                    out.push_str(weekday().get(..3).unwrap_or(""));
                }
                FormatPart::Literal(text) => out.push_str(text),
            }
        }
        out.push_str(".md");
        out
    }

    /// Graph-relative daily path for an ISO `YYYY-MM-DD` date.
    pub fn path_for(&self, date: &str) -> String {
        let year = date.get(0..4).unwrap_or("");
        let month = date.get(5..7).unwrap_or("");
        let day = date.get(8..10).unwrap_or("");
        self.format(year, month, day)
    }

    /// The ISO date a daily path names, shape-checked only. A file that
    /// doesn't spell the date exactly as [`Self::path_for`] would is not a
    /// daily (the TS rule).
    pub fn date_from(&self, path: &str) -> Option<String> {
        let prefix = if self.folder.is_empty() {
            String::new()
        } else {
            format!("{}/", self.folder)
        };
        let mut rest = path.strip_prefix(&prefix)?.strip_suffix(".md")?;
        let (mut year, mut month, mut day) = (String::new(), String::new(), String::new());
        // The name that `rest` starts with, in long or short form.
        let name_at = |rest: &str, names: &[&'static str], short: bool| {
            names.iter().enumerate().find_map(|(index, name)| {
                let spelled = if short { short_name(name) } else { name };
                rest.starts_with(spelled).then_some((index, spelled.len()))
            })
        };
        for part in &self.parts {
            match part {
                FormatPart::Literal(text) => rest = rest.strip_prefix(text.as_str())?,
                FormatPart::Year => {
                    if leading_digits(rest, 4) != 4 {
                        return None;
                    }
                    year = rest[..4].to_string();
                    rest = &rest[4..];
                }
                FormatPart::Month(style @ (MonthStyle::Long | MonthStyle::Short)) => {
                    let (index, len) = name_at(rest, &MONTH_NAMES, *style == MonthStyle::Short)?;
                    month = format!("{:02}", index + 1);
                    rest = &rest[len..];
                }
                // Only the round trip below reads it: it must name the day.
                FormatPart::Weekday { short } => {
                    rest = &rest[name_at(rest, &WEEKDAY_NAMES, *short)?.1..];
                }
                FormatPart::Month(style) => {
                    let (value, after) = take_number(rest, *style == MonthStyle::Padded)?;
                    month = value;
                    rest = after;
                }
                FormatPart::Day(style) => {
                    let (value, after) = take_number(rest, *style == DayStyle::Padded)?;
                    day = value;
                    // The suffix is spelled by the round trip; skip its width.
                    rest = if *style == DayStyle::Ordinal {
                        after.get(2..)?
                    } else {
                        after
                    };
                }
            }
        }
        if !rest.is_empty() || self.format(&year, &month, &day) != path {
            return None;
        }
        Some(format!("{year}-{month}-{day}"))
    }
}

/// `.kore.json` at the vault root, when it is a regular file of sane size.
fn read_vault_settings(root: &Path) -> Option<String> {
    let path = root.join(crate::indexer::VAULT_SETTINGS_FILE);
    let meta = std::fs::symlink_metadata(&path).ok()?;
    if !meta.is_file() || meta.len() > 1_000_000 {
        return None;
    }
    std::fs::read_to_string(path).ok()
}

/// The `daily` entry of `.kore.json` (`{ folder, format }`), as
/// `daily-notes.json`-shaped JSON, when both fields are strings.
fn kore_daily_json(text: &str) -> Option<String> {
    let value: serde_json::Value = serde_json::from_str(text).ok()?;
    let daily = value.get("daily")?;
    let folder = daily.get("folder")?.as_str()?;
    let format = daily.get("format")?.as_str()?;
    Some(serde_json::json!({ "folder": folder, "format": format }).to_string())
}

/// The Periodic Notes daily block, as `daily-notes.json`-shaped JSON, when
/// `community-plugins.json` (`enabled`) lists the plugin and its daily notes
/// are on. Reads the 0.x `daily` block and the 1.x active calendar set's
/// `day` block, as the TS `obsidianDailySettings` does.
fn periodic_daily_json(enabled: &str, data: &str) -> Option<String> {
    let enabled: Vec<String> = serde_json::from_str(enabled).ok()?;
    if !enabled.iter().any(|id| id == "periodic-notes") {
        return None;
    }
    let data: serde_json::Value = serde_json::from_str(data).ok()?;
    let sets = data.get("calendarSets").and_then(|sets| sets.as_array());
    let active = data.get("activeCalendarSet").and_then(|id| id.as_str());
    let day = sets
        .and_then(|sets| {
            sets.iter()
                .find(|set| set.get("id").and_then(|id| id.as_str()) == active)
                .or_else(|| sets.first())
        })
        .and_then(|set| set.get("day"))
        .or_else(|| data.get("daily"))?;
    if day.get("enabled").and_then(|on| on.as_bool()) != Some(true) {
        return None;
    }
    let text = |key: &str| day.get(key).and_then(|v| v.as_str());
    let settings = serde_json::json!({
        "folder": text("folder").unwrap_or(""),
        "format": text("format").unwrap_or(""),
    });
    Some(settings.to_string())
}

/// How many of `rest`'s first `max` bytes are ASCII digits, in a row.
fn leading_digits(rest: &str, max: usize) -> usize {
    rest.bytes()
        .take(max)
        .take_while(u8::is_ascii_digit)
        .count()
}

/// A one- or two-digit month or day at the start of `rest`, zero-padded,
/// and what follows it. `padded` demands exactly two digits.
fn take_number(rest: &str, padded: bool) -> Option<(String, &str)> {
    let available = leading_digits(rest, 2);
    let width = if padded { 2 } else { available };
    if width == 0 || available < width {
        return None;
    }
    Some((format!("{:0>2}", &rest[..width]), &rest[width..]))
}

static DAILY_LAYOUT: OnceLock<DailyLayout> = OnceLock::new();

/// Adopt the daily layout of the graph at `root` for this process. The CLI
/// works on one graph per run; the first call wins.
pub fn configure_for_graph(root: &Path) {
    let _ = DAILY_LAYOUT.set(DailyLayout::for_graph(root));
}

fn daily_layout() -> &'static DailyLayout {
    DAILY_LAYOUT.get_or_init(DailyLayout::default)
}

/// Graph-relative path to the daily note for an ISO `YYYY-MM-DD` date.
pub fn daily_path(date: &str) -> String {
    daily_layout().path_for(date)
}

/// Is `value` shaped like `YYYY-MM-DD`? Shape only — calendar validity is
/// [`parse_calendar_date`]'s job (mirrors the TS split between `DAILY_PATH_RE`
/// and the calendar check).
fn is_date_shaped(value: &str) -> bool {
    let bytes = value.as_bytes();
    bytes.len() == 10
        && bytes.iter().enumerate().all(|(index, byte)| match index {
            4 | 7 => *byte == b'-',
            _ => byte.is_ascii_digit(),
        })
}

/// `value` as a **real** calendar date (`2026-02-31` is rejected, matching the
/// TS resolver — an impossible date must never resolve as a daily).
pub fn parse_calendar_date(value: &str) -> Option<&str> {
    if !is_date_shaped(value) {
        return None;
    }
    value.parse::<jiff::civil::Date>().ok()?;
    Some(value)
}

/// Extract the ISO date from a daily-note path (`daily/YYYY-MM-DD.md` in
/// Kore's layout), or `None` if it isn't one. Shape-only, like the TS
/// `dateFromDailyPath`.
pub fn date_from_daily_path(path: &str) -> Option<String> {
    daily_layout().date_from(path)
}

/// Today's local date as `YYYY-MM-DD` (timezone- and DST-correct via jiff,
/// matching the desktop's date-fns local "today").
pub fn today_date() -> String {
    jiff::Zoned::now().date().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn daily_paths_round_trip() {
        assert_eq!(daily_path("2026-06-11"), "daily/2026-06-11.md");
        assert_eq!(
            date_from_daily_path("daily/2026-06-11.md").as_deref(),
            Some("2026-06-11")
        );
        assert_eq!(date_from_daily_path("notes/2026-06-11.md"), None);
        assert_eq!(date_from_daily_path("daily/nope.md"), None);
    }

    /// Parity with `paths.ts`/`resolve.ts`: shape-valid but impossible dates
    /// are not dailies.
    #[test]
    fn calendar_validation_rejects_impossible_dates() {
        assert_eq!(parse_calendar_date("2026-06-11"), Some("2026-06-11"));
        assert_eq!(parse_calendar_date("2024-02-29"), Some("2024-02-29"));
        assert_eq!(parse_calendar_date("2026-02-31"), None);
        assert_eq!(parse_calendar_date("2026-13-01"), None);
        assert_eq!(parse_calendar_date("2026-6-1"), None);
        assert_eq!(parse_calendar_date("not-a-date"), None);
    }

    /// Parity with `vault-layout.test.ts` "daily formats Obsidian vaults use".
    #[test]
    fn nested_and_named_formats_round_trip() {
        let cases = [
            ("YYYY/MM/YYYY-MM-DD", "2026-12-04", "2026/12/2026-12-04.md"),
            (
                "YYYY/MM-MMMM/YYYY-MM-DD-dddd",
                "2026-12-04",
                "2026/12-December/2026-12-04-Friday.md",
            ),
            ("YYYY-MM-DD ddd", "2026-03-01", "2026-03-01 Sun.md"),
            ("MMM D, YYYY", "2026-09-07", "Sep 7, 2026.md"),
            ("MMMM Do, YYYY", "2026-01-22", "January 22nd, 2026.md"),
            ("MMMM Do, YYYY", "2026-01-11", "January 11th, 2026.md"),
            ("YYYY_MM_DD", "2026-12-04", "2026_12_04.md"),
        ];
        for (format, date, file) in cases {
            let json = serde_json::json!({ "folder": "Journal", "format": format }).to_string();
            let layout = DailyLayout::from_obsidian_json(&json);
            let path = format!("Journal/{file}");
            assert_eq!(layout.path_for(date), path, "{format}");
            assert_eq!(layout.date_from(&path).as_deref(), Some(date), "{format}");
        }
        let nested = DailyLayout::from_obsidian_json(r#"{"format":"YYYY/MM/YYYY-MM-DD"}"#);
        assert_eq!(nested.date_from("2026/11/2026-12-04.md"), None);
        let weekday = DailyLayout::from_obsidian_json(r#"{"format":"YYYY-MM-DD dddd"}"#);
        assert_eq!(weekday.date_from("2026-12-04 Monday.md"), None);
        for refused in ["YY-MM-DD", "gggg-[W]ww", "YYYY-MM-DD dd"] {
            let json = serde_json::json!({ "format": refused }).to_string();
            assert_eq!(
                DailyLayout::from_obsidian_json(&json),
                DailyLayout::default()
            );
        }
    }

    #[test]
    fn kore_json_daily_setup_wins() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir(dir.path().join(".obsidian")).unwrap();
        std::fs::write(
            dir.path().join(".obsidian/daily-notes.json"),
            r#"{"folder":"Journal/Daily","format":"DD-MM-YYYY"}"#,
        )
        .unwrap();
        let obsidian = DailyLayout::for_graph(dir.path());
        assert_eq!(
            obsidian.path_for("2026-12-05"),
            "Journal/Daily/05-12-2026.md"
        );
        std::fs::write(
            dir.path().join(".kore.json"),
            r#"{"integrations":{},"daily":{"folder":"journals","format":"YYYY_MM_DD","detected":true}}"#,
        )
        .unwrap();
        let stored = DailyLayout::for_graph(dir.path());
        assert_eq!(stored.path_for("2026-12-05"), "journals/2026_12_05.md");
        assert_eq!(kore_daily_json(r#"{"daily":"x"}"#), None);
    }

    #[test]
    fn periodic_notes_daily_settings_win_when_enabled() {
        let data = r#"{"daily":{"enabled":true,"folder":"Journal","format":"YYYY/MM/YYYY-MM-DD"}}"#;
        let json = periodic_daily_json(r#"["periodic-notes"]"#, data).unwrap();
        let layout = DailyLayout::from_obsidian_json(&json);
        assert_eq!(
            layout.path_for("2026-12-04"),
            "Journal/2026/12/2026-12-04.md"
        );
        assert_eq!(periodic_daily_json(r#"["calendar"]"#, data), None);
        let off = r#"{"daily":{"enabled":false,"folder":"Journal"}}"#;
        assert_eq!(periodic_daily_json(r#"["periodic-notes"]"#, off), None);
        let sets = r#"{"activeCalendarSet":"Work","calendarSets":[
            {"id":"Default","day":{"enabled":true,"folder":"Home"}},
            {"id":"Work","day":{"enabled":true,"folder":"Work","format":"YYYY-MM-DD"}}]}"#;
        let json = periodic_daily_json(r#"["periodic-notes"]"#, sets).unwrap();
        assert_eq!(
            DailyLayout::from_obsidian_json(&json).path_for("2026-12-04"),
            "Work/2026-12-04.md"
        );
    }

    #[test]
    fn obsidian_daily_layout_round_trips() {
        let layout = DailyLayout::from_obsidian_json(
            r#"{"folder":"Journal/Daily","format":"DD-MM-YYYY","template":"x"}"#,
        );
        assert_eq!(layout.path_for("2026-10-09"), "Journal/Daily/09-10-2026.md");
        assert_eq!(
            layout.date_from("Journal/Daily/09-10-2026.md").as_deref(),
            Some("2026-10-09")
        );
        assert_eq!(layout.date_from("daily/2026-10-09.md"), None);
        assert_eq!(layout.date_from("Journal/Daily/9-10-2026.md"), None);

        let unpadded = DailyLayout::from_obsidian_json(r#"{"format":"D.M.YYYY"}"#);
        assert_eq!(unpadded.path_for("2026-03-05"), "5.3.2026.md");
        assert_eq!(
            unpadded.date_from("5.3.2026.md").as_deref(),
            Some("2026-03-05")
        );
        assert_eq!(unpadded.date_from("05.03.2026.md"), None);

        assert_eq!(
            DailyLayout::from_obsidian_json(r#"{"format":"dddd"}"#),
            DailyLayout::default()
        );
        assert_eq!(
            DailyLayout::from_obsidian_json(r#"{"folder":"../x"}"#),
            DailyLayout::default()
        );
        for escaping in [
            r#"{"format":"[../../tmp/]YYYY-MM-DD"}"#,
            r#"{"format":"YYYY/../../MM/DD"}"#,
            r#"{"format":"/YYYY-MM-DD"}"#,
            r#"{"format":"[.hidden/]YYYY-MM-DD"}"#,
            r#"{"format":"YYYY\MM\DD"}"#,
        ] {
            assert_eq!(
                DailyLayout::from_obsidian_json(escaping),
                DailyLayout::default(),
                "{escaping}"
            );
        }
        let nested = DailyLayout::from_obsidian_json(r#"{"format":"YYYY/MM/DD"}"#);
        assert_eq!(nested.path_for("2026-10-09"), "2026/10/09.md");
    }

    #[test]
    fn today_is_iso_shaped() {
        assert!(parse_calendar_date(&today_date()).is_some());
    }
}

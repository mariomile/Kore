//! The MCP prompts: a daily and a weekly review, and connecting a note.
//! Each reads the vault through the same subcommands as the tools.

use serde_json::{json, Value};

use super::{note_resource, note_uri, text_content, Runner, Server};

/// Most notes the weekly review lists as changed this week.
pub(super) const WEEKLY_CHANGED_CAP: usize = 200;

/// One prompt: its MCP definition. Prompts only read, so they all survive
/// `--read-only`.
pub(super) struct Prompt {
    name: &'static str,
    title: &'static str,
    description: &'static str,
    /// (name, description, required)
    arguments: &'static [(&'static str, &'static str, bool)],
}

pub(super) const PROMPTS: [Prompt; 3] = [
    Prompt {
        name: "daily_review",
        title: "Daily review",
        description: "Review a day from its daily note and the open tasks: what happened, what was decided, what carries over.",
        arguments: &[("date", "YYYY-MM-DD; today when omitted", false)],
    },
    Prompt {
        name: "weekly_review",
        title: "Weekly review",
        description: "Review the last seven days from their daily notes, the other notes changed, and the open tasks.",
        arguments: &[],
    },
    Prompt {
        name: "connect_note",
        title: "Connect a note",
        description: "Find the notes one note should link to, or be linked from, that it isn't yet.",
        arguments: &[("note", "A YYYY-MM-DD date, graph-relative path, note id, title, or alias", true)],
    },
];

pub(super) fn prompt_definition(prompt: &Prompt) -> Value {
    json!({
        "name": prompt.name,
        "title": prompt.title,
        "description": prompt.description,
        "arguments": prompt.arguments.iter().map(|(name, description, required)| json!({
            "name": name, "description": description, "required": required
        })).collect::<Vec<_>>()
    })
}

/// A note embedded in a prompt message, as a `resource` content block.
fn note_content(note: &Value) -> Value {
    json!({ "type": "resource", "resource": note_resource(note, None) })
}

fn user_message(content: Value) -> Value {
    json!({ "role": "user", "content": content })
}

/// `title (kore://note/…)` lines for a list of `{ path, title }` rows.
fn note_lines(rows: &[Value]) -> String {
    rows.iter()
        .filter_map(|row| {
            let path = row["path"].as_str()?;
            let title = row["title"].as_str().unwrap_or(path);
            Some(format!("- {title} ({})", note_uri(path)))
        })
        .collect::<Vec<_>>()
        .join("\n")
}

/// The local calendar date of an RFC 3339 UTC `updatedAt`, so it compares
/// with the local dates the week is built from.
fn local_date(updated_at: &str, zone: &jiff::tz::TimeZone) -> Option<String> {
    let timestamp = updated_at.parse::<jiff::Timestamp>().ok()?;
    Some(timestamp.to_zoned(zone.clone()).date().to_string())
}

/// The graph-relative path of the week's note holding `date`:
/// `weekly/2026-W47.md` (ISO week, as the app names it).
fn weekly_note_path(date: jiff::civil::Date) -> String {
    let week = date.iso_week_date();
    format!("weekly/{:04}-W{:02}.md", week.year(), week.week())
}

/// The seven dates ending today, oldest first.
fn last_seven_days(today: jiff::civil::Date) -> Vec<String> {
    let mut dates = vec![today];
    while dates.len() < 7 {
        match dates[dates.len() - 1].yesterday() {
            Ok(previous) => dates.push(previous),
            Err(_) => break,
        }
    }
    dates.iter().rev().map(ToString::to_string).collect()
}

impl<R: Runner> Server<R> {
    pub(super) fn get_prompt(&self, params: &Value) -> Result<Value, (i64, String)> {
        let name = params
            .get("name")
            .and_then(Value::as_str)
            .ok_or((-32602, "missing prompt name".to_string()))?;
        let argument = |key: &str| {
            params
                .get("arguments")
                .and_then(|args| args.get(key))
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|value| !value.is_empty())
                .map(str::to_string)
        };
        let prompt = PROMPTS
            .iter()
            .find(|prompt| prompt.name == name)
            .ok_or((-32602, format!("unknown prompt: {name}")))?;
        let messages = match prompt.name {
            "daily_review" => self.daily_review(argument("date")),
            "weekly_review" => self.weekly_review(),
            _ => {
                let note = argument("note").ok_or((-32602, "`note` is required".to_string()))?;
                self.connect_note(note)?
            }
        };
        Ok(json!({ "description": prompt.description, "messages": messages }))
    }

    /// The open tasks as an embedded resource, or nothing when there is no
    /// index to read them from.
    fn open_tasks(&self) -> Option<Value> {
        let output = self.runner.run(&["tasks".to_string()], None);
        output.success.then(|| {
            user_message(json!({ "type": "resource", "resource": {
                "uri": "kore://tasks", "mimeType": "application/json", "text": output.text
            } }))
        })
    }

    fn daily_review(&self, date: Option<String>) -> Vec<Value> {
        let args = match &date {
            Some(date) => vec!["show".to_string(), "--".to_string(), date.clone()],
            None => vec!["today".to_string()],
        };
        let label = date.clone().unwrap_or_else(|| "today".to_string());
        let mut messages = Vec::new();
        match self.run_json(&args) {
            Ok(note) => messages.push(user_message(note_content(&note))),
            Err(message) => messages.push(user_message(text_content(format!(
                "There is no daily note to review for {label} ({message})."
            )))),
        }
        messages.extend(self.open_tasks());
        messages.push(user_message(text_content(format!(
            "This is my Kore daily note for {label} and my open tasks. Review the day: what \
             happened, what I decided, and what is still open. Then list what should carry over \
             to tomorrow, each with the note it comes from. Read linked notes or backlinks with \
             the Kore tools when the daily note alone is not enough."
        ))));
        messages
    }

    fn weekly_review(&self) -> Vec<Value> {
        let today = jiff::Zoned::now().date();
        let dates = last_seven_days(today);
        let (start, end) = (dates[0].clone(), dates[dates.len() - 1].clone());
        let week_path = weekly_note_path(today);
        // This week's own note first, when it exists: its focus frames the days.
        let mut messages: Vec<Value> = std::iter::once(week_path.clone())
            .chain(dates.iter().cloned())
            .filter_map(|note| {
                self.run_json(&["show".to_string(), "--".to_string(), note])
                    .ok()
            })
            .map(|note| user_message(note_content(&note)))
            .collect();
        // `list` is newest first, so the week's changes are a prefix: read one
        // more row than shown to know whether the cap cut the list short.
        let listed: Vec<Value> = self
            .run_json(&[
                "list".to_string(),
                "--kind=note".to_string(),
                format!("--limit={}", WEEKLY_CHANGED_CAP + 1),
            ])
            .ok()
            .and_then(|listed| listed["notes"].as_array().cloned())
            .unwrap_or_default();
        let zone = jiff::tz::TimeZone::system();
        let in_week: Vec<Value> = listed
            .into_iter()
            .take_while(|note| {
                note["updatedAt"]
                    .as_str()
                    .and_then(|at| local_date(at, &zone))
                    .is_some_and(|date| date >= start)
            })
            .collect();
        if !in_week.is_empty() {
            let shown = &in_week[..in_week.len().min(WEEKLY_CHANGED_CAP)];
            let more = if in_week.len() > WEEKLY_CHANGED_CAP {
                format!(
                    "\n(These are the {WEEKLY_CHANGED_CAP} most recent; more changed this week. \
                     recent_notes or list_notes reach the rest.)"
                )
            } else {
                String::new()
            };
            messages.push(user_message(text_content(format!(
                "Other notes I changed this week:\n{}{more}",
                note_lines(shown)
            ))));
        }
        messages.extend(self.open_tasks());
        messages.push(user_message(text_content(format!(
            "This is my week in Kore, {start} to {end}: the daily notes that exist, the other \
             notes I changed, and my open tasks. Write my weekly review: the main threads and \
             decisions, what moved and what stalled, and the open loops worth closing next week. \
             Read a changed note with read_note when its title is not enough, and cite notes by \
             title. This week's note is {week_path}: when you can write notes, add the review \
             there."
        ))));
        messages
    }

    fn connect_note(&self, note: String) -> Result<Vec<Value>, (i64, String)> {
        let shown = self
            .run_json(&["show".to_string(), "--".to_string(), note])
            .map_err(|message| (-32602, message))?;
        let path = shown["path"].as_str().unwrap_or_default().to_string();
        let title = shown["title"].as_str().unwrap_or(&path).to_string();
        let rows = |subcommand: &str, key: &str| {
            self.run_json(&[subcommand.to_string(), "--".to_string(), path.clone()])
                .ok()
                .and_then(|value| value[key].as_array().cloned())
                .unwrap_or_default()
        };
        let links: Vec<Value> = rows("links", "links")
            .into_iter()
            .filter(|link| link["path"].is_string())
            .collect();
        let backlinks = rows("backlinks", "backlinks");
        let listed = |rows: &[Value]| {
            if rows.is_empty() {
                "(none)".to_string()
            } else {
                note_lines(rows)
            }
        };
        Ok(vec![
            user_message(note_content(&shown)),
            user_message(text_content(format!(
                "It links to:\n{}\n\nIt is linked from:\n{}",
                listed(&links),
                listed(&backlinks)
            ))),
            user_message(text_content(format!(
                "Help me connect \"{title}\" into my Kore notes. Summarize it in two lines. Then \
                 search my notes for its main ideas, people and projects, and list the notes it \
                 should link to, or that should link to it, which are not linked yet: one line \
                 each, with why. Propose the links; do not edit any note unless I ask."
            ))),
        ])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_weekly_note_path_follows_iso_weeks() {
        let date = |y, m, d| jiff::civil::date(y, m, d);
        assert_eq!(weekly_note_path(date(2026, 11, 18)), "weekly/2026-W47.md");
        assert_eq!(weekly_note_path(date(2026, 11, 22)), "weekly/2026-W47.md");
        // 2027-01-01 is a Friday: its week's Thursday is in 2026.
        assert_eq!(weekly_note_path(date(2027, 1, 1)), "weekly/2026-W53.md");
        assert_eq!(weekly_note_path(date(2026, 1, 1)), "weekly/2026-W01.md");
    }

    #[test]
    fn a_change_counts_on_its_local_day() {
        let rome = jiff::tz::TimeZone::get("Europe/Rome").unwrap();
        assert_eq!(
            local_date("2026-10-11T22:30:00Z", &rome).as_deref(),
            Some("2026-10-12"),
            "half past midnight in Rome is still the 11th in UTC"
        );
        assert_eq!(local_date("not a time", &rome), None);
    }

    #[test]
    fn the_week_ends_today() {
        let dates = last_seven_days("2026-03-02".parse().unwrap());
        assert_eq!(dates.first().unwrap(), "2026-02-24");
        assert_eq!(dates.last().unwrap(), "2026-03-02");
        assert_eq!(dates.len(), 7);
    }
}

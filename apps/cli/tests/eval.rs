//! The MCP answer eval: twenty questions an agent asks a vault, asked over a
//! real `kore mcp` session, scored on recall (the notes that answer it are
//! in the reply) and on tokens (what the reply costs the agent). A gate like
//! the performance one: `eval/budget.json` holds the floor for recall and
//! the ceiling for tokens, and both only move the good way. Lower the token
//! ceiling when a change makes answers leaner, never raise it to get green.
//!
//! The fixture vault (`eval/vault/`) mixes the notes that answer with the
//! noise a real vault has: imported highlights, the memory kit's run log and
//! transit, a long work log.
//!
//! `KORE_EVAL_VAULT=<vault> KORE_EVAL_QUESTIONS=<file.json> cargo test -p
//! kore-cli --test eval -- --ignored --nocapture` asks a real vault the same
//! way (its own index, nothing written) and prints the report.

mod common;

use std::fs;
use std::path::{Path, PathBuf};

use serde::Deserialize;
use serde_json::{json, Value};

use common::*;

/// Characters counted as one token, as in `kore_cli::budget`.
const CHARS_PER_TOKEN: usize = 4;

#[derive(Deserialize)]
struct Question {
    id: u32,
    question: String,
    tool: String,
    arguments: Value,
    /// Notes the answer has to name.
    expect: Vec<String>,
}

#[derive(Deserialize)]
struct Budget {
    min_recall: f64,
    max_tokens: usize,
}

struct Score {
    id: u32,
    question: String,
    tokens: usize,
    found: usize,
    expected: usize,
    /// Memory bookkeeping lines the answer carried.
    noise: usize,
}

fn eval_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/eval")
}

fn questions(path: &Path) -> Vec<Question> {
    serde_json::from_str(&fs::read_to_string(path).unwrap()).unwrap()
}

fn copy_tree(from: &Path, to: &Path) {
    for entry in fs::read_dir(from).unwrap() {
        let entry = entry.unwrap();
        let target = to.join(entry.file_name());
        if entry.file_type().unwrap().is_dir() {
            fs::create_dir_all(&target).unwrap();
            copy_tree(&entry.path(), &target);
        } else {
            fs::copy(entry.path(), target).unwrap();
        }
    }
}

/// Every question over one MCP session against the vault at `root`.
fn ask(root: &Path, questions: &[Question]) -> Vec<Score> {
    let mut messages = vec![
        json!({ "jsonrpc": "2.0", "id": 0, "method": "initialize",
            "params": { "protocolVersion": "2025-06-18", "capabilities": {},
                        "clientInfo": { "name": "eval", "version": "0" } } }),
        json!({ "jsonrpc": "2.0", "method": "notifications/initialized" }),
    ];
    messages.extend(questions.iter().map(|question| {
        json!({ "jsonrpc": "2.0", "id": question.id, "method": "tools/call",
            "params": { "name": question.tool, "arguments": question.arguments } })
    }));
    let input: String = messages
        .iter()
        .map(|message| format!("{message}\n"))
        .collect();
    let output = kore_stdin_in(root, &["mcp", "--read-only"], &input);
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let replies: Vec<Value> = String::from_utf8(output.stdout)
        .unwrap()
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    questions
        .iter()
        .map(|question| {
            let reply = replies
                .iter()
                .find(|reply| reply["id"] == question.id)
                .unwrap_or_else(|| panic!("no reply to question {}", question.id));
            let text: String = reply["result"]["content"]
                .as_array()
                .map(|blocks| {
                    blocks
                        .iter()
                        .filter_map(|block| block["text"].as_str())
                        .collect()
                })
                .unwrap_or_default();
            Score {
                id: question.id,
                question: question.question.clone(),
                tokens: text.chars().count().div_ceil(CHARS_PER_TOKEN),
                found: question
                    .expect
                    .iter()
                    .filter(|path| text.contains(path.as_str()))
                    .count(),
                expected: question.expect.len(),
                // A note of theirs, not the folder names grep says it left out.
                noise: text
                    .lines()
                    .filter(|line| {
                        (line.contains("System/runs/") || line.contains("System/memory/inbox/"))
                            && line.contains(".md")
                    })
                    .count(),
            }
        })
        .collect()
}

/// The report, and the totals: recall over every expected note, tokens.
fn report(scores: &[Score]) -> (f64, usize) {
    println!(
        "{:>3}  {:>6}  {:>6}  {:>5}  question",
        "id", "recall", "tokens", "noise"
    );
    for score in scores {
        println!(
            "{:>3}  {:>3}/{:<2}  {:>6}  {:>5}  {}",
            score.id, score.found, score.expected, score.tokens, score.noise, score.question
        );
    }
    let found: usize = scores.iter().map(|score| score.found).sum();
    let expected: usize = scores.iter().map(|score| score.expected).sum();
    let tokens: usize = scores.iter().map(|score| score.tokens).sum();
    let recall = found as f64 / expected.max(1) as f64;
    println!(
        "recall {found}/{expected} ({:.0}%), {tokens} tokens",
        recall * 100.0
    );
    (recall, tokens)
}

#[test]
fn the_mcp_answers_stay_within_their_recall_and_token_budget() {
    let fixture = graph();
    copy_tree(&eval_dir().join("vault"), fixture.root());
    fixture.build_index();
    let scores = ask(
        fixture.root(),
        &questions(&eval_dir().join("questions.json")),
    );
    let (recall, tokens) = report(&scores);
    let budget: Budget =
        serde_json::from_str(&fs::read_to_string(eval_dir().join("budget.json")).unwrap()).unwrap();
    assert!(
        scores.iter().all(|score| score.noise == 0),
        "the run log or transit leaked into an answer"
    );
    assert!(
        recall >= budget.min_recall,
        "recall {recall:.2} fell below {}",
        budget.min_recall
    );
    assert!(
        tokens <= budget.max_tokens,
        "answers cost {tokens} tokens, over the budget of {}",
        budget.max_tokens
    );
}

#[test]
#[ignore = "asks a real vault: set KORE_EVAL_VAULT and KORE_EVAL_QUESTIONS"]
fn a_real_vault_answers() {
    let vault = std::env::var("KORE_EVAL_VAULT").expect("KORE_EVAL_VAULT");
    let file = std::env::var("KORE_EVAL_QUESTIONS").expect("KORE_EVAL_QUESTIONS");
    report(&ask(Path::new(&vault), &questions(Path::new(&file))));
}

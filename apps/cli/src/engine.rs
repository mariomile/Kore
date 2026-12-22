//! The JavaScript engine inside `kore`: runs `@kore/core`'s bundled indexer
//! (`packages/core/src/headless/indexer-main.ts`) with nothing installed, on
//! QuickJS. The desktop app runs the same code in its webview.
//!
//! The script is an ES module exporting `main(args, call)`; `call` runs one
//! native command, JSON in and JSON out, and `main` resolves the exit code.
//! `engine.js` provides the few web globals the core uses while it indexes.

use std::sync::mpsc;
use std::time::Duration;

use rquickjs::prelude::Func;
use rquickjs::{CatchResultExt, Context, Ctx, Function, Module, Object, Promise, Runtime};
use sha2::{Digest, Sha256};

use crate::error::CliError;

/// The globals the script finds, over the functions [`natives`] gives it.
const GLOBALS: &str = include_str!("engine.js");

/// Deeply nested Markdown recurses in the parser: the engine gets a thread
/// with a stack of its own, and stops the script a little before its end.
const THREAD_STACK: usize = 64 * 1024 * 1024;
const SCRIPT_STACK: usize = 60 * 1024 * 1024;

/// Run `script`'s `main` with `args`, answering its native commands with
/// `answer` on this thread; returns the exit code it resolves.
pub fn run(
    script: &str,
    args: &[&str],
    mut answer: impl FnMut(&str, &str) -> String,
) -> Result<i32, CliError> {
    let (requests, served) = mpsc::channel::<(String, String)>();
    let (replies, replied) = mpsc::channel::<String>();
    std::thread::scope(|scope| {
        let engine = std::thread::Builder::new()
            .name("kore-engine".into())
            .stack_size(THREAD_STACK)
            .spawn_scoped(scope, move || {
                evaluate(script, args, move |command, args| {
                    requests.send((command, args)).ok()?;
                    replied.recv().ok()
                })
            })?;
        // Ends when the engine is done and drops its side.
        for (command, args) in served {
            if replies.send(answer(&command, &args)).is_err() {
                break;
            }
        }
        engine
            .join()
            .map_err(|_| "the engine stopped".to_string())
            .and_then(|outcome| outcome)
            .map_err(CliError::runtime)
    })
}

/// Evaluate the module and drive it until `main` settles.
fn evaluate(
    script: &str,
    args: &[&str],
    call: impl Fn(String, String) -> Option<String> + 'static,
) -> Result<i32, String> {
    let runtime = Runtime::new().map_err(|err| err.to_string())?;
    runtime.set_max_stack_size(SCRIPT_STACK);
    let context = Context::full(&runtime).map_err(|err| err.to_string())?;
    context.with(|ctx| {
        drive(&ctx, script, args, call)
            .catch(&ctx)
            .map_err(|err| err.to_string())
    })
}

fn drive<'js>(
    ctx: &Ctx<'js>,
    script: &str,
    args: &[&str],
    call: impl Fn(String, String) -> Option<String> + 'static,
) -> rquickjs::Result<i32> {
    let install: Function = ctx.eval(GLOBALS)?;
    let run_next_timer: Function = install.call((natives(ctx)?,))?;

    let (module, evaluated) = Module::declare(ctx.clone(), "kore-indexer", script)?.eval()?;
    evaluated.finish::<()>()?;
    let main: Function = module.get("main")?;
    let call = Function::new(ctx.clone(), move |command: String, args: String| {
        call(command, args).ok_or(rquickjs::Error::Unknown)
    })?;
    let exit: Promise = main.call((args.to_vec(), call))?;
    loop {
        match exit.finish::<i32>() {
            // Every job has run and `main` still waits: a timer is due next.
            // With none left it would wait forever, so that is the error.
            Err(rquickjs::Error::WouldBlock) if run_next_timer.call::<_, bool>(())? => {}
            outcome => return outcome,
        }
    }
}

/// The Rust half of `engine.js`.
fn natives<'js>(ctx: &Ctx<'js>) -> rquickjs::Result<Object<'js>> {
    let native = Object::new(ctx.clone())?;
    native.set("log", Func::from(|line: String| eprintln!("{line}")))?;
    native.set("utf8", Func::from(|text: String| text.into_bytes()))?;
    native.set(
        "sha256",
        Func::from(|bytes: Vec<u8>| Sha256::digest(bytes).to_vec()),
    )?;
    native.set("parseUrl", Func::from(parse_url))?;
    native.set(
        "sleep",
        Func::from(|ms: f64| std::thread::sleep(Duration::from_secs_f64(ms / 1000.0))),
    )?;
    Ok(native)
}

/// The parts of the absolute WHATWG URL in `input`, as JSON; `None` when it
/// is not one.
fn parse_url(input: String) -> Option<String> {
    let url = url::Url::parse(&input).ok()?;
    let quirks = |read: fn(&url::Url) -> &str| read(&url).to_string();
    Some(
        serde_json::json!({
            "href": url.as_str(),
            "protocol": quirks(url::quirks::protocol),
            "username": quirks(url::quirks::username),
            "password": quirks(url::quirks::password),
            "host": quirks(url::quirks::host),
            "hostname": quirks(url::quirks::hostname),
            "port": quirks(url::quirks::port),
            "pathname": quirks(url::quirks::pathname),
            "search": quirks(url::quirks::search),
            "hash": quirks(url::quirks::hash),
            "origin": url::quirks::origin(&url),
        })
        .to_string(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run_answering_ok(script: &str) -> Result<i32, String> {
        run(script, &["--rebuild"], |command, args| {
            format!(r#"{{"ok":["{command}",{args}]}}"#)
        })
        .map_err(|err| err.to_string())
    }

    #[test]
    fn a_script_calls_the_host_waits_on_timers_and_resolves_its_exit_code() {
        let script = r#"
            const same = (actual, expected) => {
              const text = JSON.stringify(actual)
              if (text !== JSON.stringify(expected)) throw new Error(`got ${text}`)
            }
            export async function main(args, call) {
              same(args, ['--rebuild'])
              same(JSON.parse(call('note_read', '{"path":"è.md"}')), { ok: ['note_read', { path: 'è.md' }] })
              const order = []
              await Promise.all([
                new Promise((done) => setTimeout(done, 5)).then(() => order.push('late')),
                new Promise((done) => setTimeout(done, 0)).then(() => order.push('soon')),
              ])
              same(order, ['soon', 'late'])
              const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode('è'))
              same(Array.from(new Uint8Array(digest)).slice(0, 4), [151, 201, 22, 205])
              same(new URL('https://MÜNCHEN.de:443/a').hostname, 'xn--mnchen-3ya.de')
              same([URL.canParse('/nope'), URL.canParse('https://b.it')], [false, true])
              return 2
            }
        "#;
        assert_eq!(run_answering_ok(script), Ok(2));
    }

    #[test]
    fn a_script_that_throws_or_can_never_finish_is_an_error() {
        let threw =
            run_answering_ok("export async function main() { throw new Error('no such table') }");
        assert!(threw.unwrap_err().contains("no such table"));
        let stuck = run_answering_ok("export function main() { return new Promise(() => {}) }");
        assert!(stuck.is_err());
    }
}

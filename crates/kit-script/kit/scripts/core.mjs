// cyber-brain core: the pure formats of SPEC.md, no I/O. Shared by
// scripts/brain.mjs and the MCP bridge (mcp/lib/core.mjs is a verified copy).

export const LIMITS = {
  "identity/SOUL.md": 1500,
  "identity/USER.md": 2000,
  "identity/NOW.md": 1500,
  "memory/loops.md": 15000,
};
export const AGENT_MEMORY_LIMIT = 8000;
export const SUMMARY_MAX = 180;
export const FACT_KEYS = ["source", "since", "until", "was", "confidence"];
export const TRANSIT_KINDS = ["fact", "loop", "decision", "block", "observation", "skill"];
export const LOOP_STATUS = ["open", "waiting-user", "closed"];
export const SECRET_PATTERNS = [
  [/\bsk-[A-Za-z0-9_-]{20,}/, "API key (sk-)"],
  [/\bgh[pousr]_[A-Za-z0-9]{30,}/, "GitHub token"],
  [/\bgithub_pat_[A-Za-z0-9_]{30,}/, "GitHub token"],
  [/\bAKIA[0-9A-Z]{16}\b/, "AWS access key"],
  [/-----BEGIN [A-Z ]*PRIVATE KEY-----/, "private key"],
  [/\bxox[baprs]-[A-Za-z0-9-]{10,}/, "Slack token"],
];

// ---------- frontmatter (the YAML subset the kit writes) ----------

/** `value` up to the ` #` that starts a comment. */
function withoutComment(value) {
  let at = value.indexOf("#");
  while (at > 0 && !/\s/.test(value[at - 1])) at = value.indexOf("#", at + 1);
  return at < 0 ? value : value.slice(0, at).trimEnd();
}

/** A one-line YAML value: its quotes, or the comment after it, taken off. */
export function scalar(v) {
  const t = v.trim();
  const quoted = /^"((?:[^"\\]|\\[\s\S])*)"\s*(?:#[\s\S]*)?$/.exec(t);
  if (quoted) return quoted[1].replace(/\\(["\\])/g, "$1");
  const single = /^'((?:[^']|'')*)'\s*(?:#[\s\S]*)?$/.exec(t);
  if (single) return single[1].replace(/''/g, "'");
  const plain = withoutComment(t);
  if (plain === "true") return true;
  if (plain === "false") return false;
  // a number only when it says no more than that: `007` and `1.0` stay as they are
  return plain && String(Number(plain)) === plain && Number.isFinite(Number(plain)) ? Number(plain) : plain;
}

/** `text` as a YAML value on one line, in quotes when it would read as something else. */
export function yamlText(text) {
  const line = oneLine(text);
  const isPlain = /^[\p{L}\p{N}(]/u.test(line) && !/:(?:\s|$)|\s#|^(?:true|false|null|[\d.,:_-]+)$/i.test(line);
  return isPlain ? line : `"${line.replace(/(["\\])/g, "\\$1")}"`;
}

const FRONTMATTER_RE = /^---[ \t]*\r?\n(?:([\s\S]*?)\r?\n)?---[ \t]*(?:\r?\n|$)/;

/** A line at the margin of a frontmatter as people write them: a plain or quoted key, or an item of its list. */
const USUAL_LINE_RE = /^\s*(?:-(?:\s|$)|(?:[^\s"'&*!?|>%@`{}[\],#:-](?:[^:]|:(?!\s|$))*|"[^"\\]*"[ \t]*|'(?:[^']|'')*'[ \t]*):(?:\s|$))/;

/** What says how private a note is, on such a line, and what follows its colon there. */
const PRIVACY_LINE_RE = /^\s*["']?(private|sensitivity)["']?[ \t]*:([\s\S]*)$/i;

/** What says plainly that a note is not private, up to where its value ends. */
const NOT_PRIVATE = String.raw`\s*(["']?)(?:false|no|off|null|~|0|personal|shareable|public)\2[ \t]*(?:[ \t]#[^\n]*)?(?:[,}\n\r]|$)|[ \t]*(?:#[^\n]*)?(?:\n[\w-]+:(?:\s|$)|$)`;

/** Where some line is not a usual one, what may say so: the key without a plain no, or an escape that may spell it. */
const MAY_SAY_RES = [
  new RegExp(String.raw`(private|sensitivity)["']?\s*(?:#[^\n]{0,500}\n\s*)?:(?!${NOT_PRIVATE})`, "i"),
  /"[^"]*\\(?:x[\da-f]{2}|u[\da-f]{4}|U[\da-f]{8}|[ \t]*[\n\r])/i,
];

/** A key that stands for a word said elsewhere: `*name : true`. */
const ALIAS_KEY_RE = /(?<![^\s{,?])\*[^\s,{}[\]]+\s*:(?:\s|$)/;

/** Where a line ends for YAML, and for the other apps that write notes. */
const LINE_ENDS = [/\r?\n/, /[\n\r\u{2028}\u{2029}]/u];

const isSaid = (line) => !/^\s*(?:#|$)/.test(line);

const indentOf = (line) => line.length - line.trimStart().length;

/** Whether these lines mark their note private: by their own keys when all are as people write them, else by any that may. */
function isMarkedOn(lines) {
  const said = lines.filter(isSaid);
  // a key further in than the first one belongs to something else
  const margin = indentOf(said[0] ?? "");
  const isAtMargin = (line) => indentOf(line) <= margin;
  if (said.some((line) => isAtMargin(line) && !USUAL_LINE_RE.test(line))) {
    const raw = said.join("\n");
    return MAY_SAY_RES.some((may) => may.test(raw)) || (/private|sensitivity/i.test(raw) && ALIAS_KEY_RE.test(raw));
  }
  return said.some((line, at) => {
    const [, key, value = ""] = (isAtMargin(line) && PRIVACY_LINE_RE.exec(line)) || [];
    if (!key) return false;
    // a value may stand further in on the line below
    const below = said[at + 1] ?? "";
    return isMark(key, !isSaid(value) && indentOf(below) > indentOf(line) ? below : value);
  });
}

/** Whether `value` marks a note private under `key`. One that is more than plain or quoted words does: what can't be read here may say so. */
function isMark(key, value) {
  // `!!bool true` and `&name true` say `true`
  const written = value.trim().replace(/^(?:[!&]\S*\s+)+/, "");
  const says = String(scalar(written)).trim().toLowerCase();
  if (/^["'*|>!&?]|\\/.test(says)) return true;
  return key.toLowerCase() === "private" ? ["true", "yes", "on"].includes(says) || Number(says || 0) === 1 : says === "private";
}

/** Whether a note is marked private, by any spelling of `private: true` or `sensitivity: private`: nothing that leaves the brain may hold any of it. */
export function isPrivateNote(text) {
  const raw = FRONTMATTER_RE.exec(text)?.[1] ?? "";
  return LINE_ENDS.some((end) => isMarkedOn(raw.split(end)));
}

export function parseFrontmatter(text) {
  const m = FRONTMATTER_RE.exec(text);
  if (!m) return { data: {}, body: text, hasFrontmatter: false };
  const data = {};
  let key = null;
  for (const line of (m[1] ?? "").split(/\r?\n/)) {
    if (!line.trim() || line.trim().startsWith("#")) continue;
    const top = /^([A-Za-z0-9_"'.-]+)[ \t]*:\s*(.*)$/.exec(line);
    if (top && !line.startsWith(" ")) {
      key = top[1].replace(/^["']|["']$/g, "");
      data[key] = top[2] ? scalar(top[2]) : null;
      continue;
    }
    if (!key) continue;
    const item = /^\s+-\s+(.*)$/.exec(line);
    if (item) {
      if (!Array.isArray(data[key])) data[key] = [];
      data[key].push(scalar(item[1]));
      continue;
    }
    const sub = /^\s+([A-Za-z0-9_.-]+):\s*(.*)$/.exec(line);
    if (sub) {
      if (data[key] === null || typeof data[key] !== "object" || Array.isArray(data[key])) data[key] = {};
      data[key][sub[1]] = scalar(sub[2]);
    }
  }
  return { data, body: text.slice(m[0].length), hasFrontmatter: true };
}

// ---------- fact lines ----------

/** The keys that close a fact or transit line, whole; what they say may hold links. */
const KEYS_RE = /^\[(source:(?:\[\[[^[\]]*\]\]|\[[^[\]]*\]|[^\]])*)\]\s*$/;

/** Between two keys; a `;` in what one says is no end of it. */
const KEY_END_RE = /;\s*(?=[a-z_]+:)/;

/**
 * What a line says and the keys that close it, or null when none do. The keys
 * start at the last `[source:`: a pattern over the whole line would try each
 * bracket of it, and a line with many would take minutes.
 */
function splitKeys(line) {
  const at = line.lastIndexOf("[source:");
  const m = at < 0 ? null : KEYS_RE.exec(line.slice(at));
  return m && { head: line.slice(0, at).trimEnd(), keys: m[1] };
}

export function parseFact(line) {
  const split = splitKeys(line);
  const said = split && /^\s*[-*](?:\s+(.*))?$/.exec(split.head);
  if (!said) return null;
  const text = said[1] ?? "";
  const meta = {};
  const order = [];
  for (const part of split.keys.split(KEY_END_RE)) {
    const kv = /^([a-z_]+):\s*(.*)$/.exec(part.trim());
    if (!kv) return { text, meta, order, error: `bad key segment "${part.trim()}"` };
    meta[kv[1]] = kv[2].trim();
    order.push(kv[1]);
  }
  let error = null;
  const unknown = order.filter((k) => !FACT_KEYS.includes(k));
  if (unknown.length) error = `unknown key ${unknown.join(", ")}`;
  const idx = order.map((k) => FACT_KEYS.indexOf(k));
  if (!error && idx.some((v, i) => i > 0 && v < idx[i - 1])) error = "keys out of order (source, since, until, was, confidence)";
  for (const d of ["since", "until"]) if (!error && meta[d] && !/^\d{4}-\d{2}-\d{2}$/.test(meta[d])) error = `${d} is not YYYY-MM-DD`;
  return { text, meta, order, error };
}

export function trueOn(fact, date) {
  const { since, until } = fact.meta;
  if (since && since > date) return false;
  if (until && until <= date) return false;
  return true;
}

// ---------- loops and runs ----------

export function parseLoops(text) {
  const loops = [];
  const parts = text.split(/^## (?=loop-)/m).slice(1);
  for (const p of parts) {
    const lines = p.split(/\r?\n/);
    const loop = { id: lines[0].trim(), fields: {}, stateLines: 0 };
    for (const l of lines.slice(1)) {
      const kv = /^- ([a-z-]+):\s*(.*)$/.exec(l);
      if (kv) {
        if (kv[1] === "state") loop.stateLines++;
        loop.fields[kv[1]] = kv[2].trim();
      }
    }
    loops.push(loop);
  }
  return loops;
}

export function parseRuns(text) {
  const runs = [];
  const parts = text.split(/^## (?=\d{4}-\d{2}-\d{2}T)/m).slice(1);
  for (const p of parts) {
    const lines = p.split(/\r?\n/);
    const run = { header: lines[0].trim(), fields: {}, writes: [] };
    for (const l of lines.slice(1)) {
      const kv = /^- ([a-z]+):\s*(.*)$/.exec(l);
      if (!kv) continue;
      if (kv[1] === "write") run.writes.push(kv[2]);
      else run.fields[kv[1]] = kv[2].trim();
    }
    runs.push(run);
  }
  return runs;
}


// ---------- formatters (the only place the line formats are written) ----------

export const oneLine = (s) => String(s ?? "").replace(/[\r\n]+/g, " ").replace(/\s+/g, " ").trim();

export function slugify(s, max = 48) {
  return oneLine(s).normalize("NFKD").replace(/[̀-ͯ]/g, "").toLowerCase()
    .replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, max).replace(/-+$/, "") || "item";
}

/** `- <fact> [source: ...; since: ...; until: ...; was: ...; confidence: ...]` */
export function formatFact(text, meta) {
  const parts = [];
  // what would read as one more key can't stand in a value
  for (const k of FACT_KEYS) if (meta[k]) parts.push(`${k}: ${oneLine(meta[k]).replace(/;(?=\s*[a-z_]+:)/g, ",")}`);
  return `- ${oneLine(text)} [${parts.join("; ")}]`;
}

/** Close a bracketed fact line: add `until:` and keep everything else. */
export function closeFactLine(line, until) {
  const f = parseFact(line);
  if (!f || f.error) return null;
  return formatFact(f.text, { ...f.meta, until });
}

export const formatTransit = (kind, text, target, source, since, was) =>
  `- [${kind}] ${oneLine(text)} -> ${oneLine(target || "?")} [source: ${oneLine(source)}; since: ${since}${was ? `; was: ${oneLine(was)}` : ""}]`;

/** Parse a transit entry into { kind, text, target, meta, error } or null. What it says may hold an arrow too. */
export function parseTransit(line) {
  const split = splitKeys(line);
  const said = split && /^\s*- \[([a-z]+)\] (.+) -> (.+)$/.exec(split.head);
  if (!said) return null;
  const { meta, error } = parseFact(`- x [${split.keys}]`);
  return { kind: said[1], text: said[2], target: said[3].trim(), meta, error };
}

/** The same fact, whatever its case, spacing or closing stop. */
export const factKey = (text) => oneLine(text).toLowerCase().replace(/[.;,!]+$/, "");

/** Whether `line` is a fact that says just `text`, and still holds. */
export function isOpenFact(line, text) {
  const fact = parseFact(line);
  return !!fact && !fact.error && !fact.meta.until && factKey(fact.text) === factKey(text);
}

/**
 * The line among `lines` that already holds `text` and still holds now: an
 * open fact line (no `until:`) or a transit entry. `null` when there is none,
 * so remember writes it.
 */
export function findSameFact(lines, text) {
  const key = factKey(text);
  return lines.find((line) => {
    // a transit entry also reads as a fact line, so it goes first
    const entry = parseTransit(line);
    if (entry) return factKey(entry.text) === key;
    return isOpenFact(line, text);
  }) ?? null;
}

/**
 * Whether the note of `lines` already knows what an entry queued on `since`
 * says: it holds it, held it on that day, or says what replaced it since.
 */
export function isFactKnown(lines, text, since) {
  const key = factKey(text);
  return lines.some((line) => {
    const fact = parseFact(line);
    if (!fact || fact.error) return false;
    const { since: from, until, was } = fact.meta;
    return factKey(fact.text) === key ? !until || since < until : !!was && factKey(was) === key && (!from || since < from);
  });
}

/**
 * Where in `lines` stands what `replaces` names, whole or in part, by what a
 * fact says and not by its keys: the open fact with just those words, else
 * every open one that holds them, so that several mean nobody can tell which.
 * What no fact ever said may be the first other line that holds it.
 */
export function findReplaced(lines, replaces) {
  const needle = oneLine(replaces).toLowerCase();
  const holds = (text) => oneLine(text).toLowerCase().includes(needle);
  const said = lines.map((line, at) => ({ at, line, fact: parseFact(line) }));
  const named = said.filter(({ fact }) => fact && holds(fact.text));
  const open = named.filter(({ fact }) => !fact.meta.until);
  const same = open.filter(({ fact }) => factKey(fact.text) === factKey(replaces));
  const other = named.length ? [] : said.filter(({ line, fact }) => !fact && !/^(?:---\s*$|description:)/.test(line) && holds(line)).slice(0, 1);
  return [...(same.length ? same.slice(0, 1) : open), ...other].map(({ at }) => at);
}

export function formatLoop({ id, title, opened, resurface, status = "open", owner, state, context }) {
  const lines = [`## ${id}`, `- title: ${oneLine(title)}`, `- opened: ${opened}`];
  if (resurface) lines.push(`- resurface: ${resurface}`);
  lines.push(`- status: ${status}`);
  if (owner) lines.push(`- owner: ${oneLine(owner)}`);
  lines.push(`- state: ${oneLine(state || "open")}`);
  if (context) lines.push("", String(context).trim());
  return lines.join("\n");
}

// ---------- exclusions (forget / never re-import) ----------

const EXCLUSION_META_RE = /^[-*]\s+(.+?)\s*\[([^\]]*)\]\s*$/;

/** Parse System/memory/exclusions.md into { topic, reason, since } entries. */
export function parseExclusions(text) {
  const { body } = parseFrontmatter(text);
  const out = [];
  for (const raw of body.split(/\r?\n/)) {
    const line = raw.trim();
    if (!/^[-*]\s+/.test(line)) continue;
    const withMeta = EXCLUSION_META_RE.exec(line);
    if (withMeta) {
      const meta = {};
      for (const part of withMeta[2].split(/;\s*/)) {
        const kv = /^([a-z_]+):\s*(.*)$/.exec(part.trim());
        if (kv) meta[kv[1]] = kv[2].trim();
      }
      const topic = oneLine(withMeta[1]);
      if (topic) out.push({ topic, reason: meta.reason || null, since: meta.since || null });
      continue;
    }
    const topic = oneLine(line.replace(/^[-*]\s+/, ""));
    if (topic) out.push({ topic, reason: null, since: null });
  }
  return out;
}

/** Format one exclusion line: `- <topic> [reason: ...; since: YYYY-MM-DD]`. */
export function formatExclusion(topic, { reason, since } = {}) {
  const parts = [];
  if (reason) parts.push(`reason: ${oneLine(reason)}`);
  if (since) parts.push(`since: ${oneLine(since)}`);
  return parts.length ? `- ${oneLine(topic)} [${parts.join("; ")}]` : `- ${oneLine(topic)}`;
}

/** Return the first active exclusion whose topic appears in `text`, or null. */
export function matchesExclusion(text, exclusions) {
  const hay = oneLine(text).toLowerCase();
  if (!hay) return null;
  for (const ex of exclusions) {
    const needle = oneLine(ex.topic).toLowerCase();
    if (needle.length >= 2 && hay.includes(needle)) return ex;
  }
  return null;
}

const MONTHS = {
  jan: 1, january: 1, gen: 1, gennaio: 1, feb: 2, february: 2, febbraio: 2, mar: 3, march: 3, marzo: 3,
  apr: 4, april: 4, aprile: 4, may: 5, mag: 5, maggio: 5, jun: 6, june: 6, giu: 6, giugno: 6,
  jul: 7, july: 7, lug: 7, luglio: 7, aug: 8, august: 8, ago: 8, agosto: 8, sep: 9, sept: 9, september: 9,
  set: 9, settembre: 9, oct: 10, october: 10, ott: 10, ottobre: 10, nov: 11, november: 11, novembre: 11,
  dec: 12, december: 12, dic: 12, dicembre: 12,
};
const pad = (n) => String(n).padStart(2, "0");

/**
 * Resolve a date the user gave into YYYY-MM-DD. A full date is returned as is.
 * A day and month without a year is the next occurrence on or after `today`
 * (deadlines), or with `past: true` the last occurrence on or before it (when
 * something happened). Returns { date, assumedYear } or null.
 */
export function resolveDate(text, today, { past = false } = {}) {
  const t = oneLine(text).toLowerCase().replace(/(\d)(st|nd|rd|th)\b/g, "$1").replace(/,/g, " ");
  let m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(t);
  if (m) return { date: t, assumedYear: false };
  let day, month, year;
  if ((m = /^(\d{1,2})\s+([a-z]+)\.?(?:\s+(\d{4}))?$/.exec(t))) [day, month, year] = [Number(m[1]), MONTHS[m[2]], m[3]];
  else if ((m = /^([a-z]+)\.?\s+(\d{1,2})(?:\s+(\d{4}))?$/.exec(t))) [day, month, year] = [Number(m[2]), MONTHS[m[1]], m[3]];
  else if ((m = /^(\d{1,2})[/.](\d{1,2})(?:[/.](\d{4}))?$/.exec(t))) [day, month, year] = [Number(m[1]), Number(m[2]), m[3]];
  else if ((m = /^(?:end of|fine(?: di)?)\s+([a-z]+)(?:\s+(\d{4}))?$/.exec(t)) && MONTHS[m[1]]) {
    month = MONTHS[m[1]]; year = m[2];
    const y0 = Number(year || today.slice(0, 4));
    day = new Date(Date.UTC(y0, month, 0)).getUTCDate();
  }
  else return null;
  if (!month || month > 12 || day < 1 || day > 31) return null;
  if (year) return { date: `${year}-${pad(month)}-${pad(day)}`, assumedYear: false };
  let y = Number(today.slice(0, 4));
  if (!past && `${y}-${pad(month)}-${pad(day)}` < today) y++;
  if (past && `${y}-${pad(month)}-${pad(day)}` > today) y--;
  return { date: `${y}-${pad(month)}-${pad(day)}`, assumedYear: true };
}

// ---------- what is on a topic (SPEC 4.10) ----------

/** The order of two texts by their characters, the same on every machine. */
const compare = (a, b) => (a < b ? -1 : Number(a > b));

/** Words that say nothing of a subject, in the languages the kit is used in. `ai` stays: it is one. */
const SMALL_WORDS = new Set(
  ("the an of to in on at for with and or from by is are be how what about my our " +
    "il lo la gli le un uno una di da con su per tra fra ed del della dei delle dello degli al alla " +
    "alle allo agli dal dalla dai nel nella nei nelle sul sulla sui che come cosa sono non mio mia miei").split(" "),
);
/** A longer topic is a text, and says what it is about in its first words. */
const TOPIC_MAX_WORDS = 16;
/** With this many items that hold every word, those that hold only some are not worth a look. */
const ENOUGH = 3;

/** `text` without case, or the accents of Latin letters: in other scripts a mark makes another letter. */
export const foldText = (text) =>
  (/^\p{ASCII}*$/u.test(text) ? text : text.normalize("NFD").replace(/(\p{Script=Latin})\p{M}+/gu, "$1").normalize("NFC")).toLowerCase();

/** The words of `text` without case, accents or punctuation, a space between them. */
export const foldWords = (text) => (foldText(text).match(/[\p{L}\p{N}]+/gu) || []).join(" ");

/** What may follow a short word that ended with a vowel, in English and Italian: `cas` is `casa`, `case`, `cases`. */
const VOWEL_ENDINGS = ["a", "e", "i", "o", "y", "es", "ie", "ies", "he", "hi"];
/** And one that ended with a consonant: `app` is `app` and `apps`, not `apple`. */
const PLURAL_ENDINGS = ["", "s", "es"];

/**
 * What stands for `word` in its singular and plural, as { text, endings }: the
 * words that start with `text` and end with one of `endings`, or any way when
 * `endings` is null, for a text long enough to tell by itself.
 */
function wordForms(word) {
  if (!/\p{L}$/u.test(word)) return { text: word, endings: [""] };
  if (word.length < 4) return { text: word, endings: PLURAL_ENDINGS };
  const singular = word.replace(/ies$/, "y").replace(/(x|ch|sh|ss|z)es$/, "$1").replace(/(?<![isu])s$/, "");
  if (!/[aeiouy]$/.test(singular)) return { text: singular, endings: singular.length < 4 ? PLURAL_ENDINGS : null };
  const text = singular.slice(0, -1).replace(/(?<=[cg])h$/, "");
  // the word as it is, too: `atlas` is no plural
  return { text, endings: text.length < 5 ? [...new Set([...VOWEL_ENDINGS, word.slice(text.length)])] : null };
}

/** The first words of `topic` that tell what it is about, each as { text, endings }; any when none does. */
export function topicWords(topic) {
  const all = foldWords(topic).split(" ").filter(Boolean);
  const telling = all.filter((word) => !SMALL_WORDS.has(word) && (word.length > 1 || /\p{N}/u.test(word)));
  const forms = (telling.length ? telling : all).map(wordForms);
  return [...new Map(forms.map((word) => [word.text, word])).values()].slice(0, TOPIC_MAX_WORDS);
}

const isInWord = (char) => /[\p{L}\p{N}]/u.test(char);

/** Whether `folded` holds a word that `word` stands for. */
function holds(folded, { text, endings }) {
  for (let at = folded.indexOf(text); at >= 0; at = folded.indexOf(text, at + 1)) {
    if (isInWord(folded.charAt(at - 1))) continue;
    if (endings === null) return true;
    let end = at + text.length;
    while (isInWord(folded.charAt(end))) end++;
    if (endings.includes(folded.slice(at + text.length, end))) return true;
  }
  return false;
}

/**
 * Those of `items` whose text holds every one of `words`, in their order; when
 * these are few, then those that hold over half, the most first, or, with
 * `half`, just half when none holds them all. As [{ item, isPartial }].
 */
export function onTopic(items, textOf, words, { half = false } = {}) {
  if (!words.length) return [];
  const counted = items.map((item) => {
    const text = foldText(textOf(item));
    return { item, count: words.filter((word) => holds(text, word)).length };
  });
  const full = counted.filter(({ count }) => count === words.length);
  const least = words.length / 2 + (half && !full.length ? 0 : 0.5);
  const some = full.length >= ENOUGH ? [] : counted.filter(({ count }) => count < words.length && count >= least).sort((a, b) => b.count - a.count);
  return [...full.map(({ item }) => ({ item, isPartial: false })), ...some.map(({ item }) => ({ item, isPartial: true }))];
}

/** A fact that opens with its day tells what happened then, not how things are. */
const EVENT_RE = /^[*_(]*\d{4}-\d{2}-\d{2}\b/;
/** `Price: 4 euro` gives a value to `Price`. */
const KEYED_RE = /^([^:]{2,40}): \S/;
/** More lines than this under one key are a list, not values that disagree. */
const MAX_VALUES = 3;

/**
 * The well-formed fact lines of a note that are true on `at`, in their order:
 * [{ file, line, fact, source, since?, was?, confidence?, event?, oneOf? }].
 * `oneOf` is how many values the note gives to the same `Key:` when they differ.
 */
export function factsInNote({ path, text }, at) {
  const facts = [];
  text.split(/\r?\n/).forEach((line, i) => {
    const parsed = line.includes("[source:") ? parseFact(line) : null;
    if (!parsed || parsed.error || !trueOn(parsed, at)) return;
    const { source = "", since, was, confidence } = parsed.meta;
    facts.push({
      file: path, line: i + 1, fact: parsed.text, source,
      ...(since ? { since } : {}), ...(was ? { was } : {}), ...(confidence ? { confidence } : {}),
      ...(EVENT_RE.test(parsed.text) ? { event: true } : {}),
    });
  });
  const keyOf = ({ event, fact }) => { const m = event ? null : KEYED_RE.exec(fact); return m && foldWords(m[1]); };
  const values = new Map();
  for (const f of facts) {
    const key = keyOf(f);
    if (key !== null) values.set(key, (values.get(key) || new Set()).add(foldWords(f.fact)));
  }
  return facts.map((f) => {
    const seen = values.get(keyOf(f));
    return seen && seen.size > 1 && seen.size <= MAX_VALUES ? { ...f, oneOf: seen.size } : f;
  });
}

/** How things are before what happened, sure before unsure, the newest first. */
const byWorth = (a, b) =>
  Number(!!a.event) - Number(!!b.event) ||
  Number(a.confidence === "low") - Number(b.confidence === "low") ||
  compare(b.since || "", a.since || "") || compare(a.file, b.file) || a.line - b.line;

/**
 * The facts of `notes` ([{ path, text }]) true on `at` that tell of `words`,
 * the most useful first, each once. The path of its note counts as what a fact
 * says, but for the `system` folder, which would be the topic of them all.
 */
export function factsOn(notes, words, at, system) {
  const facts = notes.flatMap((note) => factsInNote(note, at)).sort(byWorth);
  const placeOf = (file) => (file.startsWith(`${system}/`) ? file.slice(system.length + 1) : file);
  const once = new Map();
  for (const { item, isPartial } of onTopic(facts, ({ file, fact, was }) => `${placeOf(file)} ${fact} ${was || ""}`, words, { half: true })) {
    // `Status: paused` in two notes tells of two things
    const subject = KEYED_RE.test(item.fact) ? item.file : "";
    const text = `${subject}\n${foldText(item.fact).replace(/[\s.;,!]+$/, "")}`;
    if (!once.has(text)) once.set(text, isPartial ? { ...item, partial: true } : item);
  }
  return [...once.values()];
}

// ---------- episodes and the brief (SPEC 4.9) ----------

/** Tokens a text costs, estimated at four characters per token. */
export const estimateTokens = (s) => Math.ceil(String(s ?? "").length / 4);

export const BRIEF_DEFAULT_TOKENS = 2000;
const MAX_SUMMARY = 600, MAX_NEXT = 240, MAX_STATE = 200, MAX_FACT = 240, MAX_SOURCE = 60, MAX_LABEL = 80;
const MAX_LOOPS = 10, MAX_DECISIONS = 5, MAX_FACTS = 30, MAX_EVENTS = 8, MAX_EARLIER = 5;
/** The keys nearly every note has: their names say nothing of what it is about. */
export const USUAL_KEYS = ["type", "tags", "status", "date", "created", "updated", "title", "description", "agent"];
/** How many of the newest episodes a brief reads, and of those on its topic: one more than it shows says that there are more. */
export const BRIEF_EPISODES = MAX_EARLIER + 2;
/** How many notes on the topic a brief names. */
export const BRIEF_NOTES = 5;

/** The part of the budget each section is sure of; what they leave goes to those cut short, in their order. */
const SHARES = { session: 0.2, now: 0.2, user: 0.2, loops: 0.1, decisions: 0.07, notes: 0.05, facts: 0.13, events: 0.03, earlier: 0.02 };

/** Split an episode note into its frontmatter, title, summary, `## Next` items and body. */
export function parseEpisode(text) {
  const { data, body } = parseFrontmatter(text);
  const lines = body.split(/\r?\n/);
  const h1 = lines.findIndex((l) => l.startsWith("# "));
  const title = oneLine(h1 >= 0 ? lines[h1].slice(2) : "") || oneLine(data.description);
  const rest = lines.slice(h1 + 1);
  const firstSection = rest.findIndex((l) => l.startsWith("## "));
  const summary = oneLine(rest.slice(0, firstSection < 0 ? rest.length : firstSection).join(" "));
  const next = [];
  const at = rest.findIndex((l) => l.trim() === "## Next");
  for (const l of at < 0 ? [] : rest.slice(at + 1)) {
    if (l.startsWith("## ")) break;
    const item = /^\s*[-*]\s+(.*)$/.exec(l);
    if (item && item[1].trim()) next.push(oneLine(item[1]));
  }
  return { data, title, summary, next, body };
}

const clip = (s, max) => (s.length > max ? `${s.slice(0, max - 1).trimEnd()}…` : s);
const noteName = (file) => file.replace(/^.*\//, "").replace(/\.md$/, "");
const tagged = (text, tags) => { const said = tags.filter(Boolean); return said.length ? `${text} (${said.join(", ")})` : text; };

/** The first `max` of `items` as lines, and how many others there are. */
const capped = (items, max, line) => ({ items: items.slice(0, max).map((item) => line(item)), others: Math.max(0, items.length - max) });

/** How a section tells of the `left` items it leaves out, and where they are. */
const countLeft = (where) => (left) => `- (${left} more: ${where})`;
/** The same of items the caller stops looking for soon after those shown: how many there are nobody knows. */
const sayMore = (where) => () => `- (more: ${where})`;

const PARTIAL = "some words only";

function sessionItems({ title, agent, ended, path, summary, next }, isPartial) {
  const when = ended.replace("T", " ").replace(/:\d{2}Z$/, "Z");
  return [
    `**${title}**: ${agent}, ${when} ([[${noteName(path)}]]${isPartial ? `, ${PARTIAL}` : ""})`,
    ...(summary ? [clip(summary, MAX_SUMMARY)] : []),
    ...next.map((item) => `- next: ${clip(item, MAX_NEXT)}`),
  ];
}
const sessionLine = ({ date, agent, title, path, next }, isPartial) =>
  tagged(`- ${date} ${agent}: ${title}`, [`[[${noteName(path)}]]`, next.length && `${next.length} next`, isPartial && PARTIAL]);

/** The last session on the topic in full, and the last of all in a line when that is another. */
function lastSession(newest, last, where) {
  const isNewest = last?.item === newest;
  return {
    name: !last || isNewest ? "Last session" : "Last session on the topic",
    share: SHARES.session,
    items: [
      ...(last ? sessionItems(last.item, last.isPartial) : []),
      ...(isNewest ? [] : [`${sessionLine(newest)}, the newest, on something else`]),
    ],
    more: countLeft(where),
  };
}

function loopLine({ id, fields }, twin, today) {
  const { title, state, opened, resurface, owner, status } = fields;
  return tagged(`- ${id}: ${title || id}${state ? `: ${clip(state, MAX_STATE)}` : ""}`, [
    status === "waiting-user" && "waiting for the user",
    owner && `owner ${owner}`,
    opened && `opened ${opened}`,
    resurface && (resurface < today ? `past ${resurface}, check if still open` : resurface > today ? `resurface ${resurface}` : "due today"),
    twin && `same title as ${twin.id}`,
  ]);
}

/** Whether a loop still waits for someone. */
export const isOpenLoop = ({ fields }) => !/^closed\b/i.test(fields.status || "");

/** The open loops on the topic, or without one those due first; the rest as a count. */
function loopSection(source, words, today, where) {
  const loops = parseLoops(source)
    .filter(isOpenLoop)
    .sort((a, b) => compare(a.fields.resurface || "9999", b.fields.resurface || "9999") || compare(a.id, b.id));
  const textOf = ({ id, fields }) => `${id.slice("loop-".length)} ${fields.title || ""} ${fields.state || ""}`;
  // one with only some of the words is most often about something else: it is counted
  const related = words.length ? onTopic(loops, textOf, words).filter(({ isPartial }) => !isPartial).map(({ item }) => item) : loops;
  const titleOf = (loop) => foldWords(loop.fields.title || loop.id);
  const past = loops.filter(({ fields }) => fields.resurface && fields.resurface < today).length;
  const { items } = capped(related, MAX_LOOPS, (loop) => {
    const first = related.find((other) => titleOf(other) === titleOf(loop));
    return loopLine(loop, first === loop ? null : first, today);
  });
  return {
    name: "Open loops",
    share: SHARES.loops,
    items,
    others: loops.length - items.length,
    more: (left) => `- (${left} more open${past ? `; ${past} of all ${loops.length} past their date` : ""}: ${where})`,
  };
}

/** `superseded` for one that names what replaced it, whatever its status says. */
const stateOf = ({ status, supersededBy }) => (supersededBy ? "superseded" : status.toLowerCase());
const DECISION_ORDER = ["proposed", "superseded"];

function parseDecision({ path, text }) {
  const { data, title } = parseEpisode(text);
  const day = /^\d{4}-\d{2}-\d{2}/.exec(noteName(path));
  return {
    path,
    date: oneLine(data.date) || (day ? day[0] : ""),
    title: title || noteName(path),
    description: oneLine(data.description),
    status: oneLine(data.status),
    supersededBy: oneLine(data.superseded_by),
  };
}

/** The decisions on the topic: those in force, then the proposed, then the superseded, the newest first. */
function decisionSection(notes, words, where) {
  const rank = (decision) => DECISION_ORDER.indexOf(stateOf(decision));
  const decisions = notes.map(parseDecision).sort((a, b) => rank(a) - rank(b) || compare(b.date, a.date) || compare(a.path, b.path));
  const related = onTopic(decisions, ({ path, title, description }) => `${noteName(path)} ${title} ${description}`, words);
  return {
    name: "Decisions",
    share: SHARES.decisions,
    ...capped(related, MAX_DECISIONS, ({ item, isPartial }) => tagged(`- ${item.date ? `${item.date} ` : ""}${item.title}`, [
      `${stateOf(item) || "no status"}${item.supersededBy ? ` by ${item.supersededBy}` : ""}`, `[[${noteName(item.path)}]]`, isPartial && PARTIAL,
    ])),
    more: sayMore(where),
  };
}

function factLine({ file, fact, source, since, was, confidence, oneOf, partial }) {
  return tagged(`- ${clip(oneLine(fact), MAX_FACT)}`, [
    file.replace(/\.md$/, ""),
    since && `since ${since}`,
    `from ${clip(source, MAX_SOURCE)}`,
    was && `before: ${clip(was, MAX_SOURCE)}`,
    confidence && `${confidence} confidence`,
    oneOf && `one of ${oneOf} values there`,
    partial && PARTIAL,
  ]);
}

/** The text of an identity note without its frontmatter and title, one item per line. */
const identitySection = (name, share, source, where) => ({
  name,
  share,
  items: parseFrontmatter(source).body.trim().replace(/^# .*\r?\n?/, "").split(/\r?\n/).filter((line) => line.trim()),
  more: countLeft(where),
});

const lineCost = (line) => estimateTokens(`\n${line}`);
/** Stands for any count when room is kept for the line that tells it. */
const ANY_COUNT = 9999;
/** The fewest tokens worth a part of an item too long to go in whole. */
const MIN_PART = 40;

/**
 * As much of a section as `room` tokens hold: whole items in their order, or
 * the start of the first when not even that fits, then a line on what is left
 * out. Nothing when its heading and that line don't fit.
 */
function fitSection({ name, items, others = 0, more }, room) {
  const total = items.length + others;
  const lines = [`\n## ${name}`];
  let cost = estimateTokens(lines[0]) + 1;
  let shown = 0;
  for (const item of items) {
    const reserve = shown + 1 < total ? lineCost(more(ANY_COUNT)) : 0;
    if (cost + lineCost(item) + reserve > room) break;
    lines.push(item);
    cost += lineCost(item);
    shown++;
  }
  const left = room - cost - lineCost(more(ANY_COUNT)) - 1;
  if (!shown && items.length && left >= MIN_PART) {
    lines.push(clip(items[0], left * 4));
    cost += lineCost(lines[1]);
  }
  if (shown < total) {
    lines.push(more(total - shown));
    cost += lineCost(more(total - shown));
  }
  return cost > room ? { lines: [], cost: 0, shown: 0, dropped: total } : { lines, cost, shown, dropped: total - shown };
}

/**
 * `head` and then `sections` ([{ name, share, items, others?, more }]) in their
 * order, within `budget`: each has its share, or at least room to say that it
 * is there, and what all of them leave goes to those cut short.
 */
function fitSections(head, sections, budget) {
  let used = estimateTokens(head) + 1;
  const fitted = sections.map((section) => {
    const least = fitSection({ ...section, items: [], others: 1 }, Infinity).cost;
    const fit = fitSection(section, Math.min(Math.max(Math.floor(budget * section.share), least), budget - used));
    used += fit.cost;
    return fit;
  });
  sections.forEach((section, i) => {
    if (!fitted[i].dropped) return;
    used -= fitted[i].cost;
    fitted[i] = fitSection(section, budget - used);
    used += fitted[i].cost;
  });
  return {
    text: `${[head, ...fitted.flatMap(({ lines }) => lines)].join("\n")}\n`,
    sections: sections.map(({ name }, i) => ({ name, shown: fitted[i].shown, dropped: fitted[i].dropped })),
  };
}

/**
 * The brief (SPEC 4.9): what an agent needs before it starts, inside a token
 * budget. Pure: the caller reads the files and passes their text. It may pass
 * notes that turn out private or not on the topic, which stay out.
 *
 * input: { today, agent?, topic?, budget?, system? ("System"), episodesPath?, now?, user?, loops?,
 *   episodes?, decisions?, factNotes?: [{ path, text }],
 *   notes?: [{ path, changed, partial? }] (on the topic, the best first) }
 * returns: { text, tokens, budget, sections: [{ name, shown, dropped }] }
 */
export function buildBrief(input) {
  const { today } = input;
  const budget = Number(input.budget) > 0 ? Math.floor(Number(input.budget)) : BRIEF_DEFAULT_TOKENS;
  const words = topicWords(oneLine(input.topic));
  const system = oneLine(input.system ?? "System");
  const episodesPath = oneLine(input.episodesPath ?? `${system}/memory/episodes`);
  const open = (text = "") => (isPrivateNote(text) ? "" : text);
  const readable = (notes = []) => notes.filter(({ text }) => !isPrivateNote(text));

  const episodes = readable(input.episodes)
    .map(({ path, text }) => ({ path, ...parseEpisode(text) }))
    .filter(({ data }) => data.type === "episode")
    .map(({ data, ...e }) => ({ ...e, agent: oneLine(data.agent) || "an agent", date: oneLine(data.date), ended: oneLine(data.ended) || oneLine(data.date) }))
    .sort((a, b) => compare(b.ended, a.ended) || compare(b.path, a.path));
  const [last, ...earlier] = words.length
    ? onTopic(episodes, ({ title, body }) => `${title} ${body}`, words)
    : episodes.map((item) => ({ item, isPartial: false }));
  const facts = factsOn(readable(input.factNotes), words, today, system);
  const moreFacts = countLeft("ask facts");
  const onSubject = [
    loopSection(open(input.loops), words, today, `${system}/memory/loops.md`),
    decisionSection(words.length ? readable(input.decisions) : [], words, `${system}/memory/decisions/`),
    {
      name: "Notes",
      share: SHARES.notes,
      ...capped(words.length ? input.notes || [] : [], BRIEF_NOTES, ({ path, changed, partial }) => tagged(`- ${path}`, [`changed ${changed}`, partial && PARTIAL])),
      more: sayMore("search the vault"),
    },
    { name: "Facts", share: SHARES.facts, ...capped(facts.filter(({ event }) => !event), MAX_FACTS, factLine), more: moreFacts },
    { name: "Dated events", share: SHARES.events, ...capped(facts.filter(({ event }) => event), MAX_EVENTS, factLine), more: moreFacts },
  ];

  const label = (text) => clip(oneLine(text), MAX_LABEL);
  const head = `# Brief ${today}${label(input.agent) && ` for ${label(input.agent)}`}${label(input.topic) && `: ${label(input.topic)}`}`;
  const isUnknown = words.length > 0 && !last && onSubject.every(({ items }) => !items.length);
  const { text, sections } = fitSections(
    isUnknown ? `${head}\n\nNothing here holds these words: try fewer, in the language of the notes.` : head,
    [
      ...(episodes.length ? [lastSession(episodes[0], last, `${episodesPath}/`)] : []),
      identitySection("Now", SHARES.now, open(input.now), `${system}/identity/NOW.md`),
      identitySection("User", SHARES.user, open(input.user), `${system}/identity/USER.md`),
      ...onSubject,
      {
        name: "Earlier sessions",
        share: SHARES.earlier,
        ...capped(earlier.filter(({ item }) => item !== episodes[0]), MAX_EARLIER, ({ item, isPartial }) => sessionLine(item, isPartial)),
        more: sayMore(`${episodesPath}/`),
      },
    ].filter(({ items, others = 0 }) => items.length + others > 0),
    budget,
  );
  return { text, tokens: estimateTokens(text), budget, sections };
}

// ---------- implicit sessions (SPEC 4.6.1) ----------

/** Runs of one agent closer than this many minutes are one session. */
export const SESSION_GAP_MIN = 60;
const SESSION_HEAD_MAX = 60;
const SESSION_TITLE_MAX = 80;
const SESSION_TITLE_PARTS = 3;

/** The prefixes `remember` and `decision` give their own summaries. */
const KIT_SUMMARY_RE = /^(?:(?:stored|queued) [a-z]+|decision): (.*?)(?: -> .*)?$/;

/**
 * A run's summary as a session title part: the text a kit summary records
 * (without its prefix and ` -> <note>`), else the text up to the first ": "
 * when that comes early (the text after it when that is only the run's skill
 * or agent), else the summary clipped.
 */
function runHead(run) {
  const summary = oneLine(run.fields.summary || "");
  if (!summary) return oneLine(run.fields.skill || "") || "run";
  const kit = KIT_SUMMARY_RE.exec(summary);
  if (kit && kit[1]) return clip(kit[1], SESSION_HEAD_MAX);
  const colon = summary.indexOf(": ");
  if (colon <= 0 || colon > SESSION_HEAD_MAX) return clip(summary, SESSION_HEAD_MAX);
  const before = summary.slice(0, colon);
  // "dream: …" says nothing the agent's name doesn't: the rest is the head
  const generic = [run.fields.skill, run.fields.agent].some((name) => name && before.toLowerCase() === String(name).toLowerCase());
  return generic ? clip(summary.slice(colon + 2), SESSION_HEAD_MAX) : before;
}

/**
 * The working sessions no agent wrote an episode for, put together from the
 * run records every write already leaves (SPEC 4.6.1). Pure: the caller reads
 * the files and passes their text.
 *
 * input: { runs: [<runs/YYYY-MM.md text>, ...] oldest month first, episodes?: [{ path, text }], gapMin? }
 * returns: [{ agent, started, ended, title, summary, runs: [run key], writes: ["path | before | after"] }], newest first
 */
export function implicitSessions(input) {
  const gapMs = (Number(input.gapMin) > 0 ? Number(input.gapMin) : SESSION_GAP_MIN) * 60000;
  const episodes = (input.episodes || []).map((e) => parseFrontmatter(e.text).data).filter((d) => d.type === "episode");
  const claimed = new Set(episodes.flatMap((d) => [].concat(d.runs || []).map(String)));
  const covered = (agent, iso) => episodes.some((d) => d.agent === agent && typeof d.started === "string" && typeof d.ended === "string" && d.started <= iso && iso <= d.ended);

  const seen = new Map();
  const runs = [];
  for (const text of input.runs || []) {
    for (const r of parseRuns(text)) {
      const n = (seen.get(r.header) || 0) + 1;
      seen.set(r.header, n);
      const [iso, headerAgent = "", headerSkill = ""] = r.header.split(/\s+/);
      const agent = r.fields.agent || headerAgent;
      const skill = r.fields.skill || headerSkill;
      const key = n > 1 ? `${r.header} #${n}` : r.header;
      if (["episode", "undo"].includes(skill) || claimed.has(key) || covered(agent, iso)) continue;
      runs.push({ ...r, key, iso, agent, fields: { ...r.fields, skill, agent } });
    }
  }
  runs.sort((a, b) => a.iso.localeCompare(b.iso));

  const open = new Map();
  const sessions = [];
  for (const r of runs) {
    const current = open.get(r.agent);
    if (current && Date.parse(r.iso) - Date.parse(current.ended) <= gapMs) {
      current.runs.push(r);
      current.ended = r.iso;
    } else {
      const s = { agent: r.agent, started: r.iso, ended: r.iso, runs: [r] };
      open.set(r.agent, s);
      sessions.push(s);
    }
  }

  return sessions
    .map((s) => {
      const heads = [...new Set(s.runs.map(runHead))];
      const title = heads.slice(0, SESSION_TITLE_PARTS).join(" · ") + (heads.length > SESSION_TITLE_PARTS ? " · …" : "");
      return {
        agent: s.agent,
        started: s.started,
        ended: s.ended,
        title: clip(title, SESSION_TITLE_MAX),
        summary: s.runs.map((r) => oneLine(r.fields.summary || "")).filter(Boolean).join("\n"),
        runs: s.runs.map((r) => r.key),
        writes: s.runs.flatMap((r) => r.writes),
      };
    })
    .sort((a, b) => b.started.localeCompare(a.started) || a.agent.localeCompare(b.agent));
}

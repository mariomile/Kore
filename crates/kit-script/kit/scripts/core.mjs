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

export function scalar(v) {
  const t = v.trim();
  if (t === "") return "";
  if ((t.startsWith('"') && t.endsWith('"')) || (t.startsWith("'") && t.endsWith("'"))) return t.slice(1, -1);
  if (t === "true") return true;
  if (t === "false") return false;
  if (/^-?\d+(\.\d+)?$/.test(t)) return Number(t);
  return t;
}

export function parseFrontmatter(text) {
  const m = /^---\r?\n([\s\S]*?)\r?\n---\r?\n?/.exec(text);
  if (!m) return { data: {}, body: text, hasFrontmatter: false };
  const data = {};
  let key = null;
  for (const line of m[1].split(/\r?\n/)) {
    if (!line.trim() || line.trim().startsWith("#")) continue;
    const top = /^([A-Za-z0-9_"'.-]+):\s*(.*)$/.exec(line);
    if (top && !line.startsWith(" ")) {
      key = top[1].replace(/^["']|["']$/g, "");
      data[key] = top[2] === "" ? null : scalar(top[2]);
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

export const FACT_RE = /^(\s*[-*]\s+)(.*?)\s*\[(source:[^\]]*)\]\s*$/;

export function parseFact(line) {
  const m = FACT_RE.exec(line);
  if (!m) return null;
  const meta = {};
  const order = [];
  for (const part of m[3].split(/;\s*/)) {
    const kv = /^([a-z_]+):\s*(.*)$/.exec(part.trim());
    if (!kv) return { text: m[2], meta, order, error: `bad key segment "${part.trim()}"` };
    meta[kv[1]] = kv[2].trim();
    order.push(kv[1]);
  }
  let error = null;
  const unknown = order.filter((k) => !FACT_KEYS.includes(k));
  if (unknown.length) error = `unknown key ${unknown.join(", ")}`;
  const idx = order.map((k) => FACT_KEYS.indexOf(k));
  if (!error && idx.some((v, i) => i > 0 && v < idx[i - 1])) error = "keys out of order (source, since, until, was, confidence)";
  for (const d of ["since", "until"]) if (!error && meta[d] && !/^\d{4}-\d{2}-\d{2}$/.test(meta[d])) error = `${d} is not YYYY-MM-DD`;
  return { text: m[2], meta, order, error };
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
  for (const k of FACT_KEYS) if (meta[k]) parts.push(`${k}: ${oneLine(meta[k])}`);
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

const TRANSIT_RE = /^\s*- \[([a-z]+)\] (.+?) -> (.+?) \[(source:[^\]]*)\]\s*$/;

/** Parse a transit entry into { kind, text, target, meta } or null. */
export function parseTransit(line) {
  const m = TRANSIT_RE.exec(line);
  if (!m) return null;
  const f = parseFact(`- x [${m[4]}]`);
  return { kind: m[1], text: m[2], target: m[3].trim(), meta: f ? f.meta : {} };
}

/** The same fact, whatever its case, spacing or closing stop. */
const factKey = (text) => oneLine(text).toLowerCase().replace(/[.;,!]+$/, "");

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
    const fact = parseFact(line);
    return !!fact && !fact.error && !fact.meta.until && factKey(fact.text) === key;
  }) ?? null;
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

// ---------- episodes and the brief ----------

/** Tokens a text costs, estimated at four characters per token (SPEC 4.9). */
export const estimateTokens = (s) => Math.ceil(String(s ?? "").length / 4);

export const BRIEF_DEFAULT_TOKENS = 2000;
const BRIEF_SUMMARY_MAX = 600;

/** Split an episode note into its frontmatter, title, summary and `## Next` items. */
export function parseEpisode(text) {
  const { data, body } = parseFrontmatter(text);
  const lines = body.split(/\r?\n/);
  const h1 = lines.findIndex((l) => /^# /.test(l));
  const title = h1 >= 0 ? lines[h1].slice(2).trim() : oneLine(data.description || "");
  const rest = lines.slice(h1 + 1);
  const firstSection = rest.findIndex((l) => /^## /.test(l));
  const summary = oneLine(rest.slice(0, firstSection < 0 ? rest.length : firstSection).join(" "));
  const next = [];
  const at = rest.findIndex((l) => l.trim() === "## Next");
  if (at >= 0) {
    for (const l of rest.slice(at + 1)) {
      if (/^## /.test(l)) break;
      const item = /^\s*[-*]\s+(.*)$/.exec(l);
      if (item && item[1].trim()) next.push(oneLine(item[1]));
    }
  }
  return { data, title, summary, next };
}

const clip = (s, max) => (s.length > max ? `${s.slice(0, max - 1).trimEnd()}…` : s);
const matchesAll = (hay, terms) => terms.every((t) => hay.includes(t));

/**
 * The brief (SPEC 4.9): what an agent needs before it starts, inside a token
 * budget. Pure: the caller reads the files and passes their text.
 *
 * input: { today, agent?, topic?, budget?, system? ("System"), episodesPath?, now?, user?, loops?, episodes?: [{ path, text }], facts?: [{ file, fact, since }] }
 * returns: { text, tokens, budget, sections: [{ name, shown, dropped }] }
 *
 * Sections go in a fixed priority order and each item goes in whole or not at
 * all, so the same files always give the same brief.
 */
export function buildBrief(input) {
  const today = input.today;
  const budget = Number(input.budget) > 0 ? Math.floor(Number(input.budget)) : BRIEF_DEFAULT_TOKENS;
  const topic = oneLine(input.topic || "");
  const terms = topic.toLowerCase().split(/\s+/).filter(Boolean);
  const agent = oneLine(input.agent || "");
  const system = oneLine(input.system || "System");

  const episodes = (input.episodes || [])
    .map((e) => ({ path: e.path, ...parseEpisode(e.text) }))
    .filter((e) => e.data.type === "episode")
    .sort((a, b) => String(b.data.ended || b.data.date || "").localeCompare(String(a.data.ended || a.data.date || "")));

  const sections = [];
  const head = `# Brief ${today}${agent ? ` for ${agent}` : ""}${topic ? `: ${topic}` : ""}`;
  let used = estimateTokens(head);
  const out = [head];

  const add = (name, items, more) => {
    const shown = [];
    let dropped = 0;
    const heading = `\n## ${name}`;
    for (const item of items) {
      const cost = estimateTokens(`\n${item}`) + (shown.length ? 0 : estimateTokens(heading));
      const reserve = more ? estimateTokens(`\n- (999 more: ${more})`) : 0;
      if (dropped || used + cost + reserve > budget) { dropped++; continue; }
      shown.push(item);
      used += cost;
    }
    if (shown.length) {
      out.push(heading, ...shown);
      if (dropped && more) {
        const tail = `- (${dropped} more: ${more})`;
        out.push(tail);
        used += estimateTokens(`\n${tail}`);
      }
    } else if (dropped && more) {
      // nothing fit: still say the section exists and where to read it
      const tail = `- (${dropped} not shown: ${more})`;
      const cost = estimateTokens(`${heading}\n${tail}`);
      if (used + cost <= budget) {
        out.push(heading, tail);
        used += cost;
      }
    }
    sections.push({ name, shown: shown.length, dropped });
  };

  // 1. the last session, by any agent: where the work was left
  const last = episodes[0];
  if (last) {
    const by = last.data.agent ? String(last.data.agent) : "an agent";
    const when = String(last.data.ended || last.data.date || "").replace("T", " ").replace(/:\d{2}Z$/, "Z");
    const lines = [`**${last.title}**: ${by}, ${when} ([[${last.path.replace(/^.*\//, "").replace(/\.md$/, "")}]])`];
    if (last.summary) lines.push(clip(last.summary, BRIEF_SUMMARY_MAX));
    for (const n of last.next) lines.push(`- next: ${n}`);
    add("Last session", [lines.join("\n")]);
  }

  // 2. what matters now
  const now = input.now ? parseFrontmatter(input.now).body.trim() : "";
  if (now) add("Now", [now.replace(/^# .*\n+/, "").trim()], `${system}/identity/NOW.md`);

  // 3. open loops: the ones on the topic first, then the ones due soonest
  const loops = parseLoops(input.loops || "")
    .filter((l) => (l.fields.status || "open") !== "closed")
    .map((l) => {
      const hay = `${l.id} ${l.fields.title || ""} ${l.fields.state || ""}`.toLowerCase();
      return { l, onTopic: terms.length > 0 && matchesAll(hay, terms) };
    })
    .sort((a, b) => (b.onTopic - a.onTopic) || String(a.l.fields.resurface || "9999").localeCompare(String(b.l.fields.resurface || "9999")) || a.l.id.localeCompare(b.l.id))
    .map(({ l }) => {
      const tags = [l.fields.status === "waiting-user" ? "waiting for the user" : null, l.fields.owner ? `owner ${l.fields.owner}` : null, l.fields.resurface ? `${l.fields.resurface <= today ? "due" : "resurface"} ${l.fields.resurface}` : null].filter(Boolean);
      return `- ${l.id}: ${l.fields.title || l.id}${l.fields.state ? `: ${l.fields.state}` : ""}${tags.length ? ` (${tags.join(", ")})` : ""}`;
    });
  if (loops.length) add("Open loops", loops, `${system}/memory/loops.md`);

  // 4. facts true today on the topic, newest first
  if (topic) {
    const facts = [...(input.facts || [])]
      .sort((a, b) => String(b.since || "").localeCompare(String(a.since || "")) || String(a.file).localeCompare(String(b.file)))
      .map((f) => `- ${oneLine(f.fact)} (${String(f.file).replace(/\.md$/, "")}${f.since ? `, since ${f.since}` : ""})`);
    if (facts.length) add(`Facts on ${topic}`, facts, `facts "${topic}"`);
  }

  // 5. earlier sessions, one line each
  const earlier = episodes.slice(1).map((e) => `- ${String(e.data.date || "")} ${e.data.agent || "agent"}: ${e.title}${e.next.length ? ` (${e.next.length} next)` : ""}`);
  if (earlier.length) add("Earlier sessions", earlier, input.episodesPath ? `${oneLine(input.episodesPath)}/` : `${system}/memory/episodes/`);

  // 6. who the user is
  const user = input.user ? parseFrontmatter(input.user).body.trim().replace(/^# .*\n+/, "").trim() : "";
  if (user) add("User", [user], `${system}/identity/USER.md`);

  const text = out.join("\n") + "\n";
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

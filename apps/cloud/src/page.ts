/**
 * The shell of every page Kore Cloud serves to a browser: self-contained (no
 * external assets), in light and dark. Its colors are Kore's own, copied from
 * `design-system/tokens/colors.css`, which a Worker can't load.
 */

const ESCAPES: Record<string, string> = {
  '&': '&amp;',
  '<': '&lt;',
  '>': '&gt;',
  '"': '&quot;',
  "'": '&#39;',
}

/** `value` as text or a quoted attribute in a page. */
export function escapeHtml(value: string): string {
  return value.replaceAll(/[&<>"']/g, (character) => ESCAPES[character] ?? character)
}

const STYLE = `
:root{color-scheme:light dark;--surface:#fff;--sunken:#f7f7f8;--active:rgba(18,19,23,.06);--text:#17181c;--text-2:#6b6f76;--line:rgba(18,19,23,.13);--line-focus:color-mix(in srgb,var(--text) 40%,transparent);--fill:#4f46e5;--fill-hover:color-mix(in srgb,var(--fill) 85%,#000);--on-fill:#fff;--ring:#4f46e5}
@media (prefers-color-scheme:dark){:root{--surface:#17171b;--sunken:#101013;--active:rgba(255,255,255,.07);--text:#ededf0;--text-2:#9fa1a7;--line:rgba(255,255,255,.14);--fill:#5e5ce6;--fill-hover:#6461e9;--ring:#7b7ef4}}
*{box-sizing:border-box}
body{font:16px/1.5 Inter,-apple-system,system-ui,sans-serif;max-width:23rem;margin:0 auto;padding:max(6vh,32px) 20px 48px;color:var(--text);background:var(--surface);-webkit-font-smoothing:antialiased}
h1{font-size:1.25rem;line-height:1.25;letter-spacing:-.015em;font-weight:600;margin:0 0 .5rem;text-wrap:balance}
p{margin:0}.muted{color:var(--text-2);font-size:.875rem;text-wrap:pretty}
code{font:.875em ui-monospace,Menlo,monospace;background:var(--active);border-radius:4px;padding:.1em .35em}
.button{font:inherit;font-weight:500;display:flex;align-items:center;justify-content:center;width:100%;min-height:44px;margin:0;padding:0 16px;border:0;border-radius:8px;background:var(--fill);color:var(--on-fill);text-decoration:none;cursor:pointer;transition:background .1s,transform .15s}
.button:hover{background:var(--fill-hover)}.button:active{transform:scale(.97)}
.button.quiet{background:var(--active);color:var(--text)}.button.quiet:hover{background:color-mix(in srgb,var(--text) 10%,transparent)}
@media (prefers-reduced-motion:reduce){.button:active{transform:none}}
:focus-visible{outline:2px solid var(--ring);outline-offset:2px}
`

/** A page around `inner`, which must already be escaped. */
export function htmlPage(inner: string, status = 200): Response {
  return new Response(
    `<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Kore</title>
<link rel="icon" href="/icon.png">
<style>${STYLE}</style>${inner}</html>`,
    { status, headers: { 'content-type': 'text/html; charset=utf-8' } },
  )
}

/**
 * A job search folder for the visual vault (`?seed=visual`): a few notes
 * and a pile of loose CVs, cases and sheets, the folder page's files case.
 */

/** A one-page CV as an HTML file, the shape a job search folder fills up with. */
function cvPage(role: string, company: string): string {
  return `<!doctype html>
<html><head><meta charset="utf-8"><title>Alex Rivera - ${role}</title><style>
body{margin:0;padding:48px 56px;font:13px/1.5 -apple-system,Inter,sans-serif;color:#111;background:#fff}
h1{font-size:22px;margin:0}h2{font-size:12px;letter-spacing:.08em;text-transform:uppercase;margin:22px 0 6px}
p,li{margin:0 0 6px;color:#333}.role{color:#555;margin:2px 0 14px}
</style></head><body><h1>Alex Rivera</h1><p class="role">${role} · for ${company}</p>
<h2>Profile</h2><p>Product lead for small teams.</p>
<h2>Experience</h2><ul><li>Head of Product, Northwind.</li>
<li>Senior PM, Contoso.</li><li>Consultant, Fabrikam.</li></ul>
<h2>Education</h2><p>MSc Design</p></body></html>
`
}

/** A job search folder as one really looks: a few notes, a pile of CVs and cases. */
export const JOB_SEARCH_FILES: ReadonlyArray<readonly [string, string]> = [
  ['Projects/Job Search/Northwind case - analysis.xlsx', 'PK'.padEnd(255_000, ' ')],
  ['Projects/Job Search/Northwind case - Alex Rivera.pptx', 'PK'.padEnd(1_000_000, ' ')],
  ['Projects/Job Search/Alex_Rivera_CV_Wingtip.pdf', '%PDF-1.4\n'.padEnd(89_000, ' ')],
  ['Projects/Job Search/Northwind - Business case.xlsx', 'PK'.padEnd(129_000, ' ')],
  ['Projects/Job Search/CV Atlas PM.html', cvPage('Product Manager', 'Atlas')],
  ['Projects/Job Search/CV Fabrikam Senior PM.html', cvPage('Senior PM, Payments', 'Fabrikam')],
  ['Projects/Job Search/CV Tailspin Senior PM.html', cvPage('Senior Product Manager', 'Tailspin')],
  ['Projects/Job Search/CV Wingtip Head of Product.html', cvPage('Head of Product', 'Wingtip')],
  ['Projects/Job Search/Alex Rivera CV - Litware.pdf', '%PDF-1.4\n'.padEnd(90_000, ' ')],
  ['Projects/Job Search/Alex Rivera CV - Proseware.pdf', '%PDF-1.4\n'.padEnd(93_000, ' ')],
  ['Projects/Job Search/Alex Rivera CV - Adatum.pdf', '%PDF-1.4\n'.padEnd(92_000, ' ')],
  ['Projects/Job Search/Alex Rivera - MAU Growth.xlsx', 'PK'.padEnd(56_000, ' ')],
  ['Projects/Job Search/Alex Rivera - MAU Growth.pdf', '%PDF-1.4\n'.padEnd(357_000, ' ')],
  ['Projects/Job Search/MAU_Growth_case_appendix.xlsx', 'PK'.padEnd(56_000, ' ')],
  ['Projects/Job Search/Northwind case - Alex Rivera.pdf', '%PDF-1.4\n'.padEnd(996_000, ' ')],
  [
    'Projects/Job Search/CV Contoso Product Lead.html',
    cvPage('Product Lead, Onboarding', 'Contoso'),
  ],
  ['Projects/Job Search/CV Lucerne PM.html', cvPage('Product Manager, Search', 'Lucerne')],
  ['Projects/Job Search/CV Woodgrove PM.html', cvPage('Product Manager, Tools', 'Woodgrove')],
]

/** The notes that folder is actually about. */
export const JOB_SEARCH_NOTES: Readonly<Record<string, string>> = {
  'Projects/Job Search/Atlas Plan 2026.md':
    '# Atlas Plan 2026\n\nFour companies to talk to this month.\n\n+ [ ] Shortlist by Friday\n+ [x] CV v3\n#project',
  'Projects/Job Search/Contoso - Product Lead.md':
    '# Contoso - Product Lead\n\nApplied on Monday.\n\n+ [ ] Prep the take-home\n#application',
  'Projects/Job Search/Woodgrove - PM Tools.md':
    '# Woodgrove - PM Tools\n\nFirst call done. Next is a short case.\n#application',
  'Projects/Job Search/Lucerne - Search.md':
    '# Lucerne - Search\n\nFirst call on Tuesday.\n#application',
  'Projects/Job Search/Interview prep.md':
    '# Interview prep\n\n- Story: a launch that slipped\n- Story: a team of four\n- Why this team',
  'Projects/Job Search/Salary benchmarks.md':
    '# Salary benchmarks\n\n| Company | Base | Equity |\n| --- | --- | --- |\n| A | 180k | 0.05% |\n| B | 165k | 0.1% |',
  'Projects/Job Search/Northwind case notes.md':
    '# Northwind case notes\n\nThe growth is real, but most of the paid spend earns back less than it costs.',
  'Projects/Job Search/Referrals.md':
    '# Referrals\n\nWho can introduce me where. Ask before the end of the month.',
}

# SEO review

2 findings are failing.

| Finding | Level | State |
| --- | --- | --- |
| Improve the homepage search result snippet | low | failing |
| Share previews use the homepage URL on other pages | low | failing |
| Public pages explain their purpose clearly | mid | passing |
| Search metadata describes Docito clearly | low | passing |
| Structured data is present and appropriate | low | passing |
| Google Search Console is set up | low | passing |
| Home page is reachable | low | passing |
| Search engines see your fully-rendered pages | low | passing |
| Crawler rules look good | low | passing |
| Sitemap looks good | low | passing |
| Page basics are set | low | passing |

## Approved corrections

Both failing findings have concrete corrections in place, awaiting scanner verification and publishing.

**Rule:** Search descriptions must reflect what Docito offers; a shared page must identify its own URL, never the homepage by default.

| Place checked | Result |
| --- | --- |
| Static HTML fallback | Removed homepage og:url; retained descriptive fallback tags and existing absolute image. |
| English homepage and alternate homepage implementation | Updated title and description from visible clinic management and patient booking services. |
| Shared SEOHead (profiles, public pages and blog pages) | Share URLs now use the visited path independently of canonical overrides. |
| Doctor, lab, pharmacy, imaging and CMS landing pages | Replaced standalone metadata with route-aware SEOHead; retained existing descriptions and schemas. |
| About page | Reused existing translated page title and description rather than missing translation keys. |
| Alternate legal-page SEO component | Source reviewed: share URLs now use the visited path on docito.app; its standalone terms routes are not configured in App.tsx, so runtime behavior was not verified. |
| Blog SSR function | Already emits each published article's own language/slug URL; unchanged. |
| Blog discovery background generator | RSS entries already use each article's URL; no Open Graph fallback, unchanged. |
| Robots and sitemap | Existing crawler rules and discovery files are passing; unchanged. |

Browser checks passed for /en, /en/about, /en/doctor, /en/lab, /en/pharmacy, /en/imaging-center, /en/landing and /en/blog. Static head inspection confirmed no og:url remains. Preview compilation reports build OK. No clinical records, permissions, billing settings or sample data were changed.

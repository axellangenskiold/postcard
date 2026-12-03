// Server-rendered pages. The card markup mirrors CardView.swift so web and app look the same (§4.6).

export type Card = {
  from: string;
  note: string;
  address: string;
  stamp: string;
  city: string | null;
  postedAt: number;
  expiresAt: number;
  photos: { url: string; thumb: string }[];
  gif: string;
  og: string;
};

const esc = (s: string) => s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const MONTHS = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
/** The collage: 1–2 photos side by side, 3 as one big and two stacked, 4+ in two rows. Mirrors CardFront.groups in Card.swift. */
export const groups = (n: number): number[][] => {
  const all = [...Array(n).keys()];
  return n === 3 ? [[0], [1, 2]] : n < 3 ? [all] : [all.slice(0, n >> 1), all.slice(n >> 1)];
};

export const postmarkDate = (ms: number) => {
  const d = new Date(ms);
  return `${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
};
const untilDate = (ms: number) => {
  const d = new Date(ms);
  return `${d.getUTCDate()} ${new Intl.DateTimeFormat('en', { month: 'long', timeZone: 'UTC' }).format(d)}${ms - Date.now() > 300 * 86_400_000 ? ` ${d.getUTCFullYear()}` : ''}`;
};

const head = (title: string, extra = '') => `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex, nofollow"><meta name="color-scheme" content="light dark">
<title>${esc(title)}</title><link rel="icon" href="/favicon.svg"><link rel="stylesheet" href="/card.css">${extra}</head>`;

export const postmark = (city: string | null, date: string) => `<svg class="postmark" viewBox="0 0 132 64" aria-hidden="true">
<g fill="none" stroke="currentColor"><circle cx="32" cy="32" r="29" stroke-width="2"/><circle cx="32" cy="32" r="24.5" stroke-width="1"/>
<path stroke-width="2" d="M66 23c8-6 16 6 24 0s16 6 24 0s12 4 16 1M66 32c8-6 16 6 24 0s16 6 24 0s12 4 16 1M66 41c8-6 16 6 24 0s16 6 24 0s12 4 16 1"/></g>
<g fill="currentColor" text-anchor="middle" font-family="ui-sans-serif,system-ui,sans-serif" font-weight="700">
<text x="32" y="30" font-size="8" letter-spacing=".8"${city && city.length > 9 ? ' textLength="40" lengthAdjust="spacingAndGlyphs"' : ''}>${esc((city || '★ ★ ★').toUpperCase())}</text>
<text x="32" y="40" font-size="5.8">${date}</text></g></svg>`;

export function viewerPage(c: Card, token: string, env: Env): string {
  const title = `A postcard from ${c.from}`;
  const n = c.photos.length;
  const store = env.APP_STORE_ID ? `https://apps.apple.com/app/id${esc(env.APP_STORE_ID)}` : '/';
  const meta = `<meta property="og:type" content="website"><meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="A postcard for you"><meta property="og:image" content="${c.og}">
<meta property="og:image:width" content="1200"><meta property="og:image:height" content="630"><meta name="twitter:card" content="summary_large_image">
${env.APP_STORE_ID ? `<meta name="apple-itunes-app" content="app-id=${esc(env.APP_STORE_ID)}, app-clip-bundle-id=${esc(env.BUNDLE_ID)}.Clip, app-clip-display=card">` : ''}`;
  return `${head(title, meta)}<body><main class="desk">
<div class="card arriving flipped" id="card" aria-label="${esc(`Postcard from ${c.from}, ${n} photo${n === 1 ? '' : 's'}`)}">
<div class="inner">
<div class="side front"><div class="collage${n === 3 ? ' cols' : ''}">${groups(n).map((g) => `<div>${g.map((i) =>
    `<img src="${n <= 2 ? c.photos[i].url : c.photos[i].thumb}" data-i="${i}" role="button" tabindex="0" alt="Photo ${i + 1} of ${n}, open it big" draggable="false">`).join('')}</div>`).join('')}</div></div>
<div class="side back"><span class="label">Post card</span>
<div class="note"><p class="hand${c.note.length > 160 ? ' long' : ''}">${esc(c.note)}</p><p class="hand sig">${esc(c.from)}</p></div>
<div class="addr"><div class="stamp"><img src="/stamps/${esc(c.stamp)}.svg" alt=""></div>${postmark(c.city, postmarkDate(c.postedAt))}${[0, 1, 2].map((i) => `<i class="hand">${esc(c.address.split('\n')[i] ?? '')}</i>`).join('')}</div>
</div></div></div>
<button class="turn" id="turn" type="button">Turn it over</button>
<p class="hint">Tap a photo to look closer</p>
<dialog class="viewer" id="viewer" aria-label="Photos">
<div class="strip" id="strip">${c.photos.map((p, i) => `<img src="${p.url}" alt="Photo ${i + 1} of ${n}" loading="lazy" draggable="false">`).join('')}</div>
<button class="close" type="button" aria-label="Close" autofocus>✕</button>
${n > 1 ? `<button class="nav prev" type="button" aria-label="Previous photo">‹</button><button class="nav next" type="button" aria-label="Next photo">›</button><p class="count" id="count">1 / ${n}</p>` : ''}
</dialog>
<a class="button" href="${store}">Get Postcard</a>
<details class="report"><summary>Report this postcard</summary>
<form method="post" action="/c/${token}/report">
<label><input type="radio" name="reason" value="spam" required> It’s spam</label>
<label><input type="radio" name="reason" value="abusive"> It’s abusive or offensive</label>
<label><input type="radio" name="reason" value="about-me"> It’s about me and I want it removed</label>
<label><input type="radio" name="reason" value="illegal"> It’s illegal</label>
<label><input type="radio" name="reason" value="other"> Something else</label>
<textarea name="details" maxlength="500" rows="2" placeholder="Anything we should know? (optional)"></textarea>
<button type="submit">Send report</button></form></details>
<p class="small">Anyone with this link can see this postcard until ${untilDate(c.expiresAt)}, like a card on the fridge. <a href="/terms">Terms</a> · <a href="/privacy">Privacy</a></p>
</main><script src="/card.js" defer></script></body></html>`;
}

export const messagePage = (title: string, text: string) => `${head(title)}<body><main class="desk message">
<svg class="envelope" viewBox="0 0 64 44" aria-hidden="true"><rect x="2" y="2" width="60" height="40" rx="4" fill="none" stroke="currentColor" stroke-width="2"/><path d="M4 5l28 21L60 5" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"/></svg>
<h1>${esc(title)}</h1>${text ? `<p>${esc(text)}</p>` : ''}<a class="link" href="/">What is Postcard?</a></main></body></html>`;

type ReportRow = { id: string; reason: string; created_at: number; token: string; sender_name: string | null; note: string | null; status: string | null };
export const adminPage = (rows: ReportRow[]) => `${head('Reports')}<body><main class="admin"><h1>Open reports (${rows.length})</h1>
${rows.map((r) => `<section><p><b>${esc(r.reason)}</b> · ${new Date(r.created_at).toISOString().slice(0, 16).replace('T', ' ')}</p>
<p>From ${esc(r.sender_name ?? '(deleted)')} · ${esc(r.status ?? 'deleted')} · <a href="/c/${r.token}" target="_blank" rel="noopener">view card</a></p>
${r.note ? `<blockquote>${esc(r.note)}</blockquote>` : ''}
<form method="post" action="/admin/reports/${r.id}"><button name="action" value="dismiss">Dismiss</button>
<button name="action" value="recall">Recall card</button><button name="action" value="suspend">Recall + suspend sender</button></form></section>`).join('') || '<p>Nothing to review. Lovely.</p>'}
</main></body></html>`;

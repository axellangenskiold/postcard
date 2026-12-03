# Offpost

The anti-social social media app. No feed, no likes, no followers. Just send a postcard.

The code still says Postcard (targets, types, folders); only what people see says Offpost.

```
worker/   Cloudflare Worker: JSON API, web viewer, media, AASA, admin, hourly cleanup (TypeScript, no framework)
ios/      SwiftUI app + App Clip + iMessage extension (XcodeGen project)
```

## Run it locally (no accounts needed)

```sh
cd worker && npm install
npm run dev          # wrangler dev on :8787 with local D1 + R2; DEV_AUTH=1 comes from .dev.vars
npm test             # Apple-token verification + end-to-end smoke test (boots wrangler dev if needed)
```

`worker/.dev.vars` (git-ignored) holds `DEV_AUTH=1` and `ADMIN_PASSWORD=dev`. Create it if missing.

```sh
cd ios && xcodegen   # brew install xcodegen; project.yml is the source of truth
open Postcard.xcodeproj
```

Debug builds talk to `http://localhost:8787` and show **Sign in for development** on the sign-in screen,
so the whole loop works in the simulator. The UI test walks it end to end:

```sh
cd ios && TEST_RUNNER_SCREENSHOTS=/tmp/shots xcodebuild test -project Postcard.xcodeproj -scheme Postcard \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
```

Open a card as a recipient with the app: `xcrun simctl openurl booted postcard://c/<token>`.

**On your own iPhone with a free Apple ID:** `cd worker && npm run dev -- --ip 0.0.0.0`, then `ios/device.sh`
(set `TEAM=` to your Personal Team ID). It builds from `ios/free-team.yml`, which leaves out what personal teams
can't sign (Sign in with Apple, App Clip, universal links, app group), and points the app at this Mac.
Free builds expire after 7 days; run it again. Links you post only open on your network until the Worker is deployed.
Admin (reports): http://localhost:8787/admin (any user, password `dev`).

## Deploy (needs your Cloudflare account)

```sh
cd worker
npx wrangler login
npx wrangler d1 create postcard                              # paste the id into wrangler.jsonc
npx wrangler r2 bucket create postcard-media --jurisdiction eu
npx wrangler secret put ADMIN_PASSWORD
npm run deploy                                               # applies migrations, then deploys
```

Then attach `offpost.app` to the Worker (Workers → Settings → Domains), and set up `hello@offpost.app` (Cloudflare Email
Routing, free). After App Store approval set `APP_STORE_ID` in `wrangler.jsonc`. Optionally put `/admin` behind Cloudflare Access too.
Never set `DEV_AUTH` in production.

## Apple setup

Ships on team `5QWX246F7X` as `app.offpost` (+ `.Clip`, `.Messages`, group `group.app.offpost`) on `offpost.app`.
Legal pages: `worker/public/terms.html` and `privacy.html` (operator, DSA contact point, GDPR basics).

**Brand:** `brand/icon.svg` (app icon), `brand/logo.svg` / `logo-dark.svg` (the logo, set in Fraunces). Edit those, then run
`brand/render.sh` (Chrome + ImageMagick) to regenerate the app icon, iMessage icons, in-app logo, web logo and favicon.

- **Upload to TestFlight:** `ios/release.sh` (archive + upload; build number = commit count). The app must exist in App Store Connect.
- **Stamps for sale:** non-consumable in-app purchases `stamp.lighthouse`, `stamp.balloon`, `stamp.sailboat`, `stamp.moon`,
  `stamp.cactus`, `stamp.palm`, lowest price. `ios/Postcard.storekit` mirrors them for testing from Xcode.
- **App Clip:** App Store Connect → the version → App Clip → add an **advanced App Clip experience** for `https://<domain>/c/`
  (prefix URL), so links in Messages show the App Clip card (§8.3, spike 3). The Worker serves
  `/.well-known/apple-app-site-association` for both universal links and the App Clip.
- `Shared/PrivacyInfo.xcprivacy` declares the one "required reason" API used (UserDefaults).

## What's built

Phase 1 (MVP), Phase 2 (native receiving) and most of Phase 3 from the design doc:

- **Write:** one vertical page: the card on top, every photo in a grid below (drag to reorder), note on the back in
  handwriting, 8 original stamps (seasonal default), postmark city pre-filled from photo GPS (city only, editable),
  and how long it lasts (a day, a week, a month, a year). System photo picker, no permission.
  Photos are resized to 2048 px and re-encoded on the phone, which strips all EXIF/GPS.
- **Address:** an in-app address book (read on the phone, never uploaded) with search, starred favourites, and
  "You often post to" learned from who you post to. Per-person channel (Messages / WhatsApp / Hand-deliver), last
  channel remembered. If contacts access is denied it falls back to the system picker.
- **The card** is a collage of prints on the front (app, web, GIF, link preview); tap a photo to swipe through them full screen.
- **Post:** one upload, then the tap-through queue (Messages first), "Posted!" with postmark + mail-slot animation.
  Each message is the note + a personal link, plus the animated GIF (≤ 600 KB, frames dropped first if over).
  Friends known to have Postcard get the interactive iMessage bubble instead. Unfinished queues stay **on your desk**.
- **Receive:** web viewer (OG preview image, flip, swipe, Smart App Banner, report form, `noindex`),
  App Clip viewer with "Get Postcard", universal links into the app, mailbox claim-by-link through the app group.
- **Shoebox / mailbox**, recall (with honest copy), report, block, account deletion, privacy page, admin moderation
  (dismiss / recall / suspend), the sender's chosen lifetime + stale-draft cleanup (hourly cron), rate limiting on public routes.
- **Throw away** an unposted card from the write screen, the address screen or your desk (long press).
- Dark mode, Reduce Motion (cross-fades instead of flips), Dynamic Type in the UI (card text scales with the card itself), VoiceOver labels, plain-font toggle.

## Decisions I made (design doc §27)

| Question | Went with |
|---|---|
| Mailbox | Claim-by-link only, no phone numbers |
| Expiry | The sender picks a day, a week, a month or a year (default a year, remembers your last choice). Saved mailbox copies go when the card does |
| Open receipts | Left out (anti-social spirit; link-preview bots would make them wrong anyway) |
| Message text | Note + link |
| GIF | Photo slideshow (up to 4) with crossfades, crossfades dropped when over budget |
| Max photos / note | 10 photos; note guidance 300 chars, server hard limit 1000 |
| Groups | Individual only |

## Where I deviated from the doc (simpler, same contract)

- **Uploads and images go through the Worker** (`PUT /v1/postcards/{id}/media/{mid}`, `GET /m/{key}`) instead of
  presigned R2 URLs + public bucket. No R2 API keys to manage; streaming costs no Worker CPU. The API still returns
  `uploads[].url`, so switching to presigned URLs later doesn't touch the app.
- **The display name is signed per card** (`postcards.sender_name`) instead of stored on `users`. Less personal data, no profile endpoint.
- **Contacts:** the app asks for contacts access (the doc wanted none) so you can search, star and get suggestions;
  they're only read on the phone.
- **Phone storage is JSON files in the app group**, not SwiftData. Readable by the App Clip / extension, no migrations.
- **One revocable 180-day session token** (stored hashed), no refresh tokens.
- **Reports** use the public `/c/{token}/report` from both web and app; no separate `/v1/reports`.
- **Fonts:** the system serif (New York) for headings, Caveat (OFL, bundled + self-hosted, no Google requests) for notes.

## Not done (and why)

- **Cloudflare deploy:** needs your login (see above). Everything runs locally against wrangler's D1/R2.
- **Snapchat:** needs Snap Kit app registration. Hand-deliver covers it meanwhile.
- **Share extension** (start a card from Photos), **"Post one back"**, **Android app** (Android *recipients* work via the web viewer).
- **Background URLSession uploads:** uploads are regular async requests; a failed upload shows "Try again" and the card stays on your desk.
- **Real-device spikes (§25):** MMS recompression, App Clip card in Messages, the live iMessage bubble and WhatsApp
  round trip all need real phones. The iMessage extension builds and is wired up, but the simulator can't send iMessages.
  The App Clip can only be invoked from Xcode (scheme → `_XCAppClipURL`) or a real domain.

# Bookshelf: project handoff

Context for continuing this project in a new session, including the plan to rebuild it as a **web app**.
The Swift code in `Sources/BookShelfKit` is the working reference implementation (iOS, SwiftUI, built in Swift Playgrounds on iPad).

> Privacy rule from the owner: **no personal data in this repo** — no Goodreads ID, reading lists, names, API keys, library codes or sign-in tokens. Users enter these in the app; secrets are stored on the device (Keychain) or, for a web app, server-side per user. Keep it that way.

---

## What the app is for

One place for a reader's books across **Goodreads, Audible and Libby**, so they can decide:
- what they **have** (owned on Audible, borrowed on Libby, currently reading),
- what's on their **wishlists** (Audible wishlist, Goodreads Want to Read, the app's own wishlist, Libby holds),
- what to **read next** (a reorderable queue), with help from Claude.

### Features in the current app (all should carry over to the web app)
| Area | Behavior |
|---|---|
| Tabs | Claude, Read Next, Wishlist, Have, Read, Accounts |
| Book matching | Same book across services matched by normalized title (`Book.key`: lowercase, cut at `:` / ` (` / `, or,`, `&`→`and`, strip punctuation, drop leading "the") |
| Details | Cover, first-published year, page count, audiobook length for every book |
| Wishlist | Shows if you **own** it, Libby audiobook/ebook availability or **wait time**, filter by source (All / Audible / Goodreads / This app), toggle "only books I can start now" |
| Read Next | Swipe to add, drag to reorder |
| Claude → Suggest next | User types a mood (chips: Something short, Funny, Epic fantasy…); Claude picks 3, preferring books they can start today (owned or available on Libby now); "Add to Read Next" |
| Claude → Check a list | Chat: paste a list, paste a link (Reddit threads handled via `.json`), or attach a photo. Claude scores each book 1–10 for this reader with a reason; shows read/owned/on-list status and Libby wait; "Add selected" / "Add all new" to the app's wishlist; follow-up questions keep history |
| Accounts | Audible sign-in, Libby link, Goodreads profile link + CSV import, Claude API key, "Sync everything" (also runs on launch) |

### Owner preferences learned so far
- Uses an **iPad and iPhone**, no Mac. Wants minimal manual steps; data should be pulled from accounts **inside the app**, not hardcoded.
- App name: **Bookshelf**.
- Wants to use their Claude subscription if possible (see Claude section: API is billed separately; Max/Ultra/Team include monthly API credits).
- Physical keyboard didn't work in the Swift Playgrounds runner (a Playgrounds limitation) — another reason for the web app.

---

## Data sources (what works, what doesn't)

Status legend: ✅ confirmed working · 🟡 implemented, not yet confirmed by the owner · ❌ not possible

### Goodreads
- ❌ **Official API**: closed to new keys since Dec 2020.
- ❌ **Shelf RSS** (`/review/list_rss/...`): Goodreads retired it around 2026-10-28; every request returns 404.
- 🟡 **Public shelf widget** (no login): `https://www.goodreads.com/review/custom_widget/{userId}.{shelf}?shelf={shelf}&num_books=100&sort=date_added&order=d&widget_id={fresh number}`
  - Shelves: `to-read`, `currently-reading`, `read`. Max **newest 100** per shelf; no dates. A fresh `widget_id` avoids Goodreads' cache.
  - Response is JavaScript assigning an HTML string (quotes escaped as `\"`). Each book has `<div class="gr_custom_title_{id}"><a>Title</a></div>` followed by `<div class="gr_custom_author_{id}">by <a>Author</a></div>`. There is **no** per-book wrapper element (an early parser bug assumed one). Pair each title with the next author block.
  - User ID is the number in `goodreads.com/user/show/{NUMBER}-name`; accept the whole link and extract the digits.
- 🟡 **CSV export** for full history: Goodreads → My Books → Import and export → Export Library. Columns used: `Title`, `Author`, `Exclusive Shelf`, `Date Read`, `Date Added`, `Number of Pages`, `Original Publication Year`, `Year Published`.

### Audible
- ❌ No public API.
- 🟡 **Sign-in as a device** (same flow as the open-source Python `audible` library):
  1. Open `https://www.amazon.com/ap/signin` with OpenID/OAuth params (PKCE S256 challenge, `openid.oa2.client_id=device:{hex(serial + "#" + "A2CZJZGLK2JJVM")}`, `openid.assoc_handle=amzn_audible_ios_us`, `pageId=amzn_audible_ios`, `marketPlaceId=AF2M0KC94RCEA`, `openid.return_to=https://www.amazon.com/ap/maplanding`, `openid.oa2.scope=device_auth_access`, etc. — see `AudibleAuth.startLogin()`).
  2. After the user logs in, Amazon redirects to `/ap/maplanding?...openid.oa2.authorization_code=...`.
  3. `POST https://api.amazon.com/auth/register` with registration_data + auth_data (code, code_verifier) → `response.success.tokens.bearer.{access_token, refresh_token, expires_in}`.
  4. Refresh: `POST https://api.amazon.com/auth/token` (form: app_name, app_version, source_token, requested_token_type=access_token, source_token_type=refresh_token).
  5. Library: `GET https://api.audible.com/1.0/library?num_results=1000&response_groups=contributors,media,product_attrs,product_desc,is_finished,percent_complete` with header `x-amz-access-token`. Wishlist: `GET /1.0/wishlist?num_results=50&page=N` (0-based pages).
  - Registers "Audible for iPhone" in the user's Amazon devices list.
  - **Web app note:** the login must happen on Amazon's page; a browser can't intercept the redirect to `amazon.com/ap/maplanding` from another origin. Options: a popup + have the user paste the final URL, or do the OAuth flow from a backend. Needs design.
- ✅ **Public catalog** (no login) for audiobook length/cover: `GET https://api.audible.com/1.0/catalog/products?title=…&author=…&num_results=5&response_groups=media,product_attrs&image_sizes=500` → `runtime_length_min`, `product_images["500"]`. Only trust results whose normalized title matches.

### Libby / OverDrive
- 🟡 **Availability and wait times** (no login, just the library code): `GET https://thunder.api.overdrive.com/v2/libraries/{libraryKey}/media?query={title author}&perPage=10` → items with `type.id` (audiobook/ebook), `isAvailable`, `estimatedWaitDays`, `holdsCount`, `ownedCopies`. Checked for every unread book, owned or not, and for books in a checked list.
- 🟡 **Account link (loans and holds)**: Libby **reversed** its pairing flow — the *new* device shows the code and the user enters it in the Libby app (Menu → Copy To Another Device → Enter Setup Code).
  1. `POST https://sentry.libbyapp.com/chip?client=dewey` → `identity`.
  2. `GET /chip/clone/code` (Bearer identity) → `code` (pad to 8 digits), `expiry` (unix time; assume 60 s if missing). Show it as "1234 5678"; refresh before expiry.
  3. Poll `GET /chip/sync` every 2 s; non-empty `cards` = linked. Then re-chip and store the identity.
  4. `GET /chip/sync` → `cards[].advantageKey` (library code, auto-fill), `loans[]`, `holds[]` (`holdListPosition`, `estimatedWaitDays`, `isAvailable`). Skip `type.id == "magazine"`.
  - The old flow (Libby shows a code, new device enters it, `POST /chip/clone/code`) no longer works for normal accounts; the Sonos option errored.
- Libby library code is also visible in Libby's "Share Library" link: `libbyapp.com/library/{CODE}`.

### Book details
- ✅ **Open Library** (no key): `GET https://openlibrary.org/search.json?title=…&author=…&limit=5&fields=cover_i,first_publish_year,number_of_pages_median` → cover `https://covers.openlibrary.org/b/id/{cover_i}-L.jpg`. Send a descriptive User-Agent.
- Audible catalog (above) for audiobook length; cover fallback.

### Spotify
- ❌ The Spotify Web API has no field for "included in Premium" audiobooks, so that can't be shown. (Owner asked for it.)

### Claude
- Claude API (Messages API), model `claude-haiku-5-5` (cheap; reads photos). Headers: `x-api-key`, `anthropic-version: 2023-06-01`.
- No free tier and no free credits for new API accounts. Claude **Max/Ultra/Team** plans include monthly API credits ($100 Max / $200 Ultra) by linking a Console organization (claude.ai → Settings → Billing → API credits). Pro/Free don't. A subscription can't be used directly by third-party apps.
- Prompts live in `AI/ClaudeClient.swift` (`suggestSystemPrompt`, `listSystemPrompt`); both ask for JSON-only replies, parsed by extracting the outermost `{…}`.
- Context sent: recent 15–20 reads with details, all read titles, currently reading, candidates with availability notes (`Book.availabilityNote`).

---

## Rebuilding as a web app: key constraints
1. **CORS**: browsers can't call Goodreads, the Audible API/catalog, Libby's sentry/thunder APIs or (safely) the Claude API directly. Plan a small **backend/proxy** (e.g. serverless functions) for those calls. Open Library allows browser calls.
2. **Secrets**: Claude API key, Audible tokens and Libby identity must live server-side per user (or encrypted), never in the repo or client bundle.
3. **Storage**: the iOS app stores the library as JSON on the device (`library.json`) — the web app needs per-user storage.
4. **Mobile-first**: the owner uses it on iPhone/iPad; make it installable (PWA / Add to Home Screen) and keyboard-friendly.
5. The data model (`Models/Book.swift`) and sync logic (`Store/LibraryStore.swift`) port directly; merge rules: Audible library → owned (+progress, finished counts as read), Audible wishlist and Libby loans/holds come back complete (clear stale flags), Goodreads widget is complete only if <100 items.

## Current status (end of Dec 2026)
- iOS app runs from Swift Playgrounds using this package (Swift package added by URL; versions published as GitHub releases/tags).
- Confirmed: app launches, UI works, details fetch.
- Not yet confirmed by the owner: Goodreads widget parser fix, Libby code-display pairing, Audible sign-in.
- Not done: TestFlight install on iPhone (needs Apple Developer Program, a custom icon, upload from Playgrounds).

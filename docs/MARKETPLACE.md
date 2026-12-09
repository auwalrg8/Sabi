# Marketplace (Trade tab)

Issue #71. The Trade tab is a simple buy-and-sell board built on
[NIP-99](https://github.com/nostr-protocol/nips/blob/master/99.md)
classified listings. Listings are public Nostr events, so they also appear in
other NIP-99 clients (and Sabi shows listings made in those clients).

**Sabi Wallet is a wallet, not a marketplace operator.** It does not check
items or sellers, does not hold money, and cannot reverse or refund Lightning
payments. There is no escrow, guarantee or buyer protection, and no copy in
the app may claim otherwise.

## Code map

| Layer | Path |
| --- | --- |
| Model, tags, categories | `lib/features/trade/domain/marketplace_listing.dart` |
| `naddr` encoder (NIP-19) | `lib/features/trade/domain/naddr.dart` |
| Relay reads/writes, cache, deletions | `lib/features/trade/data/marketplace_service.dart` |
| Local prefs (disclaimer flag, blocked sellers, reports) | `lib/features/trade/data/marketplace_prefs.dart` (Hive box `marketplace_prefs`) |
| Riverpod providers (browse, my listings, identity, seller profile) | `lib/features/trade/presentation/providers/marketplace_providers.dart` |
| Screens | `lib/features/trade/presentation/screens/` (browse, detail, create/edit, my listings) |
| Sheets/widgets | `lib/features/trade/presentation/widgets/` (disclaimer, contact, pay, identity gate, cards) |
| Tests | `test/features/trade/` |

## Event kinds

| Kind | Use |
| --- | --- |
| 30402 | Active listing (addressable, replaced by `pubkey` + `d`) |
| 30403 | Draft/inactive listing (read and parsed; Sabi does not publish it) |
| 5 | NIP-09 deletion request (`a` + `e` tags) |
| 0 | Seller profile (name, picture, NIP-05, `lud16`/`lud06`) |
| 9734 | NIP-57 zap request, sent by `ZapService` when paying a seller |

## Tags Sabi publishes (kind 30402)

```
["d", "<random id, kept on edit>"]
["title", "Tecno Spark 10"]
["summary", "<first line of the description, max 140 chars>"]
["published_at", "<unix secs, stable across edits>"]
["price", "25000", "NGN"]          // or ["price", "50000", "SAT"]; optional 4th item = frequency
["location", "Kaduna, Nigeria"]    // free text, town/area only
["g", "<geohash, max 5 chars>"]    // only if set; the UI does not set it yet
["t", "<category>"]                // one of the Sabi categories below
["t", "sabi"]                      // marker: posted from Sabi
["image", "https://..."]           // 0-4 from the Sabi form
["status", "active" | "sold"]
["expiration", "<unix secs>"]      // NIP-40; 30/60/90 days, default 60
```

`content` is the Markdown description. Sabi renders it as plain formatted
text: headings, lists, quotes, bold, italic and code are styled; links are
shown as `text (url)` and are not tappable; images become `[image: alt]`;
HTML tags are stripped and never rendered.

Categories (`t` tag): `electronics`, `fashion`, `food`, `services`, `jobs`,
`housing`, `vehicles`, `digital`, `other`. Listings from other clients with
unknown categories show under **All** as "Other".

Parsing is lenient for other clients: missing `status` means active, prices
like `₦25,000` or `25 000` are cleaned up, `SATS`/`BTC` currencies are
understood. Unknown statuses are treated as not available.

## Reading

- One-shot REQ for kind 30402 (plus `#t` when a category is selected), limit
  100, sent to the curated marketplace relays.
- Events whose id or Schnorr signature does not verify are dropped.
- Only the newest version of each `pubkey:d` is kept (ties: lowest id).
- Hidden: `status` other than active, expired (NIP-40), empty title, and
  listings with a matching kind 5 deletion from the same author.
- Search is client-side over title, summary, description, location and
  category, debounced 350 ms.
- Blocked sellers and reported listings are removed locally.
- Visible listings are cached (max 300) in the existing `EventCacheService`
  Hive box. The cache is shown instantly on open and used when no relay
  answers (the UI shows an offline notice).

## Relays

`kMarketplaceRelays` in `marketplace_service.dart`:

- `wss://relay.damus.io`
- `wss://nos.lol`
- `wss://relay.primal.net`
- `wss://relay.nostr.band`

Reads and writes go through `RelayPoolManager`. The first two relays are
used as hints in the `naddr` shared in the contact message.

## Writing

- **Create:** generates a `d` tag, signs with the user's key held by
  `NostrProfileService` (the key never leaves that service), publishes.
  Fails if no relay accepts it.
- **Edit:** same `d` tag and `published_at`, new `created_at`, so relays
  replace the old version.
- **Mark sold:** republishes with `status=sold`.
- **Delete:** kind 5 request (`a` = `30402:<pubkey>:<d>`, `e` = event id),
  then a `status=sold` replacement with description and images removed, so
  clients that ignore deletions still hide it. The app warns that relays
  and other apps may not honour deletions.
- **Photos:** picked with `image_picker` (resized to max 1600 px, quality 80)
  and uploaded to nostr.build via `NostrProfileService.uploadImageBytes`.
  Only the https URL is published. The form warns that photos are public.

Selling or "My listings" needs a Nostr identity that can sign. Without one,
the user is offered the existing Nostr onboarding (create or import keys).

## Contacting and paying a seller

- **Contact:** Sabi has no working in-app DM yet. A sheet shows a prefilled
  message with the listing title and `nostr:naddr1...`, with **Copy
  message**, **Copy seller npub** and **Share to another app** (system share
  sheet; `url_launcher` is not a dependency, so there is no direct
  `nostr:` link). The old NIP-04 code in the legacy service is not used.
- **Pay / Zap:** if the seller's kind 0 profile has `lud16`/`lud06`, the user
  enters an amount in sats (prefilled from the listing price using the app's
  BTC/NGN rate) and an optional public note, reviews, confirms with the app
  PIN (`sabiConfirmPin`), then `ZapService.sendZap` pays via LNURL-pay with a
  NIP-57 zap request, settled by Breez. Success, pending and failure are
  shown. The confirm step says the payment is final and cannot be reversed.
  Without a Lightning address the user is told to ask the seller for an
  invoice and pay it from Send.

## Safety

- First-open disclaimer bottom sheet (must tap "I understand"; flag stored in
  the Hive box `marketplace_prefs`). It can be reopened from the info button.
- A short warning banner on every listing and on the payment confirmation.
- Location is free text; the form tells sellers to give a town or area, never
  a home address.
- **Report** hides the listing on this device and stores the report locally.
  **Block seller** adds the pubkey to a local mute list (Hive) and hides all
  their listings. Neither is published.

## Known gaps

- No in-app private messages. TODO: NIP-17 DMs (NIP-44 + NIP-59 gift wrap).
- Reports are not published as NIP-56 and the mute list is not published as
  NIP-51.
- No moderation or spam filtering beyond signatures, local block and report.
- No geohash/location search; location is free text.
- No pagination: one REQ with limit 100 per category.
- Draft listings (kind 30403) are not created from the app.
- Strings are English only and inline (Hausa/Yoruba later).
- `NostrEventSigner` retries signing because `nostr_dart` occasionally
  produces a signature that does not verify (about 1-2% of calls). Replacing
  that dependency's signer would be the proper fix.

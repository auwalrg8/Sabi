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
| Local prefs (disclaimer flag, blocked sellers, reports, grid/list choice, default phone number) | `lib/features/trade/data/marketplace_prefs.dart` (Hive box `marketplace_prefs`) |
| Phone normalisation, `wa.me` / `tel:` links, shared-number format | `lib/features/trade/domain/phone_number.dart` |
| External link launcher (`url_launcher`), saved-number provider | `lib/features/trade/presentation/providers/contact_providers.dart` |
| Phone widgets (WhatsApp / Call buttons, settings tile and sheet, number prompt) | `lib/features/trade/presentation/widgets/phone_contact.dart` |
| Saved listings (local bookmarks) | `lib/features/trade/data/saved_listings_store.dart` (Hive box `marketplace_saved`) |
| Riverpod providers (browse, layout, saved, my listings, identity, seller profile) | `lib/features/trade/presentation/providers/marketplace_providers.dart` |
| Chat providers (DM service, controller, conversations, unread) | `lib/features/trade/presentation/providers/chat_providers.dart` |
| Photo prep + upload (NIP-96/98, Blossom) | `lib/services/nostr/image_prep.dart`, `lib/services/nostr/media_upload_service.dart` |
| NIP-44 v2 encryption | `lib/services/nostr/nip44.dart` |
| NIP-59 gift wrap, NIP-17 rumor, kind 10050 helpers | `lib/services/nostr/nip17_gift_wrap.dart` |
| Chat model (message, conversation, listing ref) | `lib/features/trade/domain/chat_message.dart` |
| DM send / sync / relay selection | `lib/features/trade/data/dm_service.dart` |
| Local chat history, read state, cross-isolate lock | `lib/features/trade/data/chat_store.dart` (encrypted Hive box `trade_chat`) |
| Chat settings (notifications, previews, relay-list opt-out, muted peers) | `lib/features/trade/data/chat_settings.dart` (SharedPreferences) |
| Background message check (WorkManager isolate) | `lib/features/trade/data/chat_background_sync.dart`, `chat_background_scheduler.dart`, task in `lib/services/background_payment_sync_service.dart` |
| Chat notification text and display | `lib/features/trade/data/chat_notifications.dart` |
| Settings > Messages section (shared widget), tappable numbers in messages | `lib/features/trade/presentation/widgets/chat_settings_section.dart` (shown in `lib/features/profile/presentation/screens/settings_screen.dart`), `chat_message_text.dart` |
| Nostr key math (pubkey derivation, BIP-340 sign/verify) | `lib/services/nostr/nostr_keys.dart` |
| NIP-42 relay auth | `lib/services/nostr/relay_pool_manager.dart` |
| Screens | `lib/features/trade/presentation/screens/` (browse + sub-nav, saved, messages, chat thread, detail, create/edit, my listings) |
| Sheets/widgets | `lib/features/trade/presentation/widgets/` (category grid, cards, save button, disclaimer, share/copy, pay, identity gate, peer avatar) |
| Tests | `test/features/trade/`, `test/services/nostr/` (NIP-44 vectors in `test/fixtures/nip44.vectors.json`, BIP-340 vectors in `test/fixtures/bip340-test-vectors.csv`) |

## Event kinds

| Kind | Use |
| --- | --- |
| 30402 | Active listing (addressable, replaced by `pubkey` + `d`) |
| 30403 | Draft/inactive listing (read and parsed; Sabi does not publish it) |
| 5 | NIP-09 deletion request (`a` + `e` tags) |
| 0 | Seller profile (name, picture, NIP-05, `lud16`/`lud06`) |
| 9734 | NIP-57 zap request, sent by `ZapService` when paying a seller |
| 14 | NIP-17 chat message (unsigned rumor, only ever sent sealed and wrapped) |
| 13 | NIP-59 seal (signed by the sender, NIP-44 encrypted rumor) |
| 1059 | NIP-59 gift wrap (signed by a one-time random key) |
| 10050 | NIP-17 DM relay list (`["relay", "wss://…"]` tags) |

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
["condition", "new" | "used"]      // optional; omitted for "Not applicable"
["status", "active" | "sold"]
["expiration", "<unix secs>"]      // NIP-40; 30/60/90 days, default 60
["phone", "+2348031234567"]        // only if the seller opted in (see Phone / WhatsApp)
```

`content` is the Markdown description. Sabi renders it as plain formatted
text: headings, lists, quotes, bold, italic and code are styled; links are
shown as `text (url)` and are not tappable; images become `[image: alt]`;
HTML tags are stripped and never rendered.

### Categories (`t` tag)

Sabi publishes exactly one category `t` tag (the canonical value below) plus
the `sabi` marker. When filtering, aliases used by other clients are accepted
too (the relay REQ asks for all of them with `#t`).

| Label in the app | Published `t` | Also accepted when reading |
| --- | --- | --- |
| Vehicles | `vehicles` | |
| Property | `housing` | `property`, `real-estate` |
| Phones & Tablets | `phones` | |
| Electronics | `electronics` | |
| Home & Appliances | `home` | |
| Fashion | `fashion` | |
| Beauty & Personal Care | `beauty` | |
| Services | `services` | |
| Repair & Construction | `repair` | |
| Commercial Equipment | `equipment` | |
| Leisure & Activities | `leisure` | |
| Babies & Kids | `kids` | |
| Food & Farming | `food` | `agriculture`, `farming` |
| Animals & Pets | `pets` | |
| Jobs | `jobs` | |
| Seeking Work | `seeking-work` | |
| Business & Industry | `business` | |
| Digital | `digital` | |
| Other | `other` | |

The original Sabi tags (`electronics`, `fashion`, `food`, `services`, `jobs`,
`housing`, `vehicles`, `digital`, `other`) are unchanged, so older listings
keep their category. Listings from other clients with unknown tags show
under **Latest** (all categories) and as "Other" on the detail page; their
extra `t` tags are shown as small `#tag` chips.

`condition` is optional and parsed leniently (`new`, `brand new`, `used`,
`second-hand`, `pre-owned`, any case); unknown values are ignored.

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
  category, debounced 350 ms. The location filter is client-side too.
- Blocked sellers and reported listings are removed locally.
- Visible listings are cached (max 300) in the existing `EventCacheService`
  Hive box. The cache is shown instantly on open and used when no relay
  answers (the UI shows an offline notice).

## Browse UX

The layout takes cues from classifieds apps (category grid on the home,
price-first cards), using Sabi's own dark theme, colours and components.
No third-party branding, colours or copy are used.

- **Sub-navigation** inside the Trade tab (the global tab bar is unchanged):
  **Browse**, **Saved**, **+ Sell** (orange, opens the create form behind
  the identity gate), **Messages** (private chats, behind the identity gate,
  with a dot when a conversation is unread) and **My listings** (also behind
  the identity gate).
- **Search bar** "What are you looking for?" (client-side, debounced) and a
  **location chip**: free text matched as a case-insensitive substring of the
  listing's `location` tag (e.g. "Kaduna", "Lagos"). There is no country
  picker and no geohash search.
- **Category grid**: 4 columns, an icon and short label per category, plus a
  **Latest** tile, which means newest first across all categories. Sabi has
  no view or popularity data, so nothing is called "trending" or "popular".
  Tapping a tile filters the list and replaces the grid with a chip for the
  selected category; tapping the chip (or its clear icon) goes back. The grid
  is also hidden while a search is active.
- **Latest section** with a grid / list toggle; the choice is stored in
  `marketplace_prefs`. Grid cards: photo, bold price in Naira (green accent
  from the app palette), sats amount below, title, then location and
  "condition · x hours ago" lines, each only when present. Sats-priced
  listings show "≈ ₦…" first and the exact sats below. Time comes from
  `published_at`, else `created_at`.
- Pull to refresh, skeleton loading on the first load, the offline / cached
  notice, and empty states ("No listings yet. Be the first to sell." or "No
  listings found" when a filter is active). No placeholder or sample
  listings are ever shown.
- **Saved**: heart button on cards and on the detail page. Only the listing
  key (`pubkey:d`) is stored, on this device, in the Hive box
  `marketplace_saved`; nothing is published. The Saved screen resolves keys
  from the listing cache first, then asks the relays (falling back to the
  cache when offline). A bookmark that cannot be found is shown as "no
  longer available" with a Remove button.

### Listing detail

Photo header (swipe, with an `n/total` counter), location and relative time,
title, price (Naira + sats), and chips built only from real tags: condition,
category, status (Active / Sold / Inactive) and any extra `t` tags. Then the
description, seller card and, for buyers, a **Chat with the seller** box:
quick-reply chips (Make an offer, Is this available?, Last price?) fill the
message field, and **Start chat** sends that message (or a default
question) with the listing title and `nostr:naddr` link as a private NIP-17
DM to the seller, then opens the thread (see Private chat). If the listing
has a valid `phone` tag, **WhatsApp seller** and **Call** buttons are shown
under it (see Phone / WhatsApp). A smaller
**Share / copy instead** link opens the old sheet (copy / share, as below).
Pay / Zap, Report and Block stay below it. Owners see Edit, Mark sold and
Delete instead, never the chat box.

### Intentionally omitted

- **Trending / popular / views / verified-seller badges**: Sabi has no such
  data; the "Latest" tile is simply newest first.
- **Country picker**: location is free text.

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
- **Photos:** picked with `image_picker`, prepared and uploaded by
  `MediaUploadService` (see [Photo upload](#photo-upload)). Only the https
  URL is published. The form warns that photos are public.

Selling or "My listings" needs a Nostr identity that can sign. Without one,
the user is offered the existing Nostr onboarding (create or import keys).

## Contacting and paying a seller

- **Contact:** in-app private chat (next section). The secondary **Share /
  copy** sheet shows the same prefilled message (the buyer's text, or a
  default question, with the listing title and `nostr:naddr1...`), with
  **Copy message**, **Copy seller npub** and **Share to another app**
  (system share sheet) and **Open in Nostr app** (opens the
  `nostr:naddr1…` link with `url_launcher`; a snackbar says so when no app
  handles it). The old NIP-04 code in the legacy service is not
  used anywhere.
- **Pay / Zap:** if the seller's kind 0 profile has `lud16`/`lud06`, the user
  enters an amount in sats (prefilled from the listing price using the app's
  BTC/NGN rate) and an optional public note, reviews, confirms with the app
  PIN (`sabiConfirmPin`), then `ZapService.sendZap` pays via LNURL-pay with a
  NIP-57 zap request, settled by Breez. Success, pending and failure are
  shown. The confirm step says the payment is final and cannot be reversed.
  Without a Lightning address the user is told to ask the seller for an
  invoice and pay it from Send.

## Private chat (NIP-17)

Buyer and seller chat privately inside Sabi. Messages are kind 14 rumors,
sealed (kind 13) and gift-wrapped (kind 1059) per NIP-17 / NIP-59, encrypted
with NIP-44 v2, sent to the recipient's kind 10050 DM relays and stored
locally in an encrypted Hive box. Details below.

### Crypto

- **NIP-44 v2** is implemented in `nip44.dart` on `pointycastle` (secp256k1,
  IETF ChaCha20) and `crypto` (HMAC-SHA256, HKDF): conversation key =
  HKDF-extract(salt `nip44-v2`, shared x); per message HKDF-expand(nonce)
  -> ChaCha20 key/nonce + HMAC key; NIP-44 padding; payload = base64(0x02 ||
  nonce || ciphertext || MAC). The MAC is checked in constant time before
  decrypting. It passes every official vector (`nip44.vectors.json` from
  paulmillr/nip44, sha256 `269ed0f6…5040`, as listed in the NIP):
  conversation keys, message keys, padded lengths, encrypt/decrypt, long
  messages and all invalid cases.
- **Why not a package:** `ndk` needs Dart >= 3.9 and pulls in a Rust
  toolchain, sembast, rxdart and more; `nostr` 2.x and `dart_nostr` both
  require `bip340` ^0.3 and `http` ^1.x, which conflict with `nostr_dart`
  (`bip340` 0.0.4) and our `http` ^0.13. No new dependency was added.
- **Keys:** `NostrProfileService` gained `nip44Encrypt` / `nip44Decrypt`
  (conversation keys cached in memory per peer, cleared when keys change)
  and an optional `createdAt` on `signEvent`. In the app the private key
  never leaves that service; the background check reads it from secure
  storage itself (see below). Seals are signed through `NostrEventSigner`.
- **Key derivation and BIP-340 (`nostr_keys.dart`):** all pubkey
  derivation, signing and verification in the app goes through
  `NostrKeys`. `nostr_dart` / `bip340` 0.0.4 turned the x coordinate into
  hex without left-padding, so for about 1 key in 16 (x < 2^252) the pubkey
  had 63 hex chars or fewer, and its sign/verify hashed unpadded integers,
  which is why ~1-2% of signatures did not verify. `NostrKeys` works on
  fixed 32-byte values and passes all official BIP-340 vectors; tests cover
  keys whose pubkey starts with zero nibbles. On start-up
  `NostrProfileService` re-derives the pubkey from the stored private key
  and repairs a stored truncated hex pubkey / npub (the private key is
  never changed). An identity whose old, truncated pubkey was published
  elsewhere (e.g. listings under the wrong key) is not migrated on relays.

### Sending

1. Kind 14 rumor, unsigned, id computed: `["p", seller]`, `["a",
   "30402:<pubkey>:<d>"]` and `["subject", title]` when sent from a listing.
   Content is the buyer's text plus the listing title and `nostr:naddr`.
2. Kind 13 seal: rumor NIP-44 encrypted to the recipient, signed by the
   user, empty tags, `created_at` randomized up to 2 days in the past.
3. Kind 1059 gift wrap: seal NIP-44 encrypted with a fresh random key,
   signed by that key, `["p", recipient]`, randomized `created_at`.
4. One wrap goes to the recipient's kind 10050 relays (max 5, `wss://`
   only), or to the marketplace relays when they have no list. A second
   wrap of the same rumor goes to the user (own 10050 relays, else the
   marketplace relays) so sent messages sync to other devices and survive a
   reinstall.
5. **Relay list:** after the user's first successfully sent DM, Sabi checks
   for their own kind 10050 list; if they have none it publishes one with
   the marketplace relays, so others can reach them. This happens once per
   identity (flag in the chat store) and never replaces an existing list.
   **Opt-out:** Settings > Messages > "Publish my DM relays automatically"
   (default on). When off, Sabi never publishes kind 10050; a note under
   the section explains that others may then not find the user's inbox unless they
   publish a list with another Nostr app. Switching it off later does not
   delete a list that was already published.

A message is shown as *sending* right away, *sent* once at least one relay
took the recipient's wrap, or *failed* (tap to retry; the rumor is kept so
the retry has the same id).

### Receiving

One-shot REQ `{"kinds":[1059], "#p":[me], "since": last sync - 2 days,
"limit": 500}` to the user's 10050 relays plus the marketplace relays, when
Messages or a thread opens, on pull to refresh, when the app resumes while
the Trade tab is selected, and from the periodic background check (below).
There is no real-time push. Each wrap is opened with the user's key; the seal's id and
signature are verified; the rumor's `pubkey` must equal the seal's
`pubkey`; anything else is dropped. Only 1:1 kind 14 messages are shown
(group chats and kind 15 file messages are ignored). Processed wrap ids are
remembered (max 5000) so they are not decrypted again.

### NIP-42 relay auth

Many DM inbox relays only return kind 1059 events to the authenticated
recipient. Every DM relay call (gift-wrap fetch, kind 10050 lookup and
publish, wrap publish) passes the user's signer to `RelayPoolManager`,
which then answers the relay's `AUTH` challenge with a signed kind 22242
event (`relay` and `challenge` tags) and re-sends a REQ or EVENT that was
refused with `auth-required:` once. Marketplace browsing and other app
traffic pass no signer, so they never authenticate. Limits: a connection
that authenticated for a DM request stays authenticated as the user for
its lifetime (the marketplace relays are shared with DMs); if the relay
never confirms the AUTH, the pending requests are retried after 4 s
anyway; an auth publish without an `OK` within 6 s counts as sent (same as
unauthenticated publishes). Tested against a fake socket
(`relay_auth_test.dart`), not against live relays.

### Background check and notifications

- **What runs:** on Android, a WorkManager periodic task
  (`chatMessageSyncPeriodicTask`, every ~15 minutes, only with a network
  connection, exponential backoff) runs `ChatBackgroundSync.run` in a
  background isolate. It reads the chat settings (stops if notifications
  are off), skips if the app currently holds the chat store, reads the
  private key straight from secure storage (stops quietly without one),
  opens the encrypted `trade_chat` box, runs the same sync as the app, and
  shows one local notification per conversation with new unread messages
  (flutter_local_notifications, Android channel "Messages"). One run is
  limited to 2 minutes. No UI code is imported.
- **Isolate safety:** Hive must not be written by two isolates at once. A
  best-effort lock in SharedPreferences (holder + heartbeat, stale after
  45 s) guards the box: the app closes the box and releases the lock when it
  goes to the background, and the background task never opens the box while
  the app holds it. It is check-then-write, not atomic.
- **Notification text:** "New message from <name>", where the name comes
  only from the encrypted local cache of kind 0 names seen in the app, else
  a short npub. The body is "Tap to read it." / "N new messages…". Message
  text is shown only when **Show message previews** is on (default off).
  Notifications use private lock-screen visibility; the tap payload carries
  no pubkey or content. Blocked sellers are mirrored into the settings and
  never notify.
- **Tap:** opens the app on Trade > Messages (also from a cold start via the
  launch payload).
- **Defaults:** "Message notifications" is on automatically once the user
  has sent or received a DM on the device, unless they switched it off; the
  task is registered or cancelled to match. Android 13+ notification
  permission is requested when the user turns the toggle on (the app also
  asks at start-up).
- **Unread badge:** total unread incoming messages across conversations
  (blocked sellers excluded) is shown as a count on the Messages sub-nav
  item and on the Trade tab in the bottom bar.
- **Honest limits:** Android background fetch is best effort: Doze, App
  Standby buckets and vendor battery savers can delay checks by hours or
  skip them, and force-stopping the app stops them. There is no real-time
  push (no relay-side push service), so a message can take 15+ minutes to
  notify. iOS background fetch is not configured for chat (the scheduler
  does nothing on iOS) and is untested; on iOS messages only arrive while
  the app is open. None of this has been tested on a device yet: only
  unit/widget tests and `flutter analyze` were run.

### Read state

Each stored message gets a local sequence number (`seq`, monotonically
increasing per own pubkey, assigned when it is first stored, in arrival
order). Read state is `readUpToSeq` per conversation. A thread marks its
conversation read up to the highest stored `seq` only while it is the
visible top route, the app is in the foreground and the list is scrolled
to the newest message. So a message that arrives late with an older
`created_at` (gift-wrap timestamps are randomised, relays can lag) is
still unread, and the user's own messages are never unread. Data from
before this change is migrated on first open: messages get `seq` in
stored (oldest first) order and the old per-conversation read timestamps
become `readUpToSeq`, so what was read stays read. Read state is local to
the device (not synced; Nostr has no read receipts).

### Storage

Encrypted Hive box `trade_chat` (AES key generated with
`Hive.generateSecureKey` and stored in `flutter_secure_storage`, the same
pattern as `sabi_secure` and the Breez box). Data is scoped per own pubkey:
messages keyed by rumor id (deduplicated), each with the counterparty
pubkey, direction, status and the optional listing `a` tag and title; read
local sequence numbers and `readUpToSeq` marks; remembered peer display
names (for notifications); last sync time; processed wrap ids; the
relay-list flag. Nothing is logged except counts and error types (no keys, no
plaintext).

### UI

- **Messages** (Trade sub-nav): conversations newest first with the
  counterparty's kind 0 avatar and name (else short npub), the listing
  title, last message preview, relative time and an unread count (local
  read marks). Pull to refresh, offline notice, empty state, and a gear
  button that opens the main **Settings** screen scrolled to its
  **Messages** section, which is briefly highlighted. Conversations with
  locally blocked sellers are hidden.
- **Settings > Messages** (main Settings screen, after Preferences; also
  reached from Profile > Settings): **Message notifications** (turning it on
  asks for notification permission, and the background check is scheduled
  or cancelled to match), **Show message previews** (default off, disabled
  while notifications are off) and **Publish my DM relays automatically**
  (default on; when off, a note explains that others may not reach the user
  and Sabi never publishes kind 10050). One widget
  (`ChatSettingsSection`) over `ChatSettingsController`, which owns the side
  effects; there is no separate chat settings sheet any more.
- **Thread:** bubbles (plain text, links not tappable; phone numbers are
  tappable, see Phone / WhatsApp), time and
  sending / sent / failed state, tap a failed bubble to retry; a listing
  card at the top (most recent listing referenced in the conversation)
  that opens the listing; a safety notice; compose field (max 2000
  characters) and send button.

### Not done

- No real-time push; background checks are Android-only and best effort.
- No group chats, files, reactions, reply threading, editing or deleting,
  and no delivery/read receipts. See Known gaps.

## Phone / WhatsApp

Optional and off by default. Nostr chat stays the main way to contact a
seller.

- **Normalisation** (`PhoneNumber.normalise`): Nigerian numbers in any usual
  form (`0803 123 4567`, `803…`, `234803…`, `+234 (0) 803-123-4567`,
  `00234…`; spaces, dashes, dots and brackets ignored) become E.164
  `+234` + 10 digits (the trunk `0` is dropped). Other countries must be
  written as `+<country code>…` (or `00…`), 8-15 digits, not starting with
  `0`. Anything else is rejected; foreign numbers without `+` are not guessed.
- **Saved number:** the user's default number is stored on the device only,
  in the `marketplace_prefs` Hive box (`contact_phone_v1`). It is set from
  the **Phone / WhatsApp number** row at the top of **My listings**, from
  the Sell form ("Save as my default number") or when sharing in a chat.
  It is never logged.
- **On a listing (public):** the Sell / Edit form has an optional
  "Phone / WhatsApp number" field (prefilled from the saved number) and a
  **Show my number on this listing** switch, off by default, with the copy
  "Your number becomes public on Nostr and can't be fully removed later."
  Only when the switch is on and the number is valid is
  `["phone", "+234…"]` published. Editing with the switch off republishes
  without the tag (older versions may stay on relays or in other apps);
  Delete also drops it from the replacement event. Parsing is tolerant: any
  readable format is normalised and invalid values are ignored.
- **Listing detail:** only with a valid `phone` tag, buyers see
  **WhatsApp seller** (opens `https://wa.me/<digits>?text=…` with "Hi, I'm
  interested in your listing "<title>" on Sabi Wallet: nostr:naddr1…") and
  **Call** (`tel:+…`). A snackbar is shown when no app can open the link.
- **Private sharing in chat:** the phone button in a thread ("Share my
  phone number") sends the saved number, or asks for one first, as a normal
  NIP-17 message `My phone / WhatsApp: +234…`, after a confirmation that
  only that person will see it (they can still save or forward it). Received
  messages in that format get **WhatsApp** and **Call** chips under the
  bubble.
- **Numbers typed in messages** (`PhoneNumber.findAll`,
  `ChatMessageText`): numbers in any bubble are underlined and tappable,
  opening a sheet with **WhatsApp**, **Call** and **Copy**. Detection is
  deliberately conservative: Nigerian mobile numbers in local form
  (`0803 123 4567`, `08031234567`, `0803-123-4567`; 070/080/081/090/091
  prefixes), Nigerian international forms (`+234…`, `234…`, `00234…`,
  `+234 (0) …`) and other countries only with `+`. Not matched: amounts
  (currency sign before, `sats`/`naira`/`NGN`/… after, thousands
  separators), digits glued to letters or `#`/`/`, runs longer than 15
  digits, decimals and dates. Tests list the false positives checked; other
  number shapes in the wild may still be missed or, rarely, mis-detected.
- **Platform config:** `url_launcher` is a direct dependency. Android
  `<queries>`: `VIEW` https, `DIAL` tel, `VIEW` nostr, packages
  `com.whatsapp` and `com.whatsapp.w4b`. iOS `LSApplicationQueriesSchemes`:
  `whatsapp`, `tel`, `https`, `nostr`.

## Photo upload

**Root cause of "Photo upload failed. Try again."** nostr.build now requires
[NIP-98](https://github.com/nostr-protocol/nips/blob/master/98.md) HTTP auth
for uploads. The app posted unauthenticated multipart requests to the old
`/api/v2/upload/files` endpoint, which now answers
`401 {"status":"error","message":"Unauthorized, please provide a valid nip-98 token"}`,
so every listing photo (and every profile picture) upload failed. `main` has
the same bug: it came in with the marketplace (PR #82) reusing
`NostrProfileService.uploadImageBytes`, which the profile editor already
used.

**Flow** (`NostrProfileService.uploadMedia` -> `MediaUploadService`):

1. **Prepare** (`ImagePrep`, on a background isolate via `compute`): decode
   JPEG/PNG/WebP/GIF/BMP/TIFF with the pure Dart `image` package, apply the
   EXIF orientation, flatten transparency onto white, downscale so the
   longest side is <= 1600 px, re-encode as JPEG quality 82 and **drop all
   EXIF/text metadata (incl. GPS)**. If the result is over 2 MB it retries
   at quality 70, then 1280 px, then 1024 px / quality 60. Inputs over
   40 MB or 50 megapixels are refused before decoding. **HEIC/HEIF cannot be
   decoded** by the `image` package and is rejected with a clear message;
   in practice the picker's own resize (`maxWidth`/`imageQuality`) already
   hands us JPEG for HEIC on iOS and on Android 9+.
2. **Upload**, trying `kDefaultMediaServers` in order and stopping at the
   first success:
   - `nostr.build` via [NIP-96](https://github.com/nostr-protocol/nips/blob/master/96.md):
     `GET /.well-known/nostr/nip96.json` (cached for the session) gives
     `api_url` (`https://nostr.build/api/v2/nip96/upload`), the free plan's
     `max_byte_size` (20 MB) and `content_types`. Then a multipart `POST`
     with field `file` (plus `content_type`, `size`, `no_transform=false`,
     optional `caption`) and `Authorization: Nostr <base64(event)>`, where
     the event is kind 27235 with `["u", <api_url>]`, `["method","POST"]`,
     `created_at` now, signed with the user's key (`signEvent`, with the
     usual retry). The `payload` tag (sha256 of the exact multipart body) is
     supported but off by default because nostr.build does not require it.
     Responses: NIP-96 `nip94_event` `url` tag, the older `data[0].url`
     shape, and `202` / `"processing"` (polls `processing_url` up to 5
     times).
   - Fallbacks: [Blossom](https://github.com/hzrd149/blossom) `PUT /upload`
     (BUD-02) on `blossom.primal.net`, then `nostr.download`, with a kind
     24242 auth event (`["t","upload"]`, `["x", sha256]`,
     `["expiration", now+300]`). The returned descriptor's `sha256` must
     match the file.
3. **Result**: `MediaUploadResult` with the URL and server host, or a
   `MediaUploadError` reason shown in the snackbar, e.g. "Photo upload
   failed: file too large" / "no network" / "server needs login" / "server
   error 503" / "all servers failed". Server text is sanitized (tokens, keys
   and long base64 runs removed); the `Authorization` header and the key are
   never logged.

The listing form says which host stored the photos ("an open media server"
until one is uploaded). The profile editor now refuses to publish the
profile if the new picture failed to upload, instead of silently dropping it.

**Verified against live servers (2026-12-09):** nostr.build's
`nip96.json`; a NIP-98 header built by this code passes nostr.build's auth
(bad signature -> 401, our signature -> past auth to a 415 for a deliberate
non-image, so nothing was stored); signed BUD-06 `HEAD /upload` preflights
return 200 on `blossom.primal.net` and `nostr.download`. **Not verified:** a
full end-to-end photo upload to any of them (nothing was uploaded from the
dev box), and the picker on a real Android/iOS device.

## Safety

- First-open disclaimer bottom sheet (must tap "I understand"; flag stored in
  the Hive box `marketplace_prefs`). It can be reopened from the info button.
- A short warning banner on every listing and on the payment confirmation.
- Location is free text; the form tells sellers to give a town or area, never
  a home address.
- A phone number is only published when the seller switches it on for that
  listing, with a warning that it cannot be fully removed later.
- **Report** hides the listing on this device and stores the report locally.
  **Block seller** adds the pubkey to a local mute list (Hive) and hides all
  their listings. Neither is published.

## Known gaps

- Chat: no real-time push. The Android background check runs about every
  15 minutes at best and can be delayed or skipped by the OS; iOS has no
  background check for chat (not configured, untested). Background checks,
  notifications and taps have not been tested on a device.
- Chat: the background task and the app share the Hive box through a
  best-effort (non-atomic) lock.
- Chat: unwrapping runs on the UI isolate (ECDH + Schnorr verification per
  wrap); a first sync with hundreds of wraps can take a few seconds.
- Chat: NIP-42 auth is only tested against a fake relay; relays with
  unusual AUTH flows (e.g. requiring AUTH before any REQ without sending a
  challenge first) may still return nothing.
- Chat: 1:1 text only; group chats, kind 15 files, reactions and NIP-17
  `e` reply threading are not supported. No editing or deleting messages.
- Chat: no "delivered/read" receipts (Nostr has none); *sent* means a relay
  took the event.
- Chat: read state is per device and not synced between devices.
- Reports are not published as NIP-56 and the mute list is not published as
  NIP-51.
- No moderation or spam filtering beyond signatures, local block and report.
- No geohash search; the location filter is a free-text substring match.
- No pagination: one REQ with limit 100 per category.
- Draft listings (kind 30403) are not created from the app.
- Photo upload: HEIC/HEIF files that reach the uploader undecoded are
  rejected (no HEIC decoder in pure Dart). Uploaded photos cannot be deleted
  from the media server from the app. Android's `retrieveLostData` (photo
  pick when the OS killed the activity) is not handled.
- Strings are English only and inline (Hausa/Yoruba later).
- `nostr_dart` is still a dependency: the older Nostr feed code uses its
  relay pool (events it publishes are signed with `NostrKeys`), and tests
  use it to reproduce the old truncation bug. The app's own pubkeys,
  signatures and verification no longer come from it.

import 'package:sabi_wallet/features/trade/domain/phone_number.dart';
import 'package:sabi_wallet/services/nostr/models/nostr_event.dart';

/// NIP-99 classified listing kinds.
class ListingKind {
  ListingKind._();

  /// Active listing (addressable).
  static const int active = 30402;

  /// Draft / inactive listing (addressable).
  static const int inactive = 30403;
}

/// The fixed Sabi category list, published as `t` tags.
///
/// Values are lowercase NIP-99 `t` tags. Older Sabi tags (`housing`, `food`,
/// `digital`, ...) stay valid. Listings from other clients may use aliases
/// (e.g. `property`, `farming`); [tagsFor] / [matches] accept those when
/// filtering, but Sabi only publishes the canonical value.
class MarketplaceCategory {
  MarketplaceCategory._();

  static const String vehicles = 'vehicles';
  static const String housing = 'housing';
  static const String phones = 'phones';
  static const String electronics = 'electronics';
  static const String home = 'home';
  static const String fashion = 'fashion';
  static const String beauty = 'beauty';
  static const String services = 'services';
  static const String repair = 'repair';
  static const String equipment = 'equipment';
  static const String leisure = 'leisure';
  static const String kids = 'kids';
  static const String food = 'food';
  static const String pets = 'pets';
  static const String jobs = 'jobs';
  static const String seekingWork = 'seeking-work';
  static const String business = 'business';
  static const String digital = 'digital';
  static const String other = 'other';

  /// Display order (browse grid and the create form).
  static const List<String> all = [
    vehicles,
    housing,
    phones,
    electronics,
    home,
    fashion,
    beauty,
    services,
    repair,
    equipment,
    leisure,
    kids,
    food,
    pets,
    jobs,
    seekingWork,
    business,
    digital,
    other,
  ];

  /// Extra `t` values from other clients that mean the same category.
  static const Map<String, List<String>> aliases = {
    housing: ['property', 'real-estate'],
    food: ['agriculture', 'farming'],
  };

  /// Marker `t` tag added to every listing published by Sabi.
  static const String sabiMarker = 'sabi';

  static bool isValid(String category) => all.contains(category);

  /// The Sabi category for a `t` value (canonical or alias), or null.
  static String? canonical(String tag) {
    final t = tag.trim().toLowerCase();
    if (isValid(t)) return t;
    for (final entry in aliases.entries) {
      if (entry.value.contains(t)) return entry.key;
    }
    return null;
  }

  /// `t` values to query for [category]: itself plus its aliases.
  static List<String> tagsFor(String category) {
    final c = category.trim().toLowerCase();
    return [c, ...?aliases[c]];
  }

  /// True if any of [listingTags] is [category] or one of its aliases.
  static bool matches(Iterable<String> listingTags, String category) {
    final wanted = tagsFor(category);
    return listingTags.any((t) => wanted.contains(t.trim().toLowerCase()));
  }
}

/// Optional item condition (`["condition", "new" | "used"]`). No tag means
/// "not given / not applicable" (e.g. services, jobs).
enum ListingCondition {
  newItem('new'),
  used('used');

  const ListingCondition(this.tagValue);

  /// Value written in the `condition` tag.
  final String tagValue;

  /// Lenient parse of a `condition` tag value; null when unknown or empty.
  static ListingCondition? parse(String? raw) {
    final v = (raw ?? '').trim().toLowerCase().replaceAll('_', '-');
    switch (v) {
      case 'new':
      case 'brand new':
      case 'brand-new':
        return ListingCondition.newItem;
      case 'used':
      case 'second-hand':
      case 'second hand':
      case 'secondhand':
      case 'pre-owned':
      case 'preowned':
        return ListingCondition.used;
    }
    return null;
  }
}

/// Listing status (`status` tag). Anything other than `active` hides it.
enum ListingStatus {
  active,
  sold;

  static ListingStatus? parse(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case null:
      case '':
      case 'active':
        // NIP-99 makes `status` optional; a missing status means active.
        return ListingStatus.active;
      case 'sold':
        return ListingStatus.sold;
      default:
        return null; // unknown status: not active
    }
  }
}

/// Price of a listing: `["price", "<amount>", "<currency>", "<frequency>"]`.
class ListingPrice {
  /// Amount in units of [currency] (sats for `SAT`, naira for `NGN`).
  final num amount;

  /// Normalised currency code: `NGN`, `SAT`, or another (usually ISO 4217)
  /// code kept as-is (upper-cased) so it can be displayed verbatim.
  final String currency;

  /// Optional recurrence, e.g. `month`, `year`, `hour`.
  final String? frequency;

  const ListingPrice({
    required this.amount,
    required this.currency,
    this.frequency,
  });

  static const String naira = 'NGN';
  static const String sats = 'SAT';

  bool get isNaira => currency == naira;
  bool get isSats => currency == sats;

  /// True for currencies the app can convert (NGN, SAT, BTC).
  bool get isKnownCurrency => isNaira || isSats || currency == 'BTC';

  /// Amount in sats when the price is denominated in bitcoin units.
  int? get amountInSats {
    if (isSats) return amount.round();
    if (currency == 'BTC') return (amount * 100000000).round();
    return null;
  }

  /// Amount formatted for the `price` tag: no trailing `.0`, no grouping.
  String get amountString {
    if (amount == amount.truncate()) return amount.truncate().toString();
    return amount.toString();
  }

  List<String> toTag() => [
    'price',
    amountString,
    currency,
    if (frequency != null && frequency!.isNotEmpty) frequency!,
  ];

  static final RegExp _currencyWord = RegExp(r'^[A-Za-z]{2,10}$');
  static final RegExp _amountJunk = RegExp(r'[\s,_₦$€£]');

  /// Normalises a currency code leniently. Returns an empty string when
  /// missing.
  static String normaliseCurrency(String? raw) {
    final c = (raw ?? '').trim();
    if (c.isEmpty) return '';
    if (c == '₦') return naira;
    if (c == '₿') return 'BTC';
    final upper = c.toUpperCase();
    switch (upper) {
      case 'NGN':
      case 'NAIRA':
      case 'N':
        return naira;
      case 'SAT':
      case 'SATS':
      case 'SATOSHI':
      case 'SATOSHIS':
        return sats;
      case 'BTC':
      case 'XBT':
        return 'BTC';
    }
    return upper;
  }

  /// Parses a `price` tag. Tolerates `"1,500"`, `"₦1500"`, `"1500 NGN"`,
  /// a lowercase or missing currency, and a trailing frequency.
  /// Returns null if no non-negative finite amount can be read.
  static ListingPrice? fromTag(List<String> tag) {
    if (tag.length < 2 || tag[0] != 'price') return null;
    var amountRaw = tag[1].trim();
    var currencyRaw = tag.length > 2 ? tag[2] : null;
    final frequency =
        tag.length > 3 && tag[3].trim().isNotEmpty ? tag[3].trim() : null;

    if (amountRaw.startsWith('₦')) currencyRaw ??= '₦';

    // "1500 NGN" / "21000sats" style with the currency embedded.
    final embedded = RegExp(
      r'^([0-9.,\s₦$]+?)\s*([A-Za-z]{2,10})$',
    ).firstMatch(amountRaw);
    if (embedded != null) {
      amountRaw = embedded.group(1)!;
      if (currencyRaw == null || currencyRaw.trim().isEmpty) {
        currencyRaw = embedded.group(2);
      }
    }

    final amount = num.tryParse(amountRaw.replaceAll(_amountJunk, ''));
    if (amount == null || amount.isNaN || amount.isInfinite || amount < 0) {
      return null;
    }

    var currency = normaliseCurrency(currencyRaw);
    if (currency.isNotEmpty && !_currencyWord.hasMatch(currency)) {
      // Garbage like "12/3" in the currency slot: keep it displayable but short.
      currency = currency.substring(0, currency.length.clamp(0, 10));
    }

    return ListingPrice(
      amount: amount,
      currency: currency,
      frequency: frequency,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ListingPrice &&
      other.amount == amount &&
      other.currency == currency &&
      other.frequency == frequency;

  @override
  int get hashCode => Object.hash(amount, currency, frequency);

  @override
  String toString() =>
      'ListingPrice($amountString $currency${frequency != null ? '/$frequency' : ''})';
}

/// A NIP-99 classified listing (kind 30402 / 30403).
///
/// Only public fields exist here: never add payment details or anything
/// private. The one piece of contact data is the optional [phone], published
/// only when the seller explicitly opts in on the form. The seller's
/// Lightning address comes from their kind-0 profile (`lud16`), not from the
/// listing.
class MarketplaceListing {
  /// The `d` tag: stable identifier of the addressable event.
  final String d;
  final String pubkey;
  final String title;
  final String summary;

  /// Markdown description (event content).
  final String content;
  final ListingPrice price;

  /// Free-text location (e.g. "Kaduna, Nigeria"). Never a precise address.
  final String location;

  /// Optional coarse geohash (`g` tag), at most 5 characters.
  final String? geohash;

  /// `t` tags, lower-cased, without the `sabi` marker.
  final List<String> categories;
  final List<String> images;
  final ListingStatus status;

  /// Optional `condition` tag (new / used); null when not given.
  final ListingCondition? condition;

  /// First publication time (`published_at`), stable across edits.
  final DateTime? publishedAt;

  /// Event `created_at` (time of this version).
  final DateTime? createdAt;

  /// NIP-40 expiration.
  final DateTime? expiration;

  /// Event id of this version (empty before publishing).
  final String eventId;

  /// Raw event kind: 30402 (active) or 30403 (draft / inactive).
  final int kind;

  /// Whether the listing carries the `sabi` marker tag.
  final bool isSabiListing;

  /// Optional public phone / WhatsApp number (`["phone", "+234…"]`), E.164.
  /// Only set when the seller opted in; invalid tags are ignored.
  final String? phone;

  const MarketplaceListing({
    required this.d,
    required this.pubkey,
    required this.title,
    required this.price,
    this.summary = '',
    this.content = '',
    this.location = '',
    this.geohash,
    this.categories = const [],
    this.images = const [],
    this.status = ListingStatus.active,
    this.condition,
    this.publishedAt,
    this.createdAt,
    this.expiration,
    this.eventId = '',
    this.kind = ListingKind.active,
    this.isSabiListing = false,
    this.phone,
  });

  /// Limits applied when reading foreign listings (spam/abuse guard).
  static const int maxImages = 10;
  static const int maxContentLength = 10000;
  static const int maxTitleLength = 200;
  static const int maxSummaryLength = 500;

  /// NIP-01 address: `<kind>:<pubkey>:<d>`.
  String get address => '$kind:$pubkey:$d';

  /// Address of the active (30402) version, used for `a` tags in deletes,
  /// DMs and zaps.
  String get activeAddress => '${ListingKind.active}:$pubkey:$d';

  /// Key used to de-duplicate versions of the same listing.
  String get dedupeKey => '$pubkey:$d';

  /// The Sabi category (aliases resolved), or `other` for foreign listings
  /// without a known one.
  String get primaryCategory {
    for (final c in categories) {
      final canon = MarketplaceCategory.canonical(c);
      if (canon != null) return canon;
    }
    return MarketplaceCategory.other;
  }

  /// `t` tags that are not the primary category (shown as small chips).
  List<String> get extraTags {
    final primary = primaryCategory;
    return [
      for (final c in categories)
        if (MarketplaceCategory.canonical(c) != primary) c,
    ];
  }

  /// Case-insensitive substring match on the free-text location.
  bool matchesLocation(String query) {
    final q = query.trim().toLowerCase();
    return q.isEmpty || location.toLowerCase().contains(q);
  }

  bool get isActive =>
      kind == ListingKind.active && status == ListingStatus.active;

  bool isExpired([DateTime? now]) =>
      expiration != null && !expiration!.isAfter(now ?? DateTime.now());

  /// Builds the tags for publishing. Only whitelisted public fields are
  /// emitted; the `sabi` marker is always added.
  List<List<String>> toEventTags() {
    final published = publishedAt ?? createdAt ?? DateTime.now();
    final cats = <String>[
      for (final c in categories)
        if (c.trim().isNotEmpty && c != MarketplaceCategory.sabiMarker)
          c.trim().toLowerCase(),
    ];
    if (cats.isEmpty) cats.add(MarketplaceCategory.other);

    return [
      ['d', d],
      ['title', title],
      ['summary', summary],
      ['published_at', '${published.millisecondsSinceEpoch ~/ 1000}'],
      price.toTag(),
      ['location', location],
      if (geohash != null && geohash!.isNotEmpty)
        ['g', geohash!.substring(0, geohash!.length.clamp(0, 5))],
      for (final c in cats.toSet()) ['t', c],
      ['t', MarketplaceCategory.sabiMarker],
      for (final url in images) ['image', url],
      if (condition != null) ['condition', condition!.tagValue],
      ['status', status.name],
      if (expiration != null)
        ['expiration', '${expiration!.millisecondsSinceEpoch ~/ 1000}'],
      if (PhoneNumber.normalise(phone) case final p?) ['phone', p],
    ];
  }

  /// Parses a NIP-99 event from any client. Returns null if the event is not
  /// a listing or is unusable (no `d`, no title, no readable price).
  static MarketplaceListing? fromEvent(NostrEvent event) {
    if (event.kind != ListingKind.active &&
        event.kind != ListingKind.inactive) {
      return null;
    }
    if (!_hex64.hasMatch(event.pubkey)) return null;

    String? first(String name) {
      for (final t in event.tags) {
        if (t.length >= 2 && t[0] == name) return t[1];
      }
      return null;
    }

    final d = first('d');
    if (d == null || d.isEmpty) return null;

    var title = (first('title') ?? '').trim();
    if (title.isEmpty) return null;
    if (title.length > maxTitleLength) {
      title = title.substring(0, maxTitleLength);
    }

    ListingPrice? price;
    for (final t in event.tags) {
      if (t.isNotEmpty && t[0] == 'price') {
        price = ListingPrice.fromTag(t);
        break;
      }
    }
    if (price == null) return null;

    final status = ListingStatus.parse(first('status'));

    var summary = (first('summary') ?? '').trim();
    if (summary.length > maxSummaryLength) {
      summary = summary.substring(0, maxSummaryLength);
    }
    var content = event.content;
    if (content.length > maxContentLength) {
      content = content.substring(0, maxContentLength);
    }

    final tTags = <String>{};
    var isSabi = false;
    for (final t in event.tags) {
      if (t.length >= 2 && t[0] == 't') {
        final v = t[1].trim().toLowerCase();
        if (v.isEmpty) continue;
        if (v == MarketplaceCategory.sabiMarker) {
          isSabi = true;
        } else {
          tTags.add(v);
        }
      }
    }

    final images = <String>[];
    for (final t in event.tags) {
      if (t.length >= 2 && t[0] == 'image' && _isHttpUrl(t[1])) {
        images.add(t[1].trim());
        if (images.length >= maxImages) break;
      }
    }

    final geohash = first('g')?.trim();

    return MarketplaceListing(
      d: d,
      pubkey: event.pubkey,
      title: title,
      summary: summary,
      content: content,
      price: price,
      location: (first('location') ?? '').trim(),
      geohash: geohash == null || geohash.isEmpty ? null : geohash,
      categories: tTags.toList(),
      images: images,
      // Unknown statuses are treated as not available.
      status: status ?? ListingStatus.sold,
      condition: ListingCondition.parse(first('condition')),
      publishedAt: _parseTimestamp(first('published_at')),
      createdAt:
          event.createdAt > 0
              ? DateTime.fromMillisecondsSinceEpoch(event.createdAt * 1000)
              : null,
      expiration: _parseTimestamp(first('expiration')),
      eventId: event.id,
      kind: event.kind,
      isSabiListing: isSabi,
      // Tolerant: any readable format is normalised, invalid ones ignored.
      phone: PhoneNumber.normalise(first('phone')),
    );
  }

  MarketplaceListing copyWith({
    String? d,
    String? pubkey,
    String? title,
    String? summary,
    String? content,
    ListingPrice? price,
    String? location,
    String? geohash,
    List<String>? categories,
    List<String>? images,
    ListingStatus? status,
    ListingCondition? condition,
    bool clearCondition = false,
    DateTime? publishedAt,
    DateTime? createdAt,
    DateTime? expiration,
    bool clearExpiration = false,
    String? eventId,
    int? kind,
    bool? isSabiListing,
    String? phone,
    bool clearPhone = false,
  }) {
    return MarketplaceListing(
      d: d ?? this.d,
      pubkey: pubkey ?? this.pubkey,
      title: title ?? this.title,
      summary: summary ?? this.summary,
      content: content ?? this.content,
      price: price ?? this.price,
      location: location ?? this.location,
      geohash: geohash ?? this.geohash,
      categories: categories ?? this.categories,
      images: images ?? this.images,
      status: status ?? this.status,
      condition: clearCondition ? null : (condition ?? this.condition),
      publishedAt: publishedAt ?? this.publishedAt,
      createdAt: createdAt ?? this.createdAt,
      expiration: clearExpiration ? null : (expiration ?? this.expiration),
      eventId: eventId ?? this.eventId,
      kind: kind ?? this.kind,
      isSabiListing: isSabiListing ?? this.isSabiListing,
      phone: clearPhone ? null : (phone ?? this.phone),
    );
  }

  /// Case-insensitive match of every whitespace-separated term against
  /// title, summary, content, location and categories.
  bool matchesSearch(String query) {
    final terms =
        query
            .toLowerCase()
            .split(RegExp(r'\s+'))
            .where((t) => t.isNotEmpty)
            .toList();
    if (terms.isEmpty) return true;
    final haystack =
        [
          title,
          summary,
          content,
          location,
          ...categories,
        ].join('\n').toLowerCase();
    return terms.every(haystack.contains);
  }

  static final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

  static bool _isHttpUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
  }

  static DateTime? _parseTimestamp(String? raw) {
    if (raw == null) return null;
    final secs = int.tryParse(raw.trim());
    if (secs == null || secs <= 0) return null;
    // Some clients publish milliseconds; normalise.
    final s = secs > 100000000000 ? secs ~/ 1000 : secs;
    return DateTime.fromMillisecondsSinceEpoch(s * 1000);
  }

  @override
  String toString() =>
      'MarketplaceListing($kind:${pubkey.substring(0, pubkey.length.clamp(0, 8))}…:$d, "$title", $price, ${status.name})';
}

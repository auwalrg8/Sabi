import 'package:sabi_wallet/features/trade/domain/naddr.dart';

/// A marketplace listing referenced in a chat message as `nostr:naddr1…`
/// (NIP-19 / NIP-21), e.g. the link added by "Contact seller".
class ListingMention {
  const ListingMention({
    required this.naddr,
    required this.pubkeyHex,
    required this.identifier,
    required this.kind,
    this.relays = const [],
  });

  /// The bech32 `naddr1…` string, without the `nostr:` prefix.
  final String naddr;
  final String pubkeyHex;

  /// The listing's `d` tag.
  final String identifier;
  final int kind;
  final List<String> relays;

  /// `nostr:naddr1…`, openable by other Nostr apps.
  String get uri => 'nostr:$naddr';

  @override
  bool operator ==(Object other) =>
      other is ListingMention && other.naddr == naddr;

  @override
  int get hashCode => naddr.hashCode;
}

/// Chat text with listing references taken out.
class ParsedChatText {
  const ParsedChatText(this.text, this.mentions);

  /// The message without the `nostr:naddr1…` strings (whitespace tidied).
  final String text;

  /// Valid listing references, in order of appearance, without duplicates.
  final List<ListingMention> mentions;

  bool get hasMentions => mentions.isNotEmpty;
}

// bech32 charset after the "naddr1" prefix; the optional "nostr:" scheme is
// matched case-insensitively (NIP-21 URIs are usually lower case). Group 1
// is a colon that introduced the link ("…on Sabi Wallet:\nnostr:naddr1…"),
// dropped together with it.
final _naddrPattern = RegExp(
  r'(:[ \t]*\n?[ \t]*)?(?:nostr:)?(naddr1[02-9ac-hj-np-z]+)',
  caseSensitive: false,
);

/// Splits [text] into readable text plus the listing references it contains.
///
/// Only references that decode as a valid `naddr` are removed; anything else
/// (a truncated or mistyped string) is left in the text untouched.
ParsedChatText parseListingMentions(String text) {
  if (!text.toLowerCase().contains('naddr1')) {
    return ParsedChatText(text, const []);
  }
  final mentions = <ListingMention>[];
  final stripped = text.replaceAllMapped(_naddrPattern, (m) {
    final naddr = m.group(2)!.toLowerCase();
    final decoded = Naddr.decode(naddr);
    if (decoded == null) return m.group(0)!;
    final mention = ListingMention(
      naddr: naddr,
      pubkeyHex: decoded.pubkeyHex,
      identifier: decoded.identifier,
      kind: decoded.kind,
      relays: decoded.relays,
    );
    if (!mentions.contains(mention)) mentions.add(mention);
    return '';
  });
  if (mentions.isEmpty) return ParsedChatText(text, const []);

  final tidy =
      stripped
          .split('\n')
          .map((l) => l.replaceAll(RegExp(r'[ \t]{2,}'), ' ').trimRight())
          .join('\n')
          .replaceAll(RegExp(r'\n{3,}'), '\n\n')
          .trim();
  return ParsedChatText(tidy, mentions);
}

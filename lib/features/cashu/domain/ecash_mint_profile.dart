/// What the app knows about one mint, derived from its URL. Every mint in
/// the user's list has its own profile; the active mint's profile decides
/// how Add and Withdraw behave.
///
/// The beta's default mint, `https://testnut.cashudevkit.org`, is a CDK
/// *FakeWallet* test mint: its BOLT11 invoices are fake (no real node can pay
/// them) and each mint quote turns PAID by itself a few seconds after it is
/// created. Its melt quotes "pay" any invoice without moving real sats. So
/// on a test mint the app must never pay the mint's invoice from the main
/// wallet, and must not offer withdrawals as if they were real.
///
/// Any other (user-added) mint is a real mint: Add pays its invoice from the
/// main wallet and Withdraw moves real sats.
///
/// This is the one place that decides whether a mint is a test mint.
class EcashMintProfile {
  const EcashMintProfile({required this.url, required this.isTestMint});

  /// Profile for [url], using [testMintUrls].
  factory EcashMintProfile.forUrl(String url) => EcashMintProfile(
    url: url,
    isTestMint: testMintUrls.contains(normalizeUrl(url)),
  );

  /// Mints that hand out free test sats and never move real bitcoin.
  static const Set<String> testMintUrls = {'https://testnut.cashudevkit.org'};

  final String url;

  /// True for a FakeWallet test mint: minting needs no Lightning payment and
  /// melting moves no real sats.
  final bool isTestMint;

  /// Lower-case, trimmed, without trailing slashes.
  static String normalizeUrl(String url) =>
      url.trim().toLowerCase().replaceAll(RegExp(r'/+$'), '');

  /// The URL without scheme, for display.
  String get host => url.replaceFirst(RegExp(r'^https?://'), '');
}

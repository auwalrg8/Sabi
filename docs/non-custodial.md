# How Sabi is non-custodial

This page explains what "non-custodial" (or "self-custodial") means in Sabi
Wallet, where your keys live, which other parties are involved, and what the
limits are. It describes the code on `main`. Points we have not been able to
check are marked **Unverified**.

## What "non-custodial" means here

Your wallet's keys are created on your phone and stay on your phone. Sabi
(the app's developers and its backend services) never receives your recovery
phrase and runs no server that holds your balance. Because the balance lives
on Spark, moving it needs the Spark operators to co-sign, which is explained
below.

Sabi's balance is held on [Spark](https://docs.spark.money), a Bitcoin layer
used through the Breez SDK. Spark is not the same as holding coins in a plain
on-chain wallet: Spark operators take part in every transfer. The sections
below explain what that means in practice.

## Where your keys are created and stored

- **Created on the device.** A new wallet gets a 12-word (128-bit) BIP39
  recovery phrase, generated with the `bip39` Dart package
  (`lib/features/onboarding/presentation/providers/wallet_creation_helper.dart`,
  `lib/services/breez_spark_service.dart`). Restore accepts 12- or 24-word
  phrases
  (`lib/features/onboarding/presentation/screens/seed_recovery_screen.dart`).
- **Given to the SDK.** The phrase is passed to the Breez SDK Spark as the
  wallet seed when it connects (`lib/services/breez_spark_service.dart`). The
  SDK is `breez_sdk_spark_flutter`, pinned to a fixed commit (v0.29.0) in
  `pubspec.yaml`.
- **Stored on the phone in two places:**
  1. A Hive box (`breez_spark_data`) encrypted with AES. The Hive encryption
     key is kept in `flutter_secure_storage`
     (`lib/services/breez_spark_service.dart`).
  2. A second copy in `flutter_secure_storage`, written after wallet creation
     (`lib/features/onboarding/presentation/providers/wallet_creation_helper.dart`).

  `flutter_secure_storage` (9.2.4) runs with its default Android options. In
  that mode it encrypts values with an AES key that is itself protected by a
  key in the Android Keystore.
- **SDK data.** The Breez SDK keeps its own data in a `breez_spark` folder in
  the app's documents directory. We have not inspected exactly what the SDK
  stores there.
- **Recovery phrase screens** block screenshots on Android with
  `FLAG_SECURE` (`lib/core/services/seed_phrase_security.dart`).

## How Spark holds your balance

Based on the public Spark documentation
([sovereignty](https://docs.spark.money/learn/sovereignty),
[withdrawals](https://docs.spark.money/learn/withdrawals)):

- Your balance is split into Spark "leaves". Each leaf is controlled jointly
  by **your key** and the **Spark operators**.
- Transfers need the operators to co-sign. As long as at least one operator
  is honest, your funds cannot be stolen.
- **Unilateral exit** is the escape hatch: pre-signed, timelocked exit
  transactions let the current owner move funds to the Bitcoin base layer
  without the operators' help.
- **Cooperative exit** is the normal way out: you and the operators co-sign
  one on-chain transaction.

The app uses the SDK's default Spark configuration
(`sparkConfig: defaults.sparkConfig` in `lib/services/breez_spark_service.dart`),
so it talks to the operators and Spark Service Provider (SSP) chosen by the
SDK.

**What Sabi offers in the app:** the Recover Funds screen supports only the
**cooperative** recovery path
(`lib/features/wallet/presentation/screens/recover_funds_screen.dart`). It does
not offer a unilateral exit. According to the
[Breez SDK docs](https://sdk-doc-spark.breez.technology/guide/recover_funds.html),
a unilateral exit needs you to pay fees from a Bitcoin UTXO you own and can
take days because of timelocks. Whether you could do a unilateral exit for a
Sabi wallet with other Breez or Spark tooling is **Unverified**: Sabi does not
provide it and we have not tested it.

## Static deposit address

Your on-chain receive address is a static address that can be reused for
several deposits. The SDK watches it and claims deposits
(`getBitcoinAddress` in `lib/services/breez_spark_service.dart`). The app also
has an auto-claim manager and an "Unclaimed deposits" screen for manual claims.

External docs describe a static deposit address as controlled by your
static-deposit key together with the operators' key, with the SSP helping to
process deposits. One third-party doc (Turnkey) says that claiming a static
deposit shares that deposit key with the SSP. This is reported by third-party
Spark docs; **not verified in the Breez SDK source**.

## What Sabi and its backends can and cannot do

- **No backend holds your recovery phrase.** None of the backend code in this
  repository (`vercel-api/`, `firebase/functions/`) receives or stores it.
- **Push notifications.** The push backend stores your device's Firebase
  Cloud Messaging (FCM) token linked to your Nostr public key, so it can send
  you payment, message and bill alerts (`vercel-api/api/register-device.js`).
  This links your Nostr identity to a device token on that server.
- **Lightning address.** Your `username@sabiwallet.xyz` address is registered
  through the Breez SDK (`lib/core/constants/lightning_address.dart`). The
  operator of the LNURL server for `sabiwallet.xyz` is **Unverified**; since it
  is the SDK's `lnurlDomain` setting, it is presumably run by Breez. Whoever
  runs it can see payment requests to your address and could stop serving it,
  but cannot spend your balance.
- **Breez API key.** The app may fetch its Breez API key from a Cloudflare
  Worker (`lib/config/breez_config.dart`). This is an app key, not a key to
  your funds.

See [architecture.md](architecture.md) for the full list of services.

## A separate key: your Nostr identity

Your Nostr identity is a **separate** key pair, generated on the device with
`generatePrivateKey()` from `nostr_dart`
(`lib/features/nostr/services/nostr_service.dart`). It is **not** derived from
your wallet recovery phrase.

This means **the 12-word phrase does not restore your Nostr identity.** To
keep it, back up your Nostr private key (`nsec`), which you can view on the
Profile screen
(`lib/features/profile/presentation/screens/profile_screen.dart`). Encrypted
direct messages use NIP-04-style encryption (kind 4).

## Bill payments rely on a third party

Airtime, data, electricity and cable TV purchases go through VTU.ng and an
agent (`lib/features/vtu/services/vtu_service.dart`). The app first asks VTU.ng
to deliver the purchase from the VTU.ng account balance. Only if that succeeds
does it pay the agent's Lightning address in sats. So for bill payments you
rely on VTU.ng and the agent to deliver what you paid for. That part is a
normal service relationship, not something Bitcoin keys can enforce. Your
wallet balance itself stays non-custodial. See
[architecture.md](architecture.md#vtu-bill-payments) for the full flow.

## Stable Balance (USDB)

Stable Balance optionally converts received bitcoin into USDB, a Spark token,
so its value follows the dollar. Who issues and backs USDB is not stated in
this repository: **Unverified**. Holding USDB means trusting its issuer, which
is a different risk from holding bitcoin.

## Limits and open questions

- **Android backup.** The manifest does not disable Android's automatic
  backup (`android/app/src/main/AndroidManifest.xml`); whether a backup can
  contain wallet data, and whether restored data would be usable, has not been
  tested.
- **The PIN does not encrypt the recovery phrase.** The 4-digit PIN locks the
  app screens, with a growing lockout after wrong tries (30 s, doubling up to
  1 hour) and optional biometrics. It is stored in `flutter_secure_storage`
  and compared as stored, without a hashing step
  (`lib/core/services/secure_storage_service.dart`). The recovery phrase is
  protected by Android's secure storage, not by the PIN.
- **USDB issuer:** Unverified (see above).
- **LNURL server for `sabiwallet.xyz`:** operator Unverified (see above).
- **Static deposit key sharing with the SSP:** reported by third-party docs,
  not verified in the Breez SDK source.
- **No unilateral exit in the app:** only cooperative recovery is offered.
- **SDK storage contents** in the `breez_spark` folder have not been inspected.
- **Ecash (Cashu)** is hidden behind a build flag and is a test feature with
  no real funds ([CASHU_PLAN.md](CASHU_PLAN.md)).

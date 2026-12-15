import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';
import 'package:sabi_wallet/features/wallet/domain/wallet_rails.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/wallet_rails_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Ecash shows for everyone and can be hidden in Settings', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    await Future<void>.delayed(Duration.zero);

    expect(c.read(ecashAvailableProvider), isTrue);
    // USDT stays hidden until its token id is verified.
    expect(c.read(usdtAvailableProvider), isFalse);
    expect(c.read(visibleWalletRailsProvider), [
      WalletRail.bitcoin,
      WalletRail.usdb,
      WalletRail.ecash,
    ]);

    await c.read(settingsNotifierProvider.notifier).setShowEcash(false);
    expect(c.read(ecashAvailableProvider), isFalse);
    expect(c.read(visibleWalletRailsProvider), [
      WalletRail.bitcoin,
      WalletRail.usdb,
    ]);
  });

  test('a saved "hidden" choice is read back on start', () async {
    FlutterSecureStorage.setMockInitialValues({'show_ecash': 'false'});
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(settingsNotifierProvider);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(c.read(ecashAvailableProvider), isFalse);
  });
}


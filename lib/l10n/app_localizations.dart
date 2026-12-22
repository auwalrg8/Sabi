import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ha.dart';
import 'app_localizations_ig.dart';
import 'app_localizations_pcm.dart';
import 'app_localizations_yo.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ha'),
    Locale('ig'),
    Locale('pcm'),
    Locale('yo'),
  ];

  /// The title of the application
  ///
  /// In en, this message translates to:
  /// **'Sabi Wallet'**
  String get appTitle;

  /// No description provided for @welcome.
  ///
  /// In en, this message translates to:
  /// **'Welcome'**
  String get welcome;

  /// No description provided for @welcomeDescription.
  ///
  /// In en, this message translates to:
  /// **'Keep your Bitcoin safe. Nobody can block your money or freeze your account.'**
  String get welcomeDescription;

  /// No description provided for @letsStart.
  ///
  /// In en, this message translates to:
  /// **'Get Started'**
  String get letsStart;

  /// No description provided for @restore.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get restore;

  /// No description provided for @totalBalance.
  ///
  /// In en, this message translates to:
  /// **'Total Balance'**
  String get totalBalance;

  /// No description provided for @sats.
  ///
  /// In en, this message translates to:
  /// **'sats'**
  String get sats;

  /// No description provided for @send.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get send;

  /// No description provided for @receive.
  ///
  /// In en, this message translates to:
  /// **'Receive'**
  String get receive;

  /// No description provided for @transactions.
  ///
  /// In en, this message translates to:
  /// **'Transactions'**
  String get transactions;

  /// No description provided for @airtime.
  ///
  /// In en, this message translates to:
  /// **'Airtime'**
  String get airtime;

  /// No description provided for @payBills.
  ///
  /// In en, this message translates to:
  /// **'Pay Bills'**
  String get payBills;

  /// No description provided for @recentTransactions.
  ///
  /// In en, this message translates to:
  /// **'Recent Transactions'**
  String get recentTransactions;

  /// No description provided for @seeAll.
  ///
  /// In en, this message translates to:
  /// **'See All'**
  String get seeAll;

  /// No description provided for @failedToLoadTransactions.
  ///
  /// In en, this message translates to:
  /// **'Failed to load transactions'**
  String get failedToLoadTransactions;

  /// No description provided for @receivedPayment.
  ///
  /// In en, this message translates to:
  /// **'Received Payment'**
  String get receivedPayment;

  /// No description provided for @sentPayment.
  ///
  /// In en, this message translates to:
  /// **'Sent Payment'**
  String get sentPayment;

  /// No description provided for @chooseRecipient.
  ///
  /// In en, this message translates to:
  /// **'Choose Recipient'**
  String get chooseRecipient;

  /// No description provided for @enterAmount.
  ///
  /// In en, this message translates to:
  /// **'Enter Amount'**
  String get enterAmount;

  /// No description provided for @lightning.
  ///
  /// In en, this message translates to:
  /// **'Lightning'**
  String get lightning;

  /// No description provided for @bitcoin.
  ///
  /// In en, this message translates to:
  /// **'Bitcoin'**
  String get bitcoin;

  /// No description provided for @account.
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get account;

  /// No description provided for @preferences.
  ///
  /// In en, this message translates to:
  /// **'Preferences'**
  String get preferences;

  /// No description provided for @cash.
  ///
  /// In en, this message translates to:
  /// **'Cash'**
  String get cash;

  /// No description provided for @zaps.
  ///
  /// In en, this message translates to:
  /// **'Zaps'**
  String get zaps;

  /// No description provided for @profile.
  ///
  /// In en, this message translates to:
  /// **'Profile'**
  String get profile;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @currency.
  ///
  /// In en, this message translates to:
  /// **'Currency'**
  String get currency;

  /// No description provided for @biometric.
  ///
  /// In en, this message translates to:
  /// **'Biometric'**
  String get biometric;

  /// No description provided for @notifications.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get notifications;

  /// No description provided for @networkFee.
  ///
  /// In en, this message translates to:
  /// **'Network Fee'**
  String get networkFee;

  /// No description provided for @transactionLimit.
  ///
  /// In en, this message translates to:
  /// **'Transaction Limit'**
  String get transactionLimit;

  /// No description provided for @english.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get english;

  /// No description provided for @hausa.
  ///
  /// In en, this message translates to:
  /// **'Hausa'**
  String get hausa;

  /// No description provided for @yoruba.
  ///
  /// In en, this message translates to:
  /// **'Yoruba'**
  String get yoruba;

  /// No description provided for @amount.
  ///
  /// In en, this message translates to:
  /// **'Amount'**
  String get amount;

  /// No description provided for @fees.
  ///
  /// In en, this message translates to:
  /// **'Fees'**
  String get fees;

  /// No description provided for @time.
  ///
  /// In en, this message translates to:
  /// **'Time'**
  String get time;

  /// No description provided for @status.
  ///
  /// In en, this message translates to:
  /// **'Status'**
  String get status;

  /// No description provided for @type.
  ///
  /// In en, this message translates to:
  /// **'Type'**
  String get type;

  /// No description provided for @description.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get description;

  /// No description provided for @invoice.
  ///
  /// In en, this message translates to:
  /// **'Invoice'**
  String get invoice;

  /// No description provided for @completed.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get completed;

  /// No description provided for @pending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get pending;

  /// No description provided for @failed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get failed;

  /// No description provided for @sent.
  ///
  /// In en, this message translates to:
  /// **'Sent'**
  String get sent;

  /// No description provided for @received.
  ///
  /// In en, this message translates to:
  /// **'Received'**
  String get received;

  /// No description provided for @today.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get today;

  /// No description provided for @yesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get yesterday;

  /// No description provided for @at.
  ///
  /// In en, this message translates to:
  /// **'at'**
  String get at;

  /// No description provided for @continueButton.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get continueButton;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @confirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get confirm;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @exit.
  ///
  /// In en, this message translates to:
  /// **'Exit'**
  String get exit;

  /// No description provided for @share.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get share;

  /// No description provided for @copyToClipboard.
  ///
  /// In en, this message translates to:
  /// **'Copy to clipboard'**
  String get copyToClipboard;

  /// No description provided for @copiedToClipboard.
  ///
  /// In en, this message translates to:
  /// **'{item} copied to clipboard'**
  String copiedToClipboard(String item);

  /// No description provided for @enterRecipient.
  ///
  /// In en, this message translates to:
  /// **'Enter recipient address or invoice'**
  String get enterRecipient;

  /// No description provided for @scanQR.
  ///
  /// In en, this message translates to:
  /// **'Scan QR'**
  String get scanQR;

  /// No description provided for @paste.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get paste;

  /// No description provided for @paymentSuccess.
  ///
  /// In en, this message translates to:
  /// **'Payment Successful'**
  String get paymentSuccess;

  /// No description provided for @paymentFailed.
  ///
  /// In en, this message translates to:
  /// **'Payment Failed'**
  String get paymentFailed;

  /// No description provided for @paymentPending.
  ///
  /// In en, this message translates to:
  /// **'Payment Pending'**
  String get paymentPending;

  /// No description provided for @paymentSentHeadline.
  ///
  /// In en, this message translates to:
  /// **'Payment sent! We keep tracking the status in the background.'**
  String get paymentSentHeadline;

  /// No description provided for @shareOptionsTitle.
  ///
  /// In en, this message translates to:
  /// **'How do you want to share?'**
  String get shareOptionsTitle;

  /// No description provided for @shareImage.
  ///
  /// In en, this message translates to:
  /// **'Share as Image'**
  String get shareImage;

  /// No description provided for @sharePdf.
  ///
  /// In en, this message translates to:
  /// **'Share as PDF'**
  String get sharePdf;

  /// No description provided for @shareImageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Send a quick snapshot of the receipt'**
  String get shareImageSubtitle;

  /// No description provided for @sharePdfSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Generate and send a PDF summary'**
  String get sharePdfSubtitle;

  /// No description provided for @recipient.
  ///
  /// In en, this message translates to:
  /// **'Recipient'**
  String get recipient;

  /// No description provided for @identifier.
  ///
  /// In en, this message translates to:
  /// **'Identifier'**
  String get identifier;

  /// No description provided for @transactionTime.
  ///
  /// In en, this message translates to:
  /// **'Transaction time'**
  String get transactionTime;

  /// No description provided for @memo.
  ///
  /// In en, this message translates to:
  /// **'Memo'**
  String get memo;

  /// No description provided for @backToHome.
  ///
  /// In en, this message translates to:
  /// **'Back to home'**
  String get backToHome;

  /// No description provided for @shareReceipt.
  ///
  /// In en, this message translates to:
  /// **'Share receipt'**
  String get shareReceipt;

  /// No description provided for @createInvoice.
  ///
  /// In en, this message translates to:
  /// **'Create Invoice'**
  String get createInvoice;

  /// No description provided for @generateInvoice.
  ///
  /// In en, this message translates to:
  /// **'Generate Invoice'**
  String get generateInvoice;

  /// No description provided for @shareInvoice.
  ///
  /// In en, this message translates to:
  /// **'Share Invoice'**
  String get shareInvoice;

  /// No description provided for @backupWallet.
  ///
  /// In en, this message translates to:
  /// **'Backup Wallet'**
  String get backupWallet;

  /// No description provided for @recoveryPhrase.
  ///
  /// In en, this message translates to:
  /// **'Recovery Phrase'**
  String get recoveryPhrase;

  /// No description provided for @seedPhrase.
  ///
  /// In en, this message translates to:
  /// **'Seed Phrase'**
  String get seedPhrase;

  /// No description provided for @writeDownSeedPhrase.
  ///
  /// In en, this message translates to:
  /// **'Write down your seed phrase'**
  String get writeDownSeedPhrase;

  /// No description provided for @verifySeedPhrase.
  ///
  /// In en, this message translates to:
  /// **'Verify seed phrase'**
  String get verifySeedPhrase;

  /// No description provided for @editProfile.
  ///
  /// In en, this message translates to:
  /// **'Edit Profile'**
  String get editProfile;

  /// No description provided for @displayName.
  ///
  /// In en, this message translates to:
  /// **'Display Name'**
  String get displayName;

  /// No description provided for @phoneNumber.
  ///
  /// In en, this message translates to:
  /// **'Phone Number'**
  String get phoneNumber;

  /// No description provided for @email.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get email;

  /// No description provided for @security.
  ///
  /// In en, this message translates to:
  /// **'Security'**
  String get security;

  /// No description provided for @privacy.
  ///
  /// In en, this message translates to:
  /// **'Privacy'**
  String get privacy;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @help.
  ///
  /// In en, this message translates to:
  /// **'Help'**
  String get help;

  /// No description provided for @logout.
  ///
  /// In en, this message translates to:
  /// **'Logout'**
  String get logout;

  /// No description provided for @switchWallet.
  ///
  /// In en, this message translates to:
  /// **'Switch Wallet'**
  String get switchWallet;

  /// No description provided for @createNewWallet.
  ///
  /// In en, this message translates to:
  /// **'Create New Wallet'**
  String get createNewWallet;

  /// No description provided for @restoreWallet.
  ///
  /// In en, this message translates to:
  /// **'Restore Wallet'**
  String get restoreWallet;

  /// No description provided for @error.
  ///
  /// In en, this message translates to:
  /// **'Error'**
  String get error;

  /// No description provided for @success.
  ///
  /// In en, this message translates to:
  /// **'Success'**
  String get success;

  /// No description provided for @warning.
  ///
  /// In en, this message translates to:
  /// **'Warning'**
  String get warning;

  /// No description provided for @info.
  ///
  /// In en, this message translates to:
  /// **'Info'**
  String get info;

  /// No description provided for @loading.
  ///
  /// In en, this message translates to:
  /// **'Loading...'**
  String get loading;

  /// No description provided for @pleaseWait.
  ///
  /// In en, this message translates to:
  /// **'Please wait'**
  String get pleaseWait;

  /// No description provided for @processing.
  ///
  /// In en, this message translates to:
  /// **'Processing'**
  String get processing;

  /// No description provided for @lightningNetwork.
  ///
  /// In en, this message translates to:
  /// **'Lightning Network'**
  String get lightningNetwork;

  /// No description provided for @bitcoinAddress.
  ///
  /// In en, this message translates to:
  /// **'Bitcoin Address'**
  String get bitcoinAddress;

  /// No description provided for @contacts.
  ///
  /// In en, this message translates to:
  /// **'Contacts'**
  String get contacts;

  /// No description provided for @recentContacts.
  ///
  /// In en, this message translates to:
  /// **'Recent Contacts'**
  String get recentContacts;

  /// No description provided for @addContact.
  ///
  /// In en, this message translates to:
  /// **'Add Contact'**
  String get addContact;

  /// No description provided for @quickAmounts.
  ///
  /// In en, this message translates to:
  /// **'Quick Amounts'**
  String get quickAmounts;

  /// No description provided for @customAmount.
  ///
  /// In en, this message translates to:
  /// **'Custom Amount'**
  String get customAmount;

  /// No description provided for @livePrice.
  ///
  /// In en, this message translates to:
  /// **'Live Price'**
  String get livePrice;

  /// No description provided for @buyRate.
  ///
  /// In en, this message translates to:
  /// **'Buy rate'**
  String get buyRate;

  /// No description provided for @sellRate.
  ///
  /// In en, this message translates to:
  /// **'Sell rate'**
  String get sellRate;

  /// No description provided for @tapToSwitch.
  ///
  /// In en, this message translates to:
  /// **'Tap to switch currency'**
  String get tapToSwitch;

  /// No description provided for @liveMarketRate.
  ///
  /// In en, this message translates to:
  /// **'Live market rate'**
  String get liveMarketRate;

  /// No description provided for @exitWallet.
  ///
  /// In en, this message translates to:
  /// **'Exit Sabi Wallet'**
  String get exitWallet;

  /// No description provided for @exitWalletConfirm.
  ///
  /// In en, this message translates to:
  /// **'Do you really want to quit Sabi Wallet?'**
  String get exitWalletConfirm;

  /// No description provided for @noTransactions.
  ///
  /// In en, this message translates to:
  /// **'No transactions yet'**
  String get noTransactions;

  /// No description provided for @noNotifications.
  ///
  /// In en, this message translates to:
  /// **'No notifications'**
  String get noNotifications;

  /// No description provided for @paymentReceived.
  ///
  /// In en, this message translates to:
  /// **'Payment Received'**
  String get paymentReceived;

  /// No description provided for @paymentSent.
  ///
  /// In en, this message translates to:
  /// **'Payment Sent'**
  String get paymentSent;

  /// No description provided for @insufficientBalance.
  ///
  /// In en, this message translates to:
  /// **'Insufficient balance'**
  String get insufficientBalance;

  /// No description provided for @invalidAddress.
  ///
  /// In en, this message translates to:
  /// **'Invalid address'**
  String get invalidAddress;

  /// No description provided for @invalidInvoice.
  ///
  /// In en, this message translates to:
  /// **'Invalid invoice'**
  String get invalidInvoice;

  /// No description provided for @economy.
  ///
  /// In en, this message translates to:
  /// **'Economy'**
  String get economy;

  /// No description provided for @normal.
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get normal;

  /// No description provided for @priority.
  ///
  /// In en, this message translates to:
  /// **'Priority'**
  String get priority;

  /// No description provided for @onchainBitcoin.
  ///
  /// In en, this message translates to:
  /// **'On-chain Bitcoin'**
  String get onchainBitcoin;

  /// No description provided for @bitcoinDeposits.
  ///
  /// In en, this message translates to:
  /// **'Bitcoin Deposits'**
  String get bitcoinDeposits;

  /// No description provided for @pendingDeposits.
  ///
  /// In en, this message translates to:
  /// **'Pending Deposits'**
  String get pendingDeposits;

  /// No description provided for @unclaimedDeposits.
  ///
  /// In en, this message translates to:
  /// **'Unclaimed Deposits'**
  String get unclaimedDeposits;

  /// No description provided for @noPendingDeposits.
  ///
  /// In en, this message translates to:
  /// **'No Pending Deposits'**
  String get noPendingDeposits;

  /// No description provided for @allDepositsClaimedDesc.
  ///
  /// In en, this message translates to:
  /// **'All your on-chain deposits have been claimed'**
  String get allDepositsClaimedDesc;

  /// No description provided for @claimDeposit.
  ///
  /// In en, this message translates to:
  /// **'Claim Deposit'**
  String get claimDeposit;

  /// No description provided for @refundDeposit.
  ///
  /// In en, this message translates to:
  /// **'Refund Deposit'**
  String get refundDeposit;

  /// No description provided for @depositAmount.
  ///
  /// In en, this message translates to:
  /// **'Deposit Amount'**
  String get depositAmount;

  /// No description provided for @claimFee.
  ///
  /// In en, this message translates to:
  /// **'Claim Fee'**
  String get claimFee;

  /// No description provided for @feeExceeded.
  ///
  /// In en, this message translates to:
  /// **'Fee too high - manual claim needed'**
  String get feeExceeded;

  /// No description provided for @utxoNotFound.
  ///
  /// In en, this message translates to:
  /// **'UTXO not found'**
  String get utxoNotFound;

  /// No description provided for @claimFailed.
  ///
  /// In en, this message translates to:
  /// **'Claim failed'**
  String get claimFailed;

  /// No description provided for @depositClaimedSuccess.
  ///
  /// In en, this message translates to:
  /// **'Deposit claimed successfully!'**
  String get depositClaimedSuccess;

  /// No description provided for @refundBroadcast.
  ///
  /// In en, this message translates to:
  /// **'Refund transaction broadcast!'**
  String get refundBroadcast;

  /// No description provided for @transactionSpeed.
  ///
  /// In en, this message translates to:
  /// **'Transaction Speed'**
  String get transactionSpeed;

  /// No description provided for @economySpeed.
  ///
  /// In en, this message translates to:
  /// **'Economy (~1 hour)'**
  String get economySpeed;

  /// No description provided for @standardSpeed.
  ///
  /// In en, this message translates to:
  /// **'Standard (~30 min)'**
  String get standardSpeed;

  /// No description provided for @fastSpeed.
  ///
  /// In en, this message translates to:
  /// **'Fast (~10 min)'**
  String get fastSpeed;

  /// No description provided for @staticBitcoinAddress.
  ///
  /// In en, this message translates to:
  /// **'Static Bitcoin Address'**
  String get staticBitcoinAddress;

  /// No description provided for @onchainDepositsInfo.
  ///
  /// In en, this message translates to:
  /// **'On-chain Bitcoin Deposits'**
  String get onchainDepositsInfo;

  /// No description provided for @reusableAddress.
  ///
  /// In en, this message translates to:
  /// **'This is a reusable static address'**
  String get reusableAddress;

  /// No description provided for @depositsRequireConfirmations.
  ///
  /// In en, this message translates to:
  /// **'Deposits are usually credited after 3 confirmations (~30 min)'**
  String get depositsRequireConfirmations;

  /// No description provided for @fundsAutoClaimedToBalance.
  ///
  /// In en, this message translates to:
  /// **'Funds are auto-claimed to your balance'**
  String get fundsAutoClaimedToBalance;

  /// No description provided for @networkFeesApply.
  ///
  /// In en, this message translates to:
  /// **'Network fees apply for claiming deposits'**
  String get networkFeesApply;

  /// No description provided for @enterBitcoinAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter Bitcoin address'**
  String get enterBitcoinAddress;

  /// No description provided for @bitcoinPayment.
  ///
  /// In en, this message translates to:
  /// **'Bitcoin Payment'**
  String get bitcoinPayment;

  /// No description provided for @walletOfflineTitle.
  ///
  /// In en, this message translates to:
  /// **'Can\'t reach the network'**
  String get walletOfflineTitle;

  /// No description provided for @walletSyncErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Balance not updated'**
  String get walletSyncErrorTitle;

  /// No description provided for @walletBalanceMayBeStale.
  ///
  /// In en, this message translates to:
  /// **'Your balance may be out of date. It will update when the connection is back.'**
  String get walletBalanceMayBeStale;

  /// No description provided for @walletLastUpdated.
  ///
  /// In en, this message translates to:
  /// **'Last updated {time}'**
  String walletLastUpdated(String time);

  /// No description provided for @recoverableFundsTitle.
  ///
  /// In en, this message translates to:
  /// **'Funds to recover'**
  String get recoverableFundsTitle;

  /// No description provided for @recoverableFundsBody.
  ///
  /// In en, this message translates to:
  /// **'{amount} sats left your wallet balance and can be moved to your own Bitcoin address.'**
  String recoverableFundsBody(String amount);

  /// No description provided for @recoverFundsAction.
  ///
  /// In en, this message translates to:
  /// **'Recover'**
  String get recoverFundsAction;

  /// No description provided for @stableBalanceFailedRetry.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t convert to USD. Your money stays in sats for now. We\'ll try again in about {minutes} min.'**
  String stableBalanceFailedRetry(int minutes);

  /// No description provided for @stableBalanceFailedNoRetry.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t convert to USD. Your money stays in sats for now.'**
  String get stableBalanceFailedNoRetry;

  /// Bottom tab: home
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get navHome;

  /// Bottom tab: trade / marketplace
  ///
  /// In en, this message translates to:
  /// **'Trade'**
  String get navTrade;

  /// Bottom tab: wallet (balances and transaction history)
  ///
  /// In en, this message translates to:
  /// **'Wallet'**
  String get navWallet;

  /// Bottom tab: transaction history
  ///
  /// In en, this message translates to:
  /// **'Activity'**
  String get navActivity;

  /// Bills and top-ups (airtime, data, power, TV)
  ///
  /// In en, this message translates to:
  /// **'Utilities'**
  String get utilities;

  /// Scan a QR code
  ///
  /// In en, this message translates to:
  /// **'Scan'**
  String get scan;

  /// Greeting before 12:00
  ///
  /// In en, this message translates to:
  /// **'Good morning'**
  String get goodMorning;

  /// Greeting 12:00-17:00
  ///
  /// In en, this message translates to:
  /// **'Good afternoon'**
  String get goodAfternoon;

  /// Greeting after 17:00
  ///
  /// In en, this message translates to:
  /// **'Good evening'**
  String get goodEvening;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Send by SMS'**
  String get sakoSendTitle;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Receive by SMS'**
  String get sakoReceiveTitle;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Test mode. Test mints and small amounts only.'**
  String get sakoBetaBanner;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'This is like cash in an envelope'**
  String get sakoWarnTitle;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Anyone who reads these texts can spend the ecash before the receiver does.'**
  String get sakoWarnPlain;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Texts are not private. Phone companies and apps with SMS access can read them.'**
  String get sakoWarnCarrier;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Once a text is sent you cannot take it back.'**
  String get sakoWarnNoUndo;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Ecash is held by its mint. If the mint disappears, the ecash is lost.'**
  String get sakoWarnMint;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Amount'**
  String get sakoAmountLabel;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Receiver\'s phone number (optional)'**
  String get sakoPhoneLabel;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'+234...'**
  String get sakoPhoneHint;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'One text'**
  String get sakoModeSingle;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Short parts'**
  String get sakoModeParts;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Let the receiver check it offline'**
  String get sakoOfflineCheckTitle;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Adds proof that the mint signed it. Makes the text longer.'**
  String get sakoOfflineCheckHint;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Beta limit: {sats} sats per send.'**
  String sakoLimitNote(int sats);

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'That is over the beta limit of {sats} sats.'**
  String sakoLimitExceeded(int sats);

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{This is 1 text message.} other{This is 1 long text. Your phone sends it as {count} SMS parts.}}'**
  String sakoSegmentsOneText(int count);

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'This is {texts} separate texts, {parts} SMS parts in total.'**
  String sakoSegmentsParts(int texts, int parts);

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Prepare texts'**
  String get sakoPrepare;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Payment request (optional)'**
  String get sakoRequestLabel;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Paste the receiver\'s creqA request. If it has a lock key, the ecash is locked to them. If not, it goes as a plain token.'**
  String get sakoRequestHint;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'The receiver\'s request has a lock key, so this ecash will be locked to them. Only their wallet can spend it, even if someone copies the texts. There is no refund: if they never take it, you cannot get it back. Send only small amounts to a request you trust.'**
  String get sakoUnderstandLockedBody;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Locked to the receiver\'s key. Only their wallet can spend it.'**
  String get sakoLockedNote;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Not locked: there was no lock key from the receiver, so this is a plain token. Anyone who reads these texts can spend it.'**
  String get sakoBearerNote;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Before you send'**
  String get sakoUnderstandTitle;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'You are about to make a plain ecash token and put it in a text. Send only small amounts to a number you trust, and ask the receiver to claim it right away.'**
  String get sakoUnderstandBody;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'I understand, create the texts'**
  String get sakoUnderstandConfirm;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Send part {n} of {total}'**
  String sakoSendPart(int n, int total);

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Send the text'**
  String get sakoSendOne;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Did you press Send in your SMS app?'**
  String get sakoDidYouSend;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Yes, I sent it'**
  String get sakoYesSent;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'No, try again'**
  String get sakoNotSent;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get sakoCopy;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get sakoShare;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Copy all'**
  String get sakoCopyAll;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Share all'**
  String get sakoShareAll;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'All texts sent. Ask the receiver to claim the ecash.'**
  String get sakoAllSent;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get sakoDone;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get sakoCancel;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Stopped. Anyone who already has a part can still claim it.'**
  String get sakoStopped;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Sent'**
  String get sakoPartSent;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Opened'**
  String get sakoPartOpened;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Not sent'**
  String get sakoPartWaiting;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Paste from clipboard'**
  String get sakoPaste;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Paste the text you received, or open the link in it.'**
  String get sakoReceiveHint;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Have {have} of {total}. Missing: {missing}.'**
  String sakoPartsProgress(int have, int total, String missing);

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Claim'**
  String get sakoClaim;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Keep for later'**
  String get sakoKeepForLater;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Claimed {sats} sats.'**
  String sakoClaimedSats(int sats);

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Waiting to be claimed'**
  String get sakoWaitingTitle;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Try now'**
  String get sakoTryNow;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get sakoDelete;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get sakoDismiss;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 more ecash text is waiting.} other{{count} more ecash texts are waiting.}}'**
  String sakoQueued(int count);

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Mint'**
  String get sakoMint;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Worth (as the token says)'**
  String get sakoWorth;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Signed by the mint (checked offline)'**
  String get sakoCheckedOffline;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Not checked offline'**
  String get sakoNotChecked;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Failed the offline check. Do not claim.'**
  String get sakoCheckFailed;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Claim only from people you trust. Texts can be forged, and only the mint can say if ecash is still unspent.'**
  String get sakoReceiveWarn;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'This mint is not in your list. It will not be claimed until you add it.'**
  String get sakoUnknownMint;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Waiting for a connection'**
  String get sakoStatusWaiting;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Its mint is not in your list'**
  String get sakoStatusNeedsMint;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Over the beta cap'**
  String get sakoStatusBlocked;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Not valid'**
  String get sakoStatusRejected;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Nothing waiting.'**
  String get sakoNothingYet;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Send by SMS'**
  String get sakoEntrySend;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Receive by SMS'**
  String get sakoEntryReceive;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'This text has no signature proof, so it could not be checked offline.'**
  String get sakoDleqNoProof;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Not checked offline yet. Sabi has not saved this mint\'s keys. Go online once with this mint.'**
  String get sakoDleqNoKeys;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Not checked: this mint is not in your list.'**
  String get sakoDleqUnknownMint;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'You already claimed this ecash on this phone. Claiming it again will not work.'**
  String get sakoReplayClaimed;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'This phone has seen this ecash before. It may be a repeated or forwarded text. Only the mint can say if it is still unspent.'**
  String get sakoReplaySeen;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Check with the mint'**
  String get sakoCheckWithMint;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Asking the mint...'**
  String get sakoSpendChecking;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'The mint says it is not spent yet. Whoever claims it first gets it.'**
  String get sakoSpendUnspent;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'The mint says it is already spent. Claiming will not work.'**
  String get sakoSpendSpent;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'The mint says it is being spent right now. Try again in a moment.'**
  String get sakoSpendPending;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Could not ask the mint. Nothing is yours until the mint accepts it.'**
  String get sakoSpendUnknown;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Sent by SMS: status'**
  String get sakoEntrySent;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Sent by SMS'**
  String get sakoSentTitle;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Nothing sent yet.'**
  String get sakoSentEmpty;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'It is a race: whoever redeems the ecash first gets it. If you take it back before the receiver claims it, their text stops working. If they claim first, taking it back fails.'**
  String get sakoSentRaceNote;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Not checked yet'**
  String get sakoSentNotChecked;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Not claimed yet. You can still take it back.'**
  String get sakoSentNotClaimed;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Claimed by someone. The mint says it is spent.'**
  String get sakoSentClaimed;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Too late to take it back.'**
  String get sakoSentTooLate;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'The mint is spending it right now.'**
  String get sakoSentPending;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Could not check. Try again when you are online.'**
  String get sakoSentUnknown;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Taken back by you: {sats} sats are in your wallet again.'**
  String sakoSentReclaimed(int sats);

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Check now'**
  String get sakoSentCheckNow;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'{sats} sats to {mint}'**
  String sakoSentAmount(int sats, String mint);

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Take it back'**
  String get sakoReclaim;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Take this ecash back?'**
  String get sakoReclaimConfirmTitle;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'If the receiver has not claimed it yet, it comes back to your wallet and their text stops working. If they claim first, this fails and nothing changes.'**
  String get sakoReclaimConfirmBody;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Taken back: {sats} sats are in your wallet again.'**
  String sakoReclaimDone(int sats);

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Too late: it was already claimed.'**
  String get sakoReclaimTooLate;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'Could not take it back now. Check your connection and try again.'**
  String get sakoReclaimFailed;

  /// Sako (ecash by SMS) beta screen text
  ///
  /// In en, this message translates to:
  /// **'See sent ecash'**
  String get sakoSentOpen;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ha', 'ig', 'pcm', 'yo'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ha':
      return AppLocalizationsHa();
    case 'ig':
      return AppLocalizationsIg();
    case 'pcm':
      return AppLocalizationsPcm();
    case 'yo':
      return AppLocalizationsYo();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/domain/phone_number.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/contact_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/category_grid.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_image.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/phone_contact.dart';
import 'package:sabi_wallet/services/nostr/media_upload_service.dart';

/// Field errors for the listing form; empty when valid.
class ListingFormErrors {
  final String? title;
  final String? price;
  final String? category;
  final String? location;
  final String? description;
  final String? phone;

  const ListingFormErrors({
    this.title,
    this.price,
    this.category,
    this.location,
    this.description,
    this.phone,
  });

  bool get isValid =>
      title == null &&
      price == null &&
      category == null &&
      location == null &&
      description == null &&
      phone == null;
}

/// Copy under the "Show my number" switch.
const String kPhonePublicWarning =
    "Your number becomes public on Nostr and can't be fully removed later.";

const int kMaxListingImages = 4;
const int kMaxTitleInput = 100;
const int kMaxDescriptionInput = 5000;
const List<int> kExpiryDays = [30, 60, 90];

/// The Sell form's steps, in order.
const List<String> kListingSteps = [
  'Photos & title',
  'Price & category',
  'Location & contact',
];

/// Index in [kListingSteps] of the step that holds each field, so a failed
/// publish can jump back to the first step with an error.
int? firstListingStepWithError(ListingFormErrors e) {
  if (e.title != null || e.description != null) return 0;
  if (e.price != null || e.category != null) return 1;
  if (e.location != null || e.phone != null) return 2;
  return null;
}

/// Condition choices in the form; null = "Not applicable" (no tag).
const List<(ListingCondition?, String)> kConditionChoices = [
  (ListingCondition.newItem, 'New'),
  (ListingCondition.used, 'Used'),
  (null, 'Not applicable'),
];

/// Parses "25,000" / "25000.5" into a number; null when not a number.
num? parsePriceInput(String raw) =>
    num.tryParse(raw.replaceAll(',', '').replaceAll(' ', '').trim());

ListingFormErrors validateListingForm({
  required String title,
  required String description,
  required String price,
  required bool priceInSats,
  required String? category,
  required String location,
  String phone = '',
  bool showPhone = false,
}) {
  String? priceError;
  final amount = parsePriceInput(price);
  if (price.trim().isEmpty) {
    priceError = 'Enter a price';
  } else if (amount == null || amount <= 0) {
    priceError = 'Enter a price above zero';
  } else if (priceInSats && amount != amount.truncate()) {
    priceError = 'Sats must be a whole number';
  }
  return ListingFormErrors(
    title:
        title.trim().isEmpty
            ? 'Enter a title'
            : title.trim().length < 3
            ? 'Title is too short'
            : null,
    price: priceError,
    category:
        category == null || !MarketplaceCategory.isValid(category)
            ? 'Pick a category'
            : null,
    location: location.trim().isEmpty ? 'Enter a town or area' : null,
    description:
        description.length > kMaxDescriptionInput
            ? 'Description is too long'
            : null,
    // The number only matters when it will be published.
    phone:
        !showPhone
            ? null
            : phone.trim().isEmpty
            ? 'Enter your number, or switch off "Show my number"'
            : !PhoneNumber.isValid(phone)
            ? kPhoneInvalid
            : null,
  );
}

class _ImageSlot {
  _ImageSlot({this.url, this.bytes, this.uploading = false});
  String? url;
  Uint8List? bytes;
  bool uploading;

  /// Media server that stored the photo (from the upload, else the URL).
  String? host;
}

/// Create a new listing, or edit [existing] (same `d` tag, so the new
/// version replaces the old one on relays).
class CreateEditListingScreen extends ConsumerStatefulWidget {
  const CreateEditListingScreen({super.key, this.existing});

  final MarketplaceListing? existing;

  @override
  ConsumerState<CreateEditListingScreen> createState() =>
      _CreateEditListingScreenState();
}

class _CreateEditListingScreenState
    extends ConsumerState<CreateEditListingScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _price = TextEditingController();
  final _location = TextEditingController();
  final _phone = TextEditingController();

  /// Opt-in: publish the number as a `phone` tag. Off by default.
  bool _showPhone = false;

  /// Saved default number (E.164), loaded from the marketplace prefs.
  String? _savedPhone;

  /// Save the typed number as the default after publishing.
  bool _rememberPhone = false;
  bool _inSats = false;
  String? _category;
  ListingCondition? _condition;
  int _expiryDays = 60;
  final List<_ImageSlot> _images = [];
  ListingFormErrors _errors = const ListingFormErrors();

  /// Current step (index into [kListingSteps]).
  int _step = 0;

  /// Steps the user tried to leave (or publish from): their field errors are
  /// shown and kept up to date as the fields change.
  final Set<int> _checkedSteps = {};
  bool _publishing = false;
  String? _publishError;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    _loadSavedPhone();
    final e = widget.existing;
    if (e == null) return;
    if (e.phone != null) {
      _phone.text = PhoneNumber.display(e.phone!);
      _showPhone = true;
    }
    _title.text = e.title;
    _description.text = e.content;
    _location.text = e.location;
    _category = MarketplaceCategory.isValid(e.primaryCategory)
        ? e.primaryCategory
        : null;
    _condition = e.condition;
    if (e.price.isNaira) {
      _price.text = e.price.amountString;
    } else if (e.price.amountInSats != null) {
      _inSats = true;
      _price.text = '${e.price.amountInSats}';
    }
    _images.addAll(
      e.images.take(kMaxListingImages).map((u) => _ImageSlot(url: u)),
    );
    if (e.expiration != null) {
      final left = e.expiration!.difference(DateTime.now()).inDays;
      _expiryDays = kExpiryDays.reduce(
        (a, b) => (a - left).abs() <= (b - left).abs() ? a : b,
      );
    }
  }

  Future<void> _loadSavedPhone() async {
    final saved = await ref.read(marketplacePrefsProvider).phoneNumber();
    if (!mounted) return;
    setState(() {
      _savedPhone = saved;
      if (saved != null && _phone.text.trim().isEmpty) {
        _phone.text = PhoneNumber.display(saved);
      }
    });
  }

  @override
  void dispose() {
    _phone.dispose();
    _title.dispose();
    _description.dispose();
    _price.dispose();
    _location.dispose();
    super.dispose();
  }

  ListingFormErrors _validate() => validateListingForm(
    title: _title.text,
    description: _description.text,
    price: _price.text,
    priceInSats: _inSats,
    category: _category,
    location: _location.text,
    phone: _phone.text,
    showPhone: _showPhone,
  );

  void _revalidate() {
    if (_checkedSteps.isNotEmpty) setState(() => _errors = _validate());
  }

  /// [_errors] limited to the steps already checked, so fields on a step
  /// the user has not reached yet are never shown in red.
  ListingFormErrors get _visibleErrors {
    bool on(int step) => _checkedSteps.contains(step);
    return ListingFormErrors(
      title: on(0) ? _errors.title : null,
      description: on(0) ? _errors.description : null,
      price: on(1) ? _errors.price : null,
      category: on(1) ? _errors.category : null,
      location: on(2) ? _errors.location : null,
      phone: on(2) ? _errors.phone : null,
    );
  }

  /// Validates the current step and moves to the next one when it is valid.
  void _continue() {
    FocusScope.of(context).unfocus();
    final errors = _validate();
    setState(() {
      _checkedSteps.add(_step);
      _errors = errors;
    });
    final bad = firstListingStepWithError(errors);
    if (bad != null && bad <= _step) return;
    setState(() => _step = (_step + 1).clamp(0, kListingSteps.length - 1));
  }

  void _back() {
    if (_step == 0) {
      Navigator.of(context).maybePop();
    } else {
      FocusScope.of(context).unfocus();
      setState(() => _step--);
    }
  }

  Future<void> _pickCategory() async {
    final picked = await showCategorySheet(
      context,
      selected: _category,
      title: 'Category',
    );
    if (picked != null) {
      setState(() => _category = picked);
      _revalidate();
    }
  }

  // Images: picked with image_picker, then prepared (longest side <= 1600 px,
  // JPEG, EXIF/GPS stripped) and uploaded by MediaUploadService through
  // NostrProfileService.uploadMedia: nostr.build over NIP-96 with NIP-98
  // auth, then Blossom fallbacks. Only the resulting https URL goes into the
  // listing. The picker's own resize is a first pass that also converts
  // HEIC to JPEG on iOS/Android and keeps memory down for huge photos.
  bool _picking = false;

  void _snack(String text) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _addImage() async {
    if (_picking || _images.length >= kMaxListingImages) return;
    _picking = true;
    XFile? file;
    Uint8List? bytes;
    try {
      // Android 13+ uses the system Photo Picker (no storage permission);
      // the plugin copies content:// URIs to a cache file, so reading the
      // XFile's bytes works for gallery, cloud and SD-card photos alike.
      file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
        requestFullMetadata: false,
      );
      if (file != null) bytes = await file.readAsBytes();
    } on PlatformException catch (e) {
      LoggerService.warn('Image pick failed: ${e.code}');
      if (mounted) {
        _snack(
          e.code.contains('access_denied')
              ? 'Allow photo access in Settings to add photos.'
              : 'Couldn\'t open that photo. Try another one.',
        );
      }
    } catch (e) {
      LoggerService.warn('Image pick failed: ${e.runtimeType}');
      if (mounted) _snack('Couldn\'t open that photo. Try another one.');
    } finally {
      _picking = false;
    }
    // Cancelled, unreadable, or the form was closed meanwhile.
    if (file == null || bytes == null || bytes.isEmpty || !mounted) return;
    if (_images.length >= kMaxListingImages) return;

    final slot = _ImageSlot(bytes: bytes, uploading: true);
    setState(() => _images.add(slot));
    final upload = ref.read(listingImageUploaderProvider);
    MediaUploadResult result;
    try {
      result = await upload(bytes, file.name);
    } catch (e) {
      LoggerService.warn('Photo upload threw: ${e.runtimeType}');
      result = const MediaUploadResult.failure(
        MediaUploadError(MediaUploadErrorReason.allServersFailed),
      );
    }
    if (!mounted) return;
    final url = result.url;
    setState(() {
      slot.uploading = false;
      if (url == null || !url.startsWith('https://')) {
        _images.remove(slot);
      } else {
        slot
          ..url = url
          ..host = result.serverHost;
      }
    });
    if (url == null || !url.startsWith('https://')) {
      _snack(
        'Photo upload failed: '
        '${result.error?.label ?? MediaUploadErrorReason.badResponse.label}',
      );
    }
  }

  /// Where the photos live, for the caption under the photo grid.
  String _photoHostsText() {
    final hosts = <String>{
      for (final i in _images)
        if (i.url != null)
          (i.host ?? Uri.tryParse(i.url!)?.host ?? '').trim(),
    }..remove('');
    return hosts.isEmpty ? 'an open media server' : hosts.join(' and ');
  }

  Future<void> _publish() async {
    FocusScope.of(context).unfocus();
    final errors = _validate();
    setState(() {
      _checkedSteps.addAll([for (var i = 0; i < kListingSteps.length; i++) i]);
      _errors = errors;
      _publishError = null;
    });
    if (!errors.isValid) {
      final bad = firstListingStepWithError(errors);
      if (bad != null) setState(() => _step = bad);
      return;
    }
    if (_images.any((i) => i.uploading)) {
      setState(() => _publishError = 'Wait for the photos to finish uploading');
      return;
    }

    final description = _description.text.trim();
    final base =
        widget.existing ??
        MarketplaceListing(
          d: '',
          pubkey: '',
          title: '',
          price: const ListingPrice(amount: 0, currency: ListingPrice.naira),
        );
    final listing = base.copyWith(
      title: _title.text.trim(),
      summary: summaryFromDescription(description),
      content: description,
      price: ListingPrice(
        amount: parsePriceInput(_price.text)!,
        currency: _inSats ? ListingPrice.sats : ListingPrice.naira,
      ),
      location: _location.text.trim(),
      categories: [_category!],
      condition: _condition,
      clearCondition: _condition == null,
      images: [
        for (final i in _images)
          if (i.url != null) i.url!,
      ],
      status: ListingStatus.active,
      expiration: DateTime.now().add(Duration(days: _expiryDays)),
      // Only published when the seller opted in (validated above); an edit
      // with the switch off removes the tag.
      phone: _showPhone ? PhoneNumber.normalise(_phone.text) : null,
      clearPhone: !_showPhone,
    );
    final typedPhone = PhoneNumber.normalise(_phone.text);
    final rememberPhone =
        _rememberPhone && typedPhone != null && typedPhone != _savedPhone;

    setState(() => _publishing = true);
    try {
      final published = await ref
          .read(marketplaceServiceProvider)
          .publishListing(listing);
      if (rememberPhone) {
        await ref.read(marketplacePrefsProvider).setPhoneNumber(typedPhone);
        ref.invalidate(savedPhoneNumberProvider);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isEdit ? 'Listing updated' : 'Listing published'),
        ),
      );
      Navigator.of(context).pop(published);
    } on MarketplaceException catch (e) {
      if (mounted) setState(() => _publishError = e.message);
    } catch (e) {
      LoggerService.warn('Publish listing failed: $e');
      if (mounted) {
        setState(
          () => _publishError = 'Could not publish. Check your connection.',
        );
      }
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = _step == kListingSteps.length - 1;
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Column(
            children: [
              SabiTopBar(
                title: _isEdit ? 'Edit listing' : 'New listing',
                onBack: _back,
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 4.h),
                child: ListingStepProgress(step: _step),
              ),
              Expanded(
                child: ListView(
                  key: ValueKey('listing_step_$_step'),
                  padding: EdgeInsets.fromLTRB(20.w, 0, 20.w, 24.h),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: switch (_step) {
                    0 => _photosAndTitleStep(_visibleErrors),
                    1 => _priceStep(_visibleErrors),
                    _ => _locationStep(_visibleErrors),
                  },
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 16.h),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (last && _publishError != null) ...[
                      SabiNotice(
                        icon: Iconsax.warning_2,
                        tone: SabiTone.red,
                        message: _publishError!,
                      ),
                      SizedBox(height: 12.h),
                    ],
                    if (last)
                      SabiPrimaryButton(
                        key: const ValueKey('listing_publish'),
                        label: _isEdit ? 'Save changes' : 'Post listing',
                        loading: _publishing,
                        onPressed: _publish,
                      )
                    else
                      SabiPrimaryButton(
                        key: const ValueKey('listing_continue'),
                        label: 'Continue',
                        onPressed: _continue,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Step 1: photos, title and description.
  List<Widget> _photosAndTitleStep(ListingFormErrors e) => [
    _label('Photos (up to $kMaxListingImages)'),
    _photos(),
    Padding(
      padding: EdgeInsets.only(top: 6.h),
      child: Text(
        'Photos are uploaded to ${_photoHostsText()} and are '
        'public (location data is removed first). Avoid faces, '
        'documents and anything showing where you live.',
        style: AppText.caption,
      ),
    ),
    _label('Title'),
    SabiTextField(
      key: const ValueKey('listing_title'),
      controller: _title,
      hint: 'e.g. Tecno Spark 10, barely used',
      error: e.title != null,
      inputFormatters: [LengthLimitingTextInputFormatter(kMaxTitleInput)],
      onChanged: (_) => _revalidate(),
    ),
    _error(e.title),
    _label('Description'),
    SabiTextField(
      key: const ValueKey('listing_description'),
      controller: _description,
      hint: 'Condition, size, what is included…',
      maxLines: 6,
      minLines: 4,
      error: e.description != null,
      inputFormatters: [LengthLimitingTextInputFormatter(kMaxDescriptionInput)],
      onChanged: (_) => _revalidate(),
    ),
    _error(e.description),
  ];

  /// Step 2: price, category and condition.
  List<Widget> _priceStep(ListingFormErrors e) => [
    _label('Price'),
    SabiSegmented(
      labels: const ['Naira (NGN)', 'Sats (SAT)'],
      index: _inSats ? 1 : 0,
      onChanged: (i) {
        setState(() => _inSats = i == 1);
        _revalidate();
      },
    ),
    SizedBox(height: 8.h),
    SabiTextField(
      key: const ValueKey('listing_price'),
      controller: _price,
      hint: '0',
      large: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      suffixText: _inSats ? 'sats' : 'NGN',
      error: e.price != null,
      onChanged: (_) => _revalidate(),
    ),
    _error(e.price),
    _label('Category'),
    SabiCard(
      key: const ValueKey('listing_category'),
      color: AppColors.surfaceElevated,
      radius: AppRadius.nested,
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 15.h),
      borderColor:
          e.category != null
              ? AppColors.statusDanger.withValues(alpha: 0.7)
              : null,
      onTap: _pickCategory,
      child: Row(
        children: [
          if (_category != null) ...[
            Icon(
              categoryIcon(_category!),
              size: 18.sp,
              color: AppColors.textPrimary,
            ),
            SizedBox(width: 10.w),
          ],
          Expanded(
            child: Text(
              _category == null
                  ? 'Choose a category'
                  : categoryLabel(_category!),
              style:
                  _category == null
                      ? AppText.label.copyWith(color: AppColors.textTertiary)
                      : AppText.title,
            ),
          ),
          Icon(
            Iconsax.arrow_down_1,
            size: 18.sp,
            color: AppColors.textTertiary,
          ),
        ],
      ),
    ),
    _error(e.category),
    _label('Condition (optional)'),
    Wrap(
      key: const ValueKey('listing_condition'),
      spacing: 8.w,
      runSpacing: 8.h,
      children: [
        for (final (value, label) in kConditionChoices)
          SabiFilterPill(
            key: ValueKey('condition_$label'),
            label: label,
            selected: _condition == value,
            onTap: () => setState(() => _condition = value),
          ),
      ],
    ),
  ];

  /// Step 3: location, contact and expiry.
  List<Widget> _locationStep(ListingFormErrors e) => [
    _label('Location'),
    SabiTextField(
      key: const ValueKey('listing_location'),
      controller: _location,
      hint: 'e.g. Kaduna, Nigeria',
      icon: Iconsax.location,
      error: e.location != null,
      inputFormatters: [LengthLimitingTextInputFormatter(80)],
      onChanged: (_) => _revalidate(),
    ),
    _error(e.location),
    Padding(
      padding: EdgeInsets.only(top: 6.h),
      child: Text(
        'Town or area only. Never put your home address in a '
        'listing: everything here is public.',
        style: AppText.caption,
      ),
    ),
    ..._phoneSection(e),
    _label('Listing expires after'),
    Wrap(
      key: const ValueKey('listing_expiry'),
      spacing: 8.w,
      children: [
        for (final d in kExpiryDays)
          SabiFilterPill(
            key: ValueKey('expiry_$d'),
            label: '$d days',
            selected: _expiryDays == d,
            onTap: () => setState(() => _expiryDays = d),
          ),
      ],
    ),
  ];

  List<Widget> _phoneSection(ListingFormErrors e) {
    final typed = PhoneNumber.normalise(_phone.text);
    final canRemember = typed != null && typed != _savedPhone;
    return [
      _label('Phone / WhatsApp number (optional)'),
      SabiTextField(
        key: const ValueKey('listing_phone'),
        controller: _phone,
        hint: kPhoneHint,
        icon: Iconsax.call,
        keyboardType: TextInputType.phone,
        inputFormatters: kPhoneInputFormatters,
        error: e.phone != null,
        onChanged: (_) {
          setState(() {});
          _revalidate();
        },
      ),
      _error(e.phone),
      SwitchListTile(
        key: const ValueKey('listing_show_phone'),
        contentPadding: EdgeInsets.zero,
        value: _showPhone,
        activeThumbColor: AppColors.ctaPrimaryFg,
        activeTrackColor: AppColors.ctaPrimaryBg,
        onChanged: (v) {
          setState(() => _showPhone = v);
          _revalidate();
        },
        title: Text('Show my number on this listing', style: AppText.title),
        subtitle: Text(
          '$kPhonePublicWarning Buyers can also reach you privately in '
          'chat, where you can share your number with one person.',
          style: AppText.caption,
        ),
      ),
      if (canRemember)
        CheckboxListTile(
          key: const ValueKey('listing_remember_phone'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _rememberPhone,
          onChanged: (v) => setState(() => _rememberPhone = v ?? false),
          title: Text(
            'Save as my default number (only on this phone)',
            style: AppText.label,
          ),
        ),
    ];
  }

  Widget _label(String text) => Padding(
    padding: EdgeInsets.only(top: 16.h, bottom: 6.h),
    child: Text(text, style: AppText.label),
  );

  Widget _error(String? text) =>
      text == null
          ? const SizedBox.shrink()
          : Padding(
            padding: EdgeInsets.only(top: 6.h),
            child: Text(
              text,
              style: AppText.caption.copyWith(color: AppColors.statusDanger),
            ),
          );

  Widget _photos() {
    final size = 72.w;
    return Wrap(
      spacing: 10.w,
      runSpacing: 10.w,
      children: [
        for (final slot in _images)
          SizedBox(
            width: size,
            height: size,
            child: Stack(
              children: [
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    child:
                        slot.bytes != null
                            ? Image.memory(slot.bytes!, fit: BoxFit.cover)
                            : ListingImage(url: slot.url),
                  ),
                ),
                if (slot.uploading)
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      alignment: Alignment.center,
                      child: SizedBox(
                        width: 20.w,
                        height: 20.w,
                        child: const CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  )
                else
                  Positioned(
                    top: 2,
                    right: 2,
                    child: InkWell(
                      onTap: () => setState(() => _images.remove(slot)),
                      child: Container(
                        padding: EdgeInsets.all(3.w),
                        decoration: const BoxDecoration(
                          color: Colors.black54,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.close,
                          size: 14.sp,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (_images.length < kMaxListingImages)
          InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: _addImage,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Icon(
                Iconsax.gallery_add,
                color: AppColors.textPrimary,
                size: 24.sp,
              ),
            ),
          ),
      ],
    );
  }
}

/// "Step 2 of 3 · Price & category" with one bar per step.
class ListingStepProgress extends StatelessWidget {
  const ListingStepProgress({super.key, required this.step});

  final int step;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Step ${step + 1} of ${kListingSteps.length}, ${kListingSteps[step]}',
      excludeSemantics: true,
      child: Column(
        key: const ValueKey('listing_progress'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Step ${step + 1} of ${kListingSteps.length} · ${kListingSteps[step]}',
            style: AppText.caption.copyWith(color: AppColors.textSecondary),
          ),
          SizedBox(height: 8.h),
          Row(
            children: [
              for (var i = 0; i < kListingSteps.length; i++) ...[
                if (i > 0) SizedBox(width: 6.w),
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 4.h,
                    decoration: ShapeDecoration(
                      color:
                          i <= step
                              ? AppColors.textPrimary
                              : AppColors.surfaceElevated,
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

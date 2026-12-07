import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/services/contact_service.dart';

import 'bill_widgets.dart';

/// Phone number field with recent numbers and a device-contacts picker.
class PhoneInputWithContacts extends StatefulWidget {
  final TextEditingController controller;
  final String? detectedNetwork;
  final Color? networkColor;
  final String? errorText;
  final ValueChanged<String>? onChanged;

  /// Kept for API compatibility; the field always uses the app accent.
  final Color accentColor;

  const PhoneInputWithContacts({
    super.key,
    required this.controller,
    this.detectedNetwork,
    this.networkColor,
    this.errorText,
    this.onChanged,
    this.accentColor = AppColors.primary,
  });

  /// "+234 803 123 4567" / "2348031234567" -> "08031234567".
  static String normalize(String phone) {
    var cleaned = phone.replaceAll(RegExp(r'[^\d]'), '');
    if (cleaned.startsWith('234') && cleaned.length > 10) {
      cleaned = '0${cleaned.substring(3)}';
    }
    return cleaned;
  }

  @override
  State<PhoneInputWithContacts> createState() => _PhoneInputWithContactsState();
}

class _PhoneInputWithContactsState extends State<PhoneInputWithContacts> {
  List<ContactInfo> _recentContacts = [];

  @override
  void initState() {
    super.initState();
    _loadRecentContacts();
  }

  Future<void> _loadRecentContacts() async {
    final contacts = await ContactService.getRecentContacts(limit: 5);
    if (!mounted) return;
    setState(() {
      _recentContacts = contacts.where((c) => c.type == 'phone').toList();
    });
  }

  void _selectContact(ContactInfo contact) {
    final number = PhoneInputWithContacts.normalize(contact.identifier);
    widget.controller.text = number;
    widget.controller.selection = TextSelection.collapsed(
      offset: number.length,
    );
    widget.onChanged?.call(number);
  }

  Future<void> _openPicker() async {
    FocusScope.of(context).unfocus();
    final picked = await showModalBottomSheet<ContactInfo>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _ContactPickerSheet(),
    );
    if (picked != null && mounted) _selectContact(picked);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BillLabel(
          'Phone number',
          bottomGap: 6.h,
          trailing: BillLinkButton(
            label: 'Contacts',
            icon: Iconsax.profile_2user,
            onTap: _openPicker,
          ),
        ),
        SabiTextField(
          controller: widget.controller,
          hint: '0803 123 4567',
          icon: Iconsax.call,
          keyboardType: TextInputType.phone,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
            LengthLimitingTextInputFormatter(17),
          ],
          onChanged: widget.onChanged,
          error: widget.errorText != null,
          suffix:
              widget.detectedNetwork != null
                  ? Padding(
                    padding: EdgeInsets.only(right: 6.w),
                    child: SabiBadge(
                      label: widget.detectedNetwork!,
                      tone: SabiTone.neutral,
                    ),
                  )
                  : null,
        ),
        if (widget.errorText != null) BillFieldError(widget.errorText!),
        if (_recentContacts.isNotEmpty) ...[
          SizedBox(height: 12.h),
          BillChipRow(
            children: [
              for (final contact in _recentContacts)
                _RecentChip(
                  contact: contact,
                  onTap: () => _selectContact(contact),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _RecentChip extends StatelessWidget {
  const _RecentChip({required this.contact, required this.onTap});

  final ContactInfo contact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name =
        contact.displayName.trim().isEmpty
            ? contact.identifier
            : contact.displayName.split(' ').first;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: Ink(
          padding: EdgeInsets.fromLTRB(4.w, 4.h, 12.w, 4.h),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SabiInitialAvatar(name: name, size: 26.w),
              SizedBox(width: 8.w),
              Text(
                name,
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Searchable list of device contacts. Pops with the chosen [ContactInfo].
class _ContactPickerSheet extends StatefulWidget {
  const _ContactPickerSheet();

  @override
  State<_ContactPickerSheet> createState() => _ContactPickerSheetState();
}

class _ContactPickerSheetState extends State<_ContactPickerSheet> {
  final _search = TextEditingController();
  List<ContactInfo>? _contacts;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final contacts = await ContactService.importPhoneContacts();
    if (!mounted) return;
    setState(() {
      _contacts = contacts.where((c) => c.type == 'phone').toList();
    });
  }

  List<ContactInfo> get _visible {
    final all = _contacts ?? const <ContactInfo>[];
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return all;
    final digits = q.replaceAll(RegExp(r'[^\d]'), '');
    return all
        .where(
          (c) =>
              c.displayName.toLowerCase().contains(q) ||
              (digits.isNotEmpty &&
                  c.identifier
                      .replaceAll(RegExp(r'[^\d]'), '')
                      .contains(digits)),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.7,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20.w, 20.h, 20.w, 12.h),
                child: Text('Choose a contact', style: AppText.h2),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 20.w),
                child: SabiTextField(
                  controller: _search,
                  hint: 'Search name or number',
                  icon: Iconsax.search_normal_1,
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              SizedBox(height: 8.h),
              Expanded(
                child:
                    _contacts == null
                        ? const BillLoading('Loading contacts…')
                        : visible.isEmpty
                        ? Padding(
                          padding: EdgeInsets.all(20.w),
                          child: Text(
                            _query.isNotEmpty
                                ? 'No contacts match "$_query".'
                                : 'No contacts found. Allow contacts access in your phone settings to pick a number.',
                            style: AppText.body,
                            textAlign: TextAlign.center,
                          ),
                        )
                        : ListView.builder(
                          padding: EdgeInsets.symmetric(horizontal: 12.w),
                          itemCount: visible.length,
                          itemBuilder: (context, i) {
                            final c = visible[i];
                            return ListTile(
                              onTap: () => Navigator.pop(context, c),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppRadius.sm,
                                ),
                              ),
                              leading: SabiInitialAvatar(
                                name:
                                    c.displayName.isEmpty
                                        ? c.identifier
                                        : c.displayName,
                                size: 38.w,
                              ),
                              title: Text(
                                c.displayName.isEmpty
                                    ? c.identifier
                                    : c.displayName,
                                style: AppText.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                c.identifier,
                                style: AppText.caption,
                              ),
                            );
                          },
                        ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

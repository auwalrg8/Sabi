import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

class ContactInfo {
  final String displayName;
  final String identifier; // phone number or email
  final String type; // 'phone', 'email', 'lightning', 'sabi'

  ContactInfo({
    required this.displayName,
    required this.identifier,
    required this.type,
  });

  Map<String, dynamic> toMap() => {
    'displayName': displayName,
    'identifier': identifier,
    'type': type,
  };

  factory ContactInfo.fromMap(Map<String, dynamic> map) => ContactInfo(
    displayName: map['displayName'] as String,
    identifier: map['identifier'] as String,
    type: map['type'] as String,
  );
}

class ContactService {
  static const _recentContactsBox = 'recent_contacts';
  static late Box _box;

  static Future<void> init() async {
    try {
      _box = await Hive.openBox(_recentContactsBox);
      LoggerService.info('Contact service initialized');
    } catch (e) {
      LoggerService.error('Contact service init error: $e');
    }
  }

  static const _channel = MethodChannel('com.sabiwallet.app/contacts');

  /// Opens the phone's own contact picker and returns the one number the
  /// person chose, or null if they backed out or no picker is available.
  ///
  /// Uses the system picker (Android ACTION_PICK), which needs no contacts
  /// permission: Sabi only ever sees the single number picked, never the
  /// address book.
  static Future<ContactInfo?> pickPhoneContact() async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel.invokeMapMethod<String, String>('pickPhone');
      if (res == null) return null;
      final number = (res['number'] ?? '').replaceAll(RegExp(r'[^\d+]'), '');
      if (number.isEmpty) return null;
      final name = (res['name'] ?? '').trim();
      return ContactInfo(
        displayName: name.isEmpty ? number : name,
        identifier: number,
        type: 'phone',
      );
    } on PlatformException catch (e) {
      LoggerService.warn('Contact picker unavailable: ${e.message}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Add to recent contacts after successful payment
  static Future<void> addRecentContact(ContactInfo contact) async {
    try {
      final key = '${contact.type}_${contact.identifier}';
      await _box.put(key, {
        ...contact.toMap(),
        'timestamp': DateTime.now().millisecondsSinceEpoch,
      });
      LoggerService.info('Added recent contact');
    } catch (e) {
      LoggerService.error('Add recent contact error: $e');
    }
  }

  /// Get recent contacts (sorted by timestamp, most recent first)
  static Future<List<ContactInfo>> getRecentContacts({int limit = 20}) async {
    try {
      final List<ContactInfo> contacts = [];

      for (final key in _box.keys) {
        final data = _box.get(key);
        contacts.add(ContactInfo.fromMap(Map<String, dynamic>.from(data)));
      }

      // Sort by timestamp (most recent first)
      contacts.sort((a, b) {
        final timeA =
            (_box.get('${a.type}_${a.identifier}') as Map)['timestamp']
                as int? ??
            0;
        final timeB =
            (_box.get('${b.type}_${b.identifier}') as Map)['timestamp']
                as int? ??
            0;
        return timeB.compareTo(timeA);
      });

      return contacts.take(limit).toList();
    } catch (e) {
      LoggerService.error('Get recent contacts error: $e');
      return [];
    }
  }

  /// Clear all recent contacts
  static Future<void> clearRecentContacts() async {
    try {
      await _box.clear();
      LoggerService.info('Cleared recent contacts');
    } catch (e) {
      LoggerService.error('Clear recent contacts error: $e');
    }
  }
}

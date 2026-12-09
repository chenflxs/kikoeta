import 'package:flutter/foundation.dart';

import 'settings_store.dart';
import 'uuid.dart';

/// Stable installation identifier for the public lyrics library service.
///
/// Self-hosted servers ignore it; the public service uses it to apply daily
/// request quotas. The value is created on first startup and persisted in the
/// settings database.
class LyricsLibraryClientId {
  static const settingKey = 'lyrics_library_client_id';
  static final _uuidV4 = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );
  static String? _cached;

  @visibleForTesting
  static void setForTesting(String? value) => _cached = value;

  static String get value => _resolve();

  /// Creates the identifier during first startup, before any request is made.
  static void ensure() => _resolve();

  static String _resolve() {
    final cached = _cached;
    if (cached != null) return cached;
    final stored = SettingsStore.get(settingKey);
    if (stored != null && _uuidV4.hasMatch(stored)) {
      return _cached = stored;
    }
    final created = newUuidV4();
    SettingsStore.set(settingKey, created);
    return _cached = created;
  }
}

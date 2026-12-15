import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App lock: an optional PIN (kept in secure storage, never in plain
/// prefs) with optional biometric unlock on top. The lock gate in
/// main.dart shows [AppLockScreen] on launch and on resume whenever a
/// PIN is set and the app has not been unlocked this foregrounding.
///
/// The PIN is a convenience lock for a phone already in hand, not a
/// substitute for the server token's own protection; it lives in the
/// platform keystore/keychain via flutter_secure_storage.
class AppLock {
  AppLock._();
  static final AppLock instance = AppLock._();

  static const _kPin = 'app_lock.pin';
  static const _kBiometric = 'app_lock.biometric';

  final _storage = const FlutterSecureStorage();
  final _auth = LocalAuthentication();

  /// True when a PIN is set (loaded by [init]).
  final ValueNotifier<bool> enabled = ValueNotifier(false);

  /// True when biometric unlock is opted in.
  final ValueNotifier<bool> biometric = ValueNotifier(false);

  Future<void> init() async {
    try {
      enabled.value = (await _storage.read(key: _kPin)) != null;
    } catch (_) {
      enabled.value = false;
    }
    final prefs = await SharedPreferences.getInstance();
    biometric.value = prefs.getBool(_kBiometric) ?? false;
  }

  Future<bool> checkPin(String pin) async {
    try {
      final stored = await _storage.read(key: _kPin);
      return stored != null && stored == pin;
    } catch (_) {
      return false;
    }
  }

  Future<void> setPin(String pin) async {
    await _storage.write(key: _kPin, value: pin);
    enabled.value = true;
  }

  Future<void> clearPin() async {
    await _storage.delete(key: _kPin);
    enabled.value = false;
    await setBiometric(false);
  }

  Future<void> setBiometric(bool on) async {
    biometric.value = on;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kBiometric, on);
  }

  /// Biometrics the device can actually use right now (enrolled).
  Future<bool> biometricAvailable() async {
    try {
      if (!await _auth.canCheckBiometrics) return false;
      final available = await _auth.getAvailableBiometrics();
      return available.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Prompt for biometric unlock. False on cancel/failure/no hardware;
  /// the PIN pad stays available either way.
  Future<bool> unlockWithBiometric() async {
    try {
      return await _auth.authenticate(
        localizedReason: 'Unlock Pantheon',
        biometricOnly: true,
      );
    } catch (_) {
      return false;
    }
  }
}

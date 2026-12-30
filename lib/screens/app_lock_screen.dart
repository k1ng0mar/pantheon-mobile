import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_lock.dart';
import '../services/app_preferences.dart';
import '../theme.dart';
import '../widgets/forms.dart';
import '../widgets/temple_mark.dart';

/// Full-screen PIN pad shown by the lock gate. Biometric unlock is
/// offered (and auto-prompted once) when opted in and enrolled; the
/// PIN always works underneath it.
class AppLockScreen extends StatefulWidget {
  final VoidCallback onUnlocked;
  const AppLockScreen({super.key, required this.onUnlocked});

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  String _entered = '';
  bool _wrong = false;
  bool _checking = false;

  static const _pinLength = 4;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryBiometric());
  }

  Future<void> _tryBiometric() async {
    final lock = AppLock.instance;
    if (!lock.biometric.value) return;
    if (!await lock.biometricAvailable()) return;
    if (await lock.unlockWithBiometric() && mounted) {
      widget.onUnlocked();
    }
  }

  Future<void> _digit(String d) async {
    if (_checking || _entered.length >= _pinLength) return;
    if (AppPreferences.instance.hapticsEnabled.value) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _entered += d;
      _wrong = false;
    });
    if (_entered.length < _pinLength) return;
    _checking = true;
    final ok = await AppLock.instance.checkPin(_entered);
    if (!mounted) return;
    _checking = false;
    if (ok) {
      widget.onUnlocked();
    } else {
      if (AppPreferences.instance.hapticsEnabled.value) {
        HapticFeedback.heavyImpact();
      }
      setState(() {
        _entered = '';
        _wrong = true;
      });
    }
  }

  Widget _key(String label, VoidCallback? onTap, {IconData? icon}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 72,
        height: 72,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: onTap == null ? Colors.transparent : P.tonal,
          border: Border.all(color: P.border),
        ),
        child: icon != null
            ? Icon(icon, size: 26, color: P.ink)
            : Text(label, style: PT.screenTitle.copyWith(fontSize: 26)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const TempleMark(size: 64),
                const SizedBox(height: 20),
                Text('Pantheon is locked', style: PT.sectionTitle),
                const SizedBox(height: 8),
                Text(
                  _wrong ? 'Wrong PIN. Try again.' : 'Enter your PIN',
                  style: PT.small.copyWith(color: _wrong ? P.err : null),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < _pinLength; i++)
                      Container(
                        width: 14,
                        height: 14,
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < _entered.length ? P.accent : P.tonal,
                          border: Border.all(color: P.borderStrong),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 28),
                for (final row in [
                  ['1', '2', '3'],
                  ['4', '5', '6'],
                  ['7', '8', '9'],
                ]) ...[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final d in row) ...[
                        _key(d, () => _digit(d)),
                        const SizedBox(width: 16),
                      ],
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: AppLock.instance.biometric,
                      builder: (_, on, __) => on
                          ? _key('', _tryBiometric,
                              icon: Icons.fingerprint_rounded)
                          : const SizedBox(width: 72, height: 72),
                    ),
                    const SizedBox(width: 16),
                    _key('0', () => _digit('0')),
                    const SizedBox(width: 16),
                    _key(
                      '',
                      _entered.isEmpty
                          ? null
                          : () => setState(() => _entered =
                              _entered.substring(0, _entered.length - 1)),
                      icon: Icons.backspace_outlined,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// App-lock settings rows for the Appearance screen: set/change/remove
/// the PIN, toggle biometric unlock (only offered when the device has
/// enrolled biometrics; otherwise the row says so plainly).
class AppLockSettings extends StatefulWidget {
  const AppLockSettings({super.key});

  @override
  State<AppLockSettings> createState() => _AppLockSettingsState();
}

class _AppLockSettingsState extends State<AppLockSettings> {
  bool? _biometricAvailable;

  @override
  void initState() {
    super.initState();
    AppLock.instance.biometricAvailable().then((v) {
      if (mounted) setState(() => _biometricAvailable = v);
    });
  }

  Future<String?> _promptPin(String title) async {
    final pin = await promptText(
      context,
      title: title,
      label: '4-digit PIN',
      obscure: true,
      keyboardType: TextInputType.number,
      confirmLabel: 'Save',
    );
    if (pin == null) return null;
    if (!RegExp(r'^\d{4}$').hasMatch(pin)) {
      if (mounted) toast(context, 'PIN must be exactly 4 digits.');
      return null;
    }
    return pin;
  }

  Future<void> _setPin() async {
    final pin = await _promptPin('Set app lock PIN');
    if (pin == null || !mounted) return;
    final again = await _promptPin('Enter it again');
    if (again == null || !mounted) return;
    if (again != pin) {
      toast(context, 'PINs did not match.');
      return;
    }
    await AppLock.instance.setPin(pin);
    if (mounted) actionReceipt(context, 'App lock on.');
  }

  Future<void> _removePin() async {
    final current = await _promptPin('Enter current PIN to remove lock');
    if (current == null || !mounted) return;
    if (!await AppLock.instance.checkPin(current)) {
      if (mounted) toast(context, 'Wrong PIN.');
      return;
    }
    await AppLock.instance.clearPin();
    if (mounted) actionReceipt(context, 'App lock off.');
  }

  Future<void> _changePin() async {
    final current = await _promptPin('Enter current PIN');
    if (current == null || !mounted) return;
    final correct = await AppLock.instance.checkPin(current);
    if (!mounted) return;
    if (!correct) {
      toast(context, 'Wrong PIN.');
      return;
    }
    await _setPin();
  }

  // Appearance-screen card styling: white card, hairline rows, no
  // status dots. This widget only renders inside Appearance.
  Widget _card(List<Widget> rows) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(24),
          border:
              Border.all(color: P.isDark ? P.border : const Color(0xFFECE5F8)),
          boxShadow: P.isDark
              ? null
              : [
                  BoxShadow(
                    color: const Color(0xFF4B00CD).withValues(alpha: 0.05),
                    blurRadius: 30,
                    offset: const Offset(0, 12),
                  ),
                ],
        ),
        child: Column(children: rows),
      );

  Widget _row({
    required String title,
    required String subtitle,
    required Widget trailing,
    VoidCallback? onTap,
    bool last = false,
  }) {
    final row = Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: last
          ? null
          : BoxDecoration(
              border: Border(
                bottom: BorderSide(
                    color: P.isDark ? P.divider : const Color(0xFFF6F2FD)),
              ),
            ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: PT.rowTitle
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: PT.meta.copyWith(
                        fontSize: 12.5,
                        color:
                            P.isDark ? P.inkMuted : const Color(0xFF8B8499))),
              ],
            ),
          ),
          const SizedBox(width: 12),
          trailing,
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }

  @override
  Widget build(BuildContext context) {
    final lock = AppLock.instance;
    return ValueListenableBuilder<bool>(
      valueListenable: lock.enabled,
      builder: (_, enabled, __) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _card([
            _row(
              title: 'App lock',
              subtitle: enabled
                  ? 'PIN required on launch and resume'
                  : 'Off. Anyone with the phone can open Pantheon.',
              last: !enabled,
              trailing: InkWell(
                onTap: enabled ? _removePin : _setPin,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(enabled ? 'Remove' : 'Set PIN',
                      style: PT.label.copyWith(
                          color: P.accent,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600)),
                ),
              ),
            ),
            if (enabled)
              _row(
                title: 'Change PIN',
                subtitle: 'Replace the current PIN',
                onTap: _changePin,
                last: true,
                trailing: Icon(Icons.chevron_right_rounded, color: P.inkFaint),
              ),
          ]),
          if (enabled) ...[
            const SizedBox(height: 12),
            ValueListenableBuilder<bool>(
              valueListenable: lock.biometric,
              builder: (_, on, __) => _card([
                _row(
                  title: 'Biometric unlock',
                  subtitle: _biometricAvailable == null
                      ? 'Checking this device...'
                      : _biometricAvailable!
                          ? 'Face or fingerprint instead of the PIN'
                          : 'No enrolled biometrics on this device',
                  onTap: _biometricAvailable == true
                      ? () => lock.setBiometric(!on)
                      : null,
                  last: true,
                  trailing: Switch(
                    value: on,
                    activeTrackColor: P.accentFill,
                    onChanged:
                        _biometricAvailable == true ? lock.setBiometric : null,
                  ),
                ),
              ]),
            ),
          ],
        ],
      ),
    );
  }
}

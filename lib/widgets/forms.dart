import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/app_preferences.dart';
import '../services/error_messages.dart';
import '../theme.dart';
import 'buttons.dart';
import 'states.dart';

/// Shared admin-form helpers: text prompts and confirm sheets in the
/// The shared visual language, so every management screen behaves the same.

/// Bottom-sheet text prompt. Returns the entered text, or null on cancel.
/// With [allowEmpty], saving with an empty field returns '' instead of
/// null, so callers can distinguish "confirmed empty" from "canceled"
/// (the checkpoint command uses this: empty = server auto-name).
Future<String?> promptText(
  BuildContext context, {
  required String title,
  String? label,
  String? hint,
  String? initial,
  bool obscure = false,
  int maxLines = 1,
  TextInputType keyboardType = TextInputType.text,
  String confirmLabel = 'Save',
  bool allowEmpty = false,
}) async {
  final ctrl = TextEditingController(text: initial ?? '');
  try {
    return await showPSheet<String>(
      context,
      SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              20, 8, 20, 24 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Text(title, style: PT.sectionTitle),
              const SizedBox(height: 16),
              TextField(
                controller: ctrl,
                autofocus: true,
                obscureText: obscure,
                maxLines: maxLines,
                keyboardType: keyboardType,
                style: PT.body,
                decoration: InputDecoration(
                  labelText: label,
                  hintText: hint,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: TonalButton(
                        label: 'Cancel', onTap: () => Navigator.pop(context)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GradientButton(
                      label: confirmLabel,
                      onTap: () => Navigator.pop(context, ctrl.text.trim()),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ).then((v) => (v == null || (v.isEmpty && !allowEmpty)) ? null : v);
  } finally {
    ctrl.dispose();
  }
}

/// Destructive-action confirm sheet. Returns true when confirmed.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String body,
  String confirmLabel = 'Confirm',
  bool destructive = false,
}) async {
  final ok = await showPSheet<bool>(
    context,
    SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SheetHandle(),
            const SizedBox(height: 8),
            Text(title, style: PT.sectionTitle),
            const SizedBox(height: 8),
            Text(body, style: PT.small),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: TonalButton(
                      label: 'Cancel',
                      onTap: () => Navigator.pop(context, false)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _DangerButton(
                    label: confirmLabel,
                    destructive: destructive,
                    onTap: () => Navigator.pop(context, true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  return ok == true;
}

/// Press feedback matching the button language (shrink + haptic tick
/// while pressed). Mirrors the private `_Pressable` in buttons.dart,
/// which this file cannot import.
class _Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;

  const _Pressable({required this.child, this.onTap});

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final reduce = AppPreferences.instance.reduceMotion.value;
    return GestureDetector(
      onTapDown: widget.onTap == null
          ? null
          : (_) {
              if (AppPreferences.instance.hapticsEnabled.value) {
                HapticFeedback.lightImpact();
              }
              setState(() => _down = true);
            },
      onTapUp:
          widget.onTap == null ? null : (_) => setState(() => _down = false),
      onTapCancel: () => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        duration: Duration(milliseconds: reduce ? 0 : 110),
        curve: Curves.easeOutCubic,
        scale: _down && !reduce ? 0.97 : 1.0,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 120),
          opacity: _down ? 0.88 : 1.0,
          child: widget.child,
        ),
      ),
    );
  }
}

class _DangerButton extends StatelessWidget {
  final String label;
  final bool destructive;
  final VoidCallback onTap;

  const _DangerButton(
      {required this.label, required this.destructive, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = destructive ? P.err : P.accent;
    return _Pressable(
      onTap: onTap,
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(P.r20),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        alignment: Alignment.center,
        child:
            Text(label, style: PT.label.copyWith(color: color, fontSize: 15)),
      ),
    );
  }
}

String? _lastToastKey;
DateTime? _lastToastAt;

/// Toasts never stack or repeat: same message inside 5s is dropped,
/// a new one replaces the current, swipe dismisses for real, and
/// everything auto-expires.
bool _toastIsDuplicate(String key) {
  final now = DateTime.now();
  if (_lastToastKey == key &&
      _lastToastAt != null &&
      now.difference(_lastToastAt!) < const Duration(seconds: 5)) {
    return true;
  }
  _lastToastKey = key;
  _lastToastAt = now;
  return false;
}

/// One-line result toast.
void toast(BuildContext context, String message) {
  if (_toastIsDuplicate(message)) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    content: Text(message, maxLines: 3, overflow: TextOverflow.ellipsis),
    duration: const Duration(seconds: 4),
    dismissDirection: DismissDirection.horizontal,
  ));
}

/// Short human line for a raw error; details stay behind Details.
String humanError(Object e) => describeError(e).line;

/// Error toast: short human message, capped height, swipe to
/// dismiss, auto-expires, duplicates dropped. Raw detail is behind
/// Details, where it can be read and copied, never dumped on screen.
void toastError(BuildContext context, Object e) {
  final message = humanError(e);
  if (_toastIsDuplicate('err:$message')) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    content: Row(
      children: [
        const Icon(Icons.error_outline_rounded, size: 18, color: Colors.white),
        const SizedBox(width: 8),
        Expanded(
          child: Text(message, maxLines: 3, overflow: TextOverflow.ellipsis),
        ),
      ],
    ),
    duration: const Duration(seconds: 5),
    dismissDirection: DismissDirection.horizontal,
    action: SnackBarAction(
      label: 'Details',
      onPressed: () {
        if (!context.mounted) return;
        showPSheet<void>(
          context,
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHandle(),
                  const SizedBox(height: 12),
                  Text('What went wrong', style: PT.sectionTitle),
                  const SizedBox(height: 8),
                  Text(describeError(e).cause, style: PT.body),
                  const SizedBox(height: 6),
                  Text(describeError(e).action,
                      style: PT.body.copyWith(color: P.accent)),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: SingleChildScrollView(
                      child: SelectableText(e.toString(), style: PT.monoSm),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TonalButton(
                    label: 'Copy details',
                    onTap: () async {
                      await Clipboard.setData(
                          ClipboardData(text: e.toString()));
                      if (context.mounted) {
                        Navigator.pop(context);
                        toast(context, 'Copied.');
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  ));
}

/// Undo toast: check mark, message, Undo action, and a progress bar
/// that drains over the 6s window the undo stays live. The bar is the
/// honest clock: when it empties, the SnackBar (and the undo) is gone.
void toastUndo(BuildContext context, String message,
    {required VoidCallback onUndo}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: const Duration(seconds: 6),
      content: _UndoToastContent(message: message),
      action: SnackBarAction(label: 'Undo', onPressed: onUndo),
    ),
  );
}

class _UndoToastContent extends StatefulWidget {
  final String message;
  const _UndoToastContent({required this.message});

  @override
  State<_UndoToastContent> createState() => _UndoToastContentState();
}

class _UndoToastContentState extends State<_UndoToastContent>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(seconds: 6))
      ..forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle_rounded,
                size: 18, color: Colors.white),
            const SizedBox(width: 8),
            Flexible(child: Text(widget.message)),
          ],
        ),
        const SizedBox(height: 8),
        AnimatedBuilder(
          animation: _c,
          builder: (_, __) => LinearProgressIndicator(
            value: 1 - _c.value,
            minHeight: 2,
            backgroundColor: Colors.white24,
            color: Colors.white,
          ),
        ),
      ],
    );
  }
}

/// Action receipt: what just happened, with a check. Pass [onUndo]
/// only when the action is genuinely reversible; the receipt then
/// carries the same 6s undo window as [toastUndo].
void actionReceipt(BuildContext context, String message,
    {VoidCallback? onUndo}) {
  if (onUndo != null) {
    toastUndo(context, message, onUndo: onUndo);
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_circle_rounded, size: 18, color: Colors.white),
          const SizedBox(width: 8),
          Flexible(child: Text(message)),
        ],
      ),
    ),
  );
}

/// Microphone-permission denial sheet: explains the block and offers a
/// one-tap path to the OS app settings. Use instead of a bare toast
/// wherever recording is gated on mic permission.
Future<void> micDeniedSheet(BuildContext context,
    {required String what}) async {
  await showPSheet(
    context,
    SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            const SizedBox(height: 8),
            Text('Microphone is off', style: PT.sectionTitle),
            const SizedBox(height: 8),
            Text(
              'Pantheon needs microphone access $what. '
              'Enable it in Settings to continue.',
              style: PT.small,
            ),
            const SizedBox(height: 20),
            GradientButton(
              label: 'Open Settings',
              onTap: () async {
                Navigator.pop(context);
                await openAppSettings();
              },
            ),
            const SizedBox(height: 12),
            TonalButton(
              label: 'Not now',
              onTap: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Numeric stepper: minus/plus round buttons around a centered value.
/// Null [onChanged] disables both buttons. The value springs on change:
/// a decrement dips and settles back (storyboard motion), an increment
/// pops. Reduce-motion renders the value still.
class PStepper extends StatefulWidget {
  final int value;
  final int min;
  final int max;
  final ValueChanged<int>? onChanged;

  const PStepper({
    super.key,
    required this.value,
    this.min = 1,
    this.max = 8,
    this.onChanged,
  });

  @override
  State<PStepper> createState() => _PStepperState();
}

class _PStepperState extends State<PStepper>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, value: 1);
  }

  @override
  void didUpdateWidget(PStepper old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value) return;
    if (AppPreferences.instance.reduceMotion.value) return;
    // Spring from a dip (decrement) or a pop (increment) back to 1,
    // underdamped so it visibly settles instead of easing flat.
    _c.value = widget.value < old.value ? 0.72 : 1.22;
    _c.animateWith(SpringSimulation(
      const SpringDescription(mass: 1, stiffness: 320, damping: 14),
      _c.value,
      1,
      0,
    ));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget step(IconData icon, int next, bool atLimit) {
      final disabled = widget.onChanged == null || atLimit;
      return GestureDetector(
        onTap: disabled
            ? null
            : () {
                if (AppPreferences.instance.hapticsEnabled.value) {
                  HapticFeedback.selectionClick();
                }
                widget.onChanged!(next);
              },
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: P.tonal,
            border: Border.all(color: P.borderStrong),
          ),
          alignment: Alignment.center,
          child: Icon(icon,
              size: 18, color: disabled ? P.inkFaint : P.ink, weight: 2),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        step(
            Icons.remove_rounded, widget.value - 1, widget.value <= widget.min),
        SizedBox(
          width: 44,
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, child) =>
                Transform.scale(scale: _c.value, child: child),
            child: Text('${widget.value}',
                textAlign: TextAlign.center, style: PT.rowTitle),
          ),
        ),
        step(Icons.add_rounded, widget.value + 1, widget.value >= widget.max),
      ],
    );
  }
}

/// Label/value row for detail sheets.
class KvRow extends StatelessWidget {
  final String label;
  final String value;
  final bool mono;

  const KvRow(this.label, this.value, {super.key, this.mono = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: PT.meta),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: mono
                  ? PT.mono.copyWith(fontSize: 12, color: P.ink)
                  : PT.small.copyWith(color: P.ink),
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_preferences.dart';
import '../theme.dart';

/// Buttons: 52dp tall, 20dp radius. Pressed = shrink to 0.97 with a
/// light haptic tick (both gated by the Appearance prefs), storyboard
/// motion rather than a flat opacity dip.
class _Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final BorderRadius? borderRadius;

  const _Pressable({
    required this.child,
    this.onTap,
    this.borderRadius,
  });

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _down = false;

  void _press(bool down) {
    if (down && AppPreferences.instance.hapticsEnabled.value) {
      HapticFeedback.lightImpact();
    }
    setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = AppPreferences.instance.reduceMotion.value;
    return GestureDetector(
      onTapDown: widget.onTap == null ? null : (_) => _press(true),
      onTapUp: widget.onTap == null ? null : (_) => _press(false),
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

/// Primary CTA: brand gradient fill.
class GradientButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;

  const GradientButton({super.key, required this.label, this.onTap, this.icon});

  @override
  Widget build(BuildContext context) {
    return _Pressable(
      onTap: onTap,
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          gradient: onTap == null ? null : P.gradient,
          color: onTap == null ? P.tonal : null,
          borderRadius: BorderRadius.circular(P.r20),
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              const Icon(Icons.arrow_forward_rounded,
                  size: 18, color: Colors.white),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: PT.label.copyWith(
                color: onTap == null ? P.inkFaint : Colors.white,
                fontSize: 15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tonal button: soft accent wash fill.
class TonalButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;

  const TonalButton({super.key, required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    return _Pressable(
      onTap: onTap,
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: P.accentSoft,
          borderRadius: BorderRadius.circular(P.r20),
          border: Border.all(color: P.accent.withValues(alpha: 0.35)),
        ),
        alignment: Alignment.center,
        child: Text(label,
            style: PT.label.copyWith(color: P.accent, fontSize: 15)),
      ),
    );
  }
}

/// Small pill action (approval grant/deny style).
class PillButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final Color? color;
  final bool filled;

  const PillButton({
    super.key,
    required this.label,
    this.onTap,
    this.color,
    this.filled = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? P.accent;
    return _Pressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: filled ? c : Colors.transparent,
          border: Border.all(color: c, width: 1),
        ),
        child: Text(
          label,
          style: PT.label.copyWith(
            fontSize: 13,
            color: filled ? Colors.white : c,
          ),
        ),
      ),
    );
  }
}

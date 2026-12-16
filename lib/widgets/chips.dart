import 'package:flutter/material.dart';

import '../theme.dart';

/// The overline: 11sp uppercase, letterspaced group header.
class Overline extends StatelessWidget {
  final String text;

  const Overline(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Text(text.toUpperCase(), style: PT.overline),
    );
  }
}

/// Selectable pill chip: 1dp outline unselected, tonal fill + check selected.
class PillChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  const PillChip({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: selected ? P.accentSoft : Colors.transparent,
          border: Border.all(
            color: selected ? P.accent : P.borderStrong,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[
              Icon(Icons.check_rounded, size: 14, color: P.accent),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              strutStyle: const StrutStyle(
                  fontSize: 13,
                  height: 1.45,
                  leading: 0.25,
                  forceStrutHeight: true),
              style: PT.label.copyWith(
                fontSize: 13,
                height: 1.45,
                color: selected ? P.ink : P.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Read-only tonal status chip (green/red/neutral).
class StatusChip extends StatelessWidget {
  final String label;
  final Color color;

  const StatusChip({super.key, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: color.withValues(alpha: 0.14),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 1),
      ),
      child: Text(
        label,
        strutStyle: const StrutStyle(
            height: 1.45, leading: 0.25, forceStrutHeight: true),
        style: PT.monoEyebrow.copyWith(color: color, height: 1.45),
      ),
    );
  }
}

/// Pulsing live indicator (mic-dot pulse language).
class LiveDot extends StatefulWidget {
  final Color? color;
  final double size;

  const LiveDot({super.key, this.color, this.size = 8});

  @override
  State<LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<LiveDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? P.live;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withValues(alpha: 0.45 + 0.55 * _c.value),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.5 * _c.value),
              blurRadius: 8 * _c.value,
              spreadRadius: 2 * _c.value,
            ),
          ],
        ),
      ),
    );
  }
}

/// Segmented-control pill: the two-state tab used by screens with a
/// top-level tab switch (Tasks, Configs). Selected = tonal fill + accent
/// outline; unselected = 1dp outline. Animate the state change.
class SegTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const SegTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: selected ? P.accentSoft : Colors.transparent,
          border:
              Border.all(color: selected ? P.accent : P.borderStrong, width: 1),
        ),
        alignment: Alignment.center,
        child: Text(label,
            strutStyle: const StrutStyle(
                fontSize: 13,
                height: 1.45,
                leading: 0.25,
                forceStrutHeight: true),
            style: PT.label.copyWith(
                fontSize: 13,
                height: 1.45,
                color: selected ? P.ink : P.inkSecondary)),
      ),
    );
  }
}

/// Segmented pill control from the designs: grey track, selected
/// segment white and raised with a bold label.
class SegmentedPill<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T>? onChanged;
  const SegmentedPill({
    super.key,
    required this.options,
    required this.value,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: P.tonal,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          for (final (v, label) in options)
            Expanded(
              child: InkWell(
                onTap: onChanged == null ? null : () => onChanged!(v),
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: value == v ? P.surface : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: value == v
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.12),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PT.label.copyWith(
                      color: value == v ? P.ink : P.inkSecondary,
                      fontWeight:
                          value == v ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

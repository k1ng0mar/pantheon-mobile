import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/mobile_surfaces.dart';
import '../theme.dart';
import '../screens/activity_screen.dart';
import 'pantheon_card.dart';

/// The slot that answers "what needs me?" on Home, sitting where the
/// greeting's follow-up would be.
///
/// It means *what is most relevant right now*: while something needs the
/// operator it shows ONE card for the most urgent item plus a count of the
/// rest, and when nothing does it falls back to a suggestion deck in the
/// same frame. One card rather than a swipeable stack, deliberately - a
/// stack hides obligations, and a buried approval is blocked work nobody is
/// looking at. Swipe-to-dismiss is also the wrong verb here: on a suggestion
/// deck it means "not interesting", and it must never be able to mean
/// "denied" or "handled".
class AttentionSlot extends StatelessWidget {
  /// Approvals waiting, counted the way the Waiting screen counts them
  /// (Later approvals excluded).
  final int approvals;

  /// Needs-you runs from `GET /api/activity`, newest first: the server
  /// puts `awaiting_approval` and `failed` here.
  final List<ActivityRun> recent;

  /// Needs-you runs older than a week, shown as one grouped row rather
  /// than posing as fresh work.
  final int stale;

  final VoidCallback onOpenApprovals;
  final VoidCallback onOpenActivity;
  final ValueChanged<String> onOpenRun;
  final ValueChanged<String> onStartSuggestion;

  /// Home pins [SuggestionDeck] above the composer at all times, so the
  /// obligation card takes the quiet middle of the hero instead of
  /// replacing the deck. Other call sites keep the deck as the fallback.
  final bool showSuggestions;

  const AttentionSlot({
    super.key,
    required this.approvals,
    required this.recent,
    required this.stale,
    required this.onOpenApprovals,
    required this.onOpenActivity,
    required this.onOpenRun,
    required this.onStartSuggestion,
    this.showSuggestions = true,
  });

  /// Everything waiting, whether or not the card can show it all.
  int get count => approvals + recent.length;

  @override
  Widget build(BuildContext context) {
    if (approvals > 0 || recent.isNotEmpty || stale > 0) {
      return _obligation(context);
    }
    return showSuggestions
        ? SuggestionDeck(onStart: onStartSuggestion)
        : const SizedBox.shrink();
  }

  Widget _obligation(BuildContext context) {
    final IconData icon;
    final String title;
    final String subtitle;
    final VoidCallback? onTap;
    final bool urgent;

    if (approvals > 0) {
      icon = Icons.how_to_reg_outlined;
      title = approvals == 1
          ? '1 approval waiting'
          : '$approvals approvals waiting';
      subtitle = 'Approve, deny, or open the context.';
      onTap = onOpenApprovals;
      urgent = true;
    } else if (recent.isNotEmpty) {
      final run = recent.first;
      final failed = run.status.toLowerCase().contains('fail');
      icon = failed ? Icons.error_outline : Icons.person_outline;
      title = run.displayTitle;
      subtitle = '${runStatusLabel(run.status)} · ${timeAgo(run.createdMs)}';
      onTap = () => onOpenRun(run.id);
      urgent = failed;
    } else {
      icon = Icons.history_rounded;
      title = stale == 1 ? '1 older failure' : '$stale older failures';
      subtitle = 'Over a week old, grouped in Activity.';
      onTap = onOpenActivity;
      urgent = false;
    }

    // More waiting than the one card can name: say so, so the count is
    // never a guess.
    final more = count - 1;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: P.pagePadding),
      child: PCard(
        borderColor: urgent ? P.accent : null,
        onTap: onTap,
        padding: const EdgeInsets.all(P.cardPadding),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: P.accentSoft,
                borderRadius: BorderRadius.circular(P.tileRadius),
              ),
              child: Icon(icon, size: 22, color: P.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: PT.rowTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: PT.small,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (more > 0)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                // The pill is the way to everything the one card cannot show.
                onTap: onOpenActivity,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: P.accent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    more > 99 ? '99+' : '$more more',
                    style: PT.small.copyWith(
                      color: Colors.white,
                      fontSize: 11.5,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, color: P.inkFaint),
          ],
        ),
      ),
    );
  }
}

/// Prompts in two rows, per the home mockup. The top row drifts
/// right-to-left and the bottom row drifts left-to-right in a constant
/// marquee, so the pills keep moving without ever resetting. Each row
/// repeats its cycle, which makes the loop seamless.
class SuggestionDeck extends StatelessWidget {
  static const _rowOne = [
    ('Research a topic', Icons.search_rounded),
    ('Analyze files', Icons.description_outlined),
    ('Compare options', Icons.balance_rounded),
  ];
  static const _rowTwo = [
    ('Write content', Icons.edit_outlined),
    ('Plan a project', Icons.calendar_today_outlined),
  ];

  final ValueChanged<String> onStart;
  const SuggestionDeck({super.key, required this.onStart});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _MarqueeRow(
          items: _rowOne,
          gap: 11,
          trailingGap: 0,
          centerIndex: 1,
          moveRight: false,
          onStart: onStart,
        ),
        const SizedBox(height: 10),
        _MarqueeRow(
          items: _rowTwo,
          gap: 11,
          trailingGap: 120,
          centerIndex: null,
          moveRight: true,
          onStart: onStart,
        ),
      ],
    );
  }
}

/// One endlessly drifting row of suggestion chips.
///
/// Chips are laid out as repeated copies of the row's cycle and moved
/// with a linear animation controller; because the content is periodic,
/// wrapping from the end of a cycle back to its start is invisible.
class _MarqueeRow extends StatefulWidget {
  final List<(String, IconData)> items;
  final double gap;
  final double trailingGap;
  final int? centerIndex;
  final bool moveRight;
  final ValueChanged<String> onStart;
  static const speed = 27.0; // dp per second

  const _MarqueeRow({
    required this.items,
    required this.gap,
    required this.trailingGap,
    required this.centerIndex,
    required this.moveRight,
    required this.onStart,
  });

  @override
  State<_MarqueeRow> createState() => _MarqueeRowState();
}

class _MarqueeRowState extends State<_MarqueeRow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  List<double> _widths = const [];
  double _rowHeight = 37;
  double _cycle = 0;

  @override
  void initState() {
    super.initState();
    _ctrl =
        AnimationController(vsync: this, duration: const Duration(seconds: 10));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  TextStyle _textStyle(BuildContext context) => PT.body.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        height: 1.2,
        color: P.isDark ? P.ink : const Color(0xFF14101E),
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _measure();
  }

  void _measure() {
    final style = _textStyle(context);
    final scaler = MediaQuery.textScalerOf(context);
    final widths = <double>[];
    var maxText = 0.0;
    for (final item in widget.items) {
      final tp = TextPainter(
        text: TextSpan(text: item.$1, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      maxText = math.max(maxText, tp.height);
      widths.add(32 + 16 + 7 + tp.width);
    }
    final cycle = widths.fold<double>(0, (a, b) => a + b) +
        widget.gap * widget.items.length +
        widget.trailingGap;
    _widths = widths;
    _rowHeight = math.max(37.0, maxText + 20);
    _cycle = cycle;
    if (cycle > 0) {
      final dur = Duration(
          milliseconds:
              math.max(1, (cycle / _MarqueeRow.speed * 1000).round()));
      if (_ctrl.duration != dur) {
        _ctrl.duration = dur;
        if (_ctrl.isAnimating) _ctrl.repeat();
      }
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      if (_ctrl.isAnimating) _ctrl.stop();
    } else if (!_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = _textStyle(context);
    return SizedBox(
      height: _rowHeight,
      width: double.infinity,
      child: ClipRect(
        child: LayoutBuilder(builder: (context, constraints) {
          final viewport = constraints.maxWidth;
          if (_widths.isEmpty || _cycle <= 0) {
            return const SizedBox.shrink();
          }
          return AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) {
              final phase = _ctrl.value;
              double baseLeft;
              if (widget.centerIndex != null) {
                final i = widget.centerIndex!;
                var before = 0.0;
                for (var k = 0; k < i; k++) {
                  before += _widths[k] + widget.gap;
                }
                final itemStart = (viewport - _widths[i]) / 2;
                baseLeft = itemStart - before;
              } else {
                final total = _widths.fold<double>(0, (a, b) => a + b) +
                    widget.gap * (_widths.length - 1);
                final left0 = (viewport - total) / 2;
                // Start one cycle to the left so the next copy enters from
                // the left edge as this row drifts right.
                baseLeft = left0 - _cycle;
              }
              final left = widget.moveRight
                  ? baseLeft + phase * _cycle
                  : baseLeft - phase * _cycle;
              const copies = 4;
              final children = <Widget>[];
              for (var c = 0; c < copies; c++) {
                for (var i = 0; i < widget.items.length; i++) {
                  final item = widget.items[i];
                  final chip = _PromptChip(
                    label: item.$1,
                    icon: item.$2,
                    style: style,
                    onTap: () => widget.onStart(item.$1),
                  );
                  children.add(c == 0 ? chip : ExcludeSemantics(child: chip));
                  children.add(SizedBox(
                    width: i == widget.items.length - 1
                        ? widget.gap + widget.trailingGap
                        : widget.gap,
                  ));
                }
              }
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: left,
                    top: 0,
                    height: _rowHeight,
                    child:
                        Row(mainAxisSize: MainAxisSize.min, children: children),
                  ),
                ],
              );
            },
          );
        }),
      ),
    );
  }
}

class _PromptChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final TextStyle style;
  final VoidCallback onTap;
  const _PromptChip({
    required this.label,
    required this.icon,
    required this.style,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: P.accentGlass,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: Colors.white.withValues(alpha: P.isDark ? 0.06 : 0.8),
              width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: P.isDark ? 0.28 : 0.05),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: P.accentFill),
            const SizedBox(width: 7),
            Text(label, maxLines: 1, softWrap: false, style: style),
          ],
        ),
      ),
    );
  }
}

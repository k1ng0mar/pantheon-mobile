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

  const AttentionSlot({
    super.key,
    required this.approvals,
    required this.recent,
    required this.stale,
    required this.onOpenApprovals,
    required this.onOpenActivity,
    required this.onOpenRun,
    required this.onStartSuggestion,
  });

  /// Everything waiting, whether or not the card can show it all.
  int get count => approvals + recent.length;

  @override
  Widget build(BuildContext context) {
    if (approvals > 0 || recent.isNotEmpty || stale > 0) {
      return _obligation(context);
    }
    return _SuggestionDeck(onStart: onStartSuggestion);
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

/// Prompts in two centred rows, per the home mockup. A row that fits is
/// centred; one that does not (the top three) stays scrollable and starts
/// mid-scroll so both edges bleed, the way the mockup frames it.
class _SuggestionDeck extends StatelessWidget {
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
  const _SuggestionDeck({required this.onStart});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _DeckRow(items: _rowOne, onStart: onStart),
        const SizedBox(height: 10),
        _DeckRow(items: _rowTwo, onStart: onStart),
      ],
    );
  }
}

class _DeckRow extends StatefulWidget {
  final List<(String, IconData)> items;
  final ValueChanged<String> onStart;
  const _DeckRow({required this.items, required this.onStart});

  @override
  State<_DeckRow> createState() => _DeckRowState();
}

class _DeckRowState extends State<_DeckRow> {
  final _ctrl = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_ctrl.hasClients) return;
      final max = _ctrl.position.maxScrollExtent;
      if (max > 0) _ctrl.jumpTo(max / 2);
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < widget.items.length; i++) {
      final p = widget.items[i];
      children.add(_PromptChip(
          label: p.$1, icon: p.$2, onTap: () => widget.onStart(p.$1)));
      if (i < widget.items.length - 1) children.add(const SizedBox(width: 10));
    }
    return LayoutBuilder(builder: (context, constraints) {
      return SingleChildScrollView(
        controller: _ctrl,
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: constraints.maxWidth),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: children,
          ),
        ),
      );
    });
  }
}

class _PromptChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  const _PromptChip(
      {required this.label, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: P.accentSoft,
          borderRadius: BorderRadius.circular(999),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: P.isDark ? 0.28 : 0.05),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: P.accent),
            const SizedBox(width: 6),
            Text(label,
                style: PT.label
                    .copyWith(fontWeight: FontWeight.w600, color: P.ink)),
          ],
        ),
      ),
    );
  }
}

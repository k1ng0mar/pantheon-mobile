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

    return PCard(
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
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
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
    );
  }
}

/// Prompts, two rows drifting in from opposite sides and then holding
/// still. The entrance is the flourish; permanent motion would fight the
/// composer for attention and move tap targets out from under a thumb, so
/// the rows settle and become ordinary horizontal scrollers.
class _SuggestionDeck extends StatelessWidget {
  static const _rowOne = [
    ('Research a topic', Icons.search_rounded),
    ('Analyze files', Icons.description_outlined),
    ('Compare options', Icons.tune_rounded),
  ];
  static const _rowTwo = [
    ('Write content', Icons.edit_outlined),
    ('Plan a project', Icons.event_outlined),
    ('Summarize this repo', Icons.summarize_outlined),
  ];

  final ValueChanged<String> onStart;
  const _SuggestionDeck({required this.onStart});

  Widget _row(List<(String, IconData)> prompts,
      {required bool fromLeft, required bool still}) {
    final begin = still ? 0.0 : (fromLeft ? -1.0 : 1.0);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: begin, end: 0),
      duration: still ? Duration.zero : const Duration(milliseconds: 480),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Transform.translate(
        offset: Offset(t * 48, 0),
        child: Opacity(opacity: 1 - t.abs(), child: child),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Row(
          children: [
            for (final p in prompts) ...[
              _PromptChip(label: p.$1, icon: p.$2, onTap: () => onStart(p.$1)),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Reduced motion drops straight to the settled state.
    final still = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row(_rowOne, fromLeft: true, still: still),
        const SizedBox(height: 8),
        _row(_rowTwo, fromLeft: false, still: still),
      ],
    );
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: P.tonal,
          borderRadius: BorderRadius.circular(P.fieldRadius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: P.accent),
            const SizedBox(width: 6),
            Text(label, style: PT.label.copyWith(fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

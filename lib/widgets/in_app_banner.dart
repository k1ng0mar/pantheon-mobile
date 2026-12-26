import 'dart:async';

import 'package:flutter/material.dart';

import '../services/notification_service.dart';
import '../theme.dart';

/// One in-app notice: banner/overlay only, local only, no push.
class InAppNotice {
  final String title;
  final String body;
  final VoidCallback? onTap;

  /// Approval actions, when the notice is a parked approval:
  /// Approve / Deny decide in place, Open goes to the Waiting inbox.
  final VoidCallback? onApprove;
  final VoidCallback? onDeny;
  final VoidCallback? onOpen;

  InAppNotice({
    required this.title,
    required this.body,
    this.onTap,
    this.onApprove,
    this.onDeny,
    this.onOpen,
  });

  bool get hasActions => onApprove != null || onDeny != null || onOpen != null;
}

/// In-app notification controller. The banner slides down over the
/// current tab and auto-dismisses; tapping it runs [InAppNotice.onTap].
///
/// Delivery respects the stored notification preferences via
/// [NotificationService.shouldNotify]: the master switch, the per-event
/// toggle, quiet hours, and per-session mute all suppress the banner.
class InAppBanner {
  InAppBanner._();

  static final ValueNotifier<InAppNotice?> current = ValueNotifier(null);
  static Timer? _timer;

  /// Show a banner for [event], gated on that event's own notification
  /// preference. [showApproval] is the approval-flavoured wrapper.
  ///
  /// Delivery respects the stored notification preferences via
  /// [NotificationService.shouldNotify]: the master switch, the per-event
  /// toggle, quiet hours, and per-session mute all suppress the banner.
  static void show({
    required String event,
    required String title,
    required String body,
    String? sessionId,
    VoidCallback? onTap,
    VoidCallback? onApprove,
    VoidCallback? onDeny,
    VoidCallback? onOpen,
    Duration duration = const Duration(seconds: 6),
  }) {
    if (!NotificationService.instance.shouldNotify(
      event: event,
      sessionId: sessionId,
    )) {
      return;
    }
    _timer?.cancel();
    current.value = InAppNotice(
      title: title,
      body: body,
      onTap: onTap,
      onApprove: onApprove,
      onDeny: onDeny,
      onOpen: onOpen,
    );
    // An actionable banner needs time to read and decide: never let
    // it vanish in the plain-notice window.
    final effective = (onApprove != null || onDeny != null) &&
            duration < const Duration(seconds: 12)
        ? const Duration(seconds: 12)
        : duration;
    _timer = Timer(effective, () => current.value = null);
  }

  /// Show an approval banner for a newly parked approval.
  static void showApproval({
    required String title,
    required String body,
    String? sessionId,
    VoidCallback? onTap,
    VoidCallback? onApprove,
    VoidCallback? onDeny,
    VoidCallback? onOpen,
    Duration duration = const Duration(seconds: 6),
  }) {
    show(
      event: NotificationService.eventApprovalParked,
      title: title,
      body: body,
      sessionId: sessionId,
      onTap: onTap,
      onApprove: onApprove,
      onDeny: onDeny,
      onOpen: onOpen,
      duration: duration,
    );
  }

  static void dismiss() {
    _timer?.cancel();
    current.value = null;
  }
}

/// Host for the banner: place once, pinned to the top of the app shell.
class InAppBannerHost extends StatelessWidget {
  const InAppBannerHost({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<InAppNotice?>(
      valueListenable: InAppBanner.current,
      builder: (context, notice, _) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        transitionBuilder: (child, anim) => SlideTransition(
          position: Tween(begin: const Offset(0, -1), end: Offset.zero).animate(
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
          ),
          child: child,
        ),
        child: notice == null
            ? const SizedBox.shrink(key: ValueKey('none'))
            : _banner(context, notice),
      ),
    );
  }

  /// One banner action, design 22: Approve is the purple fill,
  /// Open chat and Deny sit on the tonal fill, Deny in red text.
  Widget _action(String label, VoidCallback onTap,
      {bool filled = false, bool destructive = false}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        InAppBanner.dismiss();
        onTap();
      },
      child: Container(
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: filled ? P.accent : P.tonal,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: PT.label.copyWith(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: filled
                ? Colors.white
                : destructive
                    ? P.err
                    : P.ink,
          ),
        ),
      ),
    );
  }

  Widget _banner(BuildContext context, InAppNotice notice) {
    // Design 22: a plain white notification card, PANTHEON eyebrow
    // with the time, bold title, body, then Approve / Open chat /
    // Deny in one row. Swipe up dismisses; there is no close icon.
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Dismissible(
          key: const ValueKey('banner-dismiss'),
          direction: DismissDirection.up,
          onDismissed: (_) => InAppBanner.dismiss(),
          child: Material(
            key: const ValueKey('banner'),
            color: P.surface,
            elevation: 8,
            shadowColor: Colors.black.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(28),
            child: InkWell(
              onTap: notice.onTap == null
                  ? null
                  : () {
                      InAppBanner.dismiss();
                      notice.onTap!();
                    },
              borderRadius: BorderRadius.circular(28),
              child: Container(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: P.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'PANTHEON',
                          style: PT.label.copyWith(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                            color: P.inkMuted,
                          ),
                        ),
                        const Spacer(),
                        Text('now', style: PT.meta.copyWith(color: P.inkMuted)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      notice.title,
                      style: PT.cardTitle.copyWith(fontSize: 19, height: 1.25),
                    ),
                    if (notice.body.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        notice.body,
                        style: PT.body
                            .copyWith(fontSize: 15, color: P.inkSecondary),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (notice.hasActions) ...[
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          if (notice.onApprove != null)
                            Expanded(
                              flex: 3,
                              child: _action('Approve', notice.onApprove!,
                                  filled: true),
                            ),
                          if (notice.onOpen != null) ...[
                            if (notice.onApprove != null)
                              const SizedBox(width: 10),
                            Expanded(
                              flex: 3,
                              child: _action('Open chat', notice.onOpen!),
                            ),
                          ],
                          if (notice.onDeny != null) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 2,
                              child: _action('Deny', notice.onDeny!,
                                  destructive: true),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

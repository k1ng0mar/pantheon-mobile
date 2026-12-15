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
    if (!NotificationService.instance.shouldNotify(
      event: NotificationService.eventApprovalParked,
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
    _timer = Timer(duration, () => current.value = null);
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

  Widget _action(String label, VoidCallback onTap, {bool filled = false}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        InAppBanner.dismiss();
        onTap();
      },
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: filled ? P.accent : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: filled ? P.accent : P.borderStrong),
        ),
        child: Text(label,
            style: PT.label
                .copyWith(fontSize: 13, color: filled ? Colors.white : P.ink)),
      ),
    );
  }

  Widget _banner(BuildContext context, InAppNotice notice) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Material(
          key: const ValueKey('banner'),
          color: P.surface,
          elevation: 8,
          borderRadius: BorderRadius.circular(P.r16),
          child: InkWell(
            onTap: notice.onTap,
            borderRadius: BorderRadius.circular(P.r16),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(P.r16),
                border: Border.all(color: P.warn.withValues(alpha: 0.55)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: P.warn.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(P.r12),
                        ),
                        child: const Icon(Icons.rule_rounded,
                            color: P.warn, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(notice.title,
                                style: PT.rowTitle.copyWith(fontSize: 14)),
                            const SizedBox(height: 2),
                            Text(notice.body,
                                style: PT.meta,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: Icon(Icons.close_rounded,
                            size: 16, color: P.inkSecondary),
                        onPressed: InAppBanner.dismiss,
                      ),
                    ],
                  ),
                  if (notice.hasActions) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        if (notice.onApprove != null)
                          _action('Approve', notice.onApprove!, filled: true),
                        if (notice.onDeny != null) ...[
                          const SizedBox(width: 8),
                          _action('Deny', notice.onDeny!),
                        ],
                        const Spacer(),
                        if (notice.onOpen != null)
                          _action('Open', notice.onOpen!),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

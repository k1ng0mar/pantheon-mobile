import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// Grant/deny action row for a pending approval, design 07 shape:
/// the primary grant is a wide purple button, Edit and Deny sit beside
/// it as tonal buttons (Deny in red), and any wider grant tiers the
/// backend offered follow as tonal buttons on the next row. Pressing
/// shrinks a button 3% over 90ms with a haptic tick on release
/// (storyboard frames 86-87); while [busy] the pressed label reads
/// "Approving..." / "Denying..." and every button is inert, so a
/// decision can never double-fire.
///
/// Renders tier choices only where offered: `tiers` is the approval's
/// parsed `available_tiers` (`once`/`session`/`always`, backend order).
/// When `tiers` is empty (older backend) it falls back to the plain
/// Grant/Deny pair. Never renders a tier the backend did not offer.
///
/// Callbacks: [onDeny] denies; [onGrant] grants with the tier's mode
/// string, or `null` for the plain fallback grant (dashboard defaults
/// to a once grant). [onEdit], when supplied, edits the request args.
class ApprovalActions extends StatefulWidget {
  const ApprovalActions({
    super.key,
    required this.tiers,
    required this.onDeny,
    required this.onGrant,
    this.onEdit,
    this.denyFilled = true,
    this.grantEnabled = true,
    this.busy = false,
  });

  final List<String> tiers;
  final VoidCallback onDeny;
  final ValueChanged<String?> onGrant;
  final VoidCallback? onEdit;
  final bool denyFilled;

  /// False while the full approval detail is still collapsed: grant
  /// buttons render dimmed and inert, deny stays live. The decision to
  /// allow must be made on the full request, never the preview.
  final bool grantEnabled;

  /// True while a decision is in flight to the server.
  final bool busy;

  static String tierLabel(String tier) => switch (tier) {
        'once' => 'Allow once',
        'session' => 'Allow for this session',
        'always' => 'Always allow',
        _ => tier,
      };

  static String tierHint(String tier) => switch (tier) {
        'once' => 'Approve just this request.',
        'session' =>
          'The same call stops asking until Pantheon exits. Not saved.',
        'always' => 'The same call stops asking in this workspace for 90 days.',
        _ => '',
      };

  @override
  State<ApprovalActions> createState() => _ApprovalActionsState();
}

class _ApprovalActionsState extends State<ApprovalActions> {
  /// Which button fired ('grant' / 'deny'), for the busy label.
  String? _fired;

  void _grant(String? tier) {
    setState(() => _fired = 'grant');
    widget.onGrant(tier);
  }

  void _deny() {
    setState(() => _fired = 'deny');
    widget.onDeny();
  }

  @override
  Widget build(BuildContext context) {
    final busy = widget.busy;
    // Primary grant: the one-shot tier when offered, else the first
    // offered tier, else the plain fallback Grant.
    final primaryTier =
        widget.tiers.contains('once') ? 'once' : widget.tiers.firstOrNull;
    final primaryLabel = busy && _fired == 'grant'
        ? 'Approving...'
        : primaryTier == null
            ? 'Grant'
            : ApprovalActions.tierLabel(primaryTier);
    final wider = [
      for (final t in widget.tiers)
        if (t != primaryTier) t,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              flex: 2,
              child: Opacity(
                opacity: widget.grantEnabled ? 1 : 0.4,
                child: _ApprovalButton(
                  label: primaryLabel,
                  filled: true,
                  onTap: busy || !widget.grantEnabled
                      ? null
                      : () => _grant(primaryTier),
                ),
              ),
            ),
            if (widget.onEdit != null) ...[
              const SizedBox(width: 10),
              Expanded(
                child: _ApprovalButton(
                  label: 'Edit',
                  onTap: busy ? null : widget.onEdit,
                ),
              ),
            ],
            const SizedBox(width: 10),
            Expanded(
              child: _ApprovalButton(
                label: busy && _fired == 'deny' ? 'Denying...' : 'Deny',
                color: P.err,
                onTap: busy ? null : _deny,
              ),
            ),
          ],
        ),
        if (wider.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final tier in wider)
                Opacity(
                  opacity: widget.grantEnabled ? 1 : 0.4,
                  child: _ApprovalButton(
                    label: ApprovalActions.tierLabel(tier),
                    compact: true,
                    onTap: busy || !widget.grantEnabled
                        ? null
                        : () => _grant(tier),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// One approval button: 48dp, 14dp radius, purple fill for the primary
/// grant and tonal grey for the rest. Pressed it shrinks to 97% over
/// 90ms (storyboard frame 87), with a haptic tick on release.
class _ApprovalButton extends StatefulWidget {
  const _ApprovalButton({
    required this.label,
    required this.onTap,
    this.filled = false,
    this.compact = false,
    this.color,
  });

  final String label;
  final VoidCallback? onTap;
  final bool filled;
  final bool compact;
  final Color? color;

  @override
  State<_ApprovalButton> createState() => _ApprovalButtonState();
}

class _ApprovalButtonState extends State<_ApprovalButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final fg = widget.filled ? Colors.white : (widget.color ?? P.ink);
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapUp: enabled
            ? (_) {
                setState(() => _down = false);
                HapticFeedback.lightImpact();
              }
            : null,
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 0.97 : 1.0,
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: _down ? 0.88 : 1.0,
            duration: const Duration(milliseconds: 90),
            child: Container(
              height: 48,
              padding:
                  EdgeInsets.symmetric(horizontal: widget.compact ? 18 : 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: widget.filled ? P.accent : P.tonal,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PT.label.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

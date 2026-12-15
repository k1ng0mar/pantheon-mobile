import 'package:flutter/material.dart';

import '../theme.dart';

/// Transcript windowing: only the newest [window] items render, so a
/// long session does not build (or lay out) its whole history on open.
/// The user widens the window with the "Load older messages" pill.
const transcriptWindowStep = 60;

/// First rendered transcript index for [total] items and a [window]
/// of newest items. Never negative; a window covering everything
/// starts at 0.
int transcriptWindowStart(int total, int window) =>
    total <= window ? 0 : total - window;

/// Centred pill at the top of a windowed transcript.
class LoadOlderPill extends StatelessWidget {
  const LoadOlderPill({super.key, required this.hidden, required this.onTap});

  /// How many older items are currently not rendered.
  final int hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Center(
        child: Semantics(
          button: true,
          label: 'Load older messages, $hidden hidden',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                border: Border.all(color: P.border),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.history_rounded, size: 15, color: P.inkSecondary),
                  const SizedBox(width: 8),
                  Text(
                    'Load older messages ($hidden)',
                    style: PT.small.copyWith(color: P.inkSecondary),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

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
      child: Column(
        children: [
          Center(
            child: Semantics(
              button: true,
              label: 'Load older messages, $hidden hidden',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                  decoration: BoxDecoration(
                    color: P.tonal,
                    border: Border.all(color: P.border),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Load older messages, $hidden above',
                    style: PT.label.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Only the recent window is rendered, so long chats stay fast.',
            style: PT.meta,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

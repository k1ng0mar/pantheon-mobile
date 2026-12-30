import 'package:flutter/material.dart';

import '../theme.dart';

/// Artifacts tab: design rounds and documents the agent makes.
///
/// There is no server endpoint that lists artifacts yet. Design-round
/// artifacts exist inside chat transcripts (drafthouse gate blocks,
/// opened in the design viewer from the message), but nothing the app
/// can enumerate. Until a list endpoint lands this tab says so plainly
/// instead of inventing rows.
class ArtifactsScreen extends StatelessWidget {
  const ArtifactsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(gradient: P.wash),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Artifacts',
                    style: PT.sectionTitle.copyWith(fontSize: 26)),
                const SizedBox(height: 5),
                Text('Designs and documents your agent makes.',
                    style: PT.small.copyWith(
                        color: P.isDark ? P.inkMuted : const Color(0xFF8B8499),
                        fontSize: 13.5)),
                const SizedBox(height: 24),
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
                  decoration: BoxDecoration(
                    color: P.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                        color: P.isDark ? P.border : const Color(0xFFECE5F8)),
                    boxShadow: P.isDark
                        ? null
                        : [
                            BoxShadow(
                              color: const Color(0xFF4B00CD)
                                  .withValues(alpha: 0.05),
                              blurRadius: 30,
                              offset: const Offset(0, 12),
                            ),
                          ],
                  ),
                  child: Column(
                    children: [
                      Container(
                        width: 64,
                        height: 64,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: P.isDark
                              ? const Color(0xFF2A1B4D)
                              : const Color(0xFFF1EBFC),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Icon(Icons.layers_outlined,
                            size: 30, color: P.accent),
                      ),
                      const SizedBox(height: 16),
                      Text('No artifacts yet',
                          style: PT.rowTitle.copyWith(
                              fontSize: 16, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Text(
                        'Design rounds and documents your agent makes '
                        'will land here. For now they open from the chat '
                        'where they were made.',
                        textAlign: TextAlign.center,
                        style: PT.small.copyWith(
                            color:
                                P.isDark ? P.inkMuted : const Color(0xFF8B8499),
                            height: 1.55),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

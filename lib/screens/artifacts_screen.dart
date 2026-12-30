import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/chips.dart';
import '../widgets/states.dart';

/// Artifacts tab: the design studios the agent recorded, read from
/// `design.db` through the dashboard's `GET /api/design`. Each studio
/// lists its artboards with the gate's last word on each.
class ArtifactsScreen extends StatefulWidget {
  final PantheonApi api;

  const ArtifactsScreen({super.key, required this.api});

  @override
  State<ArtifactsScreen> createState() => _ArtifactsScreenState();
}

class _ArtifactsScreenState extends State<ArtifactsScreen> {
  Future<List<DesignStudio>>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.designStudios();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(gradient: P.wash),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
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
                const SizedBox(height: 20),
                Expanded(
                  child: FutureBuilder<List<DesignStudio>>(
                    future: _future,
                    builder: (context, snap) {
                      if (snap.connectionState == ConnectionState.waiting) {
                        return const LoadingState(stage: 'Reading artifacts');
                      }
                      if (snap.hasError) {
                        return EmptyState(
                          icon: Icons.cloud_off_outlined,
                          isError: true,
                          title: 'Couldn\'t load artifacts',
                          body: 'The server did not answer the design '
                              'history. Check the connection and retry.',
                          ctaLabel: 'Retry',
                          onCta: _load,
                        );
                      }
                      final studios = snap.data ?? const <DesignStudio>[];
                      if (studios.isEmpty) return _empty();
                      return RefreshIndicator(
                        onRefresh: () async => _load(),
                        color: P.accent,
                        backgroundColor: P.surface,
                        child: ListView(
                          padding: const EdgeInsets.only(bottom: 120),
                          children: [
                            for (final studio in studios) _studioCard(studio),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
          decoration: BoxDecoration(
            color: P.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
                color: P.isDark ? P.border : const Color(0xFFECE5F8)),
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
                child: Icon(Icons.layers_outlined, size: 30, color: P.accent),
              ),
              const SizedBox(height: 16),
              Text('No artifacts yet',
                  style: PT.rowTitle
                      .copyWith(fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text(
                'Design rounds and documents your agent makes '
                'will land here. They open from the chat where they were '
                'made until one is saved.',
                textAlign: TextAlign.center,
                style: PT.small.copyWith(
                    color: P.isDark ? P.inkMuted : const Color(0xFF8B8499),
                    height: 1.55),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _studioCard(DesignStudio studio) {
    final boards = studio.artboards;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(24),
        border:
            Border.all(color: P.isDark ? P.border : const Color(0xFFECE5F8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  studio.name.isEmpty ? 'Untitled studio' : studio.name,
                  style: PT.rowTitle
                      .copyWith(fontSize: 16, fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (studio.artifactType.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(studio.artifactType,
                      style: PT.monoEyebrow.copyWith(color: P.accent)),
                ),
            ],
          ),
          if (studio.brief.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(studio.brief.trim(),
                style: PT.small.copyWith(color: P.inkMuted),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
          ],
          const SizedBox(height: 8),
          if (boards.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('No artboards yet.',
                  style: PT.small.copyWith(color: P.inkFaint)),
            )
          else
            for (final board in boards)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        board.name,
                        style: PT.body.copyWith(fontSize: 14),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text('v${board.latest}',
                        style: PT.faint.copyWith(fontSize: 12)),
                    const SizedBox(width: 8),
                    StatusChip(
                      label: board.stateLabel.toUpperCase(),
                      color: _stateColor(board.state),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  static Color _stateColor(String state) => switch (state) {
        'pass' => P.ok,
        'failing' => P.err,
        'stale' => P.warn,
        _ => P.inkMuted,
      };
}

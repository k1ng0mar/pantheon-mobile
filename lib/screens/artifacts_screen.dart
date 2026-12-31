import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/chips.dart';
import '../widgets/states.dart';

/// Artifacts tab: everything the agent made that is worth keeping, not
/// just designs. Two sources today:
///
/// - **Design** — studios from `design.db` (`GET /api/design`), each with
///   its artboards and the gate's last word.
/// - **Files** — stored uploads (`GET /api/uploads`): documents, decks,
///   images, archives that went through the attachment store.
///
/// Both are real server lists; an install with neither shows one honest
/// empty state rather than inventing rows.
class ArtifactsScreen extends StatefulWidget {
  final PantheonApi api;

  const ArtifactsScreen({super.key, required this.api});

  @override
  State<ArtifactsScreen> createState() => _ArtifactsScreenState();
}

/// One load of both lists, so the tab renders them together.
class _ArtifactsData {
  final List<DesignStudio> studios;
  final List<UploadRecord> files;
  const _ArtifactsData(this.studios, this.files);

  bool get isEmpty => studios.isEmpty && files.isEmpty;
}

class _ArtifactsScreenState extends State<ArtifactsScreen> {
  Future<_ArtifactsData>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = () async {
        // Each list fails soft: the design history and the uploads store
        // are independent, so one missing route should not blank the tab.
        List<DesignStudio> studios = const [];
        List<UploadRecord> files = const [];
        try {
          studios = await widget.api.designStudios();
        } catch (_) {}
        try {
          files = await widget.api.uploadList();
        } catch (_) {}
        return _ArtifactsData(studios, files);
      }();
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
                Text('Designs, documents and files your agent makes.',
                    style: PT.small.copyWith(
                        color: P.isDark ? P.inkMuted : const Color(0xFF8B8499),
                        fontSize: 13.5)),
                const SizedBox(height: 20),
                Expanded(
                  child: FutureBuilder<_ArtifactsData>(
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
                          body: 'The server did not answer. Check the '
                              'connection and retry.',
                          ctaLabel: 'Retry',
                          onCta: _load,
                        );
                      }
                      final data = snap.data ?? const _ArtifactsData([], []);
                      if (data.isEmpty) return _empty();
                      return RefreshIndicator(
                        onRefresh: () async => _load(),
                        color: P.accent,
                        backgroundColor: P.surface,
                        child: ListView(
                          padding: const EdgeInsets.only(bottom: 120),
                          children: [
                            if (data.studios.isNotEmpty) ...[
                              const _SectionLabel('DESIGN'),
                              for (final studio in data.studios)
                                _studioCard(studio),
                            ],
                            if (data.files.isNotEmpty) ...[
                              const _SectionLabel('FILES'),
                              for (final file in data.files) _fileCard(file),
                            ],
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
                'Designs and documents your agent makes will land here, '
                'along with files sent through chat.',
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

  Widget _fileCard(UploadRecord file) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(20),
        border:
            Border.all(color: P.isDark ? P.border : const Color(0xFFECE5F8)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color:
                  P.isDark ? const Color(0xFF2A1B4D) : const Color(0xFFF1EBFC),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(_fileIcon(file.mime), size: 20, color: P.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(file.name,
                    style: PT.body.copyWith(fontSize: 14),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(file.sizeLabel, style: PT.faint.copyWith(fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static IconData _fileIcon(String mime) {
    if (mime.startsWith('image/')) return Icons.image_outlined;
    if (mime.startsWith('video/')) return Icons.movie_outlined;
    if (mime.startsWith('audio/')) return Icons.audiotrack_outlined;
    if (mime.contains('pdf')) return Icons.picture_as_pdf_outlined;
    if (mime.contains('zip') || mime.contains('compressed')) {
      return Icons.folder_zip_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }
}

/// Section heading over each artifact group.
class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 4),
      child: Text(text, style: PT.monoEyebrow.copyWith(color: P.inkSecondary)),
    );
  }
}

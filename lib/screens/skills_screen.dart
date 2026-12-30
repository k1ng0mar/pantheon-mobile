import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/skill_import_sheet.dart';
import '../widgets/states.dart';

/// Skills: list, toggle, import (marketplace / repo / URL), delete.
class SkillsScreen extends StatefulWidget {
  final PantheonApi api;
  final bool embedded;

  const SkillsScreen({super.key, required this.api, this.embedded = false});

  @override
  State<SkillsScreen> createState() => _SkillsScreenState();
}

class _SkillsScreenState extends State<SkillsScreen> {
  Future<List<Skill>>? _future;
  final Set<String> _busy = {};
  String _query = '';

  /// 0 = Pantheon scope, 1 = yours (external scope).
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.skills();
    });
  }

  Future<void> _toggle(Skill s) async {
    setState(() => _busy.add(s.name));
    try {
      final enabled = await widget.api.toggleSkill(s.name);
      if (!mounted) return;
      toast(
          context, enabled ? '“${s.name}” enabled.' : '“${s.name}” disabled.');
      _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(s.name));
    }
  }

  Future<void> _import() async {
    final req = await showSkillImportSheet(context);
    if (req == null || !mounted) return;
    final ok = await confirmAction(
      context,
      title: 'Import this skill?',
      body: req.confirmBody,
      confirmLabel: 'Import',
    );
    if (!ok || !mounted) return;
    try {
      if (req.isFile) {
        final rec = await widget.api.uploadAttachment(
          name: req.value,
          mime: req.value.toLowerCase().endsWith('.zip')
              ? 'application/zip'
              : 'text/markdown',
          bytes: req.fileBytes!,
        );
        await widget.api.importSkillUpload(rec.id);
      } else if (req.isRepo) {
        await widget.api.importSkillRepo(req.value, subpath: req.subpath);
      } else {
        await widget.api.importSkill(req.url);
      }
      if (!mounted) return;
      toast(context, 'Skill imported.');
      _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _delete(Skill s) async {
    final ok = await confirmAction(
      context,
      title: 'Delete skill?',
      body: '"${s.name}" will be removed permanently.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await widget.api.deleteSkill(s.name);
      if (!mounted) return;
      toast(context, 'Skill deleted.');
      _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(gradient: P.wash),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: widget.embedded
            ? null
            : AppBar(
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                elevation: 0,
                scrolledUnderElevation: 0,
                title: const Text('Skills'),
                actions: [
                  IconButton(
                    icon: Icon(Icons.refresh_rounded,
                        color: P.inkSecondary, weight: 1.6),
                    onPressed: _load,
                  ),
                ],
              ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _import,
          backgroundColor: P.accentFill,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.download_rounded, weight: 2),
          label: const Text('Import',
              style: TextStyle(fontWeight: FontWeight.w600)),
        ),
        body: FutureBuilder<List<Skill>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return _skeleton();
            }
            if (snap.hasError) {
              return EmptyState(
                icon: Icons.cloud_off_outlined,
                title: 'Couldn\'t load skills',
                body: snap.error.toString(),
                ctaLabel: 'Retry',
                onCta: _load,
              );
            }
            final skills = snap.data!;
            if (skills.isEmpty) {
              return const EmptyState(
                icon: Icons.extension_outlined,
                title: 'No skills installed',
                body: 'Import one with the button below.',
              );
            }
            final pantheon =
                skills.where((s) => s.scope == 'pantheon').toList();
            final yours = skills.where((s) => s.scope != 'pantheon').toList();
            final tabSkills = _tab == 0 ? pantheon : yours;
            final q = _query.trim().toLowerCase();
            final shown = tabSkills
                .where((s) =>
                    q.isEmpty ||
                    s.name.toLowerCase().contains(q) ||
                    (s.description ?? '').toLowerCase().contains(q))
                .toList();
            final onCount = tabSkills.where((s) => s.enabled).length;
            return RefreshIndicator(
              onRefresh: () async => _load(),
              color: P.accent,
              backgroundColor: P.surface,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                    P.pagePadding, 4, P.pagePadding, 140),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TextField(
                      onChanged: (v) => setState(() => _query = v),
                      decoration: InputDecoration(
                        hintText: 'Search skills',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        filled: true,
                        fillColor: P.isDark
                            ? P.tonal
                            : P.accentSoft.withValues(alpha: 0.55),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide(color: P.accent, width: 2),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 18, bottom: 12),
                    child: Row(
                      children: [
                        _tabLabel('Pantheon', 0),
                        const SizedBox(width: 22),
                        _tabLabel('Yours', 1),
                        const Spacer(),
                        Text('$onCount on',
                            style: PT.small.copyWith(color: P.inkMuted)),
                      ],
                    ),
                  ),
                  if (shown.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 40),
                      child: Text(
                        q.isEmpty
                            ? (_tab == 0
                                ? 'No Pantheon skills.'
                                : 'No skills of yours yet. Import one below.')
                            : 'No skills match "$_query".',
                        textAlign: TextAlign.center,
                        style: PT.small,
                      ),
                    )
                  else
                    PCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 2),
                      child: Column(
                        children: [
                          for (var i = 0; i < shown.length; i++) ...[
                            if (i > 0)
                              Divider(
                                  height: 1,
                                  thickness: 1,
                                  color: P.accentSoft.withValues(alpha: 0.7)),
                            StaggerItem(index: i, child: _row(shown[i])),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _tabLabel(String label, int index) {
    final active = _tab == index;
    return GestureDetector(
      onTap: () => setState(() => _tab = index),
      child: Text(
        label,
        style: PT.label.copyWith(
          fontSize: 15,
          color: active ? P.accent : P.inkMuted,
        ),
      ),
    );
  }

  /// One skill row: mono name and description left, the toggle right.
  /// The toggle is the state and the action in one control; yours
  /// also carry a delete trash under it. Bundled Pantheon skills
  /// cannot be deleted, so their rows stay toggle-only.
  Widget _row(Skill s) {
    final busy = _busy.contains(s.name);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 15),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.name,
                    style: PT.mono.copyWith(
                        color: P.ink,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600)),
                if (s.description != null && s.description!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(s.description!,
                      style: PT.small.copyWith(color: P.inkMuted, height: 1.5),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (busy)
                const SizedBox(
                  width: 52,
                  height: 31,
                  child: Center(
                    child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: P.accentFill)),
                  ),
                )
              else
                Switch(
                  value: s.enabled,
                  activeTrackColor: P.accentFill,
                  onChanged: (_) => _toggle(s),
                ),
              if (_tab == 1) ...[
                const SizedBox(height: 10),
                GestureDetector(
                  onTap: () => _delete(s),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: P.err.withValues(alpha: 0.09),
                    ),
                    child: Icon(Icons.delete_outline_rounded,
                        size: 17, color: P.err),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _skeleton() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(P.pagePadding, 12, P.pagePadding, 24),
      itemCount: 5,
      itemBuilder: (_, __) => const Padding(
        padding: EdgeInsets.only(bottom: 10),
        child:
            Shimmer(width: double.infinity, height: 92, radius: P.cardRadius),
      ),
    );
  }
}

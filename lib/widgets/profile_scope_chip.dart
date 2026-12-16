import 'package:flutter/material.dart';

import '../services/pantheon_api.dart';
import '../services/profile_scope.dart';
import '../theme.dart';
import 'buttons.dart';
import 'chips.dart';
import 'states.dart';

/// Current-scope indicator and switcher. Shows "All agents" or the
/// profile name; tap opens the picker, All is always one tap back.
class ProfileScopeChip extends StatelessWidget {
  final PantheonApi api;
  const ProfileScopeChip({super.key, required this.api});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: ProfileScope.instance.scope,
      builder: (context, scope, _) {
        final active = scope != null;
        return GestureDetector(
          onTap: () => _open(context),
          child: Container(
            margin: const EdgeInsets.only(right: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: active ? P.accentSoft : P.tonal,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: active ? P.accent : P.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.person_outline_rounded,
                    size: 15,
                    color: active ? P.accent : P.inkSecondary,
                    weight: 1.6),
                const SizedBox(width: 5),
                Text(ProfileScope.instance.label,
                    style: PT.label.copyWith(
                        fontSize: 12.5,
                        height: 1.25,
                        color: active ? P.accent : P.inkSecondary)),
                const SizedBox(width: 2),
                Icon(Icons.expand_more_rounded, size: 14, color: P.inkMuted),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _open(BuildContext context) async {
    List<String> profiles = [];
    try {
      final doc = await api.getConfig();
      profiles = doc.agents.keys.toList()..sort();
    } catch (_) {}
    if (!context.mounted) return;
    await showPSheet<void>(
      context,
      ValueListenableBuilder<String?>(
        valueListenable: ProfileScope.instance.scope,
        builder: (ctx, scope, _) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHandle(),
                const SizedBox(height: 12),
                Text('Viewing', style: PT.sectionTitle),
                const SizedBox(height: 4),
                Text(
                  'All agents together, or one profile at a time. '
                  'Applies to Home, Sessions, Tasks and approvals.',
                  style: PT.meta,
                ),
                const SizedBox(height: 16),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  PillChip(
                    label: 'All agents',
                    selected: scope == null,
                    onTap: () => ProfileScope.instance.set(null),
                  ),
                  PillChip(
                    label: 'Default',
                    selected: scope == '__default__',
                    onTap: () => ProfileScope.instance.set('__default__'),
                  ),
                  for (final name in profiles)
                    PillChip(
                      label: name,
                      selected: scope == name,
                      onTap: () => ProfileScope.instance.set(name),
                    ),
                ]),
                const SizedBox(height: 20),
                GradientButton(label: 'Done', onTap: () => Navigator.pop(ctx)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

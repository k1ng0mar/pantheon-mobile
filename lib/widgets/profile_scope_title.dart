import 'package:flutter/material.dart';

import '../services/pantheon_api.dart';
import '../services/profile_scope.dart';
import '../theme.dart';
import 'buttons.dart';
import 'chips.dart';
import 'states.dart';

/// Home title as the scope switcher. "Pantheon" means everything,
/// all agents together. Picking a profile replaces the title with
/// that profile's name and scopes Home, Sessions, Tasks and
/// approvals to it. Picking Pantheon restores the joint view.
class ProfileScopeTitle extends StatelessWidget {
  final PantheonApi api;
  const ProfileScopeTitle({super.key, required this.api});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: ProfileScope.instance.scope,
      builder: (context, scope, _) {
        final title = scope == null ? 'Pantheon' : ProfileScope.instance.label;
        return Semantics(
          button: true,
          label: '$title, switch agent profile',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _open(context),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child:
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 2),
                Icon(Icons.expand_more_rounded, size: 22, color: P.inkMuted),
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
                  'Pantheon is everything, all agents together. '
                  'Pick a profile to see only theirs.',
                  style: PT.meta,
                ),
                const SizedBox(height: 16),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  PillChip(
                    label: 'Pantheon',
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

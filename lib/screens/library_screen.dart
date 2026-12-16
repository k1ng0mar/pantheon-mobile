import 'package:flutter/material.dart';

import '../services/pantheon_api.dart';
import '../theme.dart';
import 'experts_screen.dart';
import 'memory_screen.dart';
import 'plugins_screen.dart';
import 'skills_screen.dart';

/// Library: memory, skills, plugins, and experts behind one entry,
/// as the design has it. Each tab is the existing screen, unchanged,
/// so nothing here can drift from the standalone routes.
class LibraryScreen extends StatelessWidget {
  final PantheonApi api;

  /// Which tab opens first: 0 memory, 1 skills, 2 plugins, 3 experts.
  final int initialTab;

  const LibraryScreen({super.key, required this.api, this.initialTab = 0});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      initialIndex: initialTab.clamp(0, 3),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Library'),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const [
              Tab(text: 'Memory'),
              Tab(text: 'Skills'),
              Tab(text: 'Plugins'),
              Tab(text: 'Experts'),
            ],
            labelColor: P.ink,
            unselectedLabelColor: P.inkMuted,
            labelStyle: PT.label,
            indicatorColor: P.accent,
            indicatorWeight: 2.5,
            dividerColor: P.divider,
          ),
        ),
        body: TabBarView(
          children: [
            MemoryScreen(api: api, embedded: true),
            SkillsScreen(api: api, embedded: true),
            PluginsScreen(api: api, embedded: true),
            ExpertsScreen(api: api, embedded: true),
          ],
        ),
      ),
    );
  }
}

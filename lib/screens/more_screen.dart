import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/pantheon_icons.dart';
import 'appearance_screen.dart';
import 'approvals_screen.dart';
import 'channels_screen.dart';
import 'command_palette_screen.dart';
import 'memory_screen.dart';
import 'mobile_surfaces_screen.dart';
import 'models_screen.dart';
import 'profiles_screen.dart';
import 'schedule_screen.dart';
import 'skills_screen.dart';
import 'stats_screen.dart';
import 'mcp_screen.dart';
import 'voice_screen.dart';

/// The More tab from the mockup: a two-column, long-press-reorderable
/// grid of destinations over the shared page wash, with a floating
/// search bar above the bottom nav. Approvals live here as the
/// "Waiting" tile, not in the tab bar.
class MoreScreen extends StatefulWidget {
  final PantheonApi api;
  final ValueNotifier<int> pendingApprovals;
  final VoidCallback? onOpenSidebar;
  final VoidCallback? onOpenSettings;

  const MoreScreen({
    super.key,
    required this.api,
    required this.pendingApprovals,
    this.onOpenSidebar,
    this.onOpenSettings,
  });

  @override
  State<MoreScreen> createState() => _MoreScreenState();
}

class _MoreMeta {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;

  const _MoreMeta(this.id, this.title, this.subtitle, this.icon, this.color);
}

const _orange = Color(0xFFE0821F);
const _pink = Color(0xFFE8487D);
const _green = Color(0xFF1E9B4B);
const _blue = Color(0xFF2E7CF6);
const _indigo = Color(0xFF4F63E8);
const _cyan = Color(0xFF23B4E0);
const _teal = Color(0xFF0FA3C2);

const _tiles = <_MoreMeta>[
  _MoreMeta(
      'models', 'Models', 'Providers and keys', Icons.memory_rounded, _orange),
  _MoreMeta('memory', 'Memory', 'What your agent remembers',
      Icons.menu_book_outlined, P.accentFill),
  _MoreMeta('profiles', 'Profiles', 'Identities and roles',
      Icons.badge_outlined, _pink),
  _MoreMeta('skills', 'Skills', 'Installed skill packs',
      Icons.auto_awesome_outlined, P.accentFill),
  _MoreMeta('tools', 'Tools and MCP', 'Servers and tools',
      Icons.handyman_outlined, _green),
  _MoreMeta(
      'channels', 'Channels', 'Telegram, Discord', Icons.send_rounded, _blue),
  _MoreMeta('scheduled', 'Scheduled', 'Jobs and reminders',
      Icons.event_available_rounded, _indigo),
  _MoreMeta('devices', 'Devices', 'This phone, dashboard',
      Icons.smartphone_rounded, _cyan),
  _MoreMeta(
      'usage', 'Usage', 'Tokens and cost', Icons.bar_chart_rounded, _teal),
  _MoreMeta('appearance', 'Appearance', 'Theme and layout',
      Icons.dark_mode_outlined, P.accentFill),
  _MoreMeta('waiting', 'Waiting', 'Approvals and questions',
      Icons.call_split_rounded, P.accentFill),
];

const _orderKey = 'app.more_tile_order';

class _MoreScreenState extends State<MoreScreen> {
  List<_MoreMeta> _order = List.of(_tiles);

  /// The Waiting tile's subtitle turns into a live count when
  /// approvals are parked, so the tab-page badge is the only other
  /// place a number has to live.
  String _tileSubtitle(_MoreMeta tile) {
    if (tile.id == 'waiting') {
      final n = widget.pendingApprovals.value;
      return n > 0 ? '$n waiting on you' : tile.subtitle;
    }
    return tile.subtitle;
  }

  @override
  void initState() {
    super.initState();
    _loadOrder();
  }

  Future<void> _loadOrder() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_orderKey);
      if (raw == null || raw.isEmpty) return;
      final ids = raw.split(',');
      final byId = {for (final t in _tiles) t.id: t};
      final restored = <_MoreMeta>[];
      for (final id in ids) {
        final t = byId.remove(id);
        if (t != null) restored.add(t);
      }
      // Anything new in this build lands at the end.
      restored.addAll(byId.values);
      if (!mounted || restored.isEmpty) return;
      setState(() => _order = restored);
    } catch (_) {}
  }

  Future<void> _saveOrder() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_orderKey, _order.map((t) => t.id).join(','));
    } catch (_) {}
  }

  void _moveTile(String draggedId, String targetId) {
    if (draggedId == targetId) return;
    final from = _order.indexWhere((t) => t.id == draggedId);
    final to = _order.indexWhere((t) => t.id == targetId);
    if (from < 0 || to < 0) return;
    setState(() {
      final t = _order.removeAt(from);
      _order.insert(to, t);
    });
    _saveOrder();
  }

  void _open(String id) {
    final Widget screen;
    switch (id) {
      case 'models':
        screen = ModelsScreen(api: widget.api);
        break;
      case 'memory':
        screen = MemoryScreen(api: widget.api);
        break;
      case 'profiles':
        screen = ProfilesScreen(api: widget.api);
        break;
      case 'skills':
        screen = SkillsScreen(api: widget.api);
        break;
      case 'tools':
        screen = McpScreen(api: widget.api);
        break;
      case 'channels':
        screen = ChannelsScreen(api: widget.api);
        break;
      case 'scheduled':
        screen = ScheduleScreen(api: widget.api);
        break;
      case 'devices':
        screen = DevicesScreen(api: widget.api);
        break;
      case 'usage':
        screen = StatsScreen(api: widget.api);
        break;
      case 'appearance':
        screen = const AppearanceScreen();
        break;
      case 'waiting':
        screen = ApprovalsScreen(
          api: widget.api,
          pendingApprovals: widget.pendingApprovals,
        );
        break;
      default:
        return;
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  void _openSearch() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CommandPaletteScreen(
        api: widget.api,
        pendingApprovals: widget.pendingApprovals,
        settings: [
          for (final t in _tiles)
            PaletteSetting(
              title: t.title,
              subtitle: t.subtitle,
              icon: t.icon,
              onTap: () => _open(t.id),
            ),
        ],
      ),
    ));
  }

  void _openVoice() => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => VoiceScreen(api: widget.api)));

  /// Shared page wash: white over lilac in light, near-black over deep
  /// purple in dark. The other tab pages sit on the same wash so the
  /// home-to-tab transition stays continuous.
  LinearGradient get _wash => P.wash;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    // The search bar is pinned under the app bar; the grid scrolls clear
    // of the floating bar and the bottom nav.
    final bottomClearance = 80.0 + bottomInset + 16.0;
    return Container(
      decoration: BoxDecoration(gradient: _wash),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          toolbarHeight: 64,
          leadingWidth: 63,
          leading: IconButton(
            icon:
                HamburgerIcon(color: P.isDark ? P.ink : const Color(0xFF14101E)),
            tooltip: 'Sessions',
            onPressed: widget.onOpenSidebar,
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: IconButton(
                icon: Icon(
                    Icons.settings_outlined,
                    size: 24,
                    color: P.isDark ? P.ink : const Color(0xFF14101E)),
                tooltip: 'Server settings',
                onPressed: widget.onOpenSettings,
              ),
            ),
          ],
        ),
        body: ValueListenableBuilder<int>(
          valueListenable: widget.pendingApprovals,
          builder: (context, __, ___) => Column(
            children: [
              Padding(
                padding:
                    EdgeInsets.fromLTRB(P.pagePadding, 4, P.pagePadding, 14),
                child: _searchBar(),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                      P.pagePadding, 0, P.pagePadding, bottomClearance),
                  children: [
                    _grid(context),
                    const SizedBox(height: 22),
                    Text(
                      'Tap and hold to move',
                      textAlign: TextAlign.center,
                      style: PT.small.copyWith(
                        fontSize: 14,
                        color: P.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _grid(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final tileWidth = (width - P.pagePadding * 2 - 16) / 2;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      itemCount: _order.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
        childAspectRatio: 1.02,
      ),
      itemBuilder: (context, i) {
        final tile = _order[i];
        return DragTarget<String>(
          onWillAcceptWithDetails: (d) => d.data != tile.id,
          onAcceptWithDetails: (d) => _moveTile(d.data, tile.id),
          builder: (ctx, candidate, rejected) {
            final hovered = candidate.isNotEmpty;
            return LongPressDraggable<String>(
              data: tile.id,
              delay: const Duration(milliseconds: 350),
              feedback: Material(
                color: Colors.transparent,
                child: SizedBox(
                  width: tileWidth,
                  height: tileWidth / 1.02,
                  child: Opacity(
                    opacity: 0.92,
                    child: _tileCard(tile, lifted: true),
                  ),
                ),
              ),
              childWhenDragging: Opacity(
                opacity: 0.28,
                child: _tileCard(tile),
              ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _open(tile.id),
                child: _tileCard(tile, highlight: hovered),
              ),
            );
          },
        );
      },
    );
  }

  Widget _tileCard(_MoreMeta tile,
      {bool highlight = false, bool lifted = false}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 15, 12, 15),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: highlight ? P.accent : P.border,
          width: highlight ? 1.6 : 1,
        ),
        boxShadow: lifted
            ? const [
                BoxShadow(
                  color: Color(0x227223FF),
                  blurRadius: 24,
                  offset: Offset(0, 10),
                )
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tile.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: PT.displayFamily,
              fontSize: 17.5,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
              color: P.ink,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            _tileSubtitle(tile),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: PT.small.copyWith(fontSize: 13.5, color: P.inkMuted),
          ),
          const Spacer(),
          Icon(tile.icon, size: 26, color: tile.color),
        ],
      ),
    );
  }

  Widget _searchBar() {
    return Semantics(
      button: true,
      label: 'Search',
      child: Container(
        height: 50,
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(999),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1A7223FF),
              blurRadius: 22,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          children: [
            const SizedBox(width: 18),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _openSearch,
              child: Icon(Icons.search_rounded,
                  size: 22, color: P.isDark ? P.ink : const Color(0xFF14101E)),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _openSearch,
                child: Center(
                  child: Text('Search',
                      style:
                          PT.small.copyWith(fontSize: 15.5, color: P.inkMuted)),
                ),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _openVoice,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 18, 8),
                child: Icon(Icons.mic_none_rounded, size: 22, color: P.accent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

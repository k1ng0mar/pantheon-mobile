import 'package:flutter/material.dart';

import '../services/pantheon_api.dart';
import '../services/settings_store.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/states.dart';
import '../widgets/temple_mark.dart';
import 'appearance_screen.dart';
import 'check_connection_screen.dart';
import 'config_screen.dart';
import 'connect_screen.dart';
import 'gateway_screen.dart';
import 'health_screen.dart';
import 'models_screen.dart';
import 'notifications_screen.dart';
import 'privacy_screen.dart';
import 'schedule_screen.dart';
import 'stats_screen.dart';

/// Settings hub, from the design's settings screen: the server card
/// first, then providers, gateways, connection, doctor and all
/// settings in one list card. This phone's own settings follow, then
/// Tasks and the full More hub, so nothing the old tabs held is
/// lost. No latency, version match or provider names are claimed;
/// every subtitle names what the row opens.
class SettingsScreen extends StatelessWidget {
  final PantheonApi api;
  final ConnectionSettings settings;
  final VoidCallback onSignOut;
  final void Function(PantheonApi newApi) onReconnect;

  /// Opens the full More hub. Null when already inside it.
  final VoidCallback? onOpenMore;

  const SettingsScreen({
    super.key,
    required this.api,
    required this.settings,
    required this.onSignOut,
    required this.onReconnect,
    this.onOpenMore,
  });

  @override
  Widget build(BuildContext context) {
    final tail = settings.token.length > 4
        ? settings.token.substring(settings.token.length - 4)
        : '';
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              P.pagePadding, 8, P.pagePadding, P.tabBarClearance),
          children: [
            Text('Settings', style: PT.screenTitle),
            const SizedBox(height: 18),
            _listCard([
              _row(
                context,
                title: 'Dashboard',
                subtitle: settings.baseUrl,
                onTap: () => _editConnection(context),
              ),
              _row(
                context,
                title: 'Token',
                subtitle: '••••••••$tail',
                onTap: () => _editConnection(context),
              ),
            ]),
            const SizedBox(height: 18),
            _listCard([
              _row(
                context,
                title: 'Providers and models',
                subtitle: 'Providers, defaults, fallbacks',
                onTap: () => _push(context, ModelsScreen(api: api)),
              ),
              _row(
                context,
                title: 'Gateways',
                subtitle: 'Where your agents can be reached',
                onTap: () => _push(context, GatewayScreen(api: api)),
              ),
              _row(
                context,
                title: 'Check connection',
                subtitle: 'Server, sign-in, live link',
                onTap: () => _push(context,
                    CheckConnectionScreen(api: api, onReconnect: onReconnect)),
              ),
              _row(
                context,
                title: 'Doctor',
                subtitle: 'System status and diagnostics',
                onTap: () => _push(
                    context, HealthScreen(api: api, onReconnect: onReconnect)),
              ),
              _row(
                context,
                title: 'All settings',
                subtitle: 'Search and edit config.toml',
                onTap: () => _push(context, ConfigScreen(api: api)),
              ),
            ]),
            _sectionHeader('This phone'),
            _listCard([
              _row(
                context,
                title: 'Appearance',
                subtitle: 'Theme, text size, density',
                onTap: () => _push(context, const AppearanceScreen()),
              ),
              _row(
                context,
                title: 'Notifications',
                subtitle: 'What is allowed to interrupt you',
                onTap: () => _push(context, NotificationsScreen(api: api)),
              ),
              _row(
                context,
                title: 'Privacy and this device',
                subtitle: 'What leaves the phone, and when',
                onTap: () => _push(context, PrivacyScreen(api: api)),
              ),
              _row(
                context,
                title: 'Usage',
                subtitle: 'Cost and tokens by model and day',
                onTap: () => _push(context, StatsScreen(api: api)),
              ),
            ]),
            const SizedBox(height: 14),
            // The notification explainer sits with the setting it
            // explains, not buried in onboarding.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                'Approvals should reach you. Without notifications, '
                'work waits until you next open the app.',
                style: PT.small.copyWith(color: P.inkMuted, height: 1.6),
              ),
            ),
            _sectionHeader('Elsewhere'),
            _listCard([
              _row(
                context,
                title: 'Tasks',
                subtitle: 'Scheduled jobs, triggers, templates',
                onTap: () => _push(context, ScheduleScreen(api: api)),
              ),
              if (onOpenMore != null)
                _row(
                  context,
                  title: 'More',
                  subtitle: 'Activity, runtime, system, the full hub',
                  onTap: onOpenMore!,
                ),
            ]),
            const SizedBox(height: 18),
            _listCard([
              _row(
                context,
                title: 'Edit connection',
                subtitle: 'Dashboard URL and token',
                onTap: () => _editConnection(context),
              ),
              _row(
                context,
                title: 'Sign out',
                subtitle: 'Forget this connection on this device',
                destructive: true,
                onTap: () => _confirmSignOut(context),
              ),
            ]),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(P.cardPadding),
              decoration: BoxDecoration(
                color: P.surface,
                borderRadius: BorderRadius.circular(P.cardRadius),
                border: Border.all(color: P.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const TempleAppIcon(size: 60),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Pantheon', style: PT.rowTitle),
                        const SizedBox(height: 4),
                        Text(
                          'Mobile companion for the Pantheon agent '
                          'runtime. Talks to your dashboard API; the '
                          'token never leaves this device.',
                          style: PT.small.copyWith(color: P.inkMuted),
                        ),
                        const SizedBox(height: 8),
                        Text('v0.1.0', style: PT.faint),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 22, 0, 4),
      child: Text(text, style: PT.sectionTitle),
    );
  }

  /// The design's list card: radius 24, rows inset 18, hairlines
  /// between, 13 above and below each row.
  Widget _listCard(List<Widget> rows) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.cardRadius),
        border: Border.all(color: P.border),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              const Divider(height: 1, thickness: 1, indent: 18, endIndent: 18),
            rows[i],
          ],
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context, {
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool destructive = false,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashColor: P.accentSoft,
        highlightColor: P.accentSoft,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 13, 18, 13),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: PT.rowTitle
                            .copyWith(color: destructive ? P.err : P.ink)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: PT.small.copyWith(color: P.inkMuted),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Icon(Icons.chevron_right_rounded, color: P.inkFaint, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  void _editConnection(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ConnectScreen(
          initialBaseUrl: settings.baseUrl,
          initialToken: settings.token,
          // The app root pops pushed routes on reconnect, since this
          // screen and the connect screen both hold the old api.
          onConnected: (url, token) async {
            onReconnect(PantheonApi(baseUrl: url, token: token));
          },
        ),
      ),
    );
  }

  Future<void> _confirmSignOut(BuildContext context) async {
    final ok = await showPSheet<bool>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Text('Sign out?', style: PT.sectionTitle),
              const SizedBox(height: 8),
              Text(
                'This forgets the dashboard URL and token on this device.',
                style: PT.small,
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: TonalButton(
                        label: 'Cancel',
                        onTap: () => Navigator.pop(context, false)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: PillButton(
                      label: 'Sign out',
                      color: P.err,
                      onTap: () => Navigator.pop(context, true),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (ok == true) onSignOut();
  }
}

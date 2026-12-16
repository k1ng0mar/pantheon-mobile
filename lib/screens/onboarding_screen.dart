import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/app_preferences.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/new_chat_sheet.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/temple_mark.dart';
import 'activity_screen.dart';
import 'mobile_surfaces_screen.dart';
import 'privacy_screen.dart';

/// Onboarding permissions, from the design's batch four: each row says
/// why, Allow is per row, Not now is always there, and the summary
/// names what was allowed and what was skipped, with a Change link
/// back to the rows. Nothing is requested before its row is tapped,
/// decisions persist, and skipping changes nothing else.
///
/// Calendar, health and location are device-sharing categories.
/// Allow records consent on the server and asks the OS where a
/// permission exists; calendar and location are then read and sent
/// on sync, health has no reader yet.
class OnboardingScreen extends StatefulWidget {
  final PantheonApi api;
  final VoidCallback onDone;

  const OnboardingScreen({super.key, required this.api, required this.onDone});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

enum _Choice { undecided, allowed, skipped }

class _Category {
  final String key;
  final IconData icon;
  final String title;
  final String why;

  /// OS permission to request on Allow, or null when the app has no
  /// OS gate for this category yet (health).
  final Permission? permission;

  /// Device-sharing category to record consent for, when this row is
  /// one of the sharing categories.
  final String? sharingCategory;

  const _Category({
    required this.key,
    required this.icon,
    required this.title,
    required this.why,
    this.permission,
    this.sharingCategory,
  });
}

const _categories = <_Category>[
  _Category(
    key: 'notifications',
    icon: Icons.notifications_outlined,
    title: 'Notifications',
    why: 'So an approval parked on your server can reach you. '
        'Local notifications while the app polls. This build '
        'registers no push token, so push stays registered only.',
    permission: Permission.notification,
  ),
  _Category(
    key: 'microphone',
    icon: Icons.mic_outlined,
    title: 'Microphone',
    why: 'For voice notes and voice calls with your agent. '
        'Nothing records until you tap the mic.',
    permission: Permission.microphone,
  ),
  _Category(
    key: 'photos',
    icon: Icons.photo_library_outlined,
    title: 'Photos',
    why: 'So you can attach a photo to a chat or pick an agent '
        'avatar. Nothing is sent unless you attach it.',
    permission: Permission.photos,
  ),
  _Category(
    key: 'calendar',
    icon: Icons.calendar_month_outlined,
    title: 'Calendar',
    why: 'So the agent could plan around your day. The app cannot '
        'read your calendar yet: Allow records your consent on the '
        'server and sends nothing.',
    permission: Permission.calendarFullAccess,
    sharingCategory: 'calendar',
  ),
  _Category(
    key: 'health',
    icon: Icons.favorite_outline_rounded,
    title: 'Health',
    why: 'So the agent could see activity and sleep. The app has '
        'no health reader yet: Allow records your consent on the '
        'server and sends nothing.',
    sharingCategory: 'health',
  ),
  _Category(
    key: 'location',
    icon: Icons.location_on_outlined,
    title: 'Location',
    why: 'So answers can use where you are, area level by default. '
        'Allow records your consent on the server; your area is '
        'sent only while location sharing is on.',
    permission: Permission.locationWhenInUse,
    sharingCategory: 'location',
  ),
];

class _OnboardingScreenState extends State<OnboardingScreen> {
  final Map<String, _Choice> _choices = {
    for (final c in _categories)
      c.key: switch (AppPreferences.instance.onboardingChoices.value[c.key]) {
        'allowed' => _Choice.allowed,
        'skipped' => _Choice.skipped,
        _ => _Choice.undecided,
      },
  };
  bool _summary = false;

  int get _decided =>
      _choices.values.where((c) => c != _Choice.undecided).length;

  Future<void> _decide(_Category category, _Choice choice) async {
    setState(() => _choices[category.key] = choice);
    await AppPreferences.instance.setOnboardingChoice(
        category.key, choice == _Choice.allowed ? 'allowed' : 'skipped');
    final sharing = category.sharingCategory;
    if (sharing != null) {
      // Consent lives on the server; a failure here (older dashboard)
      // must not trap onboarding. Reading happens on sync, from Privacy.
      try {
        await widget.api
            .setDeviceSharing(sharing, enabled: choice == _Choice.allowed);
      } catch (_) {}
    }
  }

  Future<void> _allow(_Category category) async {
    final permission = category.permission;
    if (permission == null) {
      await _decide(category, _Choice.allowed);
      return;
    }
    final status = await permission.request();
    if (!mounted) return;
    await _decide(
        category,
        (status.isGranted || status.isLimited)
            ? _Choice.allowed
            : _Choice.skipped);
  }

  Future<void> _finish() async {
    await AppPreferences.instance.setOnboardingDone(true);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          children: [
            const Align(
              alignment: Alignment.centerLeft,
              child: TempleMark(size: 64),
            ),
            const SizedBox(height: 20),
            Text(_summary ? 'All set.' : 'A few permissions',
                style: PT.screenTitle),
            const SizedBox(height: 8),
            Text(
              _summary
                  ? 'Here is what you chose. Change any of it below, '
                      'or later in Privacy and this device.'
                  : 'Approvals should not wait for you to open the app. '
                      'Each permission says why, and Not now is fine.',
              style: PT.small.copyWith(height: 1.5),
            ),
            const SizedBox(height: 24),
            if (!_summary) ...[
              Row(
                children: [
                  Expanded(
                    child: LinearProgressIndicator(
                      value: _categories.isEmpty
                          ? 0
                          : _decided / _categories.length,
                      minHeight: 4,
                      color: P.accent,
                      backgroundColor: P.tonal,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text('$_decided of ${_categories.length} decided',
                      style: PT.meta),
                ],
              ),
              const SizedBox(height: 12),
              for (final category in _categories) ...[
                _row(category),
                const SizedBox(height: 12),
              ],
              PCard(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => PrivacyScreen(api: widget.api))),
                child: Row(
                  children: [
                    Icon(Icons.lock_outline_rounded, color: P.accent, size: 22),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Device data in detail', style: PT.rowTitle),
                          Text(
                            'Calendar, contacts, health, location. '
                            'Consent only for now, nothing is sent yet.',
                            style: PT.small,
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: P.inkFaint),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              GradientButton(
                label: 'Continue',
                onTap: () => setState(() => _summary = true),
              ),
              const SizedBox(height: 12),
              TonalButton(label: 'Skip for now', onTap: _finish),
            ] else ...[
              PRowCard(rows: [
                for (final category in _categories)
                  PRow(
                    title: category.title,
                    subtitle: _label(_choices[category.key]!),
                    dotColor: _choices[category.key] == _Choice.allowed
                        ? P.ok
                        : P.inkFaint,
                    dotHollow: _choices[category.key] != _Choice.allowed,
                    trailing: TextButton(
                      onPressed: () => setState(() => _summary = false),
                      child: const Text('Change'),
                    ),
                  ),
                PRow(
                  title: 'Device sharing',
                  subtitle: 'Consent only, nothing sent yet',
                  dotColor: P.accent,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => PrivacyScreen(api: widget.api))),
                  trailing: Icon(Icons.chevron_right_rounded,
                      color: P.inkFaint, size: 22),
                ),
              ]),
              const SizedBox(height: 20),
              Text('First moves', style: PT.cardTitle),
              const SizedBox(height: 8),
              PRowCard(rows: [
                PRow(
                  title: 'Ask for something small',
                  subtitle: 'Start your first session',
                  dotColor: P.accent,
                  trailing: Icon(Icons.chevron_right_rounded,
                      color: P.inkFaint, size: 22),
                  onTap: () => showNewChatSheet(context, widget.api,
                      agentName: 'Pantheon'),
                ),
                PRow(
                  title: 'Check Activity',
                  subtitle: 'What needs you, what is running',
                  dotColor: P.accent,
                  trailing: Icon(Icons.chevron_right_rounded,
                      color: P.inkFaint, size: 22),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => ActivityScreen(
                          api: widget.api,
                          pendingApprovals: ValueNotifier<int>(0)))),
                ),
                PRow(
                  title: 'Set a commitment',
                  subtitle: 'A goal or habit to keep in focus',
                  dotColor: P.accent,
                  trailing: Icon(Icons.chevron_right_rounded,
                      color: P.inkFaint, size: 22),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => CommitmentsScreen(api: widget.api))),
                ),
              ]),
              const SizedBox(height: 24),
              GradientButton(label: 'Start', onTap: _finish),
            ],
          ],
        ),
      ),
    );
  }

  String _label(_Choice c) => switch (c) {
        _Choice.allowed => 'allowed',
        _Choice.skipped => 'not now',
        _Choice.undecided => 'not decided',
      };

  Widget _row(_Category category) {
    final choice = _choices[category.key]!;
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(category.icon, color: P.accent, size: 22),
              const SizedBox(width: 12),
              Expanded(child: Text(category.title, style: PT.rowTitle)),
              if (choice != _Choice.undecided)
                Text(_label(choice),
                    style: PT.meta.copyWith(
                        color: choice == _Choice.allowed ? P.ok : P.inkMuted)),
            ],
          ),
          const SizedBox(height: 8),
          Text(category.why, style: PT.small.copyWith(height: 1.5)),
          const SizedBox(height: 12),
          Row(
            children: [
              PillButton(
                label: choice == _Choice.allowed ? 'Allowed' : 'Allow',
                onTap:
                    choice == _Choice.allowed ? null : () => _allow(category),
              ),
              const SizedBox(width: 12),
              PillButton(
                label: 'Not now',
                filled: false,
                color: P.inkMuted,
                onTap: choice == _Choice.skipped
                    ? null
                    : () => _decide(category, _Choice.skipped),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

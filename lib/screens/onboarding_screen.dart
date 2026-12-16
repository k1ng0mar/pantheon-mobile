import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/app_preferences.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/new_chat_sheet.dart';
import '../widgets/pantheon_card.dart';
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
    why: 'Approvals reach you without opening the app',
    permission: Permission.notification,
  ),
  _Category(
    key: 'microphone',
    icon: Icons.mic_outlined,
    title: 'Microphone',
    why: 'Voice calls and voice notes with your agents',
    permission: Permission.microphone,
  ),
  _Category(
    key: 'photos',
    icon: Icons.photo_library_outlined,
    title: 'Photos and files',
    why: 'Share screenshots and documents into chats',
    permission: Permission.photos,
  ),
  _Category(
    key: 'calendar',
    icon: Icons.calendar_month_outlined,
    title: 'Calendar and contacts',
    why: 'Briefs know your day, memories know your people',
    permission: Permission.calendarFullAccess,
    sharingCategory: 'calendar',
  ),
  _Category(
    key: 'health',
    icon: Icons.favorite_outline_rounded,
    title: 'Health',
    why: 'Optional. Sleep and steps, read on this phone',
    sharingCategory: 'health',
  ),
  _Category(
    key: 'location',
    icon: Icons.location_on_outlined,
    title: 'Location',
    why: 'Area only by default, never precise unless you say so',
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
    if (category.key == 'calendar') {
      try {
        await widget.api
            .setDeviceSharing('contacts', enabled: choice == _Choice.allowed);
      } catch (_) {}
    }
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
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: P.accent,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Text('P',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(height: 20),
            Text(_summary ? 'All set.' : 'A few permissions',
                style: PT.screenTitle),
            const SizedBox(height: 8),
            Text(
              _summary
                  ? 'Here is what you chose. Change any of it below, '
                      'or later in Privacy and this device.'
                  : 'For this phone only. Say no to any and Pantheon '
                      'still works, it just does less. Nothing goes '
                      'to a cloud.',
              style: PT.small.copyWith(height: 1.5),
            ),
            const SizedBox(height: 24),
            if (!_summary) ...[
              Row(
                children: [
                  Text('$_decided of ${_categories.length} decided',
                      style: PT.label.copyWith(fontWeight: FontWeight.w800)),
                  const Spacer(),
                  Text('Change any of these later in Settings', style: PT.meta),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value:
                      _categories.isEmpty ? 0 : _decided / _categories.length,
                  minHeight: 6,
                  color: P.accent,
                  backgroundColor: P.tonal,
                ),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                decoration: BoxDecoration(
                  border: Border.all(color: P.border),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < _categories.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      _row(_categories[i]),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),
              GradientButton(
                label: 'Continue',
                onTap: () => setState(() => _summary = true),
              ),
              const SizedBox(height: 8),
              Center(
                child: TextButton(
                  onPressed: _finish,
                  child: Text('Skip for now',
                      style: PT.label.copyWith(color: P.inkSecondary)),
                ),
              ),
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(category.title,
                    style: PT.rowTitle.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(category.why,
                    style:
                        PT.small.copyWith(color: P.inkSecondary, height: 1.4)),
              ],
            ),
          ),
          const SizedBox(width: 16),
          if (choice == _Choice.allowed)
            Text('Allowed',
                style:
                    PT.label.copyWith(color: P.ok, fontWeight: FontWeight.w700))
          else if (choice == _Choice.skipped)
            GestureDetector(
              onTap: () => _allow(category),
              child: Text('Not now',
                  style: PT.label.copyWith(
                      color: P.inkSecondary, fontWeight: FontWeight.w700)),
            )
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  onTap: () => _decide(category, _Choice.skipped),
                  child: Text('Not now',
                      style: PT.label.copyWith(color: P.inkFaint)),
                ),
                const SizedBox(width: 14),
                GestureDetector(
                  onTap: () => _allow(category),
                  child: Text('Allow',
                      style: PT.label.copyWith(
                          color: P.accent, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

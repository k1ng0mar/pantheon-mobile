import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/app_preferences.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/temple_mark.dart';
import 'mobile_surfaces_screen.dart';

/// Onboarding permissions, from the design's batch four: each row says
/// why, Allow is per row, Not now is always there, and the summary
/// names what was allowed and what was skipped. Nothing is requested
/// before its row is tapped, and skipping changes nothing else.
class OnboardingScreen extends StatefulWidget {
  final PantheonApi api;
  final VoidCallback onDone;

  const OnboardingScreen({super.key, required this.api, required this.onDone});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

enum _Choice { undecided, allowed, skipped }

class _OnboardingScreenState extends State<OnboardingScreen> {
  _Choice _notifications = _Choice.undecided;
  _Choice _microphone = _Choice.undecided;
  bool _summary = false;

  int get _decided =>
      [_notifications, _microphone].where((c) => c != _Choice.undecided).length;

  Future<void> _request(
      Permission permission, void Function(_Choice) set) async {
    final status = await permission.request();
    if (!mounted) return;
    setState(() => set(status.isGranted ? _Choice.allowed : _Choice.skipped));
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
                  ? 'Here is what you chose. Change any of it later in '
                      'Settings, or in Privacy and this device.'
                  : 'Approvals should not wait for you to open the app. '
                      'Each permission says why, and Not now is fine.',
              style: PT.small.copyWith(height: 1.5),
            ),
            const SizedBox(height: 24),
            if (!_summary) ...[
              Text('$_decided of 2 decided', style: PT.meta),
              const SizedBox(height: 12),
              _row(
                icon: Icons.notifications_outlined,
                title: 'Notifications',
                why: 'So an approval parked on your server can reach '
                    'you. Local notifications while the app polls; '
                    'push delivery is registered only for now.',
                choice: _notifications,
                onAllow: () => _request(
                    Permission.notification, (c) => _notifications = c),
                onSkip: () => setState(() => _notifications = _Choice.skipped),
              ),
              const SizedBox(height: 12),
              _row(
                icon: Icons.mic_outlined,
                title: 'Microphone',
                why: 'For voice notes and voice calls with your agent. '
                    'Nothing records until you tap the mic.',
                choice: _microphone,
                onAllow: () =>
                    _request(Permission.microphone, (c) => _microphone = c),
                onSkip: () => setState(() => _microphone = _Choice.skipped),
              ),
              const SizedBox(height: 12),
              PCard(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => DeviceSharingScreen(api: widget.api))),
                child: Row(
                  children: [
                    Icon(Icons.lock_outline_rounded, color: P.accent, size: 22),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Device data', style: PT.rowTitle),
                          Text(
                            'Calendar, contacts, health, location. Off '
                            'until you turn a category on, area '
                            'location by default.',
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
                PRow(
                  title: 'Notifications',
                  subtitle: _label(_notifications),
                  dotColor:
                      _notifications == _Choice.allowed ? P.ok : P.inkFaint,
                  dotHollow: _notifications != _Choice.allowed,
                ),
                PRow(
                  title: 'Microphone',
                  subtitle: _label(_microphone),
                  dotColor: _microphone == _Choice.allowed ? P.ok : P.inkFaint,
                  dotHollow: _microphone != _Choice.allowed,
                ),
              ]),
              const SizedBox(height: 20),
              Text('First moves', style: PT.cardTitle),
              const SizedBox(height: 8),
              Text(
                'Ask for something small, check Activity to see what '
                'needs you, and set a commitment the agent should keep '
                'in focus.',
                style: PT.small.copyWith(height: 1.5),
              ),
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

  Widget _row({
    required IconData icon,
    required String title,
    required String why,
    required _Choice choice,
    required VoidCallback onAllow,
    required VoidCallback onSkip,
  }) {
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: P.accent, size: 22),
              const SizedBox(width: 12),
              Expanded(child: Text(title, style: PT.rowTitle)),
              if (choice != _Choice.undecided)
                Text(_label(choice),
                    style: PT.meta.copyWith(
                        color: choice == _Choice.allowed ? P.ok : P.inkMuted)),
            ],
          ),
          const SizedBox(height: 8),
          Text(why, style: PT.small.copyWith(height: 1.5)),
          const SizedBox(height: 12),
          Row(
            children: [
              PillButton(
                label: choice == _Choice.allowed ? 'Allowed' : 'Allow',
                onTap: choice == _Choice.allowed ? null : onAllow,
              ),
              const SizedBox(width: 12),
              PillButton(
                label: 'Not now',
                filled: false,
                color: P.inkMuted,
                onTap: choice == _Choice.skipped ? null : onSkip,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

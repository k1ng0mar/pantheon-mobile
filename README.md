# Pantheon for Mobile

Mobile companion for the [Pantheon](https://github.com/k1ng0mar/pantheon) agent runtime.
It talks to the Pantheon dashboard API over your LAN — runs, approvals, usage stats,
and scheduled jobs, from your phone.

Built with Flutter. Light first, flat Pantheon purple `#7223FF`, Clash Display
and Satoshi, from the approved 92-screen design.

## Screens

- **Home** — handled card, needs-you queue, night shift when it ran, recent sessions
- **Sessions** — searchable run list; transcript with windowing, queue/steer/stop,
  approvals inline, files/links/search per session
- **Ask** — the docked purple button starts a new chat
- **Tasks** — scheduled jobs, triggers, templates
- **More** — Waiting (approvals and questions; the badge means approvals
  waiting, nothing else), Activity, Background work, Commitments, Rooms,
  Checkpoints, Memory graph, Devices (push registered only), Privacy and
  this device, plus the full control plane

## Connect it

On the machine running Pantheon, expose the dashboard to your LAN:

```sh
pantheon dashboard --bind 0.0.0.0 --port 7171
```

It prints a URL with a per-instance token. In the app, enter the dashboard URL
(use the machine's LAN IP, e.g. `http://192.168.1.10:7171` — not `localhost`)
and paste the token. The token is stored only on your device.

The app sends the token as the `x-pantheon-token` header, the same auth the web
dashboard uses.

## Develop

Requires the Flutter SDK (3.47+ / Dart 3.13+):

```sh
flutter pub get
flutter run
```

Analyze + test:

```sh
flutter analyze
flutter test
```

## Project layout

```
lib/
  main.dart            app shell, bottom nav, connection gating
  theme.dart           Pantheon brand theme + formatting helpers
  models/              overview, run, approval, usage_stats, scheduled_job, gateway_status
  services/
    pantheon_api.dart  typed client for the dashboard REST API
    settings_store.dart persisted base URL (SharedPreferences) + token (platform keychain/keystore)
  screens/             connect, home, runs, run_detail, approvals, stats, schedule, settings
  widgets/             kpi_card, status_chip, gradient_header
```

## Status

Fully interactive companion. Push delivery does not exist yet: device
registration is stored server-side and labelled registered only, and alerts
are local notifications while the app polls. Live voice exists but is
unproven without a real provider and a phone microphone. Device QA is the
remaining gate; see DEVICE_QA.md.

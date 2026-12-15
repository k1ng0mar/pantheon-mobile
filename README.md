# pantheon-mobile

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

Start the dashboard on the machine running Pantheon:

```
pantheon dashboard --bind 0.0.0.0 --port 7171
```

Open the More tab, enter the host IP and port, then paste the dashboard
token. The app sends it as `x-pantheon-token` on every request. Nothing is
stored in the cloud.

## Develop

Needs Flutter 3.47 or newer.

```
flutter pub get
flutter analyze
flutter test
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

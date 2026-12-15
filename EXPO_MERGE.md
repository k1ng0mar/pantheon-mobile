# Expo to Flutter merge

Flutter (`pantheon-mobile`) is the mobile app. The Expo app in
`pantheon/desktop/mobile` is a desktop companion: it views tasks on
other computers through Pantheon Connect. The Flutter app talks to one
Pantheon dashboard over the LAN with a per-instance token. Those are
different products sharing a brand, so the merge imports behaviour
that fits the dashboard model and isolates everything that assumes
Connect. Nothing was deleted from the Expo app or the desktop docs;
isolation here means "not brought into Flutter".

## Isolated: every Expo assumption that does not fit

Account and relay (the whole Connect stack):

- GitHub device-flow sign-in (`sign-in.tsx`, `connect/auth.ts`):
  user code, verification page, GitHub token exchanged at the relay.
  Pantheon core does not connect to GitHub; Flutter keeps its LAN
  dashboard URL plus token connect screen.
- Relay account model: account id/login/avatar, 30-day relay token,
  refresh under 7 days, sign-out, `401`/close-code `4001` handling.
- Device registry and presence: computers tab, online/last-seen,
  host flag, "Allow remote control" on the host.
- Trust by key pinning: X25519 device key, fingerprints to compare,
  pin/unpin per device, revoke device, encrypted frames
  (XChaCha20-Poly1305), socket backoff/ping/background rules, RPC
  request framing with nonce and timestamp replay checks.
- Build config: `PANTHEON_RELAY_URL` / `PANTHEON_GITHUB_CLIENT_ID`
  baked in at Metro start, "not configured in this build" state.
- Secrets in the OS secure store under Connect keys. Flutter already
  stores its dashboard token in the platform keychain/keystore.

Desktop task model:

- "Task" as the unit, grouped by project, with repo (`owner/name`),
  branch, worktree creation, pinned flag, and a chat-vs-project flag.
  Flutter's unit is the session/run; it already has search, pinned
  hoisting, and day grouping, so only the language stays session.
- New-task form: pick a computer, project, runtime, model, effort,
  permissions, worktree, then start on that computer and wait for it.
  Flutter starts sessions on its one dashboard.
- Provider means an installed harness (installed/path/version, model
  catalogue per harness, `default` model sentinel, reasoning efforts
  per model). Flutter's provider/model come from Pantheon config.
- Approval modes `ask` (labelled "Ask first" in Expo, "Standard" on
  desktop), `plan`, `full`, with new desktop tasks starting in Full
  access and retired `auto`/`review` modes shown as-is. Flutter keeps
  Plan/Build plus grant tiers (once/session/always). No mode was
  renamed and no default was imported.
- Agent/profile naming: Expo says "the agent" and folds a "Bot brief"
  into attached context. Flutter names the configured agent/profile
  when one is selected and falls back to "Pantheon"; there is no
  default agent or profile, and none was added.
- MCP elicitation input: multi-question cards with headers,
  multi-select, secret and "other" fields, JSON-Schema forms, and
  open-link requests (`ui/requests.tsx`, `ui/form-schema.ts`).
  Dashboard clarification is `ask_user`: one question, plain-string
  options, free text always allowed. The form machinery was not
  imported; the no-pre-checked rule was.
- Attached-context folding for desktop context blocks (file, folder,
  GitHub, browser element, bot brief, response style). Flutter folds
  its own `[attachments]` block instead.
- Presentation stack: iOS semantic colours, Material 3 baseline,
  glass surfaces, Cascadia Code, native menu pickers, haptics-first
  feedback. Flutter keeps its tokens: brand purple `#7223FF`
  (`accentDeep`, gradient), with `#8B5CFF` as the interactive tint on
  dark surfaces for contrast, same reasoning as Expo's dark tint.

## Imported (behaviour that fits, now in Flutter)

Already present before this merge, verified in place: queue / steer /
stop while a turn runs, queued-message section with edit/delete/clear,
search plus pinned sessions, waiting status, expandable tool rows,
file and media attachments with inline images, standing-grant revoke,
subagent pill opening the agent sheet with the delegation brief
verbatim, one collapsed work log per turn, reserved composer (layout
space held in a column, never floating over prose).

Added in this merge:

- Approval full-detail expand before granting
  (`lib/widgets/approval_detail.dart`): a detail over six lines or
  360 chars collapses behind "Show full request"; grant actions stay
  inert until it is opened, deny never waits. Applies to the Waiting
  inbox cards and the inline session approval banner, which previously
  showed only the approval id.
- Waiting inbox: the Approvals screen is now "Waiting", listing
  approvals and clarification questions parked on other sessions
  (tap opens that session). Standing grants and revoke stay behind
  the key icon. The More hub row reads "Waiting".
- Clarification card: `NEEDS YOUR INPUT` kicker with "1 OF N" when
  several questions are parked (the full `pending_inputs` list is now
  parsed, not just the first), option rows with rationale and a
  Recommended tag when the backend marks one, nothing pre-selected,
  free-text field hinted "Answer in your own words…". The dashboard
  sends plain-string options today, so no recommendation is shown
  until the backend sends one; the parser accepts object options
  (`{label, description, recommended}`) for when it does.
- Transcript windowing (`lib/widgets/transcript_window.dart`): only
  the newest 60 items render; a centred "Load older messages (N)"
  pill widens the window. Find-in-chat widens it to reach a match.
- Offline state: a failed poll or refresh with a transcript on screen
  shows a reserved banner naming the host, "Reconnecting… Your draft
  is kept.", and Retry now, instead of failing silently.
- Send failure: a failed send (including queue/steer) keeps its
  bubble marked "Not delivered" with Resend and Edit, instead of
  removing it and only toasting.
- Subagent pill reads "N subagent(s) running/finished"; the agent
  sheet labels the verbatim brief "BRIEF" and heads the child's steps
  with a counted plain-language activity line
  ("Read 2 files · Ran 3 commands").
- Work-log row is counted: "Work log · N steps".

## Not done, and why

- No Connect client in Flutter. Bringing the relay/GitHub/device
  stack over would be a second product surface, not a merge, and it
  contradicts the dashboard-token model. If remote computers are
  wanted on the phone later, that is a deliberate Connect port with
  its own trust and revocation UI, not a copy of Expo screens.
- No Recommended data exists server-side yet (`ask_user` options are
  strings). The card renders the tag only from backend data.
- The Waiting badge in the More hub counts approvals from the shell
  watcher; questions join the count once the Waiting screen loads.
  A shell-level question watcher needs a dashboard endpoint that
  lists parked questions without fetching every session detail.

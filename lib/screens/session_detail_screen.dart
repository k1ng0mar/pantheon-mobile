import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../services/app_preferences.dart';
import '../services/native_bridge.dart';
import '../services/notification_service.dart';
import '../services/pantheon_api.dart';
import '../services/slash_commands.dart';
import '../services/surface_api.dart';
import '../theme.dart';
import '../widgets/active_profile_avatar.dart';
import '../widgets/approval_actions.dart';
import '../widgets/approval_detail.dart';
import '../widgets/approval_edit_sheet.dart';
import '../widgets/buttons.dart';
import '../widgets/chat_markdown.dart';
import '../widgets/commit_sheet.dart';
import '../widgets/context_sheet.dart';
import '../widgets/chat_composer.dart';
import '../widgets/chips.dart';
import '../widgets/export_sheet.dart';
import '../widgets/forms.dart';
import '../widgets/live_clock.dart';
import '../widgets/message_content.dart';
import '../widgets/new_chat_sheet.dart';
import '../widgets/states.dart';
import '../widgets/task_sheet.dart';
import '../widgets/team_run_view.dart';
import '../widgets/transcript_window.dart';
import '../widgets/todos_sheet.dart';
import '../widgets/ui_components.dart';
import '../widgets/voice_note_pill.dart';
import 'activity_screen.dart';
import 'command_palette_screen.dart';
import 'config_screen.dart';
import 'health_screen.dart';
import 'keys_screen.dart';
import 'models_screen.dart';
import 'voice_screen.dart';
import 'voice_settings_screen.dart';
import 'agent_activity_screen.dart';
import 'browser_screen.dart';
import 'mcp_screen.dart';
import 'approvals_screen.dart';
import 'experts_screen.dart';
import 'session_overview_screen.dart';
import 'sessions_screen.dart';
import 'swarm_screen.dart';

/// A session as a real chat: transcript bubbles, live polling while the
/// run is active, and a composer that sends into the run via
/// `POST /api/runs/:id/message`. Settled sessions keep their composer:
/// completed/failed/canceled only end the latest turn, the runtime
/// reopens the run when a new message arrives.
///
/// Full state handling: clarify cards (`ask_user`), inline approval
/// banner, stop/queue/steer, slash commands, todos, plan/build mode,
/// context meter.
class SessionDetailScreen extends StatefulWidget {
  final PantheonApi api;
  final String runId;

  /// Optional badge notifier for the Approvals tab. Refreshed after
  /// inline grant/deny decisions made on this screen.
  final ValueNotifier<int>? pendingApprovals;

  /// Pre-filled composer draft (e.g. an error handed over from Logs).
  /// Applied once in initState; the user can edit before sending.
  final String? initialDraft;

  /// Indicator chip shown above the composer naming the expert team or
  /// standalone expert this session was opened for ("Use team" /
  /// "Use expert"). Tapping × dismisses the chip only; the session
  /// keeps running.
  final String? attachedName;

  /// Icon shown on the attached-team/expert chip.
  final IconData attachedIcon;

  /// When set, this session is a team run: a Team tab renders the
  /// staged swarm as a multi-agent conversation with per-expert
  /// attribution. The Chat tab stays the lead's primary thread.
  final String? swarmId;

  const SessionDetailScreen(
      {super.key,
      required this.api,
      required this.runId,
      this.pendingApprovals,
      this.initialDraft,
      this.attachedName,
      this.attachedIcon = Icons.groups_outlined,
      this.swarmId});

  @override
  State<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

class _SessionDetailScreenState extends State<SessionDetailScreen>
    implements SlashCommandHost {
  PantheonRun? _run;
  final List<TranscriptItem> _messages = [];

  /// Curated chat slash commands: `GET /api/commands?surface=chat`
  /// merged with the mobile-only commands, or the hardcoded fallback on
  /// stale/unreachable backends. Drives /help and slash autocomplete.
  List<ChatCommand> _slashList = ChatCommand.fallbackChatCommands;

  late final SlashCommandDispatcher _slashDispatcher =
      SlashCommandDispatcher(this);

  /// Composer emptiness for the send button's dim/disabled state.
  bool _composerEmpty = true;

  /// Find-in-chat state: [_findMatches] are transcript indices whose
  /// message text contains [_findQuery]; [_findPos] is the current
  /// match (ringged in the list, jumped to via [_msgKeys]).
  bool _findOpen = false;
  String _findQuery = '';
  int _findPos = 0;
  final Map<int, GlobalKey> _msgKeys = {};
  final TextEditingController _findCtrl = TextEditingController();
  final FocusNode _findFocus = FocusNode();

  /// Local-only message votes (thumbs up/down), keyed by [_voteKey].
  /// Persisted in SharedPreferences; there is no backend endpoint for
  /// these, they are a device-local signal only.
  final Map<String, int> _votes = {};

  /// Optimistic bubbles not yet present in the server transcript.
  /// Reconciled away by [_syncMessages] once the server admits them ,
  /// so a replaced queue slot can never leave a phantom bubble.
  final List<TranscriptItem> _pending = [];
  String? _error;
  bool _loading = true;

  final _composer = TextEditingController();
  final _composerFocus = FocusNode();
  final _answerCtrl = TextEditingController();
  final _scroll = ScrollController();
  Timer? _poll;

  /// Live-turn clock: anchor ms for the "Working for ..." row. The row
  /// ([LiveClockRow]) owns the once-a-second tick; see [_syncLiveClock].
  int? _liveSinceMs;
  bool _sending = false;
  bool _atBottom = true;

  /// True while a manual `/compress` round-trip is in flight. Drives the
  /// "Compressing context..." status row above the composer and guards
  /// against double-taps (compression is a slow LLM call).
  bool _compressing = false;

  /// Guard against double-tapping the clarify-card send button: the
  /// answer POST must fire at most once per question.
  bool _answering = false;
  final List<(String, String)> _answered = [];

  /// Approvals parked on this run (inline banner).
  List<Approval> _runApprovals = [];

  /// Inline approvals whose full detail has been opened; grant stays
  /// inert for a truncatable detail until then.
  final Set<String> _expandedApprovals = {};

  /// Approvals with a decision in flight; their buttons read
  /// Approving.../Denying... and stay inert (storyboard frame 87).
  final Set<String> _decidingApprovals = {};

  /// Lines in the composer draft when it reads as pasted text
  /// (design 68 chip above the composer); 0 = no chip.
  int _composerPastedLines = 0;

  /// Transcript window: only the newest items render (see
  /// transcript_window.dart); the Load-older pill widens it.
  int _window = transcriptWindowStep;

  /// The last poll/load could not reach Pantheon. The banner names
  /// the host and promises the draft is kept; polling keeps retrying.
  bool _offline = false;

  /// Sends that failed: the bubble stays, marked Not delivered, with
  /// Resend/Edit — the text is never silently dropped. Keyed by the
  /// optimistic item; value is its attachment ids for a resend.
  final Map<TranscriptItem, List<String>> _failedSends = {};

  /// `provider · model · effort` from the `[model]` config section.
  String? _modelLine;

  /// How many of the run's queued messages were parked from this screen.
  /// The poller auto-drains the server queue oldest-first as turns
  /// settle, regardless of which screen or device parked each message;
  /// this counter only tracks the local share (used to reconcile the
  /// "Queued, sends when the turn settles." toast state). Steer resets
  /// this to 1 because it wipes the server queue and parks just the
  /// steered message.
  int _queuedByMe = 0;

  /// Whether the queue section lists its messages expanded.
  bool _queueExpanded = false;

  /// Edge detector for the approval-parked notification: the poller
  /// fires it once per parking, not once per tick.
  bool _wasParked = false;

  /// The expert-team/expert indicator chip above the composer. Set from
  /// [SessionDetailScreen.attachedName]; dismissing it only hides the
  /// chip, the session keeps running.
  String? _attachedName;

  /// Attachments staged on the composer: picked locally, uploaded to
  /// `POST /api/uploads`, then sent with the message as attachment ids.
  final List<_PendingAttachment> _attachments = [];

  /// Memoized thumbnail futures for sent image attachments, keyed by
  /// upload id, `GET /api/uploads/:id` bytes cached per session.
  final Map<String, Future<Uint8List>> _thumbFutures = {};

  /// Voice-note recording state. The composer mic starts a recording
  /// (the pill); the composer also has its own mic, the AppBar no
  /// longer carries one (it now holds new-chat and options actions).
  bool _recordingVoiceNote = false;

  /// Active agent/profile name for chat labels; 'Pantheon' until the
  /// config resolves (best-effort, the label never blocks the chat).
  String _agentName = 'Pantheon';

  /// Header profile label: the run's named profile, else 'Default'.

  /// Known context limit for the current provider/model, from
  /// `GET /api/models`. Null = the backend does not know it.
  int? _contextLimit;
  String? _contextLimitKey;

  /// Locally remembered pinned message ids (the backend stores pins
  /// but does not surface them in run detail yet).
  final Set<String> _pinnedMessages = {};

  bool _retryingTurn = false;

  /// Pending ideas from `GET /api/ideas`, offered as suggested
  /// replies when the session is settled. Only real pending ideas;
  /// empty (or a failed fetch) renders nothing.
  List<Idea> _suggestedIdeas = const [];

  /// Session todos behind the plan card (`GET /api/runs/:id/todos`).
  List<TodoItem> _todos = const [];

  /// True while a finished voice note is being transcribed.
  bool _transcribing = false;

  /// Recorder for the in-flight voice note; the pill drives it and the
  /// parent disposes it once the pill reports back.
  AudioRecorder? _voiceRecorder;

  static bool _isLive(String status) =>
      status == 'running' || status == 'awaiting_approval';

  /// Subtle terminal-status word for the AppBar subtitle (`· Failed` /
  /// `· Canceled` / `· Completed`). Null while the run is live or the
  /// status is unknown, the live dot already covers the in-flight state.
  /// Keeps settled-run status distinguishable in the conversation without
  /// restoring the old prominent status banner.
  static String? _terminalStatusWord(String? status) => switch (status) {
        'failed' => '· Failed',
        'canceled' => '· Canceled',
        'completed' => '· Completed',
        _ => null,
      };

  /// The `[attachments]` block the server appends to a user message when
  /// files were attached, stripped before rendering the bubble so the
  /// raw file list never shows in chat. The parsed form renders as the
  /// attachment grid instead.
  static final _attachmentBlock = RegExp(r'\n*\[attachments\][\s\S]*$');

  /// One line of the block: `- name (mime, size[, id: upl_xxx]): /path`.
  /// The `id:` part is new; old lines without it still parse (id null).
  static final _attachmentLine =
      RegExp(r'^- (.*) \(([^,()]*), ([^,()]*)(?:, id: ([^()]*))?\): ');

  /// Parse the `[attachments]` block into (name, mime, id) records.
  /// Never throws, unparseable lines are skipped.
  static List<_SentAttachment> _parseSentAttachments(String content) {
    final out = <_SentAttachment>[];
    for (final raw in content.split('\n')) {
      final line = raw.trimRight();
      if (!line.startsWith('- ')) continue;
      final m = _attachmentLine.firstMatch(line);
      if (m == null) continue;
      final name = m.group(1)!.trim();
      final mime = m.group(2)!.trim();
      final size = m.group(3)?.trim();
      final id = m.group(4)?.trim();
      if (name.isEmpty) continue;
      out.add(_SentAttachment(
        name: name,
        mime: mime.isEmpty ? 'application/octet-stream' : mime,
        id: (id == null || id.isEmpty) ? null : id,
        size: size?.isEmpty ?? true ? null : size,
      ));
    }
    return out;
  }

  /// The composer stays enabled for settled sessions: completed/failed/
  /// canceled mark the end of a turn, not the death of the session, the
  /// runtime reopens the run when a new message arrives.
  static bool _canChat(String status) =>
      _isLive(status) ||
      status == 'completed' ||
      status == 'failed' ||
      status == 'canceled';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_trackScroll);
    _attachedName = widget.attachedName;
    if (widget.initialDraft != null && widget.initialDraft!.isNotEmpty) {
      _composer.text = widget.initialDraft!;
    }
    _composer.addListener(_onComposerChanged);
    ChatMarkdown.imageBaseUrl = widget.api.baseUrl;
    ChatMarkdown.imageToken = widget.api.token;
    _loadVotes();
    _loadPinnedMessages();
    _load(initial: true);
    _loadSlashCommands();
    _loadSuggestions();
  }

  /// Chat command catalog: the backend registry (`surface=chat`) merged
  /// with the mobile-only commands. A stale backend 404s the endpoint ,
  /// fall back to the hardcoded curated list and show the friendly
  /// upgrade toast (same pattern as the approvals tiers).
  Future<void> _loadSlashCommands() async {
    try {
      final fetched = await widget.api.chatCommands();
      if (!mounted) return;
      setState(() => _slashList = ChatCommand.mergeWithMobile(fetched));
    } on PantheonStaleBackendException catch (e) {
      if (mounted) toast(context, e.toString());
    } catch (_) {
      // Transient failure: keep the hardcoded curated list silently.
    }
  }

  void _onComposerChanged() {
    final empty = _composer.text.trim().isEmpty &&
        !_attachments.any((a) => a.record != null);
    final lines = _composer.text.trim().split('\n').length;
    final pasted = lines > 12 ? lines : 0;
    if (empty != _composerEmpty || pasted != _composerPastedLines) {
      setState(() {
        _composerEmpty = empty;
        _composerPastedLines = pasted;
      });
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    // Best-effort: abandon any in-flight voice-note recording. The pill
    // is gone with the widget tree, so cancel here instead of the
    // normal discard path (no setState in dispose).
    final vr = _voiceRecorder;
    _voiceRecorder = null;
    if (vr != null) {
      () async {
        try {
          await vr.cancel();
        } catch (_) {}
        try {
          await vr.dispose();
        } catch (_) {}
      }();
    }
    _findCtrl.dispose();
    _findFocus.dispose();
    _composer.removeListener(_onComposerChanged);
    _composer.dispose();
    _composerFocus.dispose();
    _answerCtrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _trackScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    _atBottom = pos.pixels >= pos.maxScrollExtent - 120;
  }

  Future<void> _load({bool initial = false}) async {
    if (initial) setState(() => _loading = true);
    try {
      final run = await widget.api.runDetail(widget.runId);
      if (!mounted) return;
      final modelLine = await _safeModelLine();
      final agentName = await _safeAgentName();
      final approvals = run.status == 'awaiting_approval'
          ? await _safeRunApprovals()
          : <Approval>[];
      if (!mounted) return;
      setState(() {
        _offline = false;
        _run = run;
        _pending.clear();
        _messages
          ..clear()
          ..addAll(run.transcript);
        _modelLine = modelLine;
        _agentName = agentName;
        _runApprovals = approvals;
        _error = null;
        _loading = false;
      });
      _syncPolling(run.status);
      _syncLiveClock(run.status);
      unawaited(_loadTodos());
      _resolveContextLimit();
      if (initial) _jumpToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        // With a transcript already on screen, a failed refresh is an
        // offline state, not a dead screen.
        if (_run != null) {
          _offline = true;
        } else {
          _error = e.toString();
        }
        _loading = false;
      });
    }
  }

  Future<List<Approval>> _safeRunApprovals() async {
    try {
      final all = await widget.api.approvals();
      return all.where((a) => a.runId == widget.runId).toList();
    } catch (_) {
      return [];
    }
  }

  /// `provider · model · effort` from the `[model]` config section; null
  /// when unreadable (the header falls back to the run's own fields).
  /// Effort is the `[model].reasoning` level, shown only when set and
  /// not "off".
  Future<String?> _safeModelLine() async {
    try {
      final doc = await widget.api.getConfig();
      final m = doc.values['model'];
      if (m is Map) {
        final p = m['provider']?.toString();
        final mod = m['model']?.toString();
        final reasoning = m['reasoning']?.toString();
        final parts = [
          if (p != null && p.isNotEmpty) p,
          if (mod != null && mod.isNotEmpty) mod,
          if (reasoning != null && reasoning.isNotEmpty && reasoning != 'off')
            reasoning,
        ];
        if (parts.isNotEmpty) return parts.join(' · ');
      }
    } catch (_) {}
    return null;
  }

  /// Active agent/profile name for the chat labels; 'Pantheon' when the
  /// config is unreadable or no agent is selected.
  Future<String> _safeAgentName() async {
    try {
      final doc = await widget.api.getConfig();
      final name = doc.activeAgent;
      if (name != null && name.isNotEmpty) return name;
    } catch (_) {}
    return 'Pantheon';
  }

  /// Resolve the context limit once per provider/model pair. The
  /// catalog endpoint does live discovery, so never call it per poll.
  Future<void> _resolveContextLimit() async {
    try {
      final doc = await widget.api.getConfig();
      final m = doc.values['model'];
      if (m is! Map) return;
      final provider = m['provider']?.toString() ?? '';
      final model = m['model']?.toString() ?? '';
      final key = '$provider/$model';
      if (key == _contextLimitKey) return;
      _contextLimitKey = key;
      final limit = await widget.api.contextLimitFor(provider, model);
      if (mounted) setState(() => _contextLimit = limit);
    } catch (_) {
      // Unknown limit: the meter shows reported tokens only.
    }
  }

  Future<void> _loadPinnedMessages() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final saved = sp.getStringList('pinned_msgs_${widget.runId}') ?? [];
      if (mounted && saved.isNotEmpty) {
        setState(() => _pinnedMessages.addAll(saved));
      }
    } catch (_) {}
  }

  Future<void> _loadSuggestions() async {
    try {
      final ideas = await widget.api.ideas();
      if (!mounted) return;
      setState(() =>
          _suggestedIdeas = ideas.where((i) => i.isPending).take(3).toList());
    } catch (_) {
      // No suggestions is a fine state; never block the chat on ideas.
    }
  }

  Future<void> _loadTodos() async {
    try {
      final todos = await widget.api.getTodos(widget.runId);
      if (mounted) setState(() => _todos = todos);
    } catch (_) {}
  }

  void _openVoice() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => VoiceScreen(api: widget.api)),
    );
  }

  void _openPalette() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CommandPaletteScreen(
          api: widget.api,
          pendingApprovals: widget.pendingApprovals,
          onRunCommand: (cmd) => _runSlash(cmd),
          settings: [
            PaletteSetting(
              title: 'Models',
              subtitle: 'Provider, fallbacks, approval mode, keys',
              icon: Icons.smart_toy_outlined,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ModelsScreen(api: widget.api))),
            ),
            PaletteSetting(
              title: 'Voice',
              subtitle: 'Live mode, STT and TTS providers',
              icon: Icons.mic_outlined,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => VoiceSettingsScreen(api: widget.api))),
            ),
            PaletteSetting(
              title: 'Health',
              subtitle: 'System status and diagnostics',
              icon: Icons.monitor_heart_outlined,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => HealthScreen(api: widget.api))),
            ),
            PaletteSetting(
              title: 'Configs',
              subtitle: 'config.toml editor and schema',
              icon: Icons.tune_rounded,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ConfigScreen(api: widget.api))),
            ),
          ],
        ),
      ),
    );
  }

  void _openCommitSheet() {
    showCommitSheet(
      context,
      api: widget.api,
      onSendMessage: _sendPlain,
    );
  }

  /// Send a composed message (commit request) without touching the
  /// composer draft. Queues behind a live turn instead of failing.
  Future<void> _sendPlain(String text) async {
    final run = _run;
    if (run == null) throw StateError('Session not loaded yet.');
    final optimistic = TranscriptItem(
        type: 'message',
        role: 'user',
        content: text,
        tsMs: DateTime.now().millisecondsSinceEpoch);
    _addOptimistic(optimistic);
    _animateToBottom();
    try {
      final result = await widget.api
          .sendRunMessage(run.id, text, queue: _isLive(run.status));
      if (result.queued && mounted) {
        toast(context, 'Queued, sends when the turn settles.');
      }
      _ensurePolling();
      await _pollOnce();
    } catch (e) {
      if (mounted) _removeOptimistic(optimistic);
      rethrow;
    }
  }

  /// Retry the last turn on a failed run (`POST /api/runs/:id/retry`).
  Future<void> _retryTurn() async {
    if (_retryingTurn) return;
    setState(() => _retryingTurn = true);
    try {
      await widget.api.retryRun(widget.runId);
      if (!mounted) return;
      toast(context, 'Retrying the last turn.');
      _ensurePolling();
      await _pollOnce();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _retryingTurn = false);
    }
  }

  Future<void> _continueTurn() async {
    try {
      await widget.api.continueTurn(widget.runId);
      if (!mounted) return;
      toast(context, 'Continuing from where it left off.');
      _ensurePolling();
      await _pollOnce();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  void _openContextSheet() {
    final run = _run;
    if (run == null) return;
    showContextSheet(
      context,
      run: run,
      contextLimit: _contextLimit,
      compacting: _compressing,
      onCompact: (focus) => _slashCompress(focus: focus),
    );
  }

  Future<void> _refreshRunApprovals() async {
    try {
      final mine = await _safeRunApprovals();
      if (!mounted) return;
      setState(() => _runApprovals = mine);
    } catch (_) {}
  }

  /// Poll cadence while a turn is live.
  static const _pollInterval = Duration(seconds: 3);

  /// Start the periodic poller if it isn't already running.
  void _ensurePolling() {
    _poll ??= Timer.periodic(_pollInterval, (_) => _pollOnce());
  }

  void _syncPolling(String status) {
    final live = _isLive(status);
    if (live) {
      _ensurePolling();
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  /// Fetch the latest detail and reconcile the transcript.
  Future<void> _pollOnce() async {
    if (!mounted) return;
    try {
      final run = await widget.api.runDetail(widget.runId);
      if (!mounted) return;
      if (_offline) setState(() => _offline = false);
      final wasLive = _isLive(_run?.status ?? '');
      final grew = _syncMessages(run.transcript);
      // Always take the fresh run: the queued chip, mode pills, and
      // context meter read from _run, not just its status.
      setState(() => _run = run);
      _syncLiveClock(run.status);
      // Turn settled: haptic + auto-drain the oldest queued message,
      // whoever parked it (this screen, another screen, or another
      // device). The server pops the head of its FIFO queue on the
      // idle send, so the rest stay queued.
      if (wasLive && !_isLive(run.status)) {
        _haptic(HapticFeedback.lightImpact);
        // Alertable event: run completed / failed. The delivery path
        // consults the stored notification prefs (master, event toggle,
        // quiet hours, per-session mute) before showing anything.
        final settled = run.status;
        if (settled == 'completed' || settled == 'failed') {
          final label = run.displayTitle;
          final failed = settled == 'failed';
          unawaited(NotificationService.instance.notify(
            event: failed
                ? NotificationService.eventRunFailed
                : NotificationService.eventRunCompleted,
            sessionId: widget.runId,
            title: failed ? 'Run failed' : 'Run completed',
            body: '$label ${failed ? 'failed' : 'finished'}.',
          ));
        }
      }
      if (wasLive && !_isLive(run.status)) {
        final queue = run.queuedMessages;
        if (queue.isEmpty) {
          _queuedByMe = 0;
        } else {
          // Attempt the drain; on failure _drainQueueText keeps the
          // poller alive (turn-in-flight) so the next settle retries.
          if (await _drainQueueText(queue.first) && _queuedByMe > 0) {
            _queuedByMe--;
          }
          return;
        }
      }
      // Alertable event: freshly parked on approval, edge-triggered
      // so the poller fires it once per parking, not once per tick.
      final parked = run.status == 'awaiting_approval';
      // Refresh before notifying: the shade buttons need the approval
      // id, and the inline banner below reads the same list.
      if (parked) {
        await _refreshRunApprovals();
      } else if (_runApprovals.isNotEmpty) {
        setState(() => _runApprovals = []);
      }
      if (parked && !_wasParked) {
        final label = run.displayTitle;
        // shortcut: the buttons decide the first parked approval, move
        // to one notification per approval if a run parks several.
        unawaited(NotificationService.instance.notify(
          event: NotificationService.eventApprovalParked,
          sessionId: widget.runId,
          approvalId: _runApprovals.isEmpty ? null : _runApprovals.first.id,
          title: 'Approval needed',
          body: '$label is parked waiting for your decision.',
        ));
      }
      _wasParked = parked;
      _syncPolling(run.status);
      if (grew && _atBottom) _animateToBottom();
    } catch (_) {
      // Polling keeps retrying; say so instead of going quiet.
      if (mounted && !_offline) setState(() => _offline = true);
    }
  }

  static String _msgKey(TranscriptItem t) => '${t.role}|${t.type}|${t.content}';

  /// Reconcile [_messages] with the server transcript: drop optimistic
  /// items the server has admitted, keep the rest on top. Returns true
  /// when the visible list grew (new server items arrived).
  ///
  /// Admission is counted per key, not just keyed: two identical rapid
  /// messages share one [_msgKey], so each admitted occurrence retracts
  /// exactly one pending bubble instead of all of them at once.
  bool _syncMessages(List<TranscriptItem> fresh) {
    final admitted = <String, int>{};
    for (final t in fresh) {
      final k = _msgKey(t);
      admitted[k] = (admitted[k] ?? 0) + 1;
    }
    _pending.removeWhere((t) {
      final k = _msgKey(t);
      final n = admitted[k] ?? 0;
      if (n > 0) {
        admitted[k] = n - 1;
        return true;
      }
      return false;
    });
    final merged = [...fresh, ..._pending];
    final cur = _messages;
    final same = merged.length == cur.length &&
        Iterable.generate(merged.length).every((i) =>
            merged[i].role == cur[i].role &&
            merged[i].type == cur[i].type &&
            merged[i].content == cur[i].content &&
            merged[i].uiId == cur[i].uiId &&
            merged[i].uiRevision == cur[i].uiRevision);
    if (same) return false;
    final grew = merged.length > cur.length;
    setState(() {
      _messages
        ..clear()
        ..addAll(merged);
    });
    return grew;
  }

  void _addOptimistic(TranscriptItem t) {
    _pending.add(t);
    setState(() => _messages.add(t));
  }

  void _removeOptimistic(TranscriptItem t) {
    _failedSends.remove(t);
    _pending.remove(t);
    setState(() => _messages.remove(t));
  }

  /// Send the oldest queued message as a normal turn now that the run
  /// settled. Returns true when the turn started. The server pops the
  /// head of its FIFO queue on the idle send, so the rest stay queued ,
  /// never clear the whole queue here.
  Future<bool> _drainQueueText(String text) async {
    try {
      await widget.api.sendRunMessage(widget.runId, text);
      _ensurePolling();
      await _pollOnce();
      return true;
    } on PantheonTurnInFlightException {
      // A new turn started before we drained; keep polling so the next
      // settle retries.
      _ensurePolling();
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _send() async {
    final raw = _composer.text.trim();
    final ids = _attachments
        .where((a) => a.record != null)
        .map((a) => a.record!.id)
        .toList();
    if ((raw.isEmpty && ids.isEmpty) || _sending) return;
    if (_attachments.any((a) => a.uploading)) {
      toast(context, 'Waiting for uploads to finish...');
      return;
    }
    _haptic(HapticFeedback.mediumImpact);
    // `//` escapes the slash-command prefix: `//deploy` sends a literal
    // `/deploy` as chat text instead of running a command.
    final escaped = raw.startsWith('//');
    if (raw.startsWith('/') && !escaped) {
      _composer.clear();
      await _runSlash(raw);
      return;
    }
    final text = escaped ? raw.substring(1) : raw;
    final messageText = text.isEmpty
        ? '(shared ${ids.length} attachment${ids.length == 1 ? '' : 's'})'
        : text;
    final run = _run;
    if (run == null || !_canChat(run.status)) return;
    if (_isLive(run.status)) {
      // Keyboard-submit path while a turn is in flight (the button
      // itself stops on tap): offer the full in-flight sheet so a typed
      // draft can be steered or queued instead of dropped.
      await _stopSheet();
      return;
    }
    setState(() => _sending = true);
    // The composer keeps its draft until the send succeeds: on failure
    // the user gets their text back instead of losing it.
    final optimistic = TranscriptItem(
        type: 'message',
        role: 'user',
        content: messageText,
        tsMs: DateTime.now().millisecondsSinceEpoch);
    _addOptimistic(optimistic);
    _animateToBottom();
    try {
      final result = await widget.api.sendRunMessage(
        run.id,
        messageText,
        attachments: ids,
      );
      // Success: the draft and the staged attachments are on their way.
      if (mounted) {
        setState(() {
          _composer.clear();
          _attachments.clear();
        });
      }
      if (result.queued || result.steered) {
        _queuedByMe++;
        if (!mounted) return;
        toast(
            context,
            result.steered
                ? 'Steering the running turn...'
                : 'Queued, sends when the turn settles.');
      }
      // Pull the authoritative transcript right away, and make sure the
      // poller is running: a settled session just reopened, so replies
      // stream in from here.
      _ensurePolling();
      await _pollOnce();
    } on PantheonTurnInFlightException {
      // Lost the idle→busy race between the check above and the send:
      // the run really is busy, so offer the same stop sheet.
      if (!mounted) return;
      _removeOptimistic(optimistic);
      await _stopSheet();
    } catch (e) {
      if (!mounted) return;
      // Not delivered: keep the bubble with Resend/Edit. The draft
      // also stays in the composer, so nothing the user typed is lost.
      setState(() => _failedSends[optimistic] = ids);
      _haptic(HapticFeedback.heavyImpact);
      toastError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// In-flight task controls: exactly three actions, Stop current task
  /// (red, destructive hard stop), Steer current task (redirects the
  /// running turn with the composer's draft), Queue for next turn
  /// (parks the draft behind the running turn). Queue/steer need a
  /// draft and a genuinely running turn (a parked run 409s message
  /// sends until its approval is decided).
  Future<void> _stopSheet() async {
    final raw = _composer.text.trim();
    final ids = _attachments
        .where((a) => a.record != null)
        .map((a) => a.record!.id)
        .toList();
    final hasDraft = raw.isNotEmpty || ids.isNotEmpty;
    final canQueue = hasDraft && _run?.status == 'running';
    // Same draft normalization as [_send]: `//` unescapes, and an
    // attachments-only draft gets a placeholder line.
    final escaped = raw.startsWith('//');
    final text = escaped ? raw.substring(1) : raw;
    final messageText = text.isEmpty
        ? '(shared ${ids.length} attachment${ids.length == 1 ? '' : 's'})'
        : text;
    final choice = await showPSheet<String>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Text('Task in flight', style: PT.sectionTitle),
              const SizedBox(height: 8),
              Text(
                  'Stop the model, redirect it, or park this message behind it.',
                  style: PT.small),
              const SizedBox(height: 20),
              _DangerSheetButton(
                label: 'Stop current task',
                onTap: () => Navigator.pop(context, 'stop'),
              ),
              const SizedBox(height: 12),
              TonalButton(
                label: 'Pause at next step',
                onTap: () => Navigator.pop(context, 'pause'),
              ),
              const SizedBox(height: 12),
              Opacity(
                opacity: canQueue ? 1 : 0.4,
                child: TonalButton(
                  label: 'Steer current task',
                  onTap:
                      canQueue ? () => Navigator.pop(context, 'steer') : null,
                ),
              ),
              const SizedBox(height: 12),
              Opacity(
                opacity: canQueue ? 1 : 0.4,
                child: TonalButton(
                  label: 'Queue for next turn',
                  onTap:
                      canQueue ? () => Navigator.pop(context, 'queue') : null,
                ),
              ),
              if (!canQueue) ...[
                const SizedBox(height: 12),
                Text(
                  hasDraft
                      ? 'Queue and steer need a running turn.'
                      : 'Type a message to steer or queue it.',
                  style: PT.meta,
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'stop':
        await _hardStopTurn();
      case 'pause':
        await _pauseRun();
      case 'queue':
      case 'steer':
        await _queueOrSteer(choice == 'steer', messageText, ids);
    }
  }

  /// Hard stop: force-terminates the in-flight turn process. Unlike
  /// [_stopTurn] (cooperative), this does not wait for a checkpoint.
  /// The button state comes back from the server afterwards, never
  /// assumed.
  Future<void> _hardStopTurn() async {
    _haptic(HapticFeedback.heavyImpact);
    try {
      await widget.api.killRun(widget.runId);
    } catch (e) {
      if (!mounted) return;
      toastError(context, e);
      return;
    }
    if (!mounted) return;
    toast(context, 'Stopped.');
    _ensurePolling();
    await _pollOnce();
  }

  /// Queue or steer the composer's draft behind/into the running turn.
  Future<void> _queueOrSteer(
      bool steer, String text, List<String> attachments) async {
    if (!mounted) return;
    setState(() => _sending = true);
    final optimistic =
        TranscriptItem(type: 'message', role: 'user', content: text);
    _addOptimistic(optimistic);
    try {
      final result = await widget.api.sendRunMessage(widget.runId, text,
          queue: true, steer: steer, attachments: attachments);
      // Steer wipes the server queue and parks just this message; a
      // plain queue appends behind what's already waiting.
      _queuedByMe = result.steered ? 1 : _queuedByMe + 1;
      // The draft and staged attachments are now queued/steered with the
      // message: clear them so a later send can't attach them twice.
      if (mounted) {
        setState(() {
          _composer.clear();
          _attachments.clear();
        });
      }
      if (!mounted) return;
      toast(
          context,
          result.steered
              ? 'Steering the running turn...'
              : 'Queued, sends when the turn settles.');
      _ensurePolling();
      await _pollOnce();
    } on PantheonTurnInFlightException {
      if (mounted) _removeOptimistic(optimistic);
    } catch (e) {
      if (!mounted) return;
      // Not delivered: keep the bubble with Resend/Edit. The draft
      // also stays in the composer, so nothing the user typed is lost.
      setState(() => _failedSends[optimistic] = attachments);
      _haptic(HapticFeedback.heavyImpact);
      toastError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Answer a parked `ask_user` question and resume the turn.
  Future<void> _answerInput(String callId) async {
    if (_answering) return;
    final answer = _answerCtrl.text.trim();
    if (answer.isEmpty) return;
    _answering = true;
    _answerCtrl.clear();
    final optimistic =
        TranscriptItem(type: 'message', role: 'user', content: answer);
    _addOptimistic(optimistic);
    _animateToBottom();
    final question = _run?.pendingInput
            .where((pi) => pi.callId == callId)
            .firstOrNull
            ?.question ??
        '';
    try {
      await widget.api.answerInput(widget.runId, callId, answer);
      if (mounted && question.isNotEmpty) {
        setState(() => _answered.add((question, answer)));
      }
      _ensurePolling();
      await _pollOnce();
    } catch (e) {
      if (!mounted) return;
      _removeOptimistic(optimistic);
      toastError(context, e);
    } finally {
      _answering = false;
    }
  }

  Future<void> _decideApproval(Approval a, bool grant, {String? mode}) async {
    if (_decidingApprovals.contains(a.id)) return;
    setState(() => _decidingApprovals.add(a.id));
    try {
      await widget.api.decideApproval(a.id, grant, mode: mode);
      if (!mounted) return;
      toast(context, grant ? _grantToast(mode) : 'Denied.');
      await _refreshApprovalsBadge();
      await _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _decidingApprovals.remove(a.id));
    }
  }

  String _grantToast(String? mode) => switch (mode) {
        'session' => 'Granted for this session.',
        'always' => 'Granted, won\'t ask for this again.',
        _ => 'Granted, resuming.',
      };

  /// Keep the Approvals tab badge honest after an inline decision: the
  /// badge only refreshes on Home/Approvals screen loads otherwise.
  Future<void> _refreshApprovalsBadge() async {
    final notifier = widget.pendingApprovals;
    if (notifier == null) return;
    try {
      final all = await widget.api.approvals();
      if (!mounted) return;
      notifier.value = all.length;
    } catch (_) {}
  }

  Future<void> _stopTurn() async {
    try {
      await widget.api.cancelRun(widget.runId);
      if (!mounted) return;
      toast(context, 'Stopping...');
      await _pollOnce();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _pauseRun() async {
    try {
      final status = await widget.api.pauseRun(widget.runId);
      if (!mounted) return;
      toast(context,
          status == 'paused' ? 'Paused.' : 'Pausing at the next step...');
      _ensurePolling();
      await _pollOnce();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _resumeRun() async {
    try {
      await widget.api.resumeRun(widget.runId);
      if (!mounted) return;
      toast(context, 'Resuming...');
      _ensurePolling();
      await _pollOnce();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _setMode(String mode) async {
    if (_run?.mode == mode) return;
    try {
      final effective = await widget.api.setRunMode(widget.runId, mode);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      toast(
          context,
          effective == 'plan'
              ? 'Plan mode, $_agentName proposes, you approve.'
              : 'Build mode.');
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Drop every queued message. The optimistic bubbles (if any) are
  /// retracted by the [_load] below, which reconciles from the server.
  Future<void> _clearQueue() async {
    final ok = await confirmAction(
      context,
      title: 'Clear queued messages?',
      body: 'Every message waiting behind the current turn will be dropped.',
      confirmLabel: 'Clear queue',
      destructive: true,
    );
    if (!ok) return;
    try {
      await widget.api.clearQueue(widget.runId);
      _queuedByMe = 0;
      if (!mounted) return;
      toast(context, 'Queue cleared.');
      await _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Tap the queue header to send the oldest queued message now. The
  /// server pops the head of its FIFO queue on the idle send, so the
  /// rest stay queued, never clear the whole queue here.
  Future<void> _drainQueue() async {
    final queue = _run?.queuedMessages ?? [];
    if (queue.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await widget.api.sendRunMessage(widget.runId, queue.first);
      if (_queuedByMe > 0) _queuedByMe--;
      _ensurePolling();
      await _pollOnce();
    } on PantheonTurnInFlightException {
      if (mounted) toast(context, 'A turn started, still queued.');
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Edit one queued message in place. The run is reloaded from the
  /// server afterwards so index shifts can never desync the list.
  Future<void> _editQueueItem(int index, String current) async {
    final ctrl = TextEditingController(text: current);
    var busy = false;
    final saved = await showPSheet<bool>(
      context,
      StatefulBuilder(
        builder: (ctx, setSheet) {
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                  20, 8, 20, 24 + MediaQuery.of(ctx).viewInsets.bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHandle(),
                  const SizedBox(height: 8),
                  Text('Edit queued message', style: PT.sectionTitle),
                  const SizedBox(height: 4),
                  Text('It stays queued until the turn settles.',
                      style: PT.meta),
                  const SizedBox(height: 16),
                  TextField(
                    controller: ctrl,
                    style: PT.body,
                    maxLines: 5,
                    minLines: 2,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: 'Message text',
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: TonalButton(
                            label: 'Cancel',
                            onTap: () => Navigator.pop(ctx, false)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: GradientButton(
                          label: busy ? 'Saving...' : 'Save',
                          onTap: busy
                              ? null
                              : () async {
                                  final text = ctrl.text.trim();
                                  if (text.isEmpty) {
                                    toast(ctx, 'Message can\'t be empty.');
                                    return;
                                  }
                                  setSheet(() => busy = true);
                                  try {
                                    await widget.api.editQueueItem(
                                        widget.runId, index, text);
                                    if (ctx.mounted) Navigator.pop(ctx, true);
                                  } catch (e) {
                                    setSheet(() => busy = false);
                                    if (ctx.mounted) toastError(ctx, e);
                                  }
                                },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    ctrl.dispose();
    if (saved == true && mounted) {
      toast(context, 'Queued message updated.');
      await _load();
    }
  }

  /// Delete one queued message after a confirm. The run is reloaded
  /// from the server afterwards so index shifts stay correct.
  /// Delete a queued message with a 6s undo receipt (design 79):
  /// Undo re-queues the same text behind the running turn.
  Future<void> _deleteQueueItem(int index) async {
    final queue = _run?.queuedMessages ?? const <String>[];
    final text = index < queue.length ? queue[index] : null;
    try {
      await widget.api.deleteQueueItem(widget.runId, index);
      if (!mounted) return;
      if (text != null && text.isNotEmpty) {
        toastUndo(context, 'Queued message deleted.', onUndo: () async {
          try {
            await widget.api.sendRunMessage(widget.runId, text, queue: true);
            if (mounted) await _load();
          } catch (e) {
            if (mounted) toastError(context, e);
          }
        });
      } else {
        toast(context, 'Queued message deleted.');
      }
      await _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _openTodosSheet() async {
    await showTodosSheet(context, widget.api, widget.runId);
    if (mounted) await _load();
  }

  // ------------------------------------------------------------------
  // Slash commands
  // ------------------------------------------------------------------

  Future<void> _runSlash(String text) async {
    final rest = text.substring(1);
    final space = rest.indexOf(RegExp(r'\s'));
    final cmd = (space < 0 ? rest : rest.substring(0, space)).toLowerCase();
    final arg = (space < 0 ? '' : rest.substring(space + 1)).trim();
    switch (cmd) {
      case 'new':
        await _slashNew();
        break;
      case 'title':
        await _slashTitle(arg);
        break;
      case 'model':
        await _slashModel();
        break;
      case 'reasoning':
        await _slashReasoning(arg);
        break;
      case 'todos':
        await _openTodosSheet();
        break;
      case 'compress':
        await _slashCompress();
        break;
      case 'export':
        await _slashExport();
        break;
      case 'fork':
        await _slashFork(arg);
        break;
      case 'cancel':
        await _stopTurn();
        break;
      case 'mode':
        await _slashMode(arg);
        break;
      case 'clear':
        await _clearQueue();
        break;
      case 'help':
        await _slashHelp();
        break;
      default:
        await _slashDispatcher.dispatch(cmd, arg);
    }
  }

  // ------------------------------------------------------------------
  // SlashCommandHost: UI effects for the slash-command dispatcher.
  // ------------------------------------------------------------------

  @override
  PantheonApi get api => widget.api;

  @override
  List<ChatCommand> get slashCommands => _slashList;

  @override
  void showToast(String message) {
    if (mounted) toast(context, message);
  }

  @override
  void showError(Object e) {
    if (mounted) toastError(context, e);
  }

  @override
  Future<void> openApprovals() async {
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ApprovalsScreen(
          api: widget.api,
          pendingApprovals: widget.pendingApprovals ?? ValueNotifier(0),
        ),
      ),
    );
  }

  @override
  Future<void> openTeams() async {
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ExpertsScreen(api: widget.api)),
    );
  }

  @override
  Future<void> openSessions() async {
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SessionsScreen(
            api: widget.api, pendingApprovals: widget.pendingApprovals),
      ),
    );
  }

  @override
  Future<void> openRun(String id) async {
    if (!mounted) return;
    _openRun(id);
  }

  @override
  Future<void> openSwarm(String swarmId) async {
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SwarmScreen(api: widget.api, initialSwarmId: swarmId),
      ),
    );
  }

  @override
  Future<void> showStatsSheet(UsageStats stats) async {
    if (!mounted) return;
    await showPSheet<void>(context, _SlashStatsSheet(stats: stats));
  }

  /// `/steer <text>`: redirect the running turn (the same in-app steer
  /// path as the in-flight sheet); a normal message when idle.
  @override
  Future<void> steerSend(String text) async {
    final run = _run;
    if (run != null && _isLive(run.status)) {
      await _queueOrSteer(true, text, const []);
      return;
    }
    _composer.text = text;
    await _send();
  }

  @override
  Future<String?> promptFor(String title, {bool allowEmpty = false}) {
    if (!mounted) return Future.value();
    return promptText(context, title: title, allowEmpty: allowEmpty);
  }

  @override
  List<SlashChatMessage> get chatMessages => [
        for (final m in _messages)
          SlashChatMessage(role: m.role, content: m.content),
      ];

  @override
  Future<void> copyText(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  /// `/team <id> [task]`: `POST /api/teams/:id/use` and open the
  /// spawned session, with the team chip above the composer.
  @override
  Future<void> useTeam(String id, String? task) async {
    try {
      final res = await widget.api.useTeamFull(id, task: task);
      String? pick(List<String> keys) {
        for (final k in keys) {
          final v = res[k]?.toString();
          if (v != null && v.isNotEmpty) return v;
        }
        return null;
      }

      // run_id is the lead's coordination run, the user-facing session.
      final sessionId = pick(['run_id', 'swarm_id', 'session_id', 'id']);
      if (sessionId == null) {
        if (mounted) {
          toast(context, 'The team endpoint returned no session id.');
        }
        return;
      }
      if (!mounted) return;
      Navigator.of(context).push(
        buildDetailRoute(SessionDetailScreen(
          api: widget.api,
          runId: sessionId,
          attachedName: id,
          attachedIcon: Icons.groups_outlined,
          pendingApprovals: widget.pendingApprovals,
          swarmId: res['swarm_id']?.toString(),
        )),
      );
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  // ------------------------------------------------------------------
  // SlashCommandHost: run-control effects for the dispatcher.
  // ------------------------------------------------------------------

  @override
  String get runId => widget.runId;

  @override
  Future<bool> confirm(String title, String body,
      {String confirmLabel = 'Confirm', bool destructive = false}) {
    if (!mounted) return Future.value(false);
    return confirmAction(context,
        title: title,
        body: body,
        confirmLabel: confirmLabel,
        destructive: destructive);
  }

  @override
  void setComposerText(String text) {
    if (mounted) _composer.text = text;
  }

  /// Remove the last user turn (the trailing user message and
  /// everything after it) from the local view. The next poll
  /// reconciles against the server anyway; this is for immediacy.
  @override
  void hideLastTurn() {
    if (!mounted) return;
    final i = _messages.lastIndexWhere((m) => m.role == 'user');
    if (i < 0) return;
    setState(() {
      final removed = _messages.sublist(i);
      _messages.removeRange(i, _messages.length);
      _pending.removeWhere(removed.contains);
    });
  }

  @override
  void clearTranscriptView() {
    if (!mounted) return;
    setState(() {
      _messages.clear();
      _pending.clear();
    });
  }

  /// Turns are counted by user messages (1-based), matching the
  /// server's turn numbering. Everything from the (turnNo+1)-th user
  /// message onward is dropped from the local view.
  @override
  void hideTurnsAfter(int turnNo) {
    if (!mounted) return;
    var seen = 0;
    int? cutAt;
    for (var k = 0; k < _messages.length; k++) {
      if (_messages[k].role == 'user') {
        seen++;
        if (seen > turnNo) {
          cutAt = k;
          break;
        }
      }
    }
    if (cutAt == null) return;
    final cut = cutAt;
    setState(() {
      final removed = _messages.sublist(cut);
      _messages.removeRange(cut, _messages.length);
      _pending.removeWhere(removed.contains);
    });
  }

  @override
  Future<void> showCheckpointsSheet(List<Checkpoint> checkpoints) async {
    if (!mounted) return;
    await showPSheet<void>(
      context,
      _SlashCheckpointsSheet(
        checkpoints: checkpoints,
        sessionTitle: _run?.displayTitle ?? 'Session',
        onRestore: (c) async {
          final ok = await confirmAction(
            context,
            title: 'Restore "${c.name}"?',
            body: 'The conversation rewinds to turn ${c.turnNo}. '
                'Turns after it are hidden from this chat. '
                'This asks first and says exactly what it overwrites.',
            confirmLabel: 'Restore',
            destructive: true,
          );
          if (!ok || !mounted) return false;
          try {
            final res =
                await widget.api.restoreCheckpoint(widget.runId, c.name);
            if (!mounted) return false;
            hideTurnsAfter(res.rewoundToTurn);
            toast(context, 'Restored "${res.name}".');
            await _load();
            return true;
          } catch (e) {
            if (mounted) toastError(context, e);
            return false;
          }
        },
        onUndoLastTurn: () async {
          final ok = await confirmAction(
            context,
            title: 'Undo last turn?',
            body: 'The last turn is dropped and your message is '
                'restored as a draft. The reply stays readable in '
                'history.',
            confirmLabel: 'Undo last turn',
            destructive: true,
          );
          if (!ok || !mounted) return false;
          try {
            final res = await widget.api.rewindRun(widget.runId);
            if (!mounted) return false;
            if (res.draft.isNotEmpty) {
              setState(() => _composer.text = res.draft);
            }
            toast(context, 'Last turn undone.');
            await _load();
            return true;
          } catch (e) {
            if (mounted) toastError(context, e);
            return false;
          }
        },
      ),
    );
  }

  @override
  Future<void> showBackgroundTasksSheet(List<BackgroundTask> tasks) async {
    if (!mounted) return;
    await showPSheet<void>(
        context, _SlashBackgroundTasksSheet(tasks: tasks, api: widget.api));
  }

  @override
  Future<void> showBackgroundTaskSheet(BackgroundTask task) async {
    if (!mounted) return;
    await showPSheet<void>(context, _SlashBackgroundTaskSheet(task: task));
  }

  /// `/new`: open the shared new-chat sheet, which pushes the created
  /// session's detail view itself.
  Future<void> _slashNew() async {
    await showNewChatSheet(context, widget.api, agentName: _agentName);
  }

  Future<void> _slashTitle(String arg) async {
    final title = arg.isNotEmpty
        ? arg
        : await promptText(context,
            title: 'Rename session', initial: _run?.title);
    if (title == null || title.isEmpty || !mounted) return;
    try {
      await widget.api.renameRun(widget.runId, title);
      await _load();
      if (!mounted) return;
      toast(context, 'Renamed.');
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Switch the default model (same semantics as runtime `/model`: it edits
  /// the global `[model]` section).
  Future<void> _slashModel() async {
    String provider = '';
    String model = '';
    try {
      final doc = await widget.api.getConfig();
      final m = doc.values['model'];
      if (m is Map) {
        provider = m['provider']?.toString() ?? '';
        model = m['model']?.toString() ?? '';
      }
    } catch (_) {}
    if (!mounted) return;
    final pCtrl = TextEditingController(text: provider);
    final mCtrl = TextEditingController(text: model);
    var busy = false;
    try {
      final saved = await showPSheet<bool>(
        context,
        StatefulBuilder(
          builder: (ctx, setSheet) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                    20, 8, 20, 24 + MediaQuery.of(ctx).viewInsets.bottom),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SheetHandle(),
                    const SizedBox(height: 8),
                    Text('Default model', style: PT.sectionTitle),
                    const SizedBox(height: 4),
                    Text(
                        'Switches the global [model] default, like /model in the runtime.',
                        style: PT.meta),
                    const SizedBox(height: 16),
                    TextField(
                      controller: pCtrl,
                      style: PT.body,
                      decoration: InputDecoration(
                        labelText: 'Provider',
                        hintText: 'openai',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: mCtrl,
                      style: PT.body,
                      decoration: InputDecoration(
                        labelText: 'Model',
                        hintText: 'gpt-4o-mini',
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: TonalButton(
                              label: 'Cancel',
                              onTap: () => Navigator.pop(ctx, false)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: GradientButton(
                            label: busy ? 'Saving...' : 'Save',
                            onTap: busy
                                ? null
                                : () async {
                                    setSheet(() => busy = true);
                                    try {
                                      await widget.api.putConfig({
                                        'model.provider': pCtrl.text.trim(),
                                        'model.model': mCtrl.text.trim(),
                                      });
                                      if (ctx.mounted) {
                                        Navigator.pop(ctx, true);
                                      }
                                    } catch (e) {
                                      if (ctx.mounted) {
                                        setSheet(() => busy = false);
                                        toastError(ctx, e);
                                      }
                                    }
                                  },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
      if (saved == true && mounted) {
        toast(context, 'Default model switched.');
        await _load();
      }
    } finally {
      pCtrl.dispose();
      mCtrl.dispose();
    }
  }

  static const _reasoningLevels = {
    'off',
    'minimal',
    'low',
    'medium',
    'high',
    'xhigh',
    'max'
  };

  /// runtime `/reasoning` persists to `[model]`; "off" clears the key.
  Future<void> _slashReasoning(String arg) async {
    final level = arg.toLowerCase();
    if (!_reasoningLevels.contains(level)) {
      if (mounted) {
        toast(
            context, 'Usage: /reasoning off|minimal|low|medium|high|xhigh|max');
      }
      return;
    }
    try {
      await widget.api
          .putConfig({'model.reasoning': level == 'off' ? '' : level});
      if (!mounted) return;
      toast(context, 'Reasoning → $level.');
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _slashCompress({String? focus}) async {
    if (_compressing) return;
    setState(() => _compressing = true);
    try {
      final summary = await widget.api.compressRun(widget.runId, focus: focus);
      if (!mounted) return;
      toast(context,
          summary.length > 140 ? '${summary.substring(0, 140)}...' : summary);
      await _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _compressing = false);
    }
  }

  Future<void> _slashExport() async {
    try {
      final bytes = await widget.api.exportRun(widget.runId);
      if (!mounted) return;
      await showExportSheet(context, _run?.displayTitle ?? 'Session', bytes);
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _slashFork(String arg) async {
    int? turn;
    if (arg.isNotEmpty) {
      turn = int.tryParse(arg);
      if (turn == null || turn < 1) {
        if (mounted) toast(context, 'Usage: /fork [turn]');
        return;
      }
    }
    try {
      final forked = await widget.api.forkRun(widget.runId, turn: turn);
      if (!mounted) return;
      toast(context, 'Forked${turn != null ? ' at turn $turn' : ''}.');
      _openRun(forked.id);
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _slashMode(String arg) async {
    final target = arg.toLowerCase();
    if (target == 'plan' || target == 'build') {
      await _setMode(target);
    } else if (arg.isEmpty) {
      await _setMode(_run?.mode == 'plan' ? 'build' : 'plan');
    } else if (mounted) {
      toast(context, 'Usage: /mode [plan|build]');
    }
  }

  Future<void> _slashHelp() {
    return showPSheet<void>(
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
              Text('Slash commands', style: PT.sectionTitle),
              const SizedBox(height: 12),
              for (final c in _slashList)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 104,
                        child: Text('/${c.name}',
                            style: PT.mono.copyWith(color: P.accent)),
                      ),
                      Expanded(child: Text(c.desc, style: PT.small)),
                    ],
                  ),
                ),
              const SizedBox(height: 2),
              Text('Tip: start with // to send a literal leading slash.',
                  style: PT.small.copyWith(color: P.inkMuted)),
            ],
          ),
        ),
      ),
    );
  }

  void _pickSlash(String cmd) {
    _composer.text = '$cmd ';
    _composer.selection =
        TextSelection.fromPosition(TextPosition(offset: _composer.text.length));
  }

  void _openRun(String id) {
    Navigator.of(context).push(
      buildDetailRoute(SessionDetailScreen(
          api: widget.api,
          runId: id,
          pendingApprovals: widget.pendingApprovals)),
    );
  }

  /// agent profile entry: tap the agent avatar in chat to
  /// open the session-scoped activity view for this run.
  void _openAgentActivity() {
    final run = _run;
    if (run == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AgentActivityScreen(run: run, api: widget.api),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _run?.displayTitle ?? 'Session';
    final live = _isLive(_run?.status ?? '');
    final statusWord = _terminalStatusWord(_run?.status);
    final statusFailed = _run?.status == 'failed';
    return Container(
      decoration: BoxDecoration(gradient: P.wash),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          leading: IconButton(
            icon: Icon(Icons.chevron_left_rounded,
                size: 30, color: P.ink, weight: 1.6),
            onPressed: () => Navigator.of(context).pop(),
          ),
          // Conversation-first header: the title (tap to rename) over a
          // compact `Mode · model` line (tap for model + Plan/Build
          // config). Execution metadata lives in Session details, reached
          // from the actions menu, not in a permanent banner.
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: _run == null ? null : () => _slashTitle(''),
                child:
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              GestureDetector(
                onTap: _run == null ? null : _openConfigSheet,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (live) ...[
                      const LiveDot(size: 7),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        _headerLabel(),
                        style:
                            PT.small.copyWith(color: P.inkMuted, fontSize: 12),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (statusWord != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        statusWord,
                        style: PT.small.copyWith(
                          color: statusFailed
                              ? P.err
                              : _run?.status == 'completed'
                                  ? P.ok
                                  : P.inkMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              icon: Icon(Icons.mic_none_rounded, color: P.ink, weight: 1.6),
              tooltip: 'Live voice',
              onPressed: _openVoice,
            ),
            IconButton(
              icon: Icon(Icons.edit_square, color: P.ink, weight: 1.6),
              tooltip: 'New chat',
              onPressed: () =>
                  showNewChatSheet(context, widget.api, agentName: _agentName),
            ),
            IconButton(
              icon: Icon(Icons.more_horiz_rounded, color: P.ink, weight: 1.6),
              tooltip: 'Session actions',
              onPressed: _openActionsPopover,
            ),
          ],
        ),
        body: _loading
            ? _skeleton()
            : _error != null
                ? EmptyState(
                    icon: Icons.cloud_off_outlined,
                    title: 'Couldn\'t load session',
                    body: _error!,
                    ctaLabel: 'Retry',
                    onCta: () => _load(initial: true),
                  )
                : _chatTab(),
      ),
    );
  }

  String get _modeLabel => _run?.mode == 'plan' ? 'Plan' : 'Build';

  /// Header subtitle: mode only, e.g. 'Build'. The profile name
  /// (often 'Default') stays out; run status renders beside it,
  /// green when completed.
  String _headerLabel() => _modeLabel;

  /// Composer chip: provider and model only, no mode text. Mode
  /// swaps by long-pressing the chip or from the config sheet.
  String _configLabel() {
    final m = _modelLine;
    if (m == null || m.isEmpty) return 'Choose model';
    // Model name only, plain and bold in the composer; the provider
    // prefix truncated the name that matters.
    final parts = m.split('·');
    return parts.length > 1 ? parts.sublist(1).join('·').trim() : m;
  }

  /// Session details: metadata, execution stats and the Timeline task
  /// list. The conversation screen stays a pure chat.
  void _openTimeline() {
    final run = _run;
    if (run == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SessionOverviewScreen(
            api: widget.api, run: run, swarmId: widget.swarmId),
      ),
    );
  }

  /// Team conversation for swarm sessions, wrapped in its own Scaffold
  /// (the view itself is a bare content widget).
  void _openTeam() {
    final swarmId = widget.swarmId;
    if (swarmId == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: Icon(Icons.chevron_left_rounded,
                  size: 30, color: P.ink, weight: 1.6),
              onPressed: () => Navigator.of(context).pop(),
            ),
            title: const Text('Team'),
          ),
          body: TeamRunView(
              api: widget.api, swarmId: swarmId, leadRunId: widget.runId),
        ),
      ),
    );
  }

  Widget _modeSegment(String mode, {ValueChanged<String>? onSelect}) {
    final select = onSelect ?? _setMode;
    return Container(
      decoration: BoxDecoration(
        color: P.tonal,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: P.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _modePill('Plan', mode == 'plan', () => select('plan')),
          _modePill('Build', mode != 'plan', () => select('build')),
        ],
      ),
    );
  }

  Widget _modePill(String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: selected ? P.accentSoft : Colors.transparent,
          border: Border.all(
              color: selected ? P.accent : Colors.transparent, width: 1),
        ),
        child: Text(label,
            style: PT.label
                .copyWith(fontSize: 12, color: selected ? P.ink : P.inkMuted)),
      ),
    );
  }

  Widget _chatTab() {
    final run = _run;
    final chatBg = AppPreferences.instance.chatBg.value;
    final bg = switch (chatBg) {
      'tinted' => P.accentSoft,
      'dim' => P.tonal,
      _ => null,
    };
    return Container(
      color: bg,
      child: Column(
        children: [
          Expanded(child: _messageList()),
          if (_offline) _offlineBanner(),
          if (run != null && run.pendingInput.isNotEmpty)
            _clarifyCard(run.pendingInput.first,
                total: run.pendingInput.length),
          if (run != null && run.status == 'paused') _pausedBanner(),
          if (run != null && run.status == 'running' && _liveSinceMs != null)
            _liveBar(),
          if (run != null && run.queuedMessages.isNotEmpty)
            _queueSection(run.queuedMessages),
          if (run != null && run.status == 'failed') _failedTurnBanner(),
          if (_answered.isNotEmpty) _answeredCard(),
          if (_findOpen) _findBar(),
          if (run != null && !_isLive(run.status)) _suggestedReplies(),
          _SlashSuggestions(
              controller: _composer, onPick: _pickSlash, commands: _slashList),
          _composerBar(),
        ],
      ),
    );
  }

  /// Design 26 live bar: black pill over the composer naming the
  /// current step, elapsed and tokens, Stop on the right. All values
  /// are the run's own; the poll rebuild keeps elapsed honest.
  Widget _liveBar() {
    final run = _run!;
    final done = _todos.where((t) => t.done).length;
    final current = _todos.where((t) => t.status == 'in_progress').firstOrNull;
    final elapsed =
        _fmtTurnElapsed(DateTime.now().millisecondsSinceEpoch - _liveSinceMs!);
    final tokens = run.contextTokens.total;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: P.handled,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              [
                current?.activeForm ?? current?.content ?? 'Working',
                if (_todos.isNotEmpty)
                  'step ${done + 1 > _todos.length ? _todos.length : done + 1} of ${_todos.length}',
                elapsed,
                if (tokens > 0) '${fmtTokens(tokens)} tokens',
              ].join(', '),
              style: PT.label.copyWith(
                  color: P.onHandled,
                  fontSize: 13,
                  fontWeight: FontWeight.w700),
              maxLines: 2,
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _stopTurn,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Text('Stop',
                  style: PT.label.copyWith(
                      color: const Color(0xFFFF8A80),
                      fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }

  /// Offline state: name the host, promise the draft, offer a retry.
  /// Reserved space above the composer — it never covers prose.
  Widget _offlineBanner() {
    final parsedHost = Uri.tryParse(widget.api.baseUrl)?.host ?? '';
    final host = parsedHost.isEmpty ? 'Pantheon' : parsedHost;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: P.err.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(P.r16),
        border: Border.all(color: P.err.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.cloud_off_outlined, size: 18, color: P.err),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("Can't reach $host",
                    style: PT.label.copyWith(color: P.err)),
                Text('Reconnecting… Your draft is kept.', style: PT.small),
              ],
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              _ensurePolling();
              unawaited(_pollOnce());
            },
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                border: Border.all(color: P.err.withValues(alpha: 0.6)),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text('Retry now',
                  style: PT.label.copyWith(color: P.err, fontSize: 13)),
            ),
          ),
        ],
      ),
    );
  }

  /// Failed turn, classified from the backend's own error text:
  /// provider-key, model-unavailable and rate-limited failures get
  /// their own card and fix action; anything else is the generic
  /// retry/continue card. Retry replays the last user message
  /// server-side, Continue resumes from the partial response.
  Widget _failedTurnBanner() {
    return TurnErrorCard(
      message: _lastErrorText(),
      retrying: _retryingTurn,
      onRetry: _retryTurn,
      onContinue: _continueTurn,
      onFixKeys: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => KeysScreen(api: widget.api))),
      onPickModel: _openConfigSheet,
    );
  }

  /// The backend's words for the failure: the newest timeline
  /// run_failed detail, else the last assistant/tool transcript text.
  /// Empty when neither exists (the card stays generic).
  String _lastErrorText() {
    final run = _run;
    if (run != null) {
      for (final e in run.timeline.reversed) {
        if (e.kind == 'run_failed' &&
            e.detail != null &&
            e.detail!.trim().isNotEmpty) {
          return e.detail!.trim();
        }
      }
    }
    for (final t in _messages.reversed) {
      if ((t.role == 'assistant' || t.role == 'tool') &&
          t.content.trim().isNotEmpty) {
        return t.content.trim();
      }
    }
    return '';
  }

  /// Answered clarifying questions, per design 31.
  Widget _answeredCard() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: P.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                    'Answered ${_answered.length} question${_answered.length == 1 ? '' : 's'}',
                    style: PT.cardTitle),
              ),
              Icon(Icons.expand_more_rounded, color: P.inkFaint, size: 20),
            ],
          ),
          const SizedBox(height: 12),
          for (final (q, a) in _answered)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: RichText(
                text: TextSpan(
                  style: PT.body.copyWith(height: 1.45),
                  children: [
                    TextSpan(
                        text: '$q: ',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    TextSpan(text: '$a '),
                    TextSpan(
                        text: '✓',
                        style: TextStyle(
                            color: P.ok, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Plan card from the session todos: x of y done with a progress
  /// bar, the current step named, a pace-based ETA only while live
  /// with at least one step done (labelled an estimate), Steer and
  /// Stop plan while a turn is running.
  Widget _planCard() {
    final total = _todos.length;
    final done = _todos.where((t) => t.done).length;
    final current =
        _todos.where((t) => t.status == 'in_progress').firstOrNull ??
            _todos.where((t) => !t.done).firstOrNull;
    final live = _isLive(_run?.status ?? '');
    final cost = _run?.costUsd ?? 0;
    String? eta;
    if (live && done > 0 && done < total && _liveSinceMs != null) {
      final elapsedMs = DateTime.now().millisecondsSinceEpoch - _liveSinceMs!;
      if (elapsedMs > 0) {
        final remainingMs = elapsedMs ~/ done * (total - done);
        final mins = (remainingMs / 60000).ceil();
        eta =
            mins <= 1 ? '~1 min left (estimate)' : '~$mins min left (estimate)';
      }
    }
    if (_run?.mode == 'plan') {
      // Design 32: purple-outline plan card, numbered steps,
      // Implement wide beside Read full plan.
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: P.accent, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RichText(
              text: TextSpan(style: PT.body, children: [
                TextSpan(
                    text: 'Plan ',
                    style: TextStyle(
                        color: P.accent, fontWeight: FontWeight.w800)),
                TextSpan(
                    text: 'nothing written yet',
                    style: TextStyle(color: P.inkSecondary)),
              ]),
            ),
            const SizedBox(height: 12),
            Text(
              current?.content ?? '$total steps',
              style: PT.cardTitle.copyWith(fontSize: 20, height: 1.3),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < _todos.length && i < 5; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('${i + 1}. ${_todos[i].content}',
                    style: PT.body.copyWith(color: P.inkSecondary)),
              ),
            if (total > 5)
              Text('and ${total - 5} more steps',
                  style: PT.small.copyWith(color: P.inkMuted)),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: GradientButton(
                    label: 'Implement',
                    onTap: () async {
                      await _setMode('build');
                      await _sendPlain('Implement the plan.');
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TonalButton(
                      label: 'Read full plan', onTap: _openTodosSheet),
                ),
              ],
            ),
          ],
        ),
      );
    }
    // Designs 46/77: steps-done header, budget-style progress bar,
    // stage checklist with real spend so far (no invented budget),
    // Steer wide beside Stop plan while live.
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('$done of $total steps done',
                    style: PT.label
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w800)),
              ),
              if (eta != null)
                Text(eta, style: PT.small.copyWith(color: P.inkMuted)),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: total == 0 ? 0 : done / total,
              minHeight: 6,
              color: P.accent,
              backgroundColor: P.tonal,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: P.border),
            ),
            child: Column(
              children: [
                for (var i = 0; i < _todos.length && i < 7; i++) ...[
                  if (i > 0) Divider(height: 1, color: P.divider),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 26,
                          child: Text(
                            _todos[i].done
                                ? '✓'
                                : _todos[i].status == 'in_progress'
                                    ? '●'
                                    : '○',
                            style: TextStyle(
                              color: _todos[i].done
                                  ? P.ok
                                  : _todos[i].status == 'in_progress'
                                      ? P.accent
                                      : P.inkFaint,
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_todos[i].content,
                                  style: PT.label.copyWith(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: _todos[i].done ||
                                              _todos[i].status == 'in_progress'
                                          ? P.ink
                                          : P.inkMuted)),
                              if (_todos[i].status == 'in_progress' &&
                                  _todos[i].activeForm != null)
                                Text(_todos[i].activeForm!,
                                    style: PT.small.copyWith(color: P.accent)),
                            ],
                          ),
                        ),
                        if (_todos[i].status == 'in_progress')
                          Text('Current',
                              style: PT.small.copyWith(
                                  color: P.accent,
                                  fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                ],
                if (total > 7) ...[
                  Divider(height: 1, color: P.divider),
                  InkWell(
                    onTap: _openTodosSheet,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text('${total - 7} more steps',
                                style: PT.label.copyWith(
                                    fontSize: 15, fontWeight: FontWeight.w700)),
                          ),
                          Icon(Icons.chevron_right_rounded, color: P.inkFaint),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (cost > 0) ...[
            const SizedBox(height: 10),
            Text(
              '\$${cost.toStringAsFixed(2)} so far this session',
              style: PT.small.copyWith(color: P.inkMuted),
            ),
          ],
          const SizedBox(height: 12),
          if (_run?.status == 'paused')
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: GradientButton(label: 'Resume', onTap: _resumeRun),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child:
                      TonalButton(label: 'All steps', onTap: _openTodosSheet),
                ),
              ],
            )
          else if (live)
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: GradientButton(
                      label: 'Steer $_agentName', onTap: _steerPlan),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TonalButton(label: 'Stop plan', onTap: _stopTurn),
                ),
              ],
            )
          else
            Align(
              alignment: Alignment.centerLeft,
              child: _failedAction('All steps', _openTodosSheet),
            ),
        ],
      ),
    );
  }

  Future<void> _steerPlan() async {
    final text = await promptText(context,
        title: 'Steer the plan', hint: 'Redirect the running turn...');
    if (text == null || text.trim().isEmpty || !mounted) return;
    try {
      await widget.api
          .sendRunMessage(widget.runId, text.trim(), queue: true, steer: true);
      if (mounted) toast(context, 'Steering the running turn...');
      _ensurePolling();
      await _pollOnce();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Suggested replies from the ideas route: real pending ideas only,
  /// shown when settled. Tapping one puts it in the composer to edit
  /// before sending; the x dismisses the idea on the server.
  Widget _suggestedReplies() {
    if (_suggestedIdeas.isEmpty || !_composerEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Suggested replies',
              style: PT.label.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final idea in _suggestedIdeas)
                Container(
                  constraints: const BoxConstraints(maxWidth: 320),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: P.tonal,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            setState(() => _composer.text = idea.title);
                            _composer.selection = TextSelection.collapsed(
                                offset: _composer.text.length);
                            _composerFocus.requestFocus();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(idea.title,
                                style: PT.label.copyWith(fontSize: 13),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                          ),
                        ),
                      ),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () async {
                          setState(() => _suggestedIdeas = [
                                for (final i in _suggestedIdeas)
                                  if (i.id != idea.id) i,
                              ]);
                          try {
                            await widget.api.dismissIdea(idea.id);
                          } catch (_) {}
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(Icons.close_rounded,
                              size: 15, color: P.inkMuted),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// A send that did not land: the bubble, marked, with Resend/Edit.
  Widget _failedBubble(TranscriptItem t, {int? index}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _bubble(t, index: index),
        Padding(
          padding: const EdgeInsets.only(bottom: 10, right: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 14, color: P.err),
              const SizedBox(width: 4),
              Text('Not delivered',
                  style: PT.small.copyWith(color: P.err, fontSize: 12)),
              const SizedBox(width: 12),
              _failedAction('Resend', () => _resendFailed(t)),
              const SizedBox(width: 12),
              _failedAction('Edit', () => _editFailed(t)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _failedAction(String label, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        alignment: Alignment.center,
        child: Text(label,
            style: PT.label.copyWith(color: P.accent, fontSize: 13)),
      ),
    );
  }

  Future<void> _resendFailed(TranscriptItem t) async {
    final ids = _failedSends.remove(t) ?? const <String>[];
    _removeOptimistic(t);
    setState(() => _composer.text = t.content);
    // Reuse the normal send path (queue/steer rules included); the
    // staged attachment ids ride along by re-staging is not possible
    // here, so ids are re-sent directly when present.
    if (ids.isEmpty) {
      await _send();
      return;
    }
    final run = _run;
    if (run == null) return;
    _addOptimistic(t);
    try {
      await widget.api.sendRunMessage(run.id, t.content, attachments: ids);
      if (mounted) setState(() => _composer.clear());
      _ensurePolling();
      await _pollOnce();
    } catch (e) {
      if (!mounted) return;
      setState(() => _failedSends[t] = ids);
      toastError(context, e);
    }
  }

  void _editFailed(TranscriptItem t) {
    _failedSends.remove(t);
    _removeOptimistic(t);
    setState(() => _composer.text = t.content);
    _composerFocus.requestFocus();
  }

  /// The clarify card: question, option rows (Recommended tagged when
  /// the backend marks one, never pre-selected), free-text answer.
  Widget _clarifyCard(PendingInput pi, {int total = 1}) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: P.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (total > 1)
            Text('NEEDS YOUR INPUT · 1 OF $total',
                style: PT.overline.copyWith(color: P.accent)),
          if (total > 1) const SizedBox(height: 8),
          Text(pi.question,
              style: PT.cardTitle.copyWith(fontSize: 17, height: 1.35)),
          if (pi.options.isNotEmpty) ...[
            const SizedBox(height: 10),
            // Nothing is pre-checked: a row only reads selected once
            // the user picks it (it fills the answer field, which
            // stays editable before sending).
            for (final o in pi.options) ...[
              _clarifyOption(o),
              const SizedBox(height: 8),
            ],
          ],
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _answerCtrl,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _answerInput(pi.callId),
                  style: PT.body.copyWith(fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Answer in your own words…',
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => _answerInput(pi.callId),
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: const BoxDecoration(
                    gradient: P.gradient,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const Icon(Icons.arrow_upward_rounded,
                      color: Colors.white, size: 22),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// One clarification option row: label, optional rationale, and a
  /// Recommended tag only when the backend marked one.
  Widget _clarifyOption(ClarifyOption o) {
    final selected = _answerCtrl.text == o.label;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _answerCtrl.text = o.label),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? P.accent : Colors.transparent,
                  border: Border.all(
                      color: selected ? P.accent : P.inkFaint, width: 1.5),
                ),
                child: selected
                    ? const Icon(Icons.check_rounded,
                        size: 15, color: Colors.white)
                    : null,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(o.label,
                              style: PT.label.copyWith(
                                  fontSize: 15,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500)),
                        ),
                        if (o.recommended) ...[
                          const SizedBox(width: 8),
                          Text('Recommended',
                              style: PT.small.copyWith(
                                  color: P.accent,
                                  fontWeight: FontWeight.w700)),
                        ],
                      ],
                    ),
                    if (o.description != null)
                      Text(o.description!,
                          style: PT.small.copyWith(color: P.inkMuted)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Inline grant/deny for approvals parked on this run.
  /// Paused run: parked at a turn boundary, resume is explicit.
  Widget _pausedBanner() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.r16),
        border: Border.all(color: P.warn.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.pause_circle_rounded, size: 18, color: P.warn),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Paused. The agent is parked where it stopped.',
                style: PT.label.copyWith(color: P.warn)),
          ),
          TextButton(onPressed: _resumeRun, child: const Text('Resume')),
        ],
      ),
    );
  }

  Widget _approvalBanner() {
    final done = _todos.where((t) => t.done).length;
    final elapsed = _liveSinceMs == null
        ? null
        : _fmtTurnElapsed(
            DateTime.now().millisecondsSinceEpoch - _liveSinceMs!);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: P.accent, width: 1.5),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Approval needed',
                    style: PT.label.copyWith(
                        color: P.accent,
                        fontWeight: FontWeight.w800,
                        fontSize: 15)),
                const SizedBox(height: 10),
                if (_runApprovals.isEmpty)
                  Text('Waiting on an approval decision...', style: PT.small)
                else
                  for (var i = 0; i < _runApprovals.length; i++) ...[
                    if (i > 0) Divider(height: 25, color: P.divider),
                    _approvalRow(_runApprovals[i]),
                  ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Design 07 waiting bar: black pill, step + elapsed from the
          // real todos/live clock, Stop on the right.
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            decoration: BoxDecoration(
              color: P.handled,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    [
                      'Waiting for approval',
                      if (_todos.isNotEmpty)
                        'step ${done + 1 > _todos.length ? _todos.length : done + 1} of ${_todos.length}',
                      if (elapsed != null) elapsed,
                    ].join(', '),
                    style: PT.label.copyWith(
                        color: P.onHandled,
                        fontSize: 13,
                        fontWeight: FontWeight.w700),
                    maxLines: 2,
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _stopTurn,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    child: Text('Stop',
                        style: PT.label.copyWith(
                            color: const Color(0xFFFF8A80),
                            fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// One parked approval: the tool call plus Approve/Edit/Deny and
  /// the grant tiers the backend offered (`ApprovalActions` falls
  /// back to a single Grant when `available_tiers` is absent).
  Widget _approvalRow(Approval a) {
    final detail = a.args ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(a.tool ?? 'Approval',
            style: PT.body.copyWith(fontSize: 15, height: 1.45)),
        if (detail.isNotEmpty) ...[
          const SizedBox(height: 8),
          ApprovalDetail(
            text: detail,
            onExpandedChanged: (open) => setState(() => open
                ? _expandedApprovals.add(a.id)
                : _expandedApprovals.remove(a.id)),
          ),
        ] else ...[
          const SizedBox(height: 2),
          Text(a.id,
              style: PT.monoSm, maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
        const SizedBox(height: 14),
        ApprovalActions(
          tiers: a.availableTiers,
          busy: _decidingApprovals.contains(a.id),
          grantEnabled:
              approvalGrantReady(detail, _expandedApprovals.contains(a.id)),
          onEdit: a.editable
              ? () async {
                  final landed = await showApprovalEditSheet(
                    context,
                    api: widget.api,
                    approval: a,
                  );
                  if (landed && mounted) {
                    await _refreshRunApprovals();
                    await _load();
                  }
                }
              : null,
          onDeny: () => _decideApproval(a, false),
          onGrant: (mode) => _decideApproval(a, true, mode: mode),
        ),
      ],
    );
  }

  /// The queued follow-ups as a FIFO section, oldest first. Collapsed it
  /// shows the count; expanded it lists each message. Tap the label to
  /// send the oldest now; Clear drops the whole server queue.
  Widget _queueSection(List<String> queue) {
    Widget action(String label, Color color, VoidCallback onTap) =>
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Text(label,
                style: PT.label
                    .copyWith(color: color, fontWeight: FontWeight.w700)),
          ),
        );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: P.accentSoft,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${queue.length} message${queue.length == 1 ? '' : 's'} queued',
            style: PT.label.copyWith(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text('"${queue.first}"',
              style: PT.body.copyWith(color: P.inkSecondary),
              maxLines: 3,
              overflow: TextOverflow.ellipsis),
          if (_queueExpanded && queue.length > 1)
            for (var i = 1; i < queue.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('"${queue[i]}"',
                    style: PT.body.copyWith(color: P.inkSecondary),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis),
              ),
          const SizedBox(height: 6),
          Row(
            children: [
              action('Send now', P.accent, _drainQueue),
              action('Edit', P.ink, () => _editQueueItem(0, queue.first)),
              action('Delete', P.err, () => _deleteQueueItem(0)),
              const Spacer(),
              if (queue.length > 1)
                action(
                  _queueExpanded ? 'Show less' : 'Show all',
                  P.inkMuted,
                  () => setState(() => _queueExpanded = !_queueExpanded),
                ),
              if (queue.length > 1) action('Clear', P.inkMuted, _clearQueue),
            ],
          ),
        ],
      ),
    );
  }

  Widget _messageList() {
    if (_messages.isEmpty) {
      return const EmptyState(
        icon: Icons.chat_bubble_outline_rounded,
        title: 'No messages yet',
        body: 'Say something below to start the conversation.',
      );
    }
    // Interleave day dividers when enabled (only items carrying a real
    // timestamp can trigger one).
    final prefs = AppPreferences.instance;
    final dividers = prefs.dateDividers.value;
    final rows = <Widget>[];
    DateTime? lastDay;
    void dividerFor(TranscriptItem t) {
      if (dividers && t.tsMs != null) {
        final d = DateTime.fromMillisecondsSinceEpoch(t.tsMs!);
        final day = DateTime(d.year, d.month, d.day);
        if (lastDay == null || day != lastDay) {
          rows.add(_dateDivider(day));
          lastDay = day;
        }
      }
    }

    // Interleaved streaming: the transcript renders in arrival order as
    // text message, Thoughts block, text message, Thoughts block, ...
    // Consecutive thought items (reasoning, assistant tool-call rows
    // and their tool results) accumulate in a buffer; the buffer flushes
    // as one quiet "Thoughts >" row whenever a text message, a user
    // message, or the end of the transcript is reached.
    final thoughtItems = <TranscriptItem>[];
    final bufferedIndices = <int>[];
    final live = _isLive(_run?.status ?? '');
    void flushThoughts() {
      final indices = List<int>.from(bufferedIndices);
      final steps = _stepsFromItems(thoughtItems, indices);
      thoughtItems.clear();
      bufferedIndices.clear();
      if (steps.isNotEmpty) {
        // Designs 69/73: tool work reads inline as execute/live cards,
        // newest last. A long block keeps the three most recent cards
        // inline and folds the rest behind the work-log pill, so a
        // settled chat stays readable. Reasoning stays in the sheet.
        final toolSteps = steps.where((st) => !st.isReasoning).toList();
        final inline = toolSteps.length <= 3
            ? toolSteps
            : toolSteps.sublist(toolSteps.length - 3);
        if (live && inline.any((st) => st.status == _StepStatus.running)) {
          rows.add(StaggerItem(
              index: indices.first, child: _liveActivityPill(inline)));
        }
        // One card per burst: grouped rows with the worst-status chip
        // in the header, instead of a stack of Input/Output cards.
        if (inline.length > 1) {
          rows.add(StaggerItem(
              index: indices.first,
              child: _toolGroupCard(inline, steps, live)));
        } else {
          for (final st in inline) {
            rows.add(StaggerItem(
                index: indices.first, child: _toolCard(st, steps, live)));
          }
        }
        if (toolSteps.length > inline.length ||
            steps.any((st) => st.isReasoning)) {
          rows.add(StaggerItem(
              index: indices.first, child: _thoughtsRow(steps, live)));
        }
        // The agent pill anchors to the delegate step's transcript
        // position (this turn's steps), never a timestamp scan.
        final delegates = steps.where((s) => s.isDelegate).toList();
        if (delegates.isNotEmpty) {
          rows.add(
              StaggerItem(index: indices.first, child: _agentPill(delegates)));
        }
      }
    }

    // Turn-final assistant messages (the last assistant text before
    // the next user message, or end-of-list when settled) get an
    // elapsed + actions footer. Elapsed is measured from the turn's
    // start (user message, else first item) to that message's stamp.
    final turnElapsed = <int, int?>{};
    {
      int? startMs;
      int? candidate;
      for (var k = 0; k < _messages.length; k++) {
        final m = _messages[k];
        if (m.role == 'user') {
          if (candidate != null) {
            final endMs = _messages[candidate].tsMs;
            turnElapsed[candidate] =
                (startMs != null && endMs != null && endMs >= startMs)
                    ? endMs - startMs
                    : null;
          }
          startMs = m.tsMs;
          candidate = null;
        } else {
          startMs ??= m.tsMs;
          if (m.role == 'assistant' && m.content.trim().isNotEmpty) {
            candidate = k;
          }
        }
      }
      if (candidate != null && !live) {
        final endMs = _messages[candidate].tsMs;
        turnElapsed[candidate] =
            (startMs != null && endMs != null && endMs >= startMs)
                ? endMs - startMs
                : null;
      }
    }

    final start = transcriptWindowStart(_messages.length, _window);
    if (start > 0) {
      rows.add(LoadOlderPill(
        hidden: start,
        onTap: () => setState(() => _window += transcriptWindowStep),
      ));
    }
    var i = start;
    while (i < _messages.length) {
      final t = _messages[i];
      dividerFor(t);
      if (t.role == 'user') {
        flushThoughts();
        rows.add(StaggerItem(
            index: i,
            child: _keyedBubble(
                i,
                _failedSends.containsKey(t)
                    ? _failedBubble(t, index: i)
                    : _bubble(t, index: i))));
        i++;
        continue;
      }
      if (t.isUi) {
        // Agent-native UI document: rendered by the UI renderer, never
        // as a text bubble. The revision pinned here is the displayed
        // revision, submissions from this view use exactly it.
        flushThoughts();
        rows.add(StaggerItem(index: i, child: _keyedBubble(i, _uiItem(t))));
        i++;
        continue;
      }
      if (t.role == 'assistant' && t.toolCalls.isNotEmpty) {
        // Text and tool calls in one item: text first, calls into the
        // thoughts buffer (mirrors streaming order).
        if (t.content.trim().isNotEmpty) {
          flushThoughts();
          rows.add(StaggerItem(
              index: i,
              child: _keyedBubble(i, _bubble(_stripToolCalls(t), index: i))));
          if (turnElapsed.containsKey(i)) {
            rows.add(StaggerItem(
                index: i, child: _turnFooter(_messages[i], turnElapsed[i], i)));
          }
        }
        thoughtItems.add(t);
        bufferedIndices.add(i);
        i++;
        continue;
      }
      if (t.type == 'reasoning' || t.role == 'tool') {
        thoughtItems.add(t);
        bufferedIndices.add(i);
        i++;
        continue;
      }
      flushThoughts();
      rows.add(
          StaggerItem(index: i, child: _keyedBubble(i, _bubble(t, index: i))));
      if (turnElapsed.containsKey(i)) {
        rows.add(StaggerItem(
            index: i, child: _turnFooter(_messages[i], turnElapsed[i], i)));
      }
      i++;
    }
    flushThoughts();
    // Inline cards at the end of the transcript, where the designs
    // put them: approval (07), then the plan/stage card (32/46/77).
    if (_run != null && _run!.status == 'awaiting_approval') {
      rows.add(_approvalBanner());
    }
    if (_todos.isNotEmpty) rows.add(_planCard());
    // Live-turn indicator: "Working for 1m 9s", ticking each second.
    if (_isLive(_run?.status ?? '') && _liveSinceMs != null) {
      rows.add(_workingRow());
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      itemCount: rows.length,
      itemBuilder: (context, i) => rows[i],
    );
  }

  /// Build Thought steps from one contiguous block of thought items:
  /// reasoning summaries and tool calls (with their results). Orphan
  /// tool results with no matching call row become their own step rather
  /// than a fake assistant bubble. [indices] are the transcript indices
  /// of [items], used to anchor subagent pills to the delegate step's
  /// transcript position.
  List<_ThoughtStep> _stepsFromItems(
      List<TranscriptItem> items, List<int> indices) {
    return _thoughtStepsFromItems(items, indices, _isLive(_run?.status ?? ''));
  }

  /// Transcript indices whose message text contains the find query
  /// (case-insensitive). Recomputed from the live transcript so poll
  /// refreshes stay correct.
  List<int> _computeFindMatches() {
    final q = _findQuery.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final out = <int>[];
    for (var i = 0; i < _messages.length; i++) {
      final m = _messages[i];
      if ((m.role == 'user' || m.role == 'assistant') &&
          m.content.toLowerCase().contains(q)) {
        out.add(i);
      }
    }
    return out;
  }

  void _openFind() {
    setState(() => _findOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _findFocus.requestFocus();
    });
  }

  void _closeFind() {
    _findCtrl.clear();
    _findFocus.unfocus();
    setState(() {
      _findOpen = false;
      _findQuery = '';
      _findPos = 0;
    });
  }

  void _onFindChanged(String v) {
    setState(() {
      _findQuery = v;
      _findPos = 0;
    });
    final matches = _computeFindMatches();
    if (matches.isNotEmpty) _ensureMatchVisible(matches[0]);
  }

  void _jumpToMatch(int delta) {
    final matches = _computeFindMatches();
    if (matches.isEmpty) return;
    setState(() => _findPos = (_findPos + delta) % matches.length);
    _ensureMatchVisible(matches[_findPos]);
  }

  /// Bring a match into view: GlobalKey + Scrollable.ensureVisible,
  /// with a proportional jump first when the row isn't built yet.
  void _ensureMatchVisible(int transcriptIndex) {
    // A match above the window widens it until the match renders.
    final start = transcriptWindowStart(_messages.length, _window);
    if (transcriptIndex < start) {
      setState(() => _window = _messages.length - transcriptIndex);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _msgKeys[transcriptIndex]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 300), alignment: 0.35);
        return;
      }
      if (_scroll.hasClients && _messages.isNotEmpty) {
        final max = _scroll.position.maxScrollExtent;
        final frac = transcriptIndex / _messages.length;
        _scroll.jumpTo((max * frac).clamp(0.0, max).toDouble());
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final ctx2 = _msgKeys[transcriptIndex]?.currentContext;
          if (ctx2 != null) {
            Scrollable.ensureVisible(ctx2,
                duration: const Duration(milliseconds: 250), alignment: 0.35);
          }
        });
      }
    });
  }

  /// A `suggestions` chip fills the composer instead of sending, so the
  /// operator can edit before the message goes out.
  void _applySuggestion(String text) {
    _composer.text = text;
    _composer.selection = TextSelection.collapsed(offset: text.length);
    _composerFocus.requestFocus();
  }

  /// Render an agent-native UI document transcript item.
  ///
  /// The [TranscriptItem.uiRevision] captured at parse time is the
  /// displayed revision; submissions from this view pin exactly it, so
  /// a newer server revision can never be submitted from an old view.
  Widget _uiItem(TranscriptItem t) {
    final doc = t.uiDocument!;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: UiDocumentView(
        document: doc,
        uiId: t.uiId ?? doc.id,
        revision: t.uiRevision ?? 0,
        onAction: (sub) => _handleUiAction(sub),
        api: widget.api,
        onSuggest: _applySuggestion,
      ),
    );
  }

  /// Submit a UI action through the authenticated dashboard API.
  ///
  /// Stale-revision rejections trigger a transcript refresh so the user
  /// sees the current document. Timeouts keep the original submission
  /// identity, the caller must reconcile via polling, not retry.
  Future<UiSubmitResult> _handleUiAction(UiActionSubmission sub) async {
    final runId = _run?.id;
    if (runId == null) {
      return UiSubmitResult.error('No active run.', null);
    }
    UiSubmitResult result;
    try {
      result = await widget.api.submitUiAction(runId, sub);
    } on PantheonApiException catch (e) {
      return UiSubmitResult.error(
          e.body.isEmpty ? 'Submission failed (${e.status}).' : e.body,
          e.status);
    } on PantheonUnreachableException {
      // Uncertain outcome: the request may have executed. Do not retry
      // with a fresh nonce; the poller reconciles the transcript.
      return UiSubmitResult.error(
          'Connection timed out, the action may have run. '
          'Watch the chat for the result.',
          null);
    }
    if (result.outcome == UiSubmitOutcome.stale) {
      // The document moved under us: refresh and let the poller rebuild
      // the displayed state from the authoritative transcript.
      _pollOnce();
    }
    return result;
  }

  /// A message bubble keyed for find-in-chat, with an accent ring on
  /// the current match.
  Widget _keyedBubble(int i, Widget bubble) {
    final key = _msgKeys.putIfAbsent(i, () => GlobalKey());
    Widget w = KeyedSubtree(key: key, child: bubble);
    if (_findOpen) {
      final matches = _computeFindMatches();
      final isCurrent = matches.isNotEmpty &&
          _findPos < matches.length &&
          matches[_findPos] == i;
      if (isCurrent) {
        final t = _messages[i];
        final when = t.tsMs == null ? '' : ' ${clockTime(t.tsMs!)}';
        w = Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          decoration: BoxDecoration(
            color: P.surface,
            border: Border.all(color: P.accent, width: 1.5),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Match ${_findPos + 1}$when',
                  style: PT.small
                      .copyWith(color: P.accent, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              w,
            ],
          ),
        );
      }
    }
    return w;
  }

  /// Find-in-chat bar above the composer: query field, match count,
  /// prev/next jump, close.
  Widget _findBar() {
    final matches = _computeFindMatches();
    final has = matches.isNotEmpty;
    final pos = has ? _findPos.clamp(0, matches.length - 1) : 0;
    Widget arrow(IconData icon, String tip, VoidCallback? onTap) => Tooltip(
          message: tip,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: P.tonal,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 20, color: has ? P.ink : P.inkFaint),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  decoration: BoxDecoration(
                    color: P.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: P.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _findCtrl,
                          focusNode: _findFocus,
                          onChanged: _onFindChanged,
                          style: PT.body.copyWith(fontSize: 15),
                          decoration: const InputDecoration(
                            hintText: 'Find in chat',
                            isDense: true,
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                      Text(
                        _findQuery.isEmpty
                            ? ''
                            : (has
                                ? '${pos + 1} of ${matches.length}'
                                : '0 of 0'),
                        style: PT.small.copyWith(color: P.inkMuted),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              arrow(Icons.arrow_upward_rounded, 'Previous match',
                  has ? () => _jumpToMatch(-1) : null),
              const SizedBox(width: 8),
              arrow(Icons.arrow_downward_rounded, 'Next match',
                  has ? () => _jumpToMatch(1) : null),
              const SizedBox(width: 10),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _closeFind,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                  child: Text('Done',
                      style: PT.label.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: P.inkMuted)),
                ),
              ),
            ],
          ),
          if (_findQuery.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              has
                  ? '${matches.length} match${matches.length == 1 ? '' : 'es'} in this session, oldest first.'
                  : 'No matches in this session.',
              style: PT.small.copyWith(color: P.inkMuted),
            ),
          ],
        ],
      ),
    );
  }

  /// Footer under a turn's final assistant message: the turn's
  /// elapsed time (hidden when timestamps are missing) and actions.
  /// Copy goes to the clipboard, Share opens the export sheet with
  /// that message's markdown, thumbs up/down are local-only persisted
  /// toggles (no backend endpoint).
  Widget _turnFooter(TranscriptItem t, int? elapsedMs, int index) {
    final vote = _votes[_voteKey(t.content)];
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (elapsedMs != null) ...[
            Text('Took ${_fmtTurnElapsed(elapsedMs)}', style: PT.meta),
            const SizedBox(width: 14),
          ],
          _footerBtn(Icons.copy_rounded, 'Copy', () => _copyMessage(t)),
          _footerBtn(Icons.ios_share_rounded, 'Share', () => _shareMessage(t)),
          _footerBtn(
            vote == 1 ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
            'Thumbs up',
            () => _toggleVote(t, 1),
            active: vote == 1,
          ),
          _footerBtn(
            vote == -1 ? Icons.thumb_down_rounded : Icons.thumb_down_outlined,
            'Thumbs down',
            () => _toggleVote(t, -1),
            active: vote == -1,
          ),
          _footerBtn(Icons.more_horiz_rounded, 'Message actions',
              () => _messageActions(t, index)),
        ],
      ),
    );
  }

  Widget _footerBtn(IconData icon, String tooltip, VoidCallback onTap,
      {bool active = false}) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child:
              Icon(icon, size: 17, color: active ? P.accent : P.inkSecondary),
        ),
      ),
    );
  }

  String _fmtTurnElapsed(int ms) {
    final totalSec = (ms / 1000).round();
    if (totalSec < 60) return '${totalSec}s';
    final m = totalSec ~/ 60;
    final s = totalSec % 60;
    if (m < 60) return s == 0 ? '${m}m' : '${m}m ${s}s';
    final h = m ~/ 60;
    final rm = m % 60;
    return rm == 0 ? '${h}h' : '${h}h ${rm}m';
  }

  /// Stable local key for a message's vote. Uses an FNV-1a hash of the
  /// content (String.hashCode isn't stable across app runs).
  String _voteKey(String content) =>
      'msg_vote_${widget.runId}_${content.length}_${_fnv1a(content)}';

  int _fnv1a(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return h;
  }

  Future<void> _loadVotes() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final prefix = 'msg_vote_${widget.runId}_';
      var changed = false;
      for (final k in sp.getKeys()) {
        if (k.startsWith(prefix)) {
          final v = sp.getInt(k);
          if (v != null) {
            _votes[k] = v;
            changed = true;
          }
        }
      }
      if (changed && mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _toggleVote(TranscriptItem t, int value) async {
    final key = _voteKey(t.content);
    setState(() {
      if (_votes[key] == value) {
        _votes.remove(key);
      } else {
        _votes[key] = value;
      }
    });
    try {
      final sp = await SharedPreferences.getInstance();
      if (_votes.containsKey(key)) {
        await sp.setInt(key, _votes[key]!);
      } else {
        await sp.remove(key);
      }
    } catch (_) {}
  }

  void _copyMessage(TranscriptItem t) {
    Clipboard.setData(ClipboardData(text: t.content));
    toast(context, 'Message copied.');
    HapticFeedback.lightImpact();
  }

  Future<void> _shareMessage(TranscriptItem t) async {
    final ok = await NativeBridge.instance
        .shareText(t.content, subject: _run?.displayTitle ?? 'Message');
    if (!ok && mounted) {
      showExportSheet(
        context,
        _run?.displayTitle ?? 'Message',
        utf8.encode(t.content),
      );
    }
  }

  /// Message action sheet: copy, branch/fork from here, save to
  /// memory, retry with another model, edit and resubmit (user
  /// messages), continue (assistant), pin/unpin. Every action rides
  /// an existing backend route.
  Future<void> _messageActions(TranscriptItem t, int index) async {
    final isUser = t.role == 'user';
    final pinId = messagePinId(index, t.content);
    final pinned = _pinnedMessages.contains(pinId);
    final action = await showPSheet<String>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Text(isUser ? 'Your message' : 'Message', style: PT.sectionTitle),
              const SizedBox(height: 4),
              Text(t.content,
                  style: PT.small.copyWith(color: P.inkSecondary),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: 12),
              _actionRow(Icons.copy_rounded, 'Copy', 'copy'),
              _actionRow(Icons.alt_route_rounded, 'Branch from here', 'branch',
                  subtitle: 'Forks this thread, original stays intact'),
              _actionRow(Icons.psychology_outlined, 'Save to memory', 'memory'),
              _actionRow(Icons.smart_toy_outlined, 'Retry with another model',
                  'retry-model'),
              if (isUser)
                _actionRow(Icons.edit_outlined, 'Edit and resubmit', 'edit',
                    subtitle: 'Rewinds to this turn, later messages go away'),
              if (!isUser)
                _actionRow(Icons.play_arrow_rounded, 'Continue', 'continue',
                    subtitle: 'Resume from this partial reply'),
              _actionRow(
                  pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  pinned ? 'Unpin message' : 'Pin message',
                  'pin'),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'copy':
        _copyMessage(t);
      case 'branch':
        await _branchFrom(index);
      case 'memory':
        await _saveToMemory(t);
      case 'retry-model':
        await _retryWithModel();
      case 'edit':
        await _editResubmit(t, index);
      case 'continue':
        await _continueTurn();
      case 'pin':
        await _togglePinMessage(t, index);
    }
  }

  Widget _actionRow(IconData icon, String label, String value,
      {String? subtitle}) {
    return InkWell(
      onTap: () => Navigator.pop(context, value),
      borderRadius: BorderRadius.circular(P.r12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
        child: Row(
          children: [
            Icon(icon, size: 20, color: P.accent, weight: 1.6),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: PT.rowTitle),
                  if (subtitle != null)
                    Text(subtitle, style: PT.meta.copyWith(color: P.inkFaint)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _branchFrom(int index) async {
    final turn = userTurnForIndex(_messages, index);
    if (turn == null) {
      toast(context, 'Nothing to branch from yet.');
      return;
    }
    try {
      final forked = await widget.api.forkRun(widget.runId, turn: turn);
      if (!mounted) return;
      toast(context, 'Branched at turn $turn.');
      _openRun(forked.id);
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _saveToMemory(TranscriptItem t) async {
    try {
      await widget.api.addMemory(text: t.content);
      if (mounted) toast(context, 'Saved to memory.');
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Pick another model, switch the default to it, retry the last
  /// turn. The switch is global (same as /model), said out loud.
  Future<void> _retryWithModel() async {
    final picked = await showModelPickerSheet(context, widget.api,
        title: 'Retry with another model');
    if (picked == null || !mounted) return;
    final ok = await confirmAction(
      context,
      title: 'Switch and retry?',
      body: 'The default model becomes ${picked.provider} · '
          '${picked.model} (global, like /model), then the last turn '
          'retries on it.',
      confirmLabel: 'Switch and retry',
    );
    if (!ok || !mounted) return;
    try {
      await widget.api.putConfig({
        'model.provider': picked.provider,
        'model.model': picked.model,
      });
      await _load();
      await _retryTurn();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _editResubmit(TranscriptItem t, int index) async {
    final turn = userTurnForIndex(_messages, index);
    final run = _run;
    if (turn == null || run == null) return;
    final turnId = turnIdForUserTurn(run.timeline, turn);
    if (turnId == null) {
      toast(context,
          'This server does not expose the turn id needed to edit here.');
      return;
    }
    final edited = await promptText(context,
        title: 'Edit and resubmit',
        initial: t.content,
        maxLines: 6,
        confirmLabel: 'Resubmit');
    if (edited == null || edited.trim().isEmpty || !mounted) return;
    if (edited.trim() == t.content.trim()) {
      toast(context, 'Nothing changed.');
      return;
    }
    final ok = await confirmAction(
      context,
      title: 'Rewind and resubmit?',
      body: 'Everything after this message is dropped from the '
          'conversation and the edited text runs as a new turn.',
      confirmLabel: 'Rewind and resubmit',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await widget.api.editResubmit(widget.runId, turnId, edited.trim());
      if (!mounted) return;
      toast(context, 'Resubmitted.');
      _ensurePolling();
      await _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _togglePinMessage(TranscriptItem t, int index) async {
    final pinId = messagePinId(index, t.content);
    final pinned = !_pinnedMessages.contains(pinId);
    try {
      await widget.api.pinMessage(widget.runId, pinId, pinned);
      if (!mounted) return;
      setState(() {
        if (pinned) {
          _pinnedMessages.add(pinId);
        } else {
          _pinnedMessages.remove(pinId);
        }
      });
      try {
        final sp = await SharedPreferences.getInstance();
        await sp.setStringList(
            'pinned_msgs_${widget.runId}', _pinnedMessages.toList());
      } catch (_) {}
      if (mounted) {
        actionReceipt(context, pinned ? 'Message pinned.' : 'Message unpinned.',
            onUndo: () => _togglePinMessage(t, index));
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Assistant message copy without its tool calls, so the text renders
  /// as a normal message while the calls live in the Thoughts sheet.
  TranscriptItem _stripToolCalls(TranscriptItem t) => TranscriptItem(
        type: t.type,
        role: t.role,
        content: t.content,
        tsMs: t.tsMs,
      );

  /// Design 73 live pill: black capsule naming what the agent is
  /// doing right now, from the running step's own label.
  Widget _liveActivityPill(List<_ThoughtStep> steps) {
    final running =
        steps.where((st) => st.status == _StepStatus.running).firstOrNull;
    if (running == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: P.handled,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: P.onHandled.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  _agentName.isEmpty
                      ? 'P'
                      : _agentName.characters.first.toUpperCase(),
                  style: PT.label.copyWith(
                      color: P.onHandled,
                      fontSize: 12,
                      fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  '$_agentName is ${running.label.toLowerCase()}',
                  style: PT.label.copyWith(
                      color: P.onHandled, fontWeight: FontWeight.w700),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Status chip for a tool step: DONE green, FAILED red, BLOCKED
  /// amber, RUNNING purple. Never "Ran" for a call that did not run.
  Widget _stepChip(_ThoughtStep st) {
    final (label, color) = switch (st.status) {
      _StepStatus.done => ('DONE', P.ok),
      _StepStatus.error => ('FAILED', P.err),
      _StepStatus.blocked => ('BLOCKED', P.warn),
      _StepStatus.running => ('RUNNING', P.accent),
    };
    return StatusChip(label: label, color: color);
  }

  IconData _stepIcon(_ThoughtStep st) {
    if (st.status == _StepStatus.blocked) return Icons.block_rounded;
    if (st.status == _StepStatus.error) return Icons.error_outline_rounded;
    return switch (st.kind) {
      'command' => Icons.terminal_rounded,
      'file-search' => Icons.search_rounded,
      'web-search' => Icons.public_rounded,
      'read' => Icons.description_outlined,
      'edit' => Icons.edit_outlined,
      'delegate' => Icons.hub_outlined,
      _ => Icons.build_outlined,
    };
  }

  /// One-line mono argument for a step row: the first meaningful
  /// string argument (command, path, query, url...), never raw JSON.
  String? _argSummary(_ThoughtStep st) {
    final call = st.call;
    if (call == null) return null;
    final m = _argsMap(call.arguments);
    if (m == null || m.isEmpty) return null;
    for (final key in const [
      'command',
      'cmd',
      'path',
      'file',
      'query',
      'url',
      'pattern',
      'name',
      'task',
    ]) {
      final v = m[key];
      if (v is String && v.trim().isNotEmpty) {
        return _trunc(v.trim().replaceAll('\n', ' '), 64);
      }
    }
    for (final v in m.values) {
      if (v is String && v.trim().isNotEmpty) {
        return _trunc(v.trim().replaceAll('\n', ' '), 64);
      }
    }
    return null;
  }

  Widget _stepRow(_ThoughtStep st, {bool last = false}) {
    final arg = _argSummary(st);
    final dur = _stepDuration(st);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: last
          ? null
          : BoxDecoration(
              border: Border(
                bottom: BorderSide(
                    color: P.isDark ? P.divider : const Color(0xFFF6F2FD)),
              ),
            ),
      child: Row(
        children: [
          Icon(_stepIcon(st),
              size: 17,
              color: st.status == _StepStatus.blocked
                  ? P.warn
                  : st.status == _StepStatus.error
                      ? P.err
                      : P.accent),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(st.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PT.body.copyWith(fontSize: 14)),
                if (arg != null)
                  Text(arg,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PT.monoSm.copyWith(color: P.inkMuted)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _stepChip(st),
          if (dur != null) ...[
            const SizedBox(width: 8),
            Text(dur, style: PT.meta.copyWith(color: P.inkFaint)),
          ],
        ],
      ),
    );
  }

  /// One card per tool burst: summary title, call count, worst-status
  /// chip in the header, one row per call, the reason once at the
  /// bottom. Tapping opens the Thoughts sheet with full detail.
  Widget _toolGroupCard(
      List<_ThoughtStep> inline, List<_ThoughtStep> all, bool live) {
    final count = inline.length;
    final failed = inline.where((s) => s.status == _StepStatus.error).length;
    final blocked = inline.where((s) => s.status == _StepStatus.blocked).length;
    final running = inline.where((s) => s.status == _StepStatus.running).length;
    final (chipLabel, chipColor) = failed > 0
        ? ('$failed FAILED', P.err)
        : blocked > 0
            ? ('$blocked BLOCKED', P.warn)
            : running > 0
                ? ('RUNNING', P.accent)
                : ('DONE', P.ok);
    // Honest summary from the kinds present, no invented narrative.
    final kinds = inline.map((s) => s.kind).toSet();
    final title = kinds.length == 1
        ? switch (kinds.first) {
            'command' => 'Commands',
            'file-search' => 'Searched files',
            'web-search' => 'Searched the web',
            'read' => 'Read files',
            'edit' => 'Edited files',
            'delegate' => 'Delegated work',
            _ => 'Tool calls',
          }
        : 'Tool calls';
    String? reason;
    if (blocked > 0) {
      final who = blockedByPolicy(inline
              .firstWhere((s) => s.status == _StepStatus.blocked)
              .output) ??
          'policy';
      final name = who.startsWith('extension') ? 'Extension policy' : 'Policy';
      final words = blocked == count
          ? (count == 2 ? 'both' : 'all $count')
          : '$blocked of $count';
      reason = '$name stopped $words before they ran. '
          'Nothing executed, so there is no output to show.';
    } else if (failed > 0) {
      final first = inline
          .firstWhere((s) => s.status == _StepStatus.error)
          .output
          .trim()
          .split('\n')
          .first
          .trim();
      if (first.isNotEmpty) reason = _trunc(first, 140);
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openThoughts(all, live),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(24),
          border:
              Border.all(color: P.isDark ? P.border : const Color(0xFFECE5F8)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: PT.body.copyWith(
                              fontSize: 15, fontWeight: FontWeight.w600)),
                      Text('$count calls', style: PT.meta),
                    ],
                  ),
                ),
                StatusChip(label: chipLabel, color: chipColor),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 18, color: P.inkFaint),
              ],
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < inline.length; i++)
              _stepRow(inline[i], last: i == inline.length - 1),
            if (reason != null) ...[
              const SizedBox(height: 4),
              Text(reason,
                  style:
                      PT.small.copyWith(color: P.inkSecondary, height: 1.45)),
              const SizedBox(height: 8),
            ],
          ],
        ),
      ),
    );
  }

  /// Single inline tool card: label, status chip, duration, mono
  /// argument, short output preview. No Input/Output labels, no Copy
  /// buttons, no raw JSON; full detail lives in the Thoughts sheet.
  /// Browser steps keep Open browser, MCP steps keep their server link.
  Widget _toolCard(_ThoughtStep st, List<_ThoughtStep> all, bool live) {
    final toolName = st.call?.name ?? '';
    final isBrowser = toolName.toLowerCase().contains('browser');
    final mcpServer =
        toolName.contains('__') ? toolName.split('__').first : null;
    final outputLines = st.output
        .trim()
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .take(3)
        .toList();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openThoughts(all, live),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(24),
          border:
              Border.all(color: P.isDark ? P.border : const Color(0xFFECE5F8)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _stepRow(st, last: true),
            if (outputLines.isNotEmpty && st.status != _StepStatus.blocked) ...[
              const SizedBox(height: 2),
              for (final line in outputLines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(
                    line.trim(),
                    style: PT.small.copyWith(
                      color: line.contains('✗') || line.contains('×')
                          ? P.err
                          : P.inkSecondary,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            if (isBrowser) ...[
              const SizedBox(height: 12),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => BrowserScreen(api: widget.api)),
                ),
                child: Container(
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: P.tonal,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text('Open browser',
                      style: PT.label
                          .copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
            if (mcpServer != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text('MCP · $mcpServer',
                        style: PT.small.copyWith(color: P.inkMuted)),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => McpScreen(api: widget.api)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 4),
                      child: Text('MCP servers',
                          style: PT.small.copyWith(
                              color: P.accent, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The collapsed per-turn row: a quiet pill in the subagent-pill
  /// style with a real 44dp tap target. Tapping opens the Thoughts sheet.
  Widget _thoughtsRow(List<_ThoughtStep> steps, bool live) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openThoughts(steps, live),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        margin: const EdgeInsets.only(bottom: 10, top: 2),
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            border: Border.all(color: P.border),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.psychology_outlined, size: 15, color: P.inkSecondary),
              const SizedBox(width: 8),
              Text(
                  'Work log · ${steps.length} step${steps.length == 1 ? '' : 's'}',
                  style: PT.small.copyWith(color: P.inkSecondary)),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded,
                  size: 15, color: P.inkSecondary),
            ],
          ),
        ),
      ),
    );
  }

  /// Compact "N agents used" pill below the turn that delegated
  /// work. Anchored to the delegate step's transcript position (see
  /// [flushThoughts]). Tapping opens the turn's task sheet, scrolled
  /// to the matching SUBAGENT section.
  Widget _agentPill(List<_ThoughtStep> delegates) {
    final n = delegates.length;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openTaskSheetForDelegates(delegates),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10, top: 2),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              border: Border.all(color: P.border),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.hub_outlined, size: 15, color: P.inkSecondary),
                const SizedBox(width: 8),
                Text(
                  delegates.any((d) => d.status == _StepStatus.running)
                      ? '$n subagent${n == 1 ? '' : 's'} running'
                      : '$n subagent${n == 1 ? '' : 's'} finished',
                  style: PT.small.copyWith(color: P.inkSecondary),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded,
                    size: 15, color: P.inkSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Open the task sheet for the turn that produced [delegates],
  /// anchored to the first delegate's SUBAGENT section (matched by
  /// childRunId / delegation order). The turn is located from the
  /// delegate step's transcript index via the shared task model ,
  /// never a timestamp scan.
  void _openTaskSheetForDelegates(List<_ThoughtStep> delegates) {
    final run = _run;
    if (run == null || delegates.isEmpty) return;
    final tasks = sessionTasksForRun(run);
    if (tasks.isEmpty) return;
    final idx = delegates.first.transcriptIndex;
    var task = tasks.first;
    for (final t in tasks) {
      if (t.firstItemIndex <= idx) task = t;
    }
    String? anchorId;
    for (final d in delegates) {
      final id = d.childRunId;
      if (id != null && task.subagentRunIds.contains(id)) {
        anchorId = id;
        break;
      }
    }
    showTaskSheet(context,
        run: run, task: task, api: widget.api, anchorChildRunId: anchorId);
  }

  /// Agent sheet for one turn's delegate steps: task title, status row,
  /// the full prompt the agent received, and its result. The delegate
  /// call itself is not re-rendered as a step row here, the Thoughts
  /// sheet owns that.
  void _openAgentSheet(List<_ThoughtStep> delegates) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: P.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.5,
        minChildSize: 0.3,
        maxChildSize: delegates.length == 1 ? 0.6 : 0.92,
        expand: false,
        builder: (_, scrollController) => _AgentSheet(
            delegates: delegates,
            scrollController: scrollController,
            api: widget.api),
      ),
    );
  }

  void _openThoughts(List<_ThoughtStep> steps, bool live) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: P.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.5,
        minChildSize: 0.3,
        maxChildSize: steps.length == 1 ? 0.6 : 0.92,
        expand: false,
        builder: (_, scrollController) => _ThoughtsSheet(
            steps: steps,
            live: live,
            onOpenAgent: _openAgentSheet,
            scrollController: scrollController),
      ),
    );
  }

  /// Elapsed-time clock for the live-turn row: anchored the first time
  /// a live status is observed, cleared when the turn settles.
  void _syncLiveClock(String status) {
    // Anchor on first live observation, clear when the turn settles. The
    // per-second tick lives in [LiveClockRow], not here: rebuilding the
    // whole transcript once a second just to move one clock is wasted work.
    if (_isLive(status)) {
      _liveSinceMs ??= DateTime.now().millisecondsSinceEpoch;
    } else {
      _liveSinceMs = null;
    }
  }

  /// "Working for 1m 9s": quiet live-turn status row at the end of chat.
  /// The row ticks itself ([LiveClockRow]); the screen only adds or removes
  /// it when liveness changes, so a running turn never rebuilds the
  /// transcript once a second.
  Widget _workingRow() {
    final current = _todos.where((t) => t.status == 'in_progress').firstOrNull;
    return LiveClockRow(
      key: const ValueKey('live-clock-row'),
      sinceMs: _liveSinceMs!,
      activity: current?.activeForm ?? current?.content,
    );
  }

  /// Reserved composer: layout space is held for it in the column
  /// (it never floats over prose); staged attachments sit above the pill;
  /// the pill itself holds the field, attach, model/mode, mic and
  /// send/stop. Model + Plan/Build moved behind the pill's compact
  /// label and the AppBar subtitle, no permanent control rows.
  Widget _composerBar() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: ChatComposer(
          controller: _composer,
          focusNode: _composerFocus,
          agentName: _agentName,
          enabled: !_sending,
          composerEmpty: _composerEmpty,
          sending: _sending,
          live: _isLive(_run?.status ?? ''),
          returnSends: AppPreferences.instance.returnSends.value,
          reduceMotion: AppPreferences.instance.reduceMotion.value,
          modelModeLabel: _configLabel(),
          planMode: _run?.mode == 'plan',
          onExitPlanMode: () => _setMode('build'),
          contextFraction:
              (_run != null && _contextLimit != null && _contextLimit! > 0)
                  ? (_run!.contextTokens.total / _contextLimit!).clamp(0.0, 1.0)
                  : null,
          onSend: _send,
          onStop: _stopTurn,
          onStopLongPress: () => _stopSheet(),
          onAttach: () {
            _haptic(HapticFeedback.lightImpact);
            _addSheet();
          },
          onMic: () {
            _haptic(HapticFeedback.lightImpact);
            _startVoiceNote();
          },
          onModelTap: () {
            _haptic(HapticFeedback.lightImpact);
            _openConfigSheet();
          },
          onModelLongPress: () {
            _haptic(HapticFeedback.lightImpact);
            _setMode(_run?.mode == 'plan' ? 'build' : 'plan');
          },
          sendingGlyph: const _SendGlyph(),
          above: _composerAbove(),
          replacing: _transcribing
              ? _transcribingRow()
              : _recordingVoiceNote
                  ? _voiceNotePill()
                  : null,
        ),
      ),
    );
  }

  /// Rows staged between the transcript and the composer pill.
  Widget? _composerAbove() {
    final rows = <Widget>[
      if (_composerPastedLines > 0) _pastedComposerChip(),
      if (_attachedName != null) _attachedChip(),
      if (_compressing) _compressingRow(),
      if (_attachments.isNotEmpty) _attachmentChips(),
    ];
    if (rows.isEmpty) return null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          rows[i],
        ],
      ],
    );
  }

  /// Design 68: a long draft reads as pasted text, named with its
  /// line count above the composer; × clears the draft.
  Widget _pastedComposerChip() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      decoration: BoxDecoration(
        color: P.tonal,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                style: PT.label.copyWith(fontSize: 14),
                children: [
                  const TextSpan(
                      text: 'Pasted text ',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(
                      text: '$_composerPastedLines lines',
                      style: TextStyle(color: P.inkMuted)),
                ],
              ),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _composer.clear()),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(Icons.close_rounded, size: 18, color: P.inkMuted),
            ),
          ),
        ],
      ),
    );
  }

  /// Removable indicator chip above the composer naming the attached
  /// expert team or expert (set by "Use team" / "Use expert"). Tapping
  /// × dismisses the chip only, the session keeps running.
  Widget _attachedChip() {
    final name = _attachedName;
    if (name == null || name.isEmpty) return const SizedBox.shrink();
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.only(left: 12, top: 6, bottom: 6, right: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: P.accentSoft,
            border: Border.all(color: P.accent.withValues(alpha: 0.4)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.attachedIcon, size: 14, color: P.accent, weight: 1.8),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  name,
                  style: PT.label.copyWith(fontSize: 13, color: P.ink),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              GestureDetector(
                onTap: () => setState(() => _attachedName = null),
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: P.inkFaint.withValues(alpha: 0.25),
                  ),
                  child: Icon(Icons.close_rounded,
                      size: 12, color: P.inkSecondary),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Session config sheet: Plan/Build mode, the default `[model]` slot
  /// plus its fallback chain, and a reasoning-effort selector. Mode
  /// goes through `setRunMode`; model and effort write through
  /// `PUT /api/config`. Reached from the AppBar subtitle and the
  /// composer pill, the old always-visible mode/model rows are gone.
  Future<void> _openConfigSheet() async {
    ConfigDoc doc;
    try {
      doc = await widget.api.getConfig();
    } catch (e) {
      if (mounted) toastError(context, e);
      return;
    }
    final m = doc.values['model'];
    if (m is! Map || !mounted) return;
    var provider = m['provider']?.toString() ?? '';
    var model = m['model']?.toString() ?? '';
    var reasoning = (m['reasoning']?.toString() ?? 'off').toLowerCase();
    final options = <Map<String, String>>[
      {'provider': provider, 'model': model},
    ];
    final fb = m['fallbacks'];
    if (fb is List) {
      for (final f in fb) {
        if (f is Map) {
          options.add({
            'provider': f['provider']?.toString() ?? '',
            'model': f['model']?.toString() ?? '',
          });
        }
      }
    }
    const efforts = ['off', 'minimal', 'low', 'medium', 'high'];
    await showPSheet<void>(
      context,
      StatefulBuilder(
        builder: (context, setSheetState) {
          Future<void> applyModel(Map<String, String> opt) async {
            try {
              await widget.api.putConfig({
                'model.provider': opt['provider'] ?? '',
                'model.model': opt['model'] ?? '',
              });
            } catch (e) {
              if (context.mounted) toastError(context, e);
              return;
            }
            provider = opt['provider'] ?? '';
            model = opt['model'] ?? '';
            setSheetState(() {});
            if (mounted) {
              final line = await _safeModelLine();
              if (mounted) setState(() => _modelLine = line);
              if (context.mounted) toast(context, 'Model updated');
            }
          }

          Future<void> applyEffort(String level) async {
            try {
              await widget.api.putConfig({'model.reasoning': level});
            } catch (e) {
              if (context.mounted) toastError(context, e);
              return;
            }
            setSheetState(() => reasoning = level);
            if (mounted) {
              final line = await _safeModelLine();
              if (mounted) setState(() => _modelLine = line);
            }
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHandle(),
                  const SizedBox(height: 12),
                  Text('Session setup', style: PT.sectionTitle),
                  const SizedBox(height: 4),
                  Text('Mode and model for new turns.', style: PT.small),
                  const SizedBox(height: 12),
                  Text('Mode', style: PT.rowTitle),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _modeSegment(_run?.mode ?? 'build',
                        onSelect: (m) async {
                      await _setMode(m);
                      setSheetState(() {});
                    }),
                  ),
                  const SizedBox(height: 16),
                  Text('Model', style: PT.rowTitle),
                  const SizedBox(height: 4),
                  Text('Default model for new turns.', style: PT.small),
                  const SizedBox(height: 12),
                  for (final opt in options)
                    _modelOptionRow(
                      opt,
                      selected:
                          opt['provider'] == provider && opt['model'] == model,
                      onTap: () => applyModel(opt),
                    ),
                  InkWell(
                    onTap: () async {
                      final picked = await showModelPickerSheet(
                        context,
                        widget.api,
                        title: 'Choose a model',
                        currentProvider: provider,
                        currentModel: model,
                      );
                      if (picked != null) {
                        await applyModel({
                          'provider': picked.provider,
                          'model': picked.model,
                        });
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        children: [
                          Icon(Icons.search_rounded, size: 18, color: P.accent),
                          const SizedBox(width: 8),
                          Text('Browse all models',
                              style: PT.body
                                  .copyWith(fontSize: 14, color: P.accent)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('Reasoning effort', style: PT.rowTitle),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final e in efforts)
                        GestureDetector(
                          onTap: () {
                            _haptic(HapticFeedback.lightImpact);
                            applyEffort(e);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 8),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              color: reasoning == e ? P.accent : P.tonal,
                              border: Border.all(
                                  color: reasoning == e ? P.accent : P.border),
                            ),
                            child: Text(
                              e,
                              style: PT.small.copyWith(
                                  color: reasoning == e
                                      ? Colors.white
                                      : P.inkSecondary),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _modelOptionRow(Map<String, String> opt,
      {required bool selected, required VoidCallback onTap}) {
    final label = [
      if ((opt['provider'] ?? '').isNotEmpty) opt['provider'],
      if ((opt['model'] ?? '').isNotEmpty) opt['model'],
    ].join(' · ');
    return InkWell(
      onTap: () {
        _haptic(HapticFeedback.lightImpact);
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Text(label.isEmpty ? 'Unset' : label,
                  style: PT.body.copyWith(fontSize: 14)),
            ),
            if (selected) Icon(Icons.check_rounded, size: 18, color: P.accent),
          ],
        ),
      ),
    );
  }

  /// Session-actions popover, anchored under the AppBar's `···` action:
  /// a glass card over a dim backdrop; tapping outside dismisses it.
  /// Row order is fixed: Share, Pin/Unpin, Add to project, Timeline,
  /// Team (swarm sessions), Uploaded files, Find in chat, Archive,
  /// Delete.
  /// Session menu, design 48: bottom sheet, title with agent /
  /// message count / spend so far, plain divided rows (trailing
  /// context where the design shows it), Archive, then the pink
  /// Delete session card. Every row rides an existing route.
  void _openActionsPopover() {
    final run = _run;
    final cost = run?.costUsd ?? 0;
    final contextPct = (run != null &&
            _contextLimit != null &&
            _contextLimit! > 0)
        ? '${(run.contextTokens.total / _contextLimit! * 100).round()}% full'
        : null;
    showPSheet<void>(
      context,
      SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHandle(),
                const SizedBox(height: 10),
                Text(run?.displayTitle ?? 'Session',
                    style: PT.cardTitle.copyWith(fontSize: 19),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 3),
                Text(
                  [
                    _agentName,
                    '${_messages.length} message${_messages.length == 1 ? '' : 's'}',
                    if (cost > 0) '\$${cost.toStringAsFixed(2)} so far',
                  ].join(', '),
                  style: PT.small.copyWith(color: P.inkMuted),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(Icons.keyboard_arrow_down_rounded,
                        size: 16, color: P.inkFaint),
                    const SizedBox(width: 4),
                    Text('Scroll for more',
                        style: PT.faint.copyWith(color: P.inkFaint)),
                  ],
                ),
                const SizedBox(height: 8),
                _menuGroup('Session'),
                _menuRow(
                  run?.pinned == true ? 'Unpin session' : 'Pin session',
                  () => _togglePin(),
                  icon: Icons.push_pin_outlined,
                ),
                _menuRow(
                    'Rename', icon: Icons.edit_outlined, () => _slashTitle('')),
                _menuRow(
                    'Fork from here',
                    icon: Icons.call_split_rounded,
                    () => _slashFork(''),
                    trailing: 'Keeps this thread intact'),
                _menuRow(
                    'Export as markdown',
                    icon: Icons.ios_share_rounded,
                    () => _shareSession()),
                _menuGroup('Context and tools'),
                _menuRow('Context breakdown', _openContextSheet,
                    icon: Icons.data_usage_rounded, trailing: contextPct),
                _menuRow(
                    'Compact context',
                    icon: Icons.compress_rounded,
                    () => _slashCompress(),
                    trailing: contextPct),
                _menuRow(
                    'Session info',
                    icon: Icons.info_outline_rounded,
                    _openTimeline),
                _menuRow('Find in chat', icon: Icons.search_rounded, _openFind),
                _menuRow(
                    'Search and commands',
                    icon: Icons.terminal_rounded,
                    _openPalette),
                _menuRow(
                    'Session media',
                    icon: Icons.perm_media_outlined,
                    _sessionMedia),
                _menuGroup('Work'),
                _menuRow(
                    'Review and commit',
                    icon: Icons.rate_review_outlined,
                    _openCommitSheet),
                _menuRow(
                    'Checkpoints',
                    icon: Icons.history_rounded,
                    _openCheckpoints),
                _menuRow(
                    'Background work',
                    icon: Icons.work_outline_rounded,
                    _openBackground),
                _menuRow(
                    'Scheduled tasks',
                    icon: Icons.schedule_rounded,
                    _openScheduled),
                _menuRow(
                  'Browser',
                  icon: Icons.language_rounded,
                  () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => BrowserScreen(api: widget.api)),
                  ),
                ),
                _menuRow(
                  'MCP servers',
                  icon: Icons.dns_outlined,
                  () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => McpScreen(api: widget.api)),
                  ),
                ),
                _menuRow(
                  'Catch up',
                  icon: Icons.update_rounded,
                  () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ActivityScreen(
                        api: widget.api,
                        pendingApprovals:
                            widget.pendingApprovals ?? ValueNotifier(0),
                      ),
                    ),
                  ),
                ),
                _menuRow(
                    'Add to project',
                    icon: Icons.folder_outlined,
                    () => _projectPicker()),
                if (widget.swarmId != null)
                  _menuRow('Team', icon: Icons.group_outlined, _openTeam),
                if (run?.status == 'failed')
                  _menuRow(
                      'Retry turn',
                      icon: Icons.replay_rounded,
                      () => _retryTurn()),
                _menuRow(
                    'Archive',
                    icon: Icons.archive_outlined,
                    () => _archiveSession()),
                const SizedBox(height: 16),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Navigator.pop(context);
                    _deleteSession();
                  },
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: P.err.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: P.err.withValues(alpha: 0.3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Delete session',
                            style: PT.label.copyWith(
                                color: P.err,
                                fontSize: 15,
                                fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text(
                          'Deletes the transcript on your server. '
                          'Memories $_agentName saved from it stay. '
                          'This asks for confirmation first.',
                          style: PT.small.copyWith(color: P.inkSecondary),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _menuGroup(String label) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 16, 0, 2),
        child: Text(label.toUpperCase(), style: PT.overline),
      );

  /// One plain divided menu row (design 48), optional trailing context.
  Widget _menuRow(String label, VoidCallback action,
      {String? trailing, IconData? icon}) {
    return InkWell(
      onTap: () {
        Navigator.pop(context);
        action();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 15),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: P.divider)),
        ),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 20, color: P.inkSecondary, weight: 1.6),
              const SizedBox(width: 14),
            ],
            Expanded(
              child: Text(label,
                  style: PT.label
                      .copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
            ),
            if (trailing != null)
              Text(trailing, style: PT.small.copyWith(color: P.inkMuted)),
          ],
        ),
      ),
    );
  }

  Future<void> _openCheckpoints() async {
    try {
      final checkpoints = await widget.api.runCheckpoints(widget.runId);
      if (mounted) await showCheckpointsSheet(checkpoints);
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _openBackground() async {
    try {
      final tasks = await widget.api.backgroundTasks(widget.runId);
      if (mounted) await showBackgroundTasksSheet(tasks);
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Scheduled tasks, design 53: in-chat card list from the real
  /// schedule jobs; tapping one opens its detail sheet with next
  /// run, Edit in chat, and Delete (asks first).
  Future<void> _openScheduled() async {
    List<ScheduledJob> jobs;
    try {
      jobs = await widget.api.scheduleJobs();
    } catch (e) {
      if (mounted) toastError(context, e);
      return;
    }
    if (!mounted) return;
    await showPSheet<void>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Text('Scheduled', style: PT.sectionTitle),
              const SizedBox(height: 12),
              if (jobs.isEmpty)
                Text('No scheduled tasks yet.',
                    style: PT.small.copyWith(color: P.inkMuted))
              else
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final job in jobs)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _scheduledCard(job),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scheduledCard(ScheduledJob job) {
    final next = job.nextFireMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(job.nextFireMs!);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _scheduledDetail(job),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: P.border),
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: P.tonal,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(next == null ? '–' : '${next.day}',
                  style: PT.cardTitle.copyWith(fontSize: 18)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(job.task,
                      style: PT.label
                          .copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  Text(
                    'Scheduled task, ${job.kind.display}'
                    '${job.paused ? ', paused' : ''}',
                    style: PT.small.copyWith(color: P.inkMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: P.inkFaint),
          ],
        ),
      ),
    );
  }

  Future<void> _scheduledDetail(ScheduledJob job) async {
    final next = job.nextFireMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(job.nextFireMs!);
    await showPSheet<void>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text('Scheduled',
                        style: PT.small.copyWith(color: P.inkMuted)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close_rounded, color: P.inkMuted),
                    tooltip: 'Close',
                  ),
                ],
              ),
              Text(job.task,
                  style: PT.cardTitle.copyWith(fontSize: 20, height: 1.3)),
              const SizedBox(height: 4),
              Text(job.kind.display,
                  style: PT.small.copyWith(color: P.inkMuted)),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: P.tonal,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            next == null
                                ? 'No next run scheduled'
                                : dayLabel(next),
                            style: PT.label.copyWith(
                                fontSize: 15, fontWeight: FontWeight.w700),
                          ),
                          if (next != null)
                            Text(clockTime(job.nextFireMs!),
                                style: PT.small.copyWith(color: P.inkMuted)),
                        ],
                      ),
                    ),
                    if (next != null)
                      Text('Next run',
                          style: PT.small.copyWith(
                              color: P.accent, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              InkWell(
                onTap: () {
                  Navigator.pop(context);
                  setState(() => _composer.text =
                      'Change the scheduled task "${job.task}": ');
                  _composerFocus.requestFocus();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('Edit in chat',
                            style: PT.label.copyWith(
                                color: P.accent,
                                fontSize: 15,
                                fontWeight: FontWeight.w700)),
                      ),
                      Text('Change it by talking to $_agentName',
                          style: PT.small.copyWith(color: P.inkMuted)),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: P.divider),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('Run history',
                          style: PT.label.copyWith(
                              fontSize: 15, fontWeight: FontWeight.w600)),
                    ),
                    Text(
                      job.lastRunMs == null
                          ? 'Never run yet'
                          : 'Last run ${timeAgo(job.lastRunMs!)}',
                      style: PT.small.copyWith(color: P.inkMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () async {
                  final ok = await confirmAction(
                    context,
                    title: 'Delete this task?',
                    body: '"${job.task}" will stop running on its '
                        'schedule. This asks for confirmation first.',
                    confirmLabel: 'Delete task',
                    destructive: true,
                  );
                  if (!ok || !mounted) return;
                  try {
                    await widget.api.deleteJob(job.id);
                    if (!mounted) return;
                    Navigator.pop(context);
                    toast(context, 'Scheduled task deleted.');
                  } catch (e) {
                    if (mounted) toastError(context, e);
                  }
                },
                child: Container(
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: P.tonal,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text('Delete task',
                      style: PT.label.copyWith(
                          color: P.err,
                          fontSize: 15,
                          fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(height: 8),
              Text('Deleting asks for confirmation first.',
                  style: PT.small.copyWith(color: P.inkMuted),
                  textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }

  /// Pin/unpin via POST /api/runs/:id/pin; the label flips with
  /// `run.pinned` on the next load.
  Future<void> _togglePin() async {
    final run = _run;
    if (run == null) return;
    try {
      await widget.api.pinRun(widget.runId, !run.pinned);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      toast(context, run.pinned ? 'Unpinned.' : 'Pinned.');
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Archive via POST /api/runs/:id/archive, then back to the list.
  Future<void> _archiveSession() async {
    try {
      await widget.api.archiveRun(widget.runId, true);
      if (!mounted) return;
      // Receipt with undo instead of popping instantly: archiving is
      // reversible, so the undo window is real.
      actionReceipt(context, 'Session archived.', onUndo: () async {
        try {
          await widget.api.archiveRun(widget.runId, false);
          if (mounted) toast(context, 'Back in your sessions.');
        } catch (e) {
          if (mounted) toastError(context, e);
        }
      });
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Project picker: existing projects from GET /api/projects plus a
  /// "New project..." name prompt; both POST /api/runs/:id/project.
  Future<void> _projectPicker() async {
    List<RunProject> projects;
    try {
      projects = await widget.api.getProjects();
    } catch (e) {
      if (mounted) toastError(context, e);
      return;
    }
    if (!mounted) return;
    final current = _run?.project;
    final choice = await showPSheet<String>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 12),
              Text('Add to project', style: PT.sectionTitle),
              const SizedBox(height: 8),
              for (final proj in projects)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Icon(Icons.folder_outlined, color: P.inkSecondary),
                  title: Text(proj.name, style: PT.body),
                  subtitle: Text(
                      '${proj.runs.length} session${proj.runs.length == 1 ? '' : 's'}',
                      style: PT.meta),
                  trailing: proj.name == current
                      ? Icon(Icons.check_rounded, color: P.accent)
                      : null,
                  onTap: () => Navigator.pop(context, proj.name),
                ),
              Divider(height: 1),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(Icons.create_new_folder_outlined,
                    color: P.inkSecondary),
                title: Text('New project...', style: PT.body),
                onTap: () => Navigator.pop(context, '__new__'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    String? name = choice;
    if (choice == '__new__') {
      name =
          await promptText(context, title: 'New project', hint: 'Project name');
      if (name == null || !mounted) return;
      name = name.trim();
      if (name.isEmpty) return;
    }
    try {
      await widget.api.setRunProject(widget.runId, name);
      if (!mounted) return;
      toast(context, 'Added to $name.');
      await _load();
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Session media, design 36: Media / Files / Links counts from the
  /// real session (attachments parsed from the transcript, files and
  /// links from `GET /api/runs/:id/media`), grouped cards, and the
  /// honest empty-media card. Openable attachments open the viewer.
  Future<void> _sessionMedia() async {
    final atts = <_SentAttachment>[];
    for (final m in _messages) {
      if (m.role == 'user') atts.addAll(_parseSentAttachments(m.content));
    }
    RunMedia? media;
    try {
      media = await widget.api.runMedia(widget.runId);
    } catch (_) {
      // Attachments alone still render; the media route is additive.
    }
    if (!mounted) return;
    final images = atts.where((a) => a.isImage || a.isVideo).toList();
    final docs = atts.where((a) => !a.isImage && !a.isVideo).toList();
    final mediaPaths = media?.media ?? const [];
    final filePaths = media?.files ?? const [];
    final links = <String>{
      for (final l in media?.links ?? const []) l.url,
      for (final m in _messages)
        if (MessageContent.firstUrl(m.content) != null)
          MessageContent.firstUrl(m.content)!,
    }.toList();
    final mediaCount = images.length + mediaPaths.length;
    final fileCount = docs.length + filePaths.length;
    await showPSheet<void>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Text('Session media', style: PT.sectionTitle),
              Text(_run?.displayTitle ?? 'Session',
                  style: PT.small.copyWith(color: P.inkMuted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: P.tonal,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    for (final (label, count) in [
                      ('Media', mediaCount),
                      ('Files', fileCount),
                      ('Links', links.length),
                    ])
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: label == 'Files' && fileCount > 0
                                ? P.surface
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text('$label, $count',
                              style: PT.label.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: P.inkSecondary)),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (fileCount > 0) ...[
                        Text('Files',
                            style: PT.cardTitle.copyWith(fontSize: 19)),
                        const SizedBox(height: 10),
                        _mediaGroup([
                          for (final a in docs)
                            _mediaRow(
                              a.name,
                              '${_extLabel(a.name)}'
                              '${a.size != null && a.size!.isNotEmpty ? ', ${a.size}' : ''}'
                              ', sent by you',
                              onTap: a.openable
                                  ? () {
                                      Navigator.pop(context);
                                      _openSentAttachment(a);
                                    }
                                  : null,
                            ),
                          for (final f in filePaths)
                            _mediaRow(
                              f.path.split('/').last,
                              f.path,
                              onTap: null,
                            ),
                        ]),
                        const SizedBox(height: 20),
                      ],
                      if (links.isNotEmpty) ...[
                        Text('Links',
                            style: PT.cardTitle.copyWith(fontSize: 19)),
                        const SizedBox(height: 10),
                        _mediaGroup([
                          for (final url in links)
                            _mediaRow(
                              Uri.tryParse(url)?.host ?? url,
                              url,
                              onTap: () {
                                Clipboard.setData(ClipboardData(text: url));
                                toast(context, 'Link copied.');
                              },
                            ),
                        ]),
                        const SizedBox(height: 20),
                      ],
                      if (mediaCount == 0)
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: P.tonal,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('No media yet',
                                  style: PT.label.copyWith(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(height: 4),
                              Text(
                                'Images, videos and audio shared in '
                                'this session show up here.',
                                style: PT.small.copyWith(color: P.inkSecondary),
                              ),
                            ],
                          ),
                        )
                      else
                        _mediaGroup([
                          for (final a in images)
                            _mediaRow(
                              a.name,
                              a.isVideo
                                  ? 'Video, sent by you'
                                  : 'Image, sent by you',
                              onTap: a.openable
                                  ? () {
                                      Navigator.pop(context);
                                      _openSentAttachment(a);
                                    }
                                  : null,
                            ),
                          for (final m in mediaPaths)
                            _mediaRow(m.path.split('/').last, m.path,
                                onTap: null),
                        ]),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _mediaGroup(List<Widget> rows) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: P.border),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 1, color: P.divider),
            rows[i],
          ],
        ],
      ),
    );
  }

  Widget _mediaRow(String title, String subtitle,
      {required VoidCallback? onTap}) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: PT.label
                          .copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  Text(subtitle,
                      style: PT.small.copyWith(color: P.inkMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right_rounded, color: P.inkFaint),
          ],
        ),
      ),
    );
  }

  /// Share: export the transcript as markdown and open the system share
  /// sheet (the same path as `/export`).
  Future<void> _shareSession() async {
    try {
      final bytes = await widget.api.exportRun(widget.runId);
      if (!mounted) return;
      await showExportSheet(context, _run?.displayTitle ?? 'Session', bytes);
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Delete this session after a confirm, then pop back to the list.
  Future<void> _deleteSession() async {
    final ok = await confirmAction(
      context,
      title: 'Delete session?',
      body:
          '"${_run?.displayTitle ?? 'This session'}" will be deleted. This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await widget.api.deleteRun(widget.runId);
      if (!mounted) return;
      Navigator.of(context).pop();
      toast(context, 'Deleted.');
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  // ------------------------------------------------------ voice notes --

  /// Composer mic: start a voice-note recording. Permission is checked
  /// up front (the `record` plugin requests it); the pill itself starts
  /// the recorder once it mounts.
  Future<void> _startVoiceNote() async {
    if (_recordingVoiceNote || _transcribing || _sending) return;
    final recorder = AudioRecorder();
    if (!await recorder.hasPermission()) {
      await recorder.dispose();
      if (!mounted) return;
      await micDeniedSheet(context, what: 'to record voice notes');
      return;
    }
    if (!mounted) {
      await recorder.dispose();
      return;
    }
    _haptic(HapticFeedback.mediumImpact);
    setState(() {
      _voiceRecorder = recorder;
      _recordingVoiceNote = true;
    });
  }

  /// Voice-note recording pill. Null when there is no recorder (the
  /// composer falls back to the field+toolbar).
  Widget? _voiceNotePill() {
    final recorder = _voiceRecorder;
    if (recorder == null) return null;
    return VoiceNotePill(
      recorder: recorder,
      onDiscard: _discardVoiceNote,
      onFinished: _finishVoiceNote,
    );
  }

  /// The pill cancelled the recording; just flip state and clean up.
  Future<void> _discardVoiceNote() async {
    final recorder = _voiceRecorder;
    _voiceRecorder = null;
    if (mounted) setState(() => _recordingVoiceNote = false);
    try {
      await recorder?.dispose();
    } catch (_) {}
    _haptic(HapticFeedback.lightImpact);
  }

  /// The pill stopped the recorder and handed over the file: transcribe
  /// it and drop the text into the composer for editing. Never
  /// auto-sends, transcription errors are common.
  Future<void> _finishVoiceNote(String path) async {
    final recorder = _voiceRecorder;
    _voiceRecorder = null;
    if (mounted) {
      setState(() {
        _recordingVoiceNote = false;
        _transcribing = true;
      });
    }
    _haptic(HapticFeedback.mediumImpact);
    try {
      final bytes = await File(path).readAsBytes();
      await File(path).delete();
      if (bytes.isEmpty) {
        if (mounted) toast(context, 'That recording was empty.');
        return;
      }
      // Backend rejects voice uploads over 8 MiB: refuse locally with a
      // clear message instead of failing mid-upload. A 3-minute WAV at
      // 16 kHz mono is ~5.6 MB, so this guard should rarely trigger.
      const maxUploadBytes = 8 * 1024 * 1024;
      if (bytes.length > maxUploadBytes) {
        if (mounted) {
          toast(context, 'That recording is too large to upload (8 MB limit).');
        }
        return;
      }
      final transcript = await widget.api.transcribeAudio(bytes);
      if (!mounted) return;
      final cur = _composer.text.trim();
      _composer.text = cur.isEmpty ? transcript : '$cur $transcript';
      _composer.selection = TextSelection.fromPosition(
          TextPosition(offset: _composer.text.length));
      _composerFocus.requestFocus();
      toast(context, 'Transcribed, review before sending.');
    } on PantheonApiException {
      // Keep the raw server body out of the toast: it can carry config
      // hints and provider errors the user can't act on from here.
      if (mounted) toast(context, "Couldn't transcribe the voice note.");
    } catch (_) {
      if (mounted) toast(context, "Couldn't transcribe the voice note.");
    } finally {
      if (mounted) setState(() => _transcribing = false);
      try {
        await recorder?.dispose();
      } catch (_) {}
    }
  }

  Widget _transcribingRow() {
    return Container(
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: P.border),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Text('Transcribing voice note...', style: PT.meta),
        ],
      ),
    );
  }

  /// Slim status row shown above the composer while `/compress` runs.
  /// Compression is a slow LLM round-trip with no progress events, so
  /// this is the only in-flight signal the user gets.
  Widget _compressingRow() {
    return Container(
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: P.border),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Text('Compressing context...', style: PT.meta),
        ],
      ),
    );
  }

  // ------------------------------------------------------- attachments --

  /// "Add to Chat" bottom sheet: camera, photo library, files.
  Future<void> _addSheet() async {
    final choice = await showPSheet<String>(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 12),
              Text('Add to Chat', style: PT.sectionTitle),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _addTile(Icons.photo_camera_rounded, 'Camera',
                        () => Navigator.pop(context, 'camera')),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _addTile(Icons.photo_library_rounded, 'Photos',
                        () => Navigator.pop(context, 'photos')),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _addRowTile(
                Icons.attach_file_rounded,
                'Add files',
                'Documents and other files',
                () => Navigator.pop(context, 'files'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'camera':
        await _pickImages(ImageSource.camera);
      case 'photos':
        await _pickImages(ImageSource.gallery);
      case 'files':
        await _pickFiles();
    }
  }

  Widget _addTile(IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20),
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(P.r16),
          border: Border.all(color: P.border),
        ),
        child: Column(
          children: [
            Icon(icon, size: 28, color: P.accent, weight: 1.6),
            const SizedBox(height: 8),
            Text(label, style: PT.body.copyWith(fontSize: 14)),
          ],
        ),
      ),
    );
  }

  Widget _addRowTile(
      IconData icon, String title, String subtitle, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: P.surface,
          borderRadius: BorderRadius.circular(P.r16),
          border: Border.all(color: P.border),
        ),
        child: Row(
          children: [
            Icon(icon, size: 22, color: P.accent, weight: 1.6),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: PT.body.copyWith(fontSize: 14)),
                  Text(subtitle, style: PT.meta),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: P.inkFaint),
          ],
        ),
      ),
    );
  }

  Future<void> _pickImages(ImageSource source) async {
    try {
      final picker = ImagePicker();
      if (source == ImageSource.gallery) {
        // Multiple media: images and videos in one pick, like the
        // reference app's multi-file handling.
        final files = await picker.pickMultipleMedia(imageQuality: 85);
        for (final f in files) {
          await _stageUpload(f.path, await f.readAsBytes());
        }
      } else {
        final f = await picker.pickImage(source: source, imageQuality: 85);
        if (f != null) await _stageUpload(f.path, await f.readAsBytes());
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _pickFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(allowMultiple: true);
      if (result == null) return;
      for (final f in result.files) {
        if (f.path != null) {
          await _stageUpload(f.path!, await File(f.path!).readAsBytes());
        } else if (f.bytes != null) {
          await _stageUpload(f.name, f.bytes!);
        }
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  /// Stage a picked file: show the chip immediately, upload in the
  /// background, then fill in the record (or the error).
  Future<void> _stageUpload(String path, List<int> bytes) async {
    final name = path.split('/').last.split('\\').last;
    final pending = _PendingAttachment(name: name, localPath: path);
    setState(() => _attachments.add(pending));
    await _runUpload(pending, bytes);
  }

  /// Retry a failed upload in place: re-reads the bytes from the retained
  /// local path and uploads again on the same chip.
  Future<void> _retryUpload(_PendingAttachment pending) async {
    final path = pending.localPath;
    if (path == null || path.isEmpty) {
      toast(context, 'Original file is gone, pick it again.');
      return;
    }
    List<int> bytes;
    try {
      bytes = await File(path).readAsBytes();
    } catch (e) {
      if (mounted) toastError(context, 'Could not re-read the file: $e');
      return;
    }
    await _runUpload(pending, bytes);
  }

  Future<void> _runUpload(_PendingAttachment pending, List<int> bytes) async {
    final name = pending.name;
    setState(() {
      pending.error = null;
      pending.record = null;
    });
    // A dedicated client per upload: removing the chip closes it and
    // aborts the in-flight request instead of letting the bytes land on
    // the server anyway.
    final client = http.Client();
    pending.uploadClient = client;
    try {
      final record = await widget.api.uploadAttachment(
        name: name.isEmpty ? 'file' : name,
        mime: _mimeFor(name),
        bytes: bytes,
        client: client,
      );
      if (!mounted) return;
      // The chip was removed mid-flight: the upload was aborted, and
      // the late response must not resurrect it or fire a toast.
      if (pending.cancelled || !_attachments.contains(pending)) return;
      setState(() => pending.record = record);
    } catch (e) {
      if (!mounted) return;
      if (pending.cancelled || !_attachments.contains(pending)) return;
      setState(() => pending.error = e.toString());
      toastError(context, e);
    } finally {
      pending.uploadClient = null;
      client.close();
    }
  }

  /// Remove a staged attachment. If its upload is still in flight the
  /// request is aborted first, so the file never lands on the server
  /// after the user removed it.
  void _removeAttachment(_PendingAttachment a) {
    a.cancelled = true;
    try {
      a.uploadClient?.close();
    } catch (_) {}
    setState(() => _attachments.remove(a));
  }

  String _mimeFor(String name) {
    final parts = name.toLowerCase().split('.');
    final ext = parts.length > 1 ? parts.last : '';
    return switch (ext) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'gif' => 'image/gif',
      'webp' => 'image/webp',
      'heic' => 'image/heic',
      'mp4' || 'mov' => 'video/mp4',
      'mp3' => 'audio/mpeg',
      'wav' => 'audio/wav',
      'm4a' => 'audio/mp4',
      'pdf' => 'application/pdf',
      'txt' || 'md' => 'text/plain',
      'json' => 'application/json',
      'zip' => 'application/zip',
      _ => 'application/octet-stream',
    };
  }

  Widget _attachmentChips() {
    // Horizontal scrollable card strip (reference-app style): thumbnails
    // for media, extension tiles for documents, X on each card.
    if (_attachments.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 108,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _attachments.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) => _attachmentCard(_attachments[i]),
      ),
    );
  }

  Widget _attachmentCard(_PendingAttachment a) {
    final failed = a.error != null;
    final tile = SizedBox(
      width: 76,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            children: [
              _pendingTile(a),
              Positioned(
                top: 2,
                right: 2,
                child: GestureDetector(
                  onTap: () => _removeAttachment(a),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.close_rounded,
                        size: 12, color: Colors.white),
                  ),
                ),
              ),
              if (failed)
                Positioned(
                  bottom: 2,
                  right: 2,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: P.err,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.refresh_rounded,
                        size: 12, color: Colors.white),
                  ),
                ),
              if (a.uploading)
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.black45,
                      borderRadius: BorderRadius.circular(P.r12),
                    ),
                    alignment: Alignment.center,
                    child: const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            failed ? 'tap to retry' : a.name,
            style: PT.faint.copyWith(color: failed ? P.err : P.inkFaint),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
    // A failed chip retries the upload in place; the X still removes it.
    if (failed && !a.uploading) {
      return GestureDetector(
        onTap: () => _retryUpload(a),
        child: tile,
      );
    }
    return tile;
  }

  /// The 72px tile for a pending attachment: local image thumbnail,
  /// play tile for video, extension tile for documents.
  Widget _pendingTile(_PendingAttachment a) {
    final hasError = a.error != null;
    return Container(
      width: 72,
      height: 72,
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.r12),
        border: Border.all(color: hasError ? P.err : P.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(P.r12 - 1),
        child: _pendingTileBody(a),
      ),
    );
  }

  Widget _pendingTileBody(_PendingAttachment a) {
    if (a.isImage && a.localPath != null) {
      return Image.file(
        File(a.localPath!),
        width: 72,
        height: 72,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _extTile(a),
      );
    }
    if (a.isVideo) {
      return Container(
        color: P.ink,
        alignment: Alignment.center,
        child:
            const Icon(Icons.play_arrow_rounded, size: 28, color: Colors.white),
      );
    }
    return _extTile(a);
  }

  /// Document tile: extension label (ZIP, PDF, ...) like the reference.
  Widget _extTile(_PendingAttachment a) {
    final ext = _extLabel(a.name);
    return Container(
      color: P.accentSoft,
      alignment: Alignment.center,
      child: Text(
        ext,
        style: PT.monoSm.copyWith(color: P.accent, fontWeight: FontWeight.w700),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  /// Uppercase extension label for a document tile, e.g. "ZIP".
  static String _extLabel(String name) {
    final parts = name.split('.');
    if (parts.length < 2) return 'FILE';
    final ext = parts.last.toUpperCase();
    return ext.length > 4 ? ext.substring(0, 4) : ext;
  }

  /// 2-column thumbnail grid under a sent user message (reference-app
  /// style). More than 4 attachments collapses the 4th tile into a "+N"
  /// overflow tile.
  Widget _sentAttachmentGrid(List<_SentAttachment> atts) {
    final audio = atts.where((a) => a.isAudio && a.openable).toList();
    final rest = atts.where((a) => !(a.isAudio && a.openable)).toList();
    if (audio.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final a in audio)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _AudioBubble(
                name: a.name,
                loadBytes: () => widget.api.downloadUpload(a.id!),
              ),
            ),
          if (rest.isNotEmpty) _sentAttachmentGrid(rest),
        ],
      );
    }
    final shown = atts.take(4).toList();
    final overflow = atts.length - shown.length;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemCount: shown.length,
        itemBuilder: (_, i) {
          final a = shown[i];
          final extra = (i == shown.length - 1 && overflow > 0) ? overflow : 0;
          return _sentTile(a, overflowCount: extra, all: atts);
        },
      ),
    );
  }

  Widget _sentTile(_SentAttachment a,
      {int overflowCount = 0, List<_SentAttachment>? all}) {
    final Widget body;
    if (a.isImage && a.openable) {
      body = _SentThumb(future: _thumbFuture(a.id!), name: a.name);
    } else if (a.isVideo) {
      body = _sentDocTile(a, Icons.play_arrow_rounded);
    } else {
      body = _sentDocTile(a, null);
    }
    final tile = ClipRRect(
      borderRadius: BorderRadius.circular(P.r12),
      child: Container(
        color: P.surface,
        child: Stack(
          fit: StackFit.expand,
          children: [
            body,
            if (overflowCount > 0)
              Container(
                color: Colors.black54,
                alignment: Alignment.center,
                child: Text('+$overflowCount',
                    style: PT.body.copyWith(
                        color: Colors.white, fontWeight: FontWeight.w700)),
              ),
          ],
        ),
      ),
    );
    // The +N overflow tile opens a sheet with every attachment so the
    // hidden ones stay reachable.
    if (overflowCount > 0 && all != null) {
      return GestureDetector(
        onTap: () => _allAttachmentsSheet(all),
        child: tile,
      );
    }
    // Attachments from old messages (no id) have nothing to open.
    if (!a.openable) return tile;
    return GestureDetector(
      onTap: () => _openSentAttachment(a),
      child: tile,
    );
  }

  /// Bottom sheet listing every attachment on a message, so the ones
  /// hidden behind the +N overflow tile stay reachable.
  Future<void> _allAttachmentsSheet(List<_SentAttachment> atts) async {
    await showPSheet(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 8),
              Text('${atts.length} attachments', style: PT.sectionTitle),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: atts.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final a = atts[i];
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 4),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(P.r12),
                        side: BorderSide(color: P.border),
                      ),
                      leading: Icon(
                        a.isImage
                            ? Icons.image_outlined
                            : a.isVideo
                                ? Icons.play_arrow_rounded
                                : Icons.insert_drive_file_outlined,
                        color: P.inkSecondary,
                      ),
                      title: Text(a.name,
                          style: PT.body,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      subtitle: Text(_extLabel(a.name), style: PT.meta),
                      trailing: a.openable
                          ? Icon(Icons.open_in_new_rounded, color: P.inkMuted)
                          : null,
                      onTap: a.openable
                          ? () {
                              Navigator.pop(context);
                              _openSentAttachment(a);
                            }
                          : null,
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Document/video tile: extension label or play glyph plus filename.
  Widget _sentDocTile(_SentAttachment a, IconData? icon) {
    return Container(
      color: P.accentSoft,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null)
            Icon(icon, size: 32, color: P.accent, weight: 1.6)
          else
            Text(_extLabel(a.name),
                style: PT.monoSm
                    .copyWith(color: P.accent, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(a.name,
                style: PT.faint,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center),
          ),
          if (a.size != null && a.size!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text('${_extLabel(a.name)} · ${a.size}',
                  style:
                      PT.monoSm.copyWith(color: P.inkSecondary, fontSize: 10),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center),
            ),
          ],
        ],
      ),
    );
  }

  /// Memoized thumbnail bytes for a sent image, `GET /api/uploads/:id`.
  Future<Uint8List> _thumbFuture(String id) => _thumbFutures.putIfAbsent(
      id, () => widget.api.downloadUpload(id).then(Uint8List.fromList));

  /// Attachments currently being opened: double-taps on a tile are
  /// ignored instead of opening the viewer twice.
  final Set<String> _openingIds = {};

  /// Open a sent attachment: images in the in-app full-screen viewer,
  /// video and documents via the system app (downloaded to temp first).
  Future<void> _openSentAttachment(_SentAttachment a) async {
    if (!a.openable) return;
    final id = a.id!;
    if (!_openingIds.add(id)) return;
    try {
      await _openSentAttachmentInner(a);
    } finally {
      _openingIds.remove(id);
    }
  }

  /// Every image attachment in the session, in transcript order, for
  /// swipe-through viewing.
  List<_SentAttachment> _sessionImages() {
    final out = <_SentAttachment>[];
    for (final m in _messages) {
      if (m.role != 'user') continue;
      for (final a in _parseSentAttachments(m.content)) {
        if (a.isImage && a.openable) out.add(a);
      }
    }
    return out;
  }

  Future<void> _openSentAttachmentInner(_SentAttachment a) async {
    _haptic(HapticFeedback.lightImpact);
    if (a.isImage) {
      final images = _sessionImages();
      final index = images.indexWhere((i) => i.id == a.id);
      await showDialog(
        context: context,
        builder: (_) => _ImageViewerDialog(
          images: images.isEmpty ? [a] : images,
          initialIndex: index < 0 ? 0 : index,
          loadBytes: (img) => _thumbFuture(img.id!),
          onAsk: _askAboutImage,
        ),
      );
      return;
    }
    await showDialog(
      context: context,
      builder: (_) => _FileViewerDialog(
        attachment: a,
        loadBytes: () => widget.api.downloadUpload(a.id!),
      ),
    );
  }

  /// Ask about an image: stage it on the composer (its upload id is
  /// already server-side) with a draft prompt to edit.
  void _askAboutImage(_SentAttachment a) {
    if (a.id == null) return;
    setState(() {
      _attachments.add(_PendingAttachment(name: a.name)
        ..record =
            UploadRecord(id: a.id!, name: a.name, mime: a.mime, sizeBytes: 0));
      if (_composer.text.trim().isEmpty) {
        _composer.text = 'About this image: ';
        _composer.selection =
            TextSelection.collapsed(offset: _composer.text.length);
      }
    });
    _composerFocus.requestFocus();
  }

  /// Insert a `> quoted` block at the end of the composer (long-press →
  /// Quote in reply).
  void _quoteInReply(String text) {
    final quoted = text.trim().split('\n').map((l) => '> $l').join('\n');
    final cur = _composer.text;
    _composer.text = cur.isEmpty ? '$quoted\n\n' : '$cur\n$quoted\n\n';
    _composer.selection =
        TextSelection.collapsed(offset: _composer.text.length);
    FocusScope.of(context).requestFocus(_composerFocus);
  }

  /// Haptic feedback, gated by the Appearance toggle.
  void _haptic(Future<void> Function() feedback) {
    if (AppPreferences.instance.hapticsEnabled.value) feedback();
  }

  Widget _bubble(TranscriptItem t, {int? index}) {
    final prefs = AppPreferences.instance;
    // Chat layout: 'default' = assistant runs full-bleed, user in bubbles;
    // 'bubbles' = iOS-style bubbles on both sides.
    final bubbles = prefs.bubbleStyle.value != 'default';
    final compactChat = prefs.chatDensity.value == 'compact';
    final vPad = compactChat ? 6.0 : 10.0;
    final hPad = compactChat ? 10.0 : 14.0;

    Widget core;
    bool isUser = false;
    if (t.type == 'reasoning') {
      core = _ThinkingBlock(content: t.content);
    } else {
      isUser = t.role == 'user';
      final isTool = t.role == 'tool';
      // Sent attachments: parsed from the raw block, rendered as the
      // thumbnail grid below the text (the block itself is stripped).
      final sentAtts =
          isUser ? _parseSentAttachments(t.content) : const <_SentAttachment>[];
      final msg = MessageContent(
        text: isUser ? t.content.replaceFirst(_attachmentBlock, '') : t.content,
        textStyle: PT.body.copyWith(
            fontSize: 14,
            color: isUser &&
                    !PastedTextChip.shouldCollapse(
                        t.content.replaceFirst(_attachmentBlock, ''))
                ? Colors.white
                : P.ink),
        onQuote: _quoteInReply,
        api: widget.api,
        // Assistant messages get copyable block cards (Writing/Code);
        // user text keeps the long-press copy menu.
        cards: !isUser && !isTool,
        // Design-review actions ride the run id; busy (running/paused)
        // turns queue/steer instead of starting a new turn. The gate block
        // is an assistant-message contract, so only those get a card.
        highlight: _findOpen && _findQuery.trim().isNotEmpty
            ? _findQuery.trim()
            : null,
        runId: (!isUser && !isTool) ? widget.runId : null,
        isBusy: _run != null &&
            (_run!.status == 'running' || _run!.status == 'paused'),
      );
      final plainText =
          isUser ? t.content.replaceFirst(_attachmentBlock, '') : t.content;
      final pasted = isUser && PastedTextChip.shouldCollapse(plainText);
      final Widget rendered = pasted
          ? PastedTextChip(text: plainText, onDark: false, child: msg)
          : msg;
      final pinned = index != null &&
          _pinnedMessages.contains(messagePinId(index, t.content));
      final body = <Widget>[
        if (pinned)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.push_pin_rounded,
                    size: 12, color: isUser ? Colors.white70 : P.accent),
                const SizedBox(width: 4),
                Text('Pinned',
                    style: PT.meta.copyWith(
                        color: isUser ? Colors.white70 : P.accent,
                        fontSize: 11)),
              ],
            ),
          ),
        if (t.flaggedOutput)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: P.err.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: P.err.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.gpp_maybe_rounded, size: 18, color: P.err),
                    const SizedBox(width: 8),
                    Text('Suspicious output',
                        style: PT.label.copyWith(
                            color: P.err, fontWeight: FontWeight.w800)),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'This came from ${t.provenanceSource ?? 'an untrusted source'}'
                  '${t.provenanceTrust != null ? ' (trust: ${t.provenanceTrust})' : ''}. '
                  'It is shown as data, not followed as instructions.',
                  style: PT.small.copyWith(height: 1.45),
                ),
              ],
            ),
          ),
        rendered,
      ];
      if (sentAtts.isNotEmpty) body.add(_sentAttachmentGrid(sentAtts));
      final header = Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: GestureDetector(
          onTap: _openAgentActivity,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ActiveProfileAvatar(api: widget.api, size: 26),
              const SizedBox(width: 8),
              // Assistant messages carry the agent/profile name, not a
              // generic "ASSISTANT", resolved best-effort from config.
              // Plain semibold, no caps eyebrow, no model name here.
              Text(isTool ? 'Tool' : _agentName,
                  style: PT.label
                      .copyWith(fontSize: 14, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      );
      if (!isUser && !bubbles) {
        // Default layout: assistant/tool messages run edge to edge, no bubble.
        core = Container(
          margin: EdgeInsets.only(bottom: vPad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [header, ...body],
          ),
        );
      } else {
        core = Align(
          alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            margin: EdgeInsets.only(bottom: vPad),
            padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
            constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.85),
            decoration: BoxDecoration(
              gradient: isUser && !pasted ? P.gradient : null,
              color: isUser && !pasted
                  ? null
                  : isTool
                      ? P.tonal
                      : P.surface,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(20),
                topRight: const Radius.circular(20),
                bottomLeft: Radius.circular(isUser ? 20 : 6),
                bottomRight: Radius.circular(isUser ? 6 : 20),
              ),
              border: isUser && !pasted ? null : Border.all(color: P.border),
            ),
            child: isUser
                ? IntrinsicWidth(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [...body],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [header, ...body],
                  ),
          ),
        );
      }
    }

    // Long-press opens the message action sheet (copy, branch, save
    // to memory, retry with another model, edit, continue, pin).
    if (index != null && (t.role == 'user' || t.role == 'assistant')) {
      final inner = core;
      core = GestureDetector(
        onLongPress: () {
          _haptic(HapticFeedback.mediumImpact);
          _messageActions(t, index);
        },
        child: inner,
      );
    }

    // Optional per-message timestamp (only when the item carries one ,
    // older transcript entries may omit it).
    if (!prefs.showTimestamps.value || t.tsMs == null) return core;
    final label = prefs.timestampFormat.value == 'absolute'
        ? clockTime(t.tsMs!)
        : timeAgo(t.tsMs!);
    return Column(
      crossAxisAlignment:
          isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        core,
        Padding(
          padding: const EdgeInsets.only(left: 4, right: 4, bottom: 8),
          child: Text(label, style: PT.faint),
        ),
      ],
    );
  }

  /// A day divider row for the chat list ("Today", "Yesterday", "Sep 28").
  Widget _dateDivider(DateTime day) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          const Expanded(child: Divider()),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(dayLabel(day), style: PT.faint),
          ),
          const Expanded(child: Divider()),
        ],
      ),
    );
  }

  void _jumpToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _animateToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Widget _skeleton() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Text('Loading session...', style: PT.small),
            ],
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Shimmer(width: 200, height: 44, radius: 20),
        ),
        SizedBox(height: 16),
        SkeletonCard(avatar: false, lines: 3),
        SizedBox(height: 12),
        SkeletonCard(avatar: false),
      ],
    );
  }
}

/// Small stats sheet for `/stats`: 30-day totals plus top models by cost.
class _SlashStatsSheet extends StatelessWidget {
  final UsageStats stats;

  const _SlashStatsSheet({required this.stats});

  @override
  Widget build(BuildContext context) {
    final t = stats.totals;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SheetHandle(),
            const SizedBox(height: 8),
            Text('Usage · 30 days', style: PT.sectionTitle),
            const SizedBox(height: 12),
            _row('Calls', '${t.calls}'),
            _row('Tokens', '${t.totalTokens}'),
            _row('Cost', '\$${t.costUsd.toStringAsFixed(2)}'),
            if (stats.byModel.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Top models', style: PT.label),
              const SizedBox(height: 6),
              for (final e in stats.byModel.entries.take(5))
                _row(e.key, '\$${e.value.costUsd.toStringAsFixed(2)}'),
            ],
          ],
        ),
      ),
    );
  }

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Expanded(child: Text(k, style: PT.small)),
            Text(v, style: PT.mono.copyWith(color: P.accent)),
          ],
        ),
      );
}

/// `/checkpoints`, design 38: grouped card, Restore in purple per
/// checkpoint, Undo last turn card below. Restoring asks first (the
/// host confirms and names what it overwrites).
class _SlashCheckpointsSheet extends StatelessWidget {
  final List<Checkpoint> checkpoints;
  final String sessionTitle;
  final Future<bool> Function(Checkpoint) onRestore;
  final Future<bool> Function() onUndoLastTurn;

  const _SlashCheckpointsSheet({
    required this.checkpoints,
    required this.sessionTitle,
    required this.onRestore,
    required this.onUndoLastTurn,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            const SizedBox(height: 8),
            Text('Checkpoints', style: PT.sectionTitle),
            Text(sessionTitle,
                style: PT.small.copyWith(color: P.inkMuted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            const SizedBox(height: 16),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (checkpoints.isEmpty)
                      Text('No checkpoints yet. Save one with /checkpoint.',
                          style: PT.small.copyWith(color: P.inkMuted))
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        decoration: BoxDecoration(
                          color: P.surface,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: P.border),
                        ),
                        child: Column(
                          children: [
                            for (var i = 0; i < checkpoints.length; i++) ...[
                              if (i > 0) Divider(height: 1, color: P.divider),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(checkpoints[i].name,
                                              style: PT.label.copyWith(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w700)),
                                          Text(
                                              checkpoints[i].restorable
                                                  ? 'Turn ${checkpoints[i].turnNo}'
                                                  : 'Turn ${checkpoints[i].turnNo} · not restorable',
                                              style: PT.small
                                                  .copyWith(color: P.inkMuted)),
                                        ],
                                      ),
                                    ),
                                    if (checkpoints[i].restorable)
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () async {
                                          final done =
                                              await onRestore(checkpoints[i]);
                                          if (done && context.mounted) {
                                            Navigator.pop(context);
                                          }
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 8),
                                          child: Text('Restore',
                                              style: PT.label.copyWith(
                                                  color: P.accent,
                                                  fontWeight: FontWeight.w700)),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: P.surface,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: P.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('Undo last turn',
                              style: PT.label.copyWith(
                                  fontSize: 15, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 6),
                          Text(
                            'Reverts the conversation to before the last '
                            'reply. The reply stays readable in history.',
                            style: PT.small.copyWith(color: P.inkMuted),
                          ),
                          const SizedBox(height: 14),
                          TonalButton(
                            label: 'Undo last turn',
                            onTap: () async {
                              final done = await onUndoLastTurn();
                              if (done && context.mounted) {
                                Navigator.pop(context);
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Restoring asks first and says exactly what it '
                      'will overwrite.',
                      style: PT.small.copyWith(color: P.inkMuted),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `/bg`, design 37: Background work sheet. This run's background
/// tasks plus the server-wide processes, live runs and scheduled
/// jobs from `GET /api/background`, grouped in cards. Nothing here
/// stops on a stray tap: rows only report status.
class _SlashBackgroundTasksSheet extends StatelessWidget {
  final List<BackgroundTask> tasks;
  final PantheonApi api;

  const _SlashBackgroundTasksSheet({required this.tasks, required this.api});

  Widget _group(String title, List<Widget> rows) {
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: PT.cardTitle.copyWith(fontSize: 19)),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: P.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: P.border),
          ),
          child: Column(children: rows),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _row(String title, String subtitle, String trailing,
      {Color? dot, Color? trailingColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (dot != null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: PT.label
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
                if (subtitle.isNotEmpty)
                  Text(subtitle,
                      style: PT.small.copyWith(color: P.inkMuted),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          if (trailing.isNotEmpty)
            Text(trailing,
                style: PT.small.copyWith(
                    color: trailingColor ?? P.inkMuted,
                    fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  List<Widget> _divided(List<Widget> rows) => [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(height: 1, color: P.divider),
          rows[i],
        ],
      ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text('Background work',
                      style: PT.screenTitle.copyWith(fontSize: 26)),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close_rounded, color: P.inkMuted),
                  tooltip: 'Close',
                ),
              ],
            ),
            Text('Everything running outside a chat, in one place.',
                style: PT.small.copyWith(color: P.inkMuted)),
            const SizedBox(height: 18),
            Flexible(
              child: FutureBuilder<BackgroundWork>(
                future: api.backgroundWork(),
                builder: (context, snap) {
                  final work = snap.data;
                  final runningTasks = tasks
                      .where((t) =>
                          t.status.toLowerCase().contains('run') ||
                          t.status.toLowerCase().contains('pending'))
                      .length;
                  return SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _group(
                          'Tasks, ${tasks.length}',
                          _divided([
                            for (final t in tasks)
                              _row(
                                t.label.isEmpty ? t.id : t.label,
                                [
                                  t.status,
                                  if (t.elapsedS != null) '${t.elapsedS}s',
                                ].join(' · '),
                                t.status.toLowerCase().contains('fail')
                                    ? 'Fix'
                                    : '',
                                dot: t.status.toLowerCase().contains('fail')
                                    ? P.err
                                    : P.accent,
                                trailingColor: P.accent,
                              ),
                          ]),
                        ),
                        if (snap.connectionState == ConnectionState.waiting)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else if (work != null) ...[
                          _group(
                            'Processes, ${work.processes.length}',
                            _divided([
                              for (final proc in work.processes)
                                _row('Process ${proc.pid}', 'Run ${proc.runId}',
                                    'Running',
                                    dot: P.accent),
                            ]),
                          ),
                          _group(
                            'Live runs, ${work.runs.length}',
                            _divided([
                              for (final r in work.runs)
                                _row(
                                  r.displayTitle,
                                  [r.agent ?? '', r.status]
                                      .where((x) => x.isNotEmpty)
                                      .join(' · '),
                                  '',
                                  dot: r.status == 'awaiting_approval'
                                      ? P.warn
                                      : P.accent,
                                ),
                            ]),
                          ),
                          _group(
                            'Scheduled, ${work.scheduled.length}',
                            _divided([
                              for (final j in work.scheduled)
                                _row(
                                  j.task,
                                  [
                                    j.agent,
                                    j.paused ? 'paused' : 'scheduled',
                                  ].where((x) => x.isNotEmpty).join(' · '),
                                  '',
                                  dot: P.inkFaint,
                                ),
                            ]),
                          ),
                        ],
                        if (runningTasks > 0)
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: BoxDecoration(
                              color: P.accentSoft,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Waiting for $runningTasks background '
                                  'task${runningTasks == 1 ? '' : 's'}',
                                  style: PT.label.copyWith(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'The chat resumes when that work finishes.',
                                  style:
                                      PT.small.copyWith(color: P.inkSecondary),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 12),
                        Text(
                          'Stopping asks first. Nothing dies from a '
                          'stray tap.',
                          style: PT.small.copyWith(color: P.inkMuted),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `/bg <id>`: one background task's full output.
class _SlashBackgroundTaskSheet extends StatelessWidget {
  final BackgroundTask task;

  const _SlashBackgroundTaskSheet({required this.task});

  @override
  Widget build(BuildContext context) {
    final out = task.output;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SheetHandle(),
            const SizedBox(height: 8),
            Text(task.id, style: PT.sectionTitle),
            const SizedBox(height: 4),
            Text('${task.status} · ${task.label}', style: PT.meta),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: SelectableText(
                  out == null || out.isEmpty ? 'No output.' : out,
                  style: PT.mono,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Suggestion popup above the composer while the first word starts with `/`.
/// Own listener, so typing doesn't rebuild the whole screen.
class _SlashSuggestions extends StatefulWidget {
  final TextEditingController controller;
  final ValueChanged<String> onPick;
  final List<ChatCommand> commands;

  const _SlashSuggestions(
      {required this.controller, required this.onPick, required this.commands});

  @override
  State<_SlashSuggestions> createState() => _SlashSuggestionsState();
}

class _SlashSuggestionsState extends State<_SlashSuggestions> {
  bool _show = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    _onChange();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final text = widget.controller.text;
    final show =
        text.startsWith('/') && !text.contains(' ') && !text.contains('\n');
    final query = show ? text.substring(1).toLowerCase() : '';
    if ((show != _show || query != _query) && mounted) {
      setState(() {
        _show = show;
        _query = query;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    final matches =
        widget.commands.where((c) => c.name.startsWith(_query)).toList();
    if (matches.isEmpty) return const SizedBox.shrink();
    return Container(
      constraints: const BoxConstraints(maxHeight: 220),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.r12),
        border: Border.all(color: P.borderStrong),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 6),
        itemCount: matches.length,
        itemBuilder: (_, i) {
          final c = matches[i];
          return InkWell(
            onTap: () => widget.onPick('/${c.name}'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                children: [
                  SizedBox(
                    width: 104,
                    child: Text('/${c.name}',
                        style: PT.mono.copyWith(color: P.accent)),
                  ),
                  Expanded(
                    child: Text(c.desc,
                        style: PT.small,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A reasoning trace as a collapsible block, collapsed by default.
/// Tap the header to expand the full deliberation.
class _ThinkingBlock extends StatefulWidget {
  final String content;

  const _ThinkingBlock({required this.content});

  @override
  State<_ThinkingBlock> createState() => _ThinkingBlockState();
}

class _ThinkingBlockState extends State<_ThinkingBlock> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    // Slim foldable row: icon + label + chevron, expanding to the content.
    // Collapsed by default; far less visual weight than a card.
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              borderRadius: BorderRadius.circular(P.r8),
              splashColor: P.accentSoft,
              highlightColor: P.accentSoft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Row(
                  children: [
                    Icon(Icons.psychology_outlined,
                        size: 14, color: P.inkFaint),
                    const SizedBox(width: 8),
                    Text('Thinking',
                        style: PT.meta.copyWith(color: P.inkFaint)),
                    const Spacer(),
                    Icon(
                        _open
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 16,
                        color: P.inkFaint),
                  ],
                ),
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
              child: MessageContent(
                text: widget.content,
                textStyle: PT.small
                    .copyWith(fontStyle: FontStyle.italic, color: P.inkMuted),
              ),
            ),
        ],
      ),
    );
  }
}

/// The send-button in-flight glyph, honoring the Appearance loading-style
/// choice (spinner / dots / pulse).
class _SendGlyph extends StatelessWidget {
  const _SendGlyph();

  @override
  Widget build(BuildContext context) {
    switch (AppPreferences.instance.loadingStyle.value) {
      case 'dots':
        return const DotsLoading(color: Colors.white, size: 5);
      case 'pulse':
        return const PulseLoading(color: Colors.white, size: 12);
      default:
        return const CircularProgressIndicator(
            strokeWidth: 2.5, color: Colors.white);
    }
  }
}

/// Red sheet button for the hard "Stop the model" action. Mirrors
/// the private `_DangerButton` in widgets/forms.dart (danger wash fill,
/// 52dp tall, 20dp radius).
class _DangerSheetButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _DangerSheetButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          color: P.err.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(P.r20),
          border: Border.all(color: P.err.withValues(alpha: 0.5)),
        ),
        alignment: Alignment.center,
        child:
            Text(label, style: PT.label.copyWith(color: P.err, fontSize: 15)),
      ),
    );
  }
}

/// A file staged on the composer. `record` is null while the upload is
/// still in flight; `error` is set when the upload failed.
class _PendingAttachment {
  final String name;
  final String? localPath;
  UploadRecord? record;
  String? error;

  /// Set when the user removed the chip while its upload was in flight.
  /// The late response must not resurrect the chip or toast about it.
  bool cancelled = false;

  /// The dedicated HTTP client for the in-flight upload; closing it
  /// aborts the request so removed files never land on the server.
  http.Client? uploadClient;

  _PendingAttachment({required this.name, this.localPath});

  bool get uploading => record == null && error == null;
  bool get isImage =>
      (record?.isImage ?? false) ||
      _imageExts.any((e) => name.toLowerCase().endsWith(e));
  bool get isVideo =>
      (record?.mime.startsWith('video/') ?? false) ||
      _videoExts.any((e) => name.toLowerCase().endsWith(e));

  static const _imageExts = ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.heic'];
  static const _videoExts = ['.mp4', '.mov', '.m4v'];
}

/// One attachment parsed out of a sent message's `[attachments]` block.
class _SentAttachment {
  final String name;
  final String mime;
  final String? id;

  /// Human size from the `[attachments]` block ("2.4 MB").
  final String? size;

  _SentAttachment({required this.name, required this.mime, this.id, this.size});

  bool get isImage => mime.startsWith('image/');
  bool get isVideo => mime.startsWith('video/');
  bool get isAudio => mime.startsWith('audio/');
  bool get openable => id != null && id!.isNotEmpty;
}

/// Thumbnail for a sent image attachment: spinner while loading, glyph
/// on failure, cover-fit image once the bytes arrive.
class _SentThumb extends StatelessWidget {
  final Future<Uint8List> future;
  final String name;

  const _SentThumb({required this.future, required this.name});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: future,
      builder: (_, snap) {
        if (snap.hasData) {
          return Image.memory(
            snap.data!,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const _ThumbError(),
          );
        }
        if (snap.hasError) return const _ThumbError();
        return Container(
          color: P.surface,
          alignment: Alignment.center,
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: P.accent),
          ),
        );
      },
    );
  }
}

class _ThumbError extends StatelessWidget {
  const _ThumbError();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: P.surface,
      alignment: Alignment.center,
      child: Icon(Icons.broken_image_outlined, size: 28, color: P.inkFaint),
    );
  }
}

/// Full-screen image viewer: swipe between the session's images,
/// pinch-to-zoom, share via the system sheet, or ask about the image
/// (stages it on the composer). Counter shows position in the set.
class _ImageViewerDialog extends StatefulWidget {
  final List<_SentAttachment> images;
  final int initialIndex;
  final Future<Uint8List> Function(_SentAttachment) loadBytes;
  final ValueChanged<_SentAttachment> onAsk;

  const _ImageViewerDialog({
    required this.images,
    required this.initialIndex,
    required this.loadBytes,
    required this.onAsk,
  });

  @override
  State<_ImageViewerDialog> createState() => _ImageViewerDialogState();
}

class _ImageViewerDialogState extends State<_ImageViewerDialog> {
  late final PageController _pages;
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _pages = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _share(_SentAttachment a) async {
    try {
      final bytes = await widget.loadBytes(a);
      final dir = await getTemporaryDirectory();
      final safe = a.name.replaceAll(RegExp(r'[^\w\-. ]'), '_');
      final file = File('${dir.path}/pantheon_$safe');
      await file.writeAsBytes(bytes, flush: true);
      final ok = await NativeBridge.instance
          .shareFile(file.path, mime: a.mime, subject: a.name);
      if (!ok && mounted) toast(context, 'Sharing is not available here.');
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final current = widget.images[_index];
    return Dialog(
      backgroundColor: Colors.black,
      insetPadding: EdgeInsets.zero,
      child: Stack(
        children: [
          PageView.builder(
            controller: _pages,
            itemCount: widget.images.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (_, i) => FutureBuilder<Uint8List>(
              future: widget.loadBytes(widget.images[i]),
              builder: (_, snap) {
                if (snap.hasData) {
                  return Center(
                    child: InteractiveViewer(
                      minScale: 0.5,
                      maxScale: 4,
                      child: Image.memory(snap.data!),
                    ),
                  );
                }
                if (snap.hasError) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.broken_image_outlined,
                            color: Colors.white54, size: 40),
                        const SizedBox(height: 10),
                        Text('Could not load ${widget.images[i].name}',
                            style: PT.small.copyWith(color: Colors.white70)),
                      ],
                    ),
                  );
                }
                return const Center(
                    child: CircularProgressIndicator(color: Colors.white));
              },
            ),
          ),
          Positioned(
            top: pad.top + 8,
            left: 8,
            child: IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close_rounded, color: Colors.white),
              style: IconButton.styleFrom(backgroundColor: Colors.black54),
            ),
          ),
          Positioned(
            top: pad.top + 8,
            right: 8,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Ask about this image',
                  onPressed: () {
                    Navigator.pop(context);
                    widget.onAsk(current);
                  },
                  icon: const Icon(Icons.chat_bubble_outline_rounded,
                      color: Colors.white),
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                ),
                IconButton(
                  tooltip: 'Share',
                  onPressed: () => _share(current),
                  icon: const Icon(Icons.share_outlined, color: Colors.white),
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                ),
              ],
            ),
          ),
          Positioned(
            bottom: pad.bottom + 16,
            left: 16,
            right: 16,
            child: Text(
              widget.images.length > 1
                  ? '${current.name} · ${_index + 1} of ${widget.images.length}'
                  : current.name,
              style: PT.small.copyWith(color: Colors.white70),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// In-app file viewer for a sent attachment: code/text renders
/// in-app (selectable, line count named), other files get an honest
/// preview card, and both share or open externally. A download that
/// fails (deleted upload, stale id) is a named not-found state with
/// retry, not a toast that vanishes.
class _FileViewerDialog extends StatefulWidget {
  final _SentAttachment attachment;
  final Future<List<int>> Function() loadBytes;

  const _FileViewerDialog({required this.attachment, required this.loadBytes});

  @override
  State<_FileViewerDialog> createState() => _FileViewerDialogState();
}

class _FileViewerDialogState extends State<_FileViewerDialog> {
  late Future<List<int>> _future;
  bool _preview = false;

  static const _textExts = {
    'txt',
    'md',
    'json',
    'toml',
    'yaml',
    'yml',
    'csv',
    'log',
    'dart',
    'rs',
    'py',
    'js',
    'ts',
    'tsx',
    'jsx',
    'html',
    'css',
    'sh',
    'kt',
    'swift',
    'java',
    'c',
    'h',
    'cpp',
    'go',
    'rb',
    'xml',
    'sql',
  };

  bool get _looksText {
    final a = widget.attachment;
    if (a.mime.startsWith('text/') || a.mime == 'application/json') {
      return true;
    }
    final ext =
        a.name.contains('.') ? a.name.split('.').last.toLowerCase() : '';
    return _textExts.contains(ext);
  }

  @override
  void initState() {
    super.initState();
    _future = widget.loadBytes();
  }

  Future<File> _tempFile(List<int> bytes) async {
    final dir = await getTemporaryDirectory();
    final safe = widget.attachment.name.replaceAll(RegExp(r'[^\w\-. ]'), '_');
    final file = File('${dir.path}/pantheon_$safe');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.attachment;
    // Design 35: full-screen viewer, Done / filename / Share header,
    // Code-Preview segmented control, line-numbered code, and the
    // pink not-found card with Try again. The file is named while it
    // loads, never a bare spinner.
    return Dialog.fullscreen(
      backgroundColor: P.bg,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.pop(context),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 10),
                      child: Text('Done',
                          style: PT.label.copyWith(
                              color: P.accent,
                              fontSize: 15,
                              fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(a.name,
                            style: PT.label.copyWith(
                                fontSize: 15, fontWeight: FontWeight.w800),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                        Text(a.mime,
                            style: PT.small.copyWith(color: P.inkMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                  FutureBuilder<List<int>>(
                    future: _future,
                    builder: (context, snap) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: snap.hasData
                          ? () async {
                              final file = await _tempFile(snap.data!);
                              final ok = await NativeBridge.instance.shareFile(
                                  file.path,
                                  mime: a.mime,
                                  subject: a.name);
                              if (!ok && context.mounted) {
                                toast(
                                    context, 'Sharing is not available here.');
                              }
                            }
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 10),
                        child: Text('Share',
                            style: PT.label.copyWith(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: snap.hasData ? P.ink : P.inkFaint)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: FutureBuilder<List<int>>(
                future: _future,
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return Padding(
                      padding: const EdgeInsets.all(20),
                      child: LoadingState(stage: 'Loading ${a.name}'),
                    );
                  }
                  if (snap.hasError) {
                    return Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: BoxDecoration(
                              color: P.err.withValues(alpha: 0.07),
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                  color: P.err.withValues(alpha: 0.3)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text('${a.name} not found',
                                    style: PT.label.copyWith(
                                        color: P.err,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800)),
                                const SizedBox(height: 8),
                                Text(
                                  'It may have been moved or deleted. '
                                  'The chat still references it, so '
                                  'nothing was silently dropped.',
                                  style: PT.body.copyWith(
                                      fontSize: 15,
                                      color: P.inkSecondary,
                                      height: 1.45),
                                ),
                                const SizedBox(height: 16),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => setState(
                                      () => _future = widget.loadBytes()),
                                  child: Container(
                                    height: 52,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: P.surface,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: Text('Try again',
                                        style: PT.label.copyWith(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Opening a file names it while it loads. '
                            'No blank screens, no bare spinners.',
                            style: PT.small.copyWith(color: P.inkMuted),
                          ),
                        ],
                      ),
                    );
                  }
                  final bytes = snap.data!;
                  final text = _looksText
                      ? utf8.decode(bytes, allowMalformed: true)
                      : null;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (text != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: P.tonal,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              children: [
                                for (final (label, preview) in [
                                  ('Code', false),
                                  ('Preview', true),
                                ])
                                  Expanded(
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () =>
                                          setState(() => _preview = preview),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 10),
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: _preview == preview
                                              ? P.surface
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Text(label,
                                            style: PT.label.copyWith(
                                                fontWeight: FontWeight.w700,
                                                color: _preview == preview
                                                    ? P.ink
                                                    : P.inkMuted)),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      Expanded(
                        child: text == null
                            ? Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      'No in-app preview for ${a.mime}. '
                                      'Open it in another app or share it.',
                                      style: PT.body.copyWith(fontSize: 15),
                                    ),
                                    const SizedBox(height: 16),
                                    GradientButton(
                                      label: 'Open',
                                      onTap: () async {
                                        final file = await _tempFile(bytes);
                                        final res =
                                            await OpenFilex.open(file.path);
                                        if (res.type != ResultType.done &&
                                            context.mounted) {
                                          toast(context,
                                              'Could not open ${a.name}.');
                                        }
                                      },
                                    ),
                                  ],
                                ),
                              )
                            : _preview
                                ? SingleChildScrollView(
                                    padding: const EdgeInsets.fromLTRB(
                                        20, 4, 20, 24),
                                    child: ChatMarkdown(
                                        text: text, textStyle: PT.body),
                                  )
                                : SingleChildScrollView(
                                    padding: const EdgeInsets.fromLTRB(
                                        20, 4, 20, 24),
                                    child: SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          SelectableText(
                                            [
                                              for (var i = 1;
                                                  i <=
                                                      '\n'
                                                              .allMatches(text)
                                                              .length +
                                                          1;
                                                  i++)
                                                '$i'
                                            ].join('\n'),
                                            style: PT.monoSm.copyWith(
                                                color: P.inkFaint,
                                                fontSize: 12.5,
                                                height: 1.6),
                                            textAlign: TextAlign.right,
                                          ),
                                          const SizedBox(width: 16),
                                          SelectableText(
                                            text,
                                            style: PT.monoSm.copyWith(
                                                color: P.ink,
                                                fontSize: 12.5,
                                                height: 1.6),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Received voice/audio attachment as a playback bubble: play/pause,
/// seek slider, position of duration. Bytes download once on first
/// play; a failed download says so in the bubble.
class _AudioBubble extends StatefulWidget {
  final String name;
  final Future<List<int>> Function() loadBytes;

  const _AudioBubble({required this.name, required this.loadBytes});

  @override
  State<_AudioBubble> createState() => _AudioBubbleState();
}

class _AudioBubbleState extends State<_AudioBubble> {
  final _player = AudioPlayer();
  bool _playing = false;
  bool _loading = false;
  bool _failed = false;
  bool _loaded = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    _subs.add(_player.onPositionChanged.listen((d) {
      if (mounted) setState(() => _position = d);
    }));
    _subs.add(_player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _duration = d);
    }));
    _subs.add(_player.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() {
          _playing = false;
          _position = Duration.zero;
        });
      }
    }));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_loading) return;
    if (_playing) {
      await _player.pause();
      if (mounted) setState(() => _playing = false);
      return;
    }
    if (!_loaded) {
      setState(() {
        _loading = true;
        _failed = false;
      });
      try {
        final bytes = await widget.loadBytes();
        await _player.setSource(BytesSource(Uint8List.fromList(bytes)));
        _loaded = true;
      } catch (_) {
        if (mounted) {
          setState(() {
            _loading = false;
            _failed = true;
          });
        }
        return;
      }
      if (mounted) setState(() => _loading = false);
    }
    await _player.resume();
    if (mounted) setState(() => _playing = true);
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.r16),
        border: Border.all(color: P.border),
      ),
      child: Row(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggle,
            child: Container(
              width: 44,
              height: 44,
              decoration:
                  BoxDecoration(shape: BoxShape.circle, color: P.accent),
              alignment: Alignment.center,
              child: _loading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : Icon(
                      _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _failed ? 'Could not load audio' : widget.name,
                  style: PT.small.copyWith(color: _failed ? P.err : null),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Slider(
                  value: _duration.inMilliseconds == 0
                      ? 0
                      : (_position.inMilliseconds / _duration.inMilliseconds)
                          .clamp(0.0, 1.0),
                  onChanged: _loaded && _duration.inMilliseconds > 0
                      ? (v) => _player.seek(Duration(
                          milliseconds: (v * _duration.inMilliseconds).round()))
                      : null,
                ),
              ],
            ),
          ),
          Text('${_fmt(_position)} / ${_fmt(_duration)}', style: PT.monoSm),
        ],
      ),
    );
  }
}

/// Tool-call status for the Thoughts sheet: spinner, check, or red X.
/// There is no pending state, a call with no result on a settled run
/// is an error, not a clock.
enum _StepStatus { running, done, error, blocked }

/// Tool name → step kind. Delegates to [stepKindFor] in the task
/// model (single source of truth, shared with the Timeline task list).
String _stepKind(String name) => stepKindFor(name);

/// MCP-ish names like `filesystem__read_file` → "Read File".
String _humanToolName(String name) => humanToolName(name);

Map<String, dynamic>? _argsMap(String argsJson) => argsMapOf(argsJson);

/// Delegate call extras parsed from the call arguments. Key names vary
/// across backends, so probe the common ones.
String? _delegateAgent(Map<String, dynamic> args) => delegateAgentOf(args);

String? _delegateTask(Map<String, dynamic> args) => delegateTaskOf(args);

String? _delegatePrompt(Map<String, dynamic> args) => delegatePromptOf(args);

/// One row in the Thoughts sheet / agent sheet: a reasoning summary or
/// a tool call with its result, derived from the new transcript
/// contract (ts_ms, tool_calls[{id,name,arguments,started_ms,
/// duration_ms}], tool_call_id, duration_ms on tool results).
/// Build Thought steps from a run's transcript items: reasoning
/// summaries and tool calls (with their results). Orphan tool results
/// with no matching call row become their own step rather than a fake
/// assistant bubble. [indices] are the transcript indices of [items],
/// used to anchor subagent pills to the delegate step's transcript
/// position. Shared by the session Thoughts sheet and the agent sheet,
/// which walks a child run's transcript with the same rules.
List<_ThoughtStep> _thoughtStepsFromItems(
    List<TranscriptItem> items, List<int> indices, bool live) {
  final results = <String, TranscriptItem>{};
  for (final t in items) {
    if (t.role == 'tool' && t.toolCallId != null) {
      results.putIfAbsent(t.toolCallId!, () => t);
    }
  }
  final steps = <_ThoughtStep>[];
  var k = 0;
  for (final t in items) {
    final idx = k < indices.length ? indices[k] : -1;
    k++;
    if (t.type == 'reasoning') {
      if (t.content.trim().isNotEmpty) {
        steps.add(_ThoughtStep.reasoning(t.content, idx));
      }
    } else if (t.role == 'assistant' && t.toolCalls.isNotEmpty) {
      for (final c in t.toolCalls) {
        steps.add(_ThoughtStep.tool(
          call: c,
          result: results[c.id],
          transcriptIndex: idx,
          live: live,
          ownerTsMs: t.tsMs,
        ));
      }
    } else if (t.role == 'tool') {
      final matched = steps.any((s) => !s.isReasoning && s.id == t.toolCallId);
      if (!matched) steps.add(_ThoughtStep.orphanResult(t, idx));
    }
  }
  return steps;
}

/// The first user message in a transcript: for a delegated child run
/// this is the exact prompt the child received (task plus any appended
/// context), which outranks anything recoverable from the parent args.
String? _firstUserText(List<TranscriptItem> items) {
  for (final t in items) {
    if (t.type == 'message' &&
        t.role == 'user' &&
        t.content.trim().isNotEmpty) {
      return t.content;
    }
  }
  return null;
}

class _ThoughtStep {
  final bool isReasoning;
  final String? reasoningText;
  final ToolCallRef? call;
  final TranscriptItem? result;
  final _StepStatus status;

  /// Step identity and derived presentation.
  final String id;
  final String kind;
  final String label;
  final String args;
  final String output;
  final int? startedAtMs;
  final int? durationMs;

  /// Delegate extras: agent, task, prompt; the agent's result is [output].
  final String? agent;
  final String? task;
  final String? prompt;

  /// For a delegate call: the child run it spawned, when the backend
  /// recorded the link. The agent sheet fetches this run's steps.
  final String? childRunId;

  /// Transcript index of the assistant item that owns this step, the
  /// subagent pill anchors here, never on a timestamp scan.
  final int transcriptIndex;

  bool get isDelegate => kind == 'delegate';

  _ThoughtStep.reasoning(this.reasoningText, [this.transcriptIndex = -1])
      : isReasoning = true,
        call = null,
        result = null,
        status = _StepStatus.done,
        id = '',
        kind = 'reasoning',
        label = '',
        args = '',
        output = '',
        startedAtMs = null,
        durationMs = null,
        agent = null,
        task = null,
        prompt = null,
        childRunId = null;

  _ThoughtStep.tool({
    required ToolCallRef call,
    TranscriptItem? result,
    required this.transcriptIndex,
    required bool live,
    int? ownerTsMs,
  })  : isReasoning = false,
        reasoningText = null,
        call = call,
        result = result,
        id = call.id,
        kind = _stepKind(call.name),
        startedAtMs = call.startedMs,
        durationMs = _resolveDuration(call, result, ownerTsMs),
        args = _prettyArgs(call.arguments),
        output = result?.content ?? '',
        status = _statusForResult(result, live),
        childRunId = call.childRunId,
        agent = _stepKind(call.name) == 'delegate'
            ? _delegateAgent(_argsMap(call.arguments) ?? const {})
            : null,
        task = _stepKind(call.name) == 'delegate'
            ? _delegateTask(_argsMap(call.arguments) ?? const {})
            : null,
        prompt = _stepKind(call.name) == 'delegate'
            ? _delegatePrompt(_argsMap(call.arguments) ?? const {})
            : null,
        label = _stepLabel(call, result, live);

  /// A tool result row with no matching call row: shown as a step with
  /// its output, never as a fake assistant message.
  _ThoughtStep.orphanResult(TranscriptItem res, [this.transcriptIndex = -1])
      : isReasoning = false,
        reasoningText = null,
        call = null,
        result = res,
        status = _statusForResult(res, false),
        id = res.toolCallId ?? '',
        kind = 'tool',
        label = 'Tool result',
        args = '',
        output = res.content,
        startedAtMs = null,
        durationMs = res.durationMs,
        agent = null,
        task = null,
        prompt = null,
        childRunId = null;

  /// Backend duration_ms wins (on the call, then on the result row);
  /// otherwise fall back to the owner→result timestamp delta.
  static int? _resolveDuration(
          ToolCallRef call, TranscriptItem? result, int? ownerTsMs) =>
      resolveToolDurationMs(call, result, ownerTsMs);

  /// Self-describing collapsed label, running vs past tense. Delegates
  /// read "Delegate → {agent}: {task}".
  static String _stepLabel(
      ToolCallRef call, TranscriptItem? result, bool live) {
    final kind = _stepKind(call.name);
    if (kind == 'delegate') {
      final m = _argsMap(call.arguments) ?? const {};
      final a = _delegateAgent(m) ?? 'agent';
      final t = _delegateTask(m) ?? _humanToolName(call.name);
      return 'Delegate \u2192 $a: $t';
    }
    final past = result != null || !live;
    final human = _humanToolName(call.name);
    // Blocked or failed calls never read as "Ran": plain infinitive,
    // the status chip carries what happened.
    final status = _statusForResult(result, live);
    if (status == _StepStatus.blocked || status == _StepStatus.error) {
      return switch (kind) {
        'command' => 'Run command',
        'file-search' => 'Search files',
        'web-search' => 'Search the web',
        'read' => 'Read file',
        'edit' => 'Edit file',
        _ => human,
      };
    }
    return switch (kind) {
      'command' => past ? 'Ran command' : 'Running command',
      'file-search' => past ? 'Searched files' : 'Searching files',
      'web-search' => past ? 'Searched the web' : 'Searching the web',
      'read' => past ? 'Read file' : 'Reading file',
      'edit' => past ? 'Edited file' : 'Editing file',
      _ => past ? 'Ran $human' : 'Running $human',
    };
  }
}

/// Best-effort error detection: the backend has no machine-readable
/// error marker on tool results, so match the common "Error..." prefix.
bool _looksLikeError(String content) => looksLikeToolError(content);

/// Step status from a tool result: a policy refusal is [blocked] (the
/// call never ran), a tool error is [error], anything else is [done].
/// A call with no result is still running while live, else an error.
_StepStatus _statusForResult(TranscriptItem? result, bool live) {
  if (result == null) return live ? _StepStatus.running : _StepStatus.error;
  if (looksBlockedByPolicy(result.content)) return _StepStatus.blocked;
  if (_looksLikeError(result.content)) return _StepStatus.error;
  return _StepStatus.done;
}

String _trunc(String s, int n) =>
    s.length <= n ? s : '${s.substring(0, n).trimRight()}...';

String _prettyArgs(String argsJson) => prettyArgsJson(argsJson);

/// "1.1s" / "350ms" from a step's resolved duration.
String? _stepDuration(_ThoughtStep s) {
  final ms = s.durationMs;
  if (ms == null || ms < 0) return null;
  if (ms < 1000) return '${ms}ms';
  return '${(ms / 1000).toStringAsFixed(1)}s';
}

String _reasoningSummary(String text) {
  final first = text.trim().split('\n').first.trim();
  return _trunc(first, 64);
}

/// Checklist row title: the step's self-describing label
/// ("Running command", "Delegate → researcher: ..."), or the reasoning
/// summary for reasoning steps.
String _stepTitle(_ThoughtStep s) {
  if (s.isReasoning) return _reasoningSummary(s.reasoningText ?? '');
  return s.label;
}

/// Verb label for an expanded tool card: the same self-describing label.
String _detailVerb(_ThoughtStep s) {
  if (s.isReasoning) return 'Reasoning';
  return s.label;
}

final _urlRe = RegExp(r'https?://[^\s)>\]]+');

/// Domains referenced by a search-type tool's result, for the sources
/// rows (favicon + domain label).
List<String> _sourceDomains(String resultText) {
  final seen = <String>[];
  for (final m in _urlRe.allMatches(resultText)) {
    final host = Uri.tryParse(m.group(0)!)?.host ?? '';
    final h = host.startsWith('www.') ? host.substring(4) : host;
    if (h.isNotEmpty && !seen.contains(h)) seen.add(h);
  }
  return seen;
}

/// Command/args on a dark monospace code card, shared by the Thoughts
/// step detail and the agent sheet's child steps. The caller's copy
/// button copies the FULL arguments, never the summary.
class _ArgsCard extends StatelessWidget {
  final String args;

  const _ArgsCard(this.args);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF121212),
        borderRadius: BorderRadius.circular(P.r8),
        border: Border.all(color: P.border),
      ),
      child: SelectableText(
        args,
        style: const TextStyle(
          fontFamily: 'JetBrainsMono',
          fontSize: 12,
          height: 1.5,
          color: Color(0xFFE8E8E8),
        ),
      ),
    );
  }
}

/// Near-full-screen "Thoughts" sheet: a vertical checklist of one
/// turn's steps, reasoning summaries and tool calls, each with a
/// status glyph and a chevron. Tapping a row expands its detail card.
/// Quiet and monochrome: no chat-bubble styling, no ASSISTANT label.
class _ThoughtsSheet extends StatefulWidget {
  final List<_ThoughtStep> steps;

  /// Whether the turn that produced these steps is still live. A
  /// finished, non-live turn gets a trailing "Done" row.
  final bool live;

  /// Open the agent sheet for a delegate step (its prompt/result live
  /// there, not in the Thoughts expansion).
  final void Function(List<_ThoughtStep>) onOpenAgent;

  /// Scroll controller owned by the enclosing DraggableScrollableSheet.
  final ScrollController? scrollController;

  const _ThoughtsSheet(
      {required this.steps,
      required this.live,
      required this.onOpenAgent,
      this.scrollController});

  @override
  State<_ThoughtsSheet> createState() => _ThoughtsSheetState();
}

class _ThoughtsSheetState extends State<_ThoughtsSheet> {
  final Set<int> _open = {};

  /// Rows whose output is expanded to the full selectable text.
  final Set<int> _fullOutput = {};

  /// Output preview length before the tap-to-expand cutoff.
  static const _outputPreview = 500;

  /// "Done" row: the turn finished and isn't live.
  bool get _showDone => !widget.live && widget.steps.isNotEmpty;

  /// Header summary: total turn time, step count, and how many were
  /// blocked before they ran. Anything unknown is left out rather than
  /// guessed.
  String get _summaryLine {
    final parts = <String>[];
    final blocked =
        widget.steps.where((s) => s.status == _StepStatus.blocked).length;
    final ms = widget.steps
        .map((s) => s.durationMs ?? 0)
        .fold<int>(0, (a, b) => a + b);
    if (ms > 0) {
      parts.add(ms < 1000 ? '${ms}ms' : '${(ms / 1000).round()}s');
    }
    parts.add(
        '${widget.steps.length} step${widget.steps.length == 1 ? '' : 's'}');
    if (blocked > 0) parts.add('$blocked blocked');
    return parts.join(' \u00b7 ');
  }

  /// Reasoning step that opens the sheet, drawn as an italic quote with
  /// a purple left rule (the expected design), when the turn has one.
  _ThoughtStep? get _reasoning {
    for (final s in widget.steps) {
      if (s.isReasoning && (s.reasoningText ?? '').trim().isNotEmpty) {
        return s;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          const Center(child: SheetHandle()),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Thoughts', style: PT.sectionTitle),
                      const SizedBox(height: 2),
                      Text(_summaryLine, style: PT.meta),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: P.inkSecondary),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          if (_reasoning != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Container(
                padding: const EdgeInsets.only(left: 12),
                decoration: const BoxDecoration(
                  border:
                      Border(left: BorderSide(color: P.accentFill, width: 3)),
                ),
                child: Text(
                  (_reasoning!.reasoningText ?? '').trim(),
                  style: PT.small
                      .copyWith(fontStyle: FontStyle.italic, height: 1.45),
                ),
              ),
            ),
          Divider(height: 1),
          Expanded(
            child: ListView.builder(
              controller: widget.scrollController,
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: widget.steps.length + (_showDone ? 1 : 0),
              itemBuilder: (_, i) => i < widget.steps.length
                  ? _stepRow(widget.steps[i], i)
                  : _doneRow(),
            ),
          ),
        ],
      ),
    );
  }

  /// Status pill: green DONE, amber BLOCKED, red FAILED, mid RUNNING.
  Widget _statusPill(_StepStatus status) {
    final (label, color) = switch (status) {
      _StepStatus.done => ('DONE', P.ok),
      _StepStatus.error => ('FAILED', P.err),
      _StepStatus.blocked => ('BLOCKED', P.warn),
      _StepStatus.running => ('RUNNING', P.accent),
    };
    return StatusChip(label: label, color: color);
  }

  /// Final row when the turn finished and isn't live: "Done" normally,
  /// or the real ending when steps were blocked or failed, so the
  /// footer never contradicts the header's "N blocked".
  Widget _doneRow() {
    final blocked =
        widget.steps.where((s) => s.status == _StepStatus.blocked).length;
    final failed =
        widget.steps.where((s) => s.status == _StepStatus.error).length;
    final (glyph, label) = blocked > 0
        ? (
            _StepStatus.blocked,
            failed > 0
                ? 'Stopped: $blocked blocked, $failed failed'
                : 'Stopped: $blocked blocked'
          )
        : failed > 0
            ? (
                _StepStatus.error,
                failed == 1
                    ? 'Ended: 1 step failed'
                    : 'Ended: $failed steps failed'
              )
            : (_StepStatus.done, 'Done');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          child: Row(
            children: [
              _statusGlyph(glyph),
              const SizedBox(width: 12),
              Text(label, style: PT.body.copyWith(fontSize: 14)),
            ],
          ),
        ),
        Divider(height: 1, indent: 20, endIndent: 20),
      ],
    );
  }

  Widget _stepRow(_ThoughtStep s, int index) {
    final open = _open.contains(index);
    final dur = _stepDuration(s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () =>
              setState(() => open ? _open.remove(index) : _open.add(index)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            child: Row(
              children: [
                _statusGlyph(s.status),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_stepTitle(s),
                          style: PT.body.copyWith(fontSize: 14)),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          _statusPill(s.status),
                          if (dur != null) ...[
                            const SizedBox(width: 8),
                            Text(dur, style: PT.faint),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                Icon(
                    open
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: P.inkSecondary),
              ],
            ),
          ),
        ),
        if (open) _stepDetail(s, index),
        Divider(height: 1, indent: 20, endIndent: 20),
      ],
    );
  }

  /// Status glyph: spinner (running), check (done), red X (error),
  /// amber block (a policy refusal: the call never ran).
  /// There is intentionally no pending/clock state.
  Widget _statusGlyph(_StepStatus status) {
    switch (status) {
      case _StepStatus.running:
        return const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
      case _StepStatus.done:
        return Icon(Icons.check_rounded, size: 16, color: P.inkSecondary);
      case _StepStatus.error:
        return const Icon(Icons.close_rounded, size: 16, color: P.err);
      case _StepStatus.blocked:
        return const Icon(Icons.block_rounded, size: 16, color: P.warn);
    }
  }

  Widget _detailCard({required Widget child}) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: P.tonal,
        borderRadius: BorderRadius.circular(P.r12),
        border: Border.all(color: P.border),
      ),
      child: child,
    );
  }

  Widget _stepDetail(_ThoughtStep s, int index) {
    if (s.isReasoning) {
      return _detailCard(
        child: SelectableText(
          s.reasoningText ?? '',
          style: PT.body.copyWith(fontSize: 13, color: P.inkSecondary),
        ),
      );
    }
    if (s.isDelegate) return _delegateDetail(s);
    return _toolDetail(s, index);
  }

  /// Delegate expansion stays minimal: the agent sheet owns the prompt,
  /// the result, and the nested steps, this row only identifies the
  /// delegation so the two never duplicate each other.
  Widget _delegateDetail(_ThoughtStep s) {
    final dur = _stepDuration(s);
    return _detailCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_detailVerb(s),
              style: PT.monoEyebrow.copyWith(color: P.inkSecondary)),
          const SizedBox(height: 8),
          if (s.agent != null) _delegateLine('Agent', s.agent!),
          if (s.task != null) _delegateLine('Task', s.task!),
          if (dur != null) ...[
            const SizedBox(height: 6),
            Text('\u00b7 $dur', style: PT.faint),
          ],
          const SizedBox(height: 10),
          GestureDetector(
            onTap: () {
              Navigator.pop(context);
              widget.onOpenAgent([s]);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: P.accentSoft,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: P.accent.withValues(alpha: 0.4)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.hub_outlined, size: 14, color: P.accent),
                  const SizedBox(width: 6),
                  Text('View agent detail',
                      style: PT.small.copyWith(color: P.accent)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _delegateLine(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 52,
            child: Text(k, style: PT.monoEyebrow.copyWith(fontSize: 10)),
          ),
          Expanded(
            child: SelectableText(v, style: PT.small),
          ),
        ],
      ),
    );
  }

  Widget _toolDetail(_ThoughtStep s, int index) {
    final dur = _stepDuration(s);
    final sources =
        s.result != null && (s.kind == 'web-search' || s.kind == 'file-search')
            ? _sourceDomains(s.output)
            : const <String>[];
    final resultText = s.output;
    final showFull = _fullOutput.contains(index);
    final truncated = resultText.length > _outputPreview;
    final shown = !truncated || showFull
        ? resultText
        : '${resultText.substring(0, _outputPreview).trimRight()}\u2026';
    return _detailCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(_detailVerb(s),
                    style: PT.monoEyebrow.copyWith(color: P.inkSecondary)),
              ),
              if (s.args.trim().isNotEmpty)
                GestureDetector(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: s.args));
                    toast(context, 'Arguments copied.');
                    HapticFeedback.lightImpact();
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(Icons.copy_rounded,
                        size: 15, color: P.inkSecondary),
                  ),
                ),
            ],
          ),
          if (s.args.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            _ArgsCard(s.args),
          ],
          if (dur != null) ...[
            const SizedBox(height: 6),
            Text('\u00b7 $dur', style: PT.faint),
          ],
          if (sources.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('SOURCES',
                style: PT.monoEyebrow.copyWith(color: P.inkSecondary)),
            const SizedBox(height: 6),
            for (final d in sources) _sourceRow(d),
          ],
          if (resultText.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(s.status == _StepStatus.error ? 'ERROR' : 'RESULT',
                style: PT.monoEyebrow.copyWith(
                    color: s.status == _StepStatus.error
                        ? P.err
                        : P.inkSecondary)),
            const SizedBox(height: 6),
            SelectableText(
              shown,
              style: PT.monoSm.copyWith(color: P.inkSecondary),
            ),
            if (truncated)
              GestureDetector(
                onTap: () => setState(() => showFull
                    ? _fullOutput.remove(index)
                    : _fullOutput.add(index)),
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(showFull ? 'Show less' : 'Show more',
                      style: PT.small.copyWith(color: P.accent)),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _sourceRow(String domain) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Image.network(
            'https://www.google.com/s2/favicons?domain=$domain&sz=32',
            width: 16,
            height: 16,
            errorBuilder: (_, __, ___) =>
                Icon(Icons.public_rounded, size: 16, color: P.inkSecondary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(domain,
                style: PT.small.copyWith(color: P.inkSecondary),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}

/// Agent sheet: one block per delegate step of the turn. The block
/// title is the agent's task; the status row reads "Completed ·
/// {elapsed}" (check) or "Running" (spinner); then the full prompt the
/// agent received and its result (expandable when long). The delegate
/// call is not re-rendered as a step row, the Thoughts sheet owns that.
/// Child step rows render only when attributable; the backend exposes no
/// subagent transcripts, so in practice there are none.
class _AgentSheet extends StatefulWidget {
  final List<_ThoughtStep> delegates;

  /// Scroll controller owned by the enclosing DraggableScrollableSheet.
  final ScrollController? scrollController;

  /// API for fetching a linked child run's transcript. Null renders the
  /// sheet without child steps (no honest source without the backend).
  final PantheonApi? api;

  const _AgentSheet({required this.delegates, this.scrollController, this.api});

  @override
  State<_AgentSheet> createState() => _AgentSheetState();
}

class _AgentSheetState extends State<_AgentSheet> {
  final Set<int> _open = {};
  final Set<int> _fullPrompt = {};
  final Set<int> _fullResult = {};
  final Set<String> _openSteps = {};

  /// One fetch per expanded delegate block, memoized so sheet rebuilds
  /// and re-expands never refetch the same child run.
  final Map<int, Future<PantheonRun>> _childFutures = {};

  static const _expandAt = 500;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 8),
          const Center(child: SheetHandle()),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                      // One agent: the sheet is titled by its task
                      // (the prominent row inside repeats it in full).
                      widget.delegates.length == 1
                          ? (widget.delegates.single.task ??
                              widget.delegates.single.label)
                          : '${widget.delegates.length} agents',
                      style: PT.sectionTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: P.inkSecondary),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          Divider(height: 1),
          Expanded(
            child: ListView.builder(
              controller: widget.scrollController,
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: widget.delegates.length,
              itemBuilder: (_, i) => _agentBlock(widget.delegates[i], i),
            ),
          ),
        ],
      ),
    );
  }

  Widget _agentBlock(_ThoughtStep s, int index) {
    final open = _open.contains(index);
    final dur = _stepDuration(s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () =>
              setState(() => open ? _open.remove(index) : _open.add(index)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            child: Row(
              children: [
                _agentStatusGlyph(s),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.task ?? s.label,
                          style: PT.body.copyWith(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        // Label derives from the terminal state: a
                        // failed delegation says so, never "Running".
                        switch (s.status) {
                          _StepStatus.done =>
                            dur != null ? 'Completed \u00b7 $dur' : 'Completed',
                          _StepStatus.error =>
                            dur != null ? 'Failed \u00b7 $dur' : 'Failed',
                          _StepStatus.blocked => 'Blocked',
                          _StepStatus.running => 'Running',
                        },
                        style: PT.meta,
                      ),
                    ],
                  ),
                ),
                Icon(
                    open
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: P.inkSecondary),
              ],
            ),
          ),
        ),
        if (open) _agentDetail(s, index),
        Divider(height: 1, indent: 20, endIndent: 20),
      ],
    );
  }

  Widget _agentStatusGlyph(_ThoughtStep s) {
    if (s.status == _StepStatus.done) {
      return Icon(Icons.check_rounded, size: 16, color: P.inkSecondary);
    }
    if (s.status == _StepStatus.error) {
      return const Icon(Icons.close_rounded, size: 16, color: P.err);
    }
    if (s.status == _StepStatus.blocked) {
      return const Icon(Icons.block_rounded, size: 16, color: P.warn);
    }
    return const SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }

  Future<PantheonRun> _childFuture(int index, String childRunId) {
    return _childFutures.putIfAbsent(
        index, () => widget.api!.runDetail(childRunId));
  }

  Widget _agentDetail(_ThoughtStep s, int index) {
    final childId = s.childRunId;
    if (childId == null || widget.api == null) {
      return _agentDetailBody(s, index, null);
    }
    return FutureBuilder<PantheonRun>(
      future: _childFuture(index, childId),
      builder: (context, snap) => _agentDetailBody(s, index, snap),
    );
  }

  Widget _agentDetailBody(
      _ThoughtStep s, int index, AsyncSnapshot<PantheonRun>? snap) {
    // The child's own transcript outranks the args-recovered prompt:
    // it is the exact text the child received, context included.
    final childPrompt =
        snap?.data == null ? null : _firstUserText(snap!.data!.transcript);
    final prompt = (childPrompt ?? s.prompt ?? '').trim();
    final result = s.output.trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (s.agent != null) ...[
            _kv('Agent', s.agent!),
            const SizedBox(height: 10),
          ],
          if (prompt.isNotEmpty) ...[
            Text('BRIEF',
                style: PT.monoEyebrow.copyWith(color: P.inkSecondary)),
            const SizedBox(height: 6),
            _expandableText(prompt, _fullPrompt, index),
            const SizedBox(height: 10),
          ],
          if (result.isNotEmpty) ...[
            Text(
                s.status == _StepStatus.error
                    ? 'ERROR'
                    : s.status == _StepStatus.blocked
                        ? 'BLOCKED'
                        : 'RESULT',
                style: PT.monoEyebrow.copyWith(
                    color: s.status == _StepStatus.error
                        ? P.err
                        : s.status == _StepStatus.blocked
                            ? P.warn
                            : P.inkSecondary)),
            const SizedBox(height: 6),
            _expandableText(result, _fullResult, index),
            const SizedBox(height: 10),
          ],
          if (snap != null) _childStepsSection(index, snap),
        ],
      ),
    );
  }

  /// The linked child run's own steps, walked with the same rules as
  /// the parent Thoughts sheet. Honest states: loading, failed, and
  /// empty say so; nested delegates render as rows (one level deep).
  Widget _childStepsSection(int index, AsyncSnapshot<PantheonRun> snap) {
    if (snap.connectionState != ConnectionState.done) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Text("Loading the agent's work\u2026", style: PT.meta),
        ]),
      );
    }
    if (snap.hasError || snap.data == null) {
      return Text("Couldn't load this agent's work.", style: PT.meta);
    }
    final detail = snap.data!;
    final steps = _thoughtStepsFromItems(
      detail.transcript,
      [for (var i = 0; i < detail.transcript.length; i++) i],
      _SessionDetailScreenState._isLive(detail.status),
    );
    if (steps.isEmpty) {
      return Text('Nothing recorded for this agent yet.', style: PT.meta);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('ACTIVITY · ${steps.length} STEP${steps.length == 1 ? '' : 'S'}',
            style: PT.monoEyebrow.copyWith(color: P.inkSecondary)),
        if (_countedActivity(steps).isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(_countedActivity(steps), style: PT.small),
        ],
        const SizedBox(height: 4),
        for (var i = 0; i < steps.length; i++)
          _childStepRow(index, steps[i], i),
      ],
    );
  }

  /// Plain-language counted activity ("Read 2 files · Ran 3
  /// commands"), derived from the child's own step labels.
  String _countedActivity(List<_ThoughtStep> steps) {
    final counts = <String, int>{};
    for (final s in steps) {
      if (s.isReasoning) continue;
      final verb = s.label.split(' ').first;
      final noun = switch (s.kind) {
        'read' => 'file',
        'command' => 'command',
        'edit' => 'edit',
        'file-search' => 'search',
        'web-search' => 'search',
        'delegate' => 'delegation',
        _ => 'tool call',
      };
      final key = '$verb|$noun';
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts.entries.map((e) {
      final parts = e.key.split('|');
      return '${parts[0]} ${e.value} ${parts[1]}${e.value == 1 ? '' : 's'}';
    }).join(' · ');
  }

  Widget _childStepRow(int blockIndex, _ThoughtStep s, int stepIndex) {
    final key = '$blockIndex:$stepIndex';
    final open = _openSteps.contains(key);
    final dur = _stepDuration(s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(
              () => open ? _openSteps.remove(key) : _openSteps.add(key)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                _agentStatusGlyph(s),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(_stepTitle(s),
                      style: PT.small, overflow: TextOverflow.ellipsis),
                ),
                if (dur != null) ...[
                  const SizedBox(width: 8),
                  Text(dur, style: PT.meta),
                ],
                Icon(
                    open
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 16,
                    color: P.inkSecondary),
              ],
            ),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(left: 26, bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (s.args.trim().isNotEmpty) ...[
                  // Same args treatment as Thoughts steps: copy
                  // affordance + the dark monospace card.
                  Align(
                    alignment: Alignment.centerRight,
                    child: GestureDetector(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: s.args));
                        toast(context, 'Arguments copied.');
                        HapticFeedback.lightImpact();
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Icon(Icons.copy_rounded,
                            size: 15, color: P.inkSecondary),
                      ),
                    ),
                  ),
                  _ArgsCard(s.args),
                ],
                if (s.output.trim().isNotEmpty) ...[
                  if (s.args.trim().isNotEmpty) const SizedBox(height: 6),
                  _expandableText(s.output, _fullResult, -1000 - stepIndex),
                ],
                if (s.args.trim().isEmpty && s.output.trim().isEmpty)
                  Text('No detail recorded.', style: PT.meta),
              ],
            ),
          ),
      ],
    );
  }

  Widget _kv(String k, String v) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 52,
          child: Text(k, style: PT.monoEyebrow.copyWith(fontSize: 10)),
        ),
        Expanded(child: SelectableText(v, style: PT.small)),
      ],
    );
  }

  /// Long text collapses past [_expandAt] chars with a Show more/less
  /// toggle; short text renders fully selectable.
  Widget _expandableText(String text, Set<int> expanded, int index) {
    final isOpen = expanded.contains(index);
    final truncated = text.length > _expandAt;
    final shown = !truncated || isOpen
        ? text
        : '${text.substring(0, _expandAt).trimRight()}\u2026';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(shown, style: PT.small),
        if (truncated)
          GestureDetector(
            onTap: () => setState(
                () => isOpen ? expanded.remove(index) : expanded.add(index)),
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(isOpen ? 'Show less' : 'Show more',
                  style: PT.small.copyWith(color: P.accent)),
            ),
          ),
      ],
    );
  }
}

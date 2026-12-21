import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/live_voice_client.dart';
import '../services/pantheon_api.dart';
import '../services/voice_audio.dart';
import '../theme.dart';
import '../widgets/forms.dart';

/// Opt-in live voice mode. NOT the default chat path.
///
/// Streams microphone audio as 16 kHz mono 16-bit PCM over the
/// `GET /agui/voice/live` WebSocket, shows the rolling transcript, and
/// plays the agent's spoken replies. The server runs one agent turn per
/// utterance on its own thread, so this screen takes no run id.
///
/// Turn-taking is client-driven with energy VAD: while the mic is live,
/// speech above the server's 400.0 RMS threshold opens an utterance
/// (`start`), and ~800 ms of silence closes it (`end`) for transcription.
/// The server also auto-closes as a safety net. Speaking while the agent
/// is thinking/speaking barges in: playback stops locally and `start`
/// aborts the in-flight turn server-side.
///
/// Approvals stay text-only: an `approval_needed` event renders as a
/// card and is never auto-approved — the user decides from Approvals.
class VoiceScreen extends StatefulWidget {
  const VoiceScreen({super.key, required this.api, this.reason});

  final PantheonApi api;

  /// Why the agent called, from a queued voice command. Shown as the
  /// first transcript line.
  final String? reason;

  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

enum _Status {
  connecting,
  listening,
  thinking,
  speaking,
  error,
  ended,
}

class _VoiceMsg {
  final bool user;
  final String text;
  final bool approval;
  _VoiceMsg({required this.user, required this.text, this.approval = false});
}

class _VoiceScreenState extends State<VoiceScreen> with WidgetsBindingObserver {
  LiveVoiceClient? _client;
  VoiceMic? _mic;
  final _speaker = VoiceSpeaker();

  StreamSubscription<LiveVoiceEvent>? _eventsSub;
  StreamSubscription<Uint8List>? _micSub;
  StreamSubscription<void>? _speakerDoneSub;
  Timer? _vadTimer;

  _Status _status = _Status.connecting;
  String? _statusNote;
  final _messages = <_VoiceMsg>[];
  double _level = 0.0;

  bool _listening = false; // mic toggle
  bool _utteranceOpen = false;
  DateTime? _lastSpeech;
  bool _ready = false;
  bool _busyFlash = false;
  bool _backgrounded = false; // torn down because the app backgrounded
  final _replyPcm = BytesBuilder();
  Timer? _callTimer;
  int _callSeconds = 0;
  String _agentName = 'Pantheon';
  bool _speakerMuted = false;
  final _scroll = ScrollController();
  String? _fatalError;

  static const _speechThreshold = 400.0; // server SPEECH_RMS_THRESHOLD
  static const _silenceClose = Duration(milliseconds: 800);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _callTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _status != _Status.ended && _status != _Status.error) {
        setState(() => _callSeconds++);
      }
    });
    // The name on the call screen is the server's active agent,
    // read from config; Pantheon until it answers.
    widget.api.getConfig().then((doc) {
      final name = doc.activeAgent;
      if (mounted && name != null && name.isNotEmpty) {
        setState(() => _agentName = name);
      }
    }).catchError((_) {});
    final reason = widget.reason;
    if (reason != null && reason.isNotEmpty) {
      // The transcript already prefixes every system line with the agent
      // name (see the message builder), so this must not repeat it, and
      // must not hardcode a name the config can change.
      _addSystem("why I'm calling: $reason");
    }
    _boot();
  }

  Future<void> _boot() async {
    final client = LiveVoiceClient(
      baseUrl: widget.api.baseUrl,
      token: widget.api.token,
    );
    _client = client;
    _eventsSub = client.events.listen(_onEvent);
    try {
      await client.connect();
    } catch (e) {
      _fail('connection_error');
      return;
    }
    // If the server refuses (gate failure), it sends `error` then `end`
    // before `ready`; _onEvent handles it.
  }

  Future<void> _startMic() async {
    if (_mic != null) return;
    final mic = VoiceMic();
    late final Stream<Uint8List> stream;
    try {
      stream = await mic.start();
    } on VoiceMicException {
      _addSystem('Microphone permission denied.');
      setState(() => _listening = false);
      if (mounted) await micDeniedSheet(context, what: 'for live voice');
      return;
    } catch (e) {
      _addSystem(e.toString());
      setState(() => _listening = false);
      return;
    }
    _mic = mic;
    _micSub = stream.listen(_onMicChunk, onError: (Object e) {
      _addSystem('Microphone error: $e');
      _setListening(false);
    });
    _vadTimer ??= Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _vadTick(),
    );
  }

  Future<void> _stopMic() async {
    if (_utteranceOpen) _closeUtterance();
    await _micSub?.cancel();
    _micSub = null;
    await _mic?.dispose();
    _mic = null;
    _vadTimer?.cancel();
    _vadTimer = null;
    setState(() => _level = 0.0);
  }

  Future<void> _setListening(bool on) async {
    if (!mounted || _status == _Status.ended) return;
    setState(() => _listening = on);
    if (on) {
      await _startMic();
    } else {
      await _stopMic();
    }
    _updateStatus();
  }

  void _onMicChunk(Uint8List chunk) {
    if (!mounted || !_listening) return;
    final rms = Pcm16.rms(chunk);
    // Perceptual-ish curve for the meter: speech (~1000+) reads high,
    // room noise (<100) barely moves it.
    final level = (rms / 2000).clamp(0.0, 1.0);
    setState(() => _level = level * level * (3 - 2 * level)); // smoothstep
    if (rms >= _speechThreshold) {
      _lastSpeech = DateTime.now();
      if (!_utteranceOpen && _ready) {
        _utteranceOpen = true;
        if (_status == _Status.thinking || _status == _Status.speaking) {
          // Barge-in: silence the reply now; the server aborts the turn
          // on `start` and confirms with `interrupted`.
          _replyPcm.clear();
          _speaker.stop();
        }
        _client?.sendStart();
        setState(() => _status = _Status.listening);
      }
    }
    if (_utteranceOpen) _client?.sendPcm(chunk);
  }

  void _vadTick() {
    if (!_utteranceOpen || !_listening) return;
    final last = _lastSpeech;
    if (last != null && DateTime.now().difference(last) >= _silenceClose) {
      _closeUtterance();
    }
  }

  void _closeUtterance() {
    if (!_utteranceOpen) return;
    _utteranceOpen = false;
    _lastSpeech = null;
    _client?.sendEnd();
    _updateStatus(note: null);
    setState(() => _status = _Status.thinking);
  }

  void _onEvent(LiveVoiceEvent event) {
    if (!mounted) return;
    switch (event) {
      case LiveVoiceReady():
        _ready = true;
        _setListening(true);
      case LiveVoiceTranscript(:final text):
        if (text.trim().isNotEmpty) {
          setState(() {
            _messages.add(_VoiceMsg(user: true, text: text.trim()));
            _status = _Status.thinking;
            _statusNote = null;
          });
          _scrollToEnd();
        }
      case LiveVoiceReplyText(:final text):
        if (text.trim().isNotEmpty) {
          setState(() => _messages.add(_VoiceMsg(user: false, text: text)));
          _scrollToEnd();
        }
      case LiveVoiceAudioChunk(:final pcm):
        _replyPcm.add(pcm);
      case LiveVoiceAudioEnd():
        _playReply();
      case LiveVoiceInterrupted():
        _replyPcm.clear();
        _speaker.stop();
        setState(() {
          _busyFlash = false;
          _statusNote = null;
          _status = _Status.listening;
        });
      case LiveVoiceCallEnded():
        _addSystem('Call ended.');
        setState(() => _status = _Status.ended);
        _teardown();
      case LiveVoiceBusy():
        setState(() {
          _busyFlash = true;
          _statusNote = 'Finishing the last reply — hold that thought.';
        });
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) setState(() => _busyFlash = false);
        });
      case LiveVoiceApprovalNeeded(:final scope):
        // Text-only, never auto-approved.
        setState(() {
          _messages.add(_VoiceMsg(
            user: false,
            text: scope.isEmpty ? 'Approval requested.' : scope,
            approval: true,
          ));
          _updateStatus();
        });
        _scrollToEnd();
      case LiveVoiceError(:final code):
        // Only session-level failures end the call; a failed turn
        // (stt_failed, turn_failed, ...) is recoverable — keep listening.
        const fatal = {
          'live_disabled',
          'voice_not_configured',
          'voice_backend_misconfigured',
          'connection_error',
          'realtime_connect',
        };
        if (fatal.contains(code) || !_ready) {
          _fail(code);
        } else {
          _addSystem('That turn failed ($code). Try again.');
          _replyPcm.clear();
          setState(() => _status = _Status.listening);
        }
      case LiveVoiceSessionEnd():
        if (_status != _Status.error) {
          setState(() => _status = _Status.ended);
          _teardown();
        }
    }
  }

  Future<void> _playReply() async {
    final pcm = _replyPcm.toBytes();
    _replyPcm.clear();
    if (pcm.isEmpty) {
      _updateStatus();
      return;
    }
    if (_speakerMuted) {
      _updateStatus();
      return;
    }
    setState(() => _status = _Status.speaking);
    await _speakerDoneSub?.cancel();
    _speakerDoneSub = _speaker.onDone.listen((_) {
      if (mounted) _updateStatus();
    });
    try {
      await _speaker.playWav(Pcm16.wavWrap(pcm));
    } catch (_) {
      // Playback is best-effort; the reply text is already on screen.
      _updateStatus();
    }
  }

  void _updateStatus({String? note}) {
    if (!mounted || _status == _Status.error || _status == _Status.ended) {
      return;
    }
    setState(() {
      _statusNote = note;
      if (_utteranceOpen) {
        _status = _Status.listening;
      } else if (_listening) {
        _status = _Status.listening;
      }
    });
  }

  void _addSystem(String text) {
    setState(() => _messages.add(_VoiceMsg(user: false, text: text)));
    _scrollToEnd();
  }

  void _fail(String code) {
    setState(() {
      _status = _Status.error;
      _fatalError = _friendlyError(code);
    });
    _teardown();
  }

  String _friendlyError(String code) {
    switch (code) {
      case 'live_disabled':
        return 'Live voice is switched off on the server ([voice] live_enabled).';
      case 'voice_not_configured':
        return 'Voice is not configured on the server — it needs [tools] voice plus [stt] and [tts].';
      case 'voice_backend_misconfigured':
        return 'A voice backend on the server is misconfigured. Check the server config.';
      case 'turn_rejected':
        return 'The server rejected the turn.';
      case 'turn_timeout':
        return 'The turn took too long and timed out.';
      case 'connection_error':
        return 'Could not reach the voice session. Is the dashboard reachable?';
      default:
        return 'Voice error: $code';
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _endCall() async {
    setState(() => _status = _Status.ended);
    try {
      _client?.sendStop();
    } catch (_) {}
    await _teardown();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _teardown() async {
    _vadTimer?.cancel();
    _vadTimer = null;
    await _micSub?.cancel();
    _micSub = null;
    await _eventsSub?.cancel();
    _eventsSub = null;
    await _speakerDoneSub?.cancel();
    _speakerDoneSub = null;
    await _mic?.dispose();
    _mic = null;
    await _speaker.stop();
    try {
      await _client?.close();
    } catch (_) {}
    _client = null;
  }

  @override
  void dispose() {
    _callTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _teardown();
    _speaker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _suspendForBackground();
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      // The session is already torn down to a clean idle state with a
      // notice on screen. Never silently resume a stale socket — the
      // user starts a fresh session explicitly.
      _backgrounded = false;
      if (mounted) setState(() {});
    }
  }

  /// Tear the session down when the app backgrounds: the mic must never
  /// stay hot and the socket must not linger while the phone is locked.
  Future<void> _suspendForBackground() async {
    if (_backgrounded || _status == _Status.ended || _status == _Status.error) {
      return;
    }
    _backgrounded = true;
    try {
      _client?.sendStop();
    } catch (_) {}
    await _stopMic();
    await _speaker.stop();
    await _eventsSub?.cancel();
    _eventsSub = null;
    try {
      await _client?.close();
    } catch (_) {}
    _client = null;
    if (!mounted) return;
    setState(() {
      _status = _Status.ended;
      _ready = false;
      _listening = false;
      _utteranceOpen = false;
      _level = 0.0;
    });
    _addSystem(
        'Session paused — the app went to the background, so the microphone was switched off and the connection closed. Tap "New session" to start again.');
  }

  Future<void> _reconnect() async {
    if (_status == _Status.connecting) return;
    setState(() {
      _backgrounded = false;
      _status = _Status.connecting;
      _statusNote = null;
      _fatalError = null;
    });
    await _boot();
  }

  String get _callClock {
    final m = (_callSeconds ~/ 60).toString().padLeft(2, '0');
    final sec = (_callSeconds % 60).toString().padLeft(2, '0');
    return '$m:$sec';
  }

  String get _statusLabel => switch (_status) {
        _Status.connecting => 'Connecting',
        _Status.listening => !_listening ? 'Muted' : 'Listening',
        _Status.thinking => 'Thinking',
        _Status.speaking => 'Speaking',
        _Status.error => 'Call failed',
        _Status.ended => _backgrounded ? 'Paused' : 'Call ended',
      };

  /// The call screen (design 44) is black in every theme: purple
  /// avatar, name, on-call clock, status in purple, the transcript
  /// as plain lines, and Mute / End call / Speaker at the bottom.
  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF111111);
    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 28),
            Container(
              width: 92,
              height: 92,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: P.accentDeep,
                borderRadius: BorderRadius.circular(28),
              ),
              child: Text(
                _agentName.isEmpty
                    ? 'P'
                    : _agentName.substring(0, 1).toUpperCase(),
                style: const TextStyle(
                  fontFamily: PT.displayFamily,
                  fontSize: 40,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              _agentName,
              style: const TextStyle(
                fontFamily: PT.displayFamily,
                fontSize: 30,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _status == _Status.connecting
                  ? 'Connecting'
                  : 'On call, $_callClock',
              style: const TextStyle(
                fontFamily: PT.bodyFamily,
                fontSize: 15,
                color: Color(0xFF9A9A9A),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              _statusLabel,
              style: TextStyle(
                fontFamily: PT.bodyFamily,
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: _status == _Status.error
                    ? const Color(0xFFFF6B61)
                    : const Color(0xFF8B5CFF),
              ),
            ),
            if (_busyFlash && _statusNote != null) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  _statusNote!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: PT.bodyFamily,
                    fontSize: 13,
                    color: Color(0xFFE8A33D),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            // Mic level, kept quiet under the status.
            SizedBox(
              width: 120,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  height: 4,
                  color: const Color(0xFF262626),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: _level.clamp(0.0, 1.0),
                    child: Container(color: P.accentDeep),
                  ),
                ),
              ),
            ),
            Expanded(child: _transcript()),
            _controls(),
          ],
        ),
      ),
    );
  }

  Widget _transcript() {
    if (_fatalError != null) {
      return Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.mic_off_outlined,
                size: 44, color: Color(0xFFFF6B61)),
            const SizedBox(height: 16),
            Text(
              _fatalError!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: PT.bodyFamily,
                fontSize: 16,
                height: 1.5,
                color: Colors.white,
              ),
            ),
          ],
        ),
      );
    }
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 12),
      children: [
        if (_messages.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _status == _Status.connecting
                  ? 'Opening the voice session…'
                  : 'Speak and $_agentName will answer in voice.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: PT.bodyFamily,
                fontSize: 15,
                height: 1.5,
                color: Color(0xFF9A9A9A),
              ),
            ),
          ),
        for (final msg in _messages) _line(msg),
        const SizedBox(height: 14),
        Text(
          'Hang up any time. Work started on this call keeps '
          'running.',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: PT.bodyFamily,
            fontSize: 14,
            height: 1.5,
            color: Color(0xFF9A9A9A),
          ),
        ),
      ],
    );
  }

  Widget _line(_VoiceMsg msg) {
    if (msg.approval) {
      return Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: P.warn.withValues(alpha: 0.14),
          border: Border.all(color: P.warn.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.lock_outline_rounded,
                    size: 16, color: Color(0xFFE8A33D)),
                SizedBox(width: 6),
                Text('Approval needed',
                    style: TextStyle(
                      fontFamily: PT.bodyFamily,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFE8A33D),
                    )),
              ],
            ),
            const SizedBox(height: 8),
            Text(msg.text,
                style: const TextStyle(
                  fontFamily: PT.bodyFamily,
                  fontSize: 15,
                  height: 1.45,
                  color: Colors.white,
                )),
            const SizedBox(height: 8),
            const Text(
              'Voice never auto-approves. Decide from the Approvals tab.',
              style: TextStyle(
                fontFamily: PT.bodyFamily,
                fontSize: 13,
                color: Color(0xFF9A9A9A),
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: msg.user ? 'You: ' : '$_agentName: '),
            TextSpan(text: '“${msg.text}”'),
          ],
        ),
        style: TextStyle(
          fontFamily: PT.bodyFamily,
          fontSize: 16,
          height: 1.5,
          color: msg.user ? const Color(0xFF9A9A9A) : Colors.white,
        ),
      ),
    );
  }

  Widget _controls() {
    if (_backgrounded || _fatalError != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            if (_backgrounded)
              _roundButton(
                icon: Icons.refresh_rounded,
                label: 'New session',
                background: P.accentDeep,
                foreground: Colors.white,
                size: 72,
                onPressed: _reconnect,
              ),
            _roundButton(
              icon: Icons.call_end_rounded,
              label: 'Close',
              background: const Color(0xFF262626),
              foreground: Colors.white,
              size: 72,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _roundButton(
            icon: _listening ? Icons.mic_rounded : Icons.mic_off_rounded,
            label: _listening ? 'Mute' : 'Unmute',
            background: const Color(0xFF262626),
            foreground: Colors.white,
            size: 72,
            onPressed: _ready ? () => _setListening(!_listening) : null,
          ),
          _roundButton(
            icon: Icons.call_end_rounded,
            label: 'End call',
            background: const Color(0xFFC62828),
            foreground: Colors.white,
            size: 84,
            labelColor: Colors.white,
            onPressed: _endCall,
          ),
          _roundButton(
            icon: _speakerMuted
                ? Icons.volume_off_rounded
                : Icons.volume_up_rounded,
            label: 'Speaker',
            background: const Color(0xFF262626),
            foreground: _speakerMuted ? const Color(0xFF9A9A9A) : Colors.white,
            size: 72,
            onPressed: () {
              setState(() => _speakerMuted = !_speakerMuted);
              if (_speakerMuted) _speaker.stop();
            },
          ),
        ],
      ),
    );
  }

  Widget _roundButton({
    required IconData icon,
    required String label,
    required Color background,
    required Color foreground,
    required double size,
    required VoidCallback? onPressed,
    Color labelColor = const Color(0xFF9A9A9A),
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Opacity(
          opacity: onPressed == null ? 0.4 : 1.0,
          child: Material(
            color: background,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onPressed,
              child: SizedBox(
                width: size,
                height: size,
                child: Icon(icon, color: foreground, size: 28),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(label,
            style: TextStyle(
              fontFamily: PT.bodyFamily,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: labelColor,
            )),
      ],
    );
  }
}

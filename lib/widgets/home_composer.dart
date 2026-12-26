import 'package:flutter/material.dart';

import '../screens/session_detail_screen.dart';
import '../services/pantheon_api.dart';
import '../services/profile_scope.dart';
import '../theme.dart';
import 'forms.dart';
import 'new_chat_sheet.dart';

/// Ask from Home without opening a sheet first.
///
/// Sending starts a run under the active profile, exactly as the shared
/// new-chat sheet does when it is left unscoped. The chip on the left is
/// the full path: it opens that sheet, where the agent and the run's title
/// are chosen.
///
/// No mic or attach buttons. Both live in the detail composer and attach
/// to a run that already exists, so they cannot work here yet - a control
/// that cannot do its job is worse than no control at all.
class HomeComposer extends StatefulWidget {
  final PantheonApi api;

  /// Opens the shared new-chat sheet for agent / title selection.
  final VoidCallback onPickAgent;

  /// Called after a run is created, so Home can refresh its feed.
  final VoidCallback? onSent;

  const HomeComposer({
    super.key,
    required this.api,
    required this.onPickAgent,
    this.onSent,
  });

  @override
  State<HomeComposer> createState() => _HomeComposerState();
}

class _HomeComposerState extends State<HomeComposer> {
  final _ctrl = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Drives the send button's enabled state.
    _ctrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final run = await widget.api.createRun(
        message: text,
        agent: ProfileScope.instance.scope.value,
      );
      if (!mounted) return;
      // Only a successful start consumes the draft.
      _ctrl.clear();
      widget.onSent?.call();
      await Navigator.of(context).push(buildDetailRoute(
        SessionDetailScreen(api: widget.api, runId: run.id),
      ));
      if (mounted) setState(() => _busy = false);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toastError(context, e);
      }
    }
  }

  String get _initial {
    final scope = ProfileScope.instance.scope.value;
    return (scope == null || scope.isEmpty ? 'P' : scope.characters.first)
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final ready = _ctrl.text.trim().isNotEmpty && !_busy;
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.fieldRadius + 8),
        border: Border.all(color: P.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: P.isDark ? 0.30 : 0.07),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Semantics(
            button: true,
            label: 'Choose agent and title',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPickAgent,
              child: Container(
                width: 36,
                height: 36,
                margin: const EdgeInsets.only(bottom: 1),
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: P.accentFill,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  _initial,
                  style: PT.label.copyWith(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _ctrl,
              minLines: 1,
              maxLines: 5,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
              style: PT.body,
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: 'Ask Pantheon...',
                hintStyle: PT.body.copyWith(color: P.inkMuted),
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Semantics(
            button: true,
            label: 'Send',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: ready ? _send : null,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: ready ? P.accentFill : P.tonal,
                  shape: BoxShape.circle,
                ),
                child: _busy
                    ? const Padding(
                        padding: EdgeInsets.all(9),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        Icons.arrow_upward_rounded,
                        size: 18,
                        color: ready ? Colors.white : P.inkFaint,
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

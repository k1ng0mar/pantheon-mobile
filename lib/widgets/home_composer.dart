import 'dart:io';

import 'package:file_picker/file_picker.dart';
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
/// new-chat sheet does when it is left unscoped. The avatar and its
/// chevron are the full path: they open that sheet, where the agent and
/// the run's title are chosen. Plus stages files, uploaded when the run
/// starts. The mic opens live voice while the draft is empty; the send
/// arrow takes its place once there is something to send.
class HomeComposer extends StatefulWidget {
  final PantheonApi api;

  /// Opens the shared new-chat sheet for agent / title selection.
  final VoidCallback onPickAgent;

  /// Opens live voice. Null hides the mic.
  final VoidCallback? onVoice;

  /// Called after a run is created, so Home can refresh its feed.
  final VoidCallback? onSent;

  const HomeComposer({
    super.key,
    required this.api,
    required this.onPickAgent,
    this.onVoice,
    this.onSent,
  });

  @override
  State<HomeComposer> createState() => _HomeComposerState();
}

class _HomeComposerState extends State<HomeComposer> {
  final _ctrl = TextEditingController();
  final List<PlatformFile> _attachments = [];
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

  Future<void> _pickAttachments() async {
    try {
      final result = await FilePicker.platform.pickFiles(allowMultiple: true);
      if (result == null || !mounted) return;
      setState(() => _attachments.addAll(result.files));
    } catch (e) {
      if (mounted) toastError(context, e);
    }
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      // Uploads first: a run cannot take attachments at creation, so they
      // are queued behind the opening turn (same as the share inbox).
      final ids = <String>[];
      for (final f in _attachments) {
        final bytes = f.bytes ??
            (f.path != null ? await File(f.path!).readAsBytes() : null);
        if (bytes == null) continue;
        final rec = await widget.api.uploadAttachment(
          name: f.name,
          mime: 'application/octet-stream',
          bytes: bytes,
        );
        ids.add(rec.id);
      }
      final run = await widget.api.createRun(
        message: text,
        agent: ProfileScope.instance.scope.value,
      );
      if (ids.isNotEmpty) {
        await widget.api
            .sendRunMessage(run.id, text, queue: true, attachments: ids);
      }
      if (!mounted) return;
      // Only a successful start consumes the draft.
      _ctrl.clear();
      _attachments.clear();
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
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: P.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: P.isDark ? 0.30 : 0.07),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_attachments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
              child: Row(
                children: [
                  Icon(Icons.attach_file_rounded,
                      size: 14, color: P.inkSecondary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _attachments.length == 1
                          ? _attachments.first.name
                          : '${_attachments.length} files attached',
                      style: PT.small,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(_attachments.clear),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      child: Text('Clear',
                          style: PT.small.copyWith(color: P.accent)),
                    ),
                  ),
                ],
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Semantics(
                button: true,
                label: 'Choose agent and title',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onPickAgent,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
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
                      Icon(Icons.expand_more_rounded,
                          size: 18, color: P.inkMuted),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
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
              IconButton(
                icon:
                    Icon(Icons.add_rounded, color: P.inkSecondary, weight: 1.6),
                tooltip: 'Attach files',
                visualDensity: VisualDensity.compact,
                onPressed: _busy ? null : _pickAttachments,
              ),
              if (ready)
                Semantics(
                  button: true,
                  label: 'Send',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _send,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: const BoxDecoration(
                        color: P.accentFill,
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
                          : const Icon(Icons.arrow_upward_rounded,
                              size: 18, color: Colors.white),
                    ),
                  ),
                )
              else if (widget.onVoice != null)
                Semantics(
                  button: true,
                  label: 'Live voice',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onVoice,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: P.accentSoft,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.mic_none_rounded,
                          size: 19, color: P.accent),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

import 'dart:io';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/native_bridge.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/buttons.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import '../widgets/new_chat_sheet.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';
import 'session_detail_screen.dart';

/// Share inbox: what another app shared into Pantheon, and where it
/// goes. New session starts a run with the text (files upload first
/// and queue behind the opening turn, since run creation takes no
/// attachments); an existing session receives it as a message, queued
/// when a turn is already running.
class ShareInboxScreen extends StatefulWidget {
  final PantheonApi api;
  final SharedPayload payload;
  final ValueNotifier<int>? pendingApprovals;

  const ShareInboxScreen({
    super.key,
    required this.api,
    required this.payload,
    this.pendingApprovals,
  });

  @override
  State<ShareInboxScreen> createState() => _ShareInboxScreenState();
}

class _ShareInboxScreenState extends State<ShareInboxScreen> {
  late final TextEditingController _text;
  Future<List<PantheonRun>>? _runs;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.payload.text ?? '');
    _runs = widget.api.runs(limit: 30);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String get _message {
    final text = _text.text.trim();
    if (text.isNotEmpty) return text;
    final n = widget.payload.files.length;
    return '(shared $n attachment${n == 1 ? '' : 's'})';
  }

  Future<List<String>> _uploadFiles() async {
    final ids = <String>[];
    for (final f in widget.payload.files) {
      final bytes = await File(f.path).readAsBytes();
      final record = await widget.api
          .uploadAttachment(name: f.name, mime: f.mime, bytes: bytes);
      ids.add(record.id);
    }
    return ids;
  }

  Future<void> _toNewSession() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ids = await _uploadFiles();
      final run = await widget.api.createRun(message: _message);
      if (ids.isNotEmpty) {
        // Creation takes no attachments; queue them behind the
        // opening turn so the agent still receives the files.
        await widget.api.sendRunMessage(run.id, _message,
            queue: true, attachments: ids);
      }
      if (!mounted) return;
      Navigator.of(context).pushReplacement(buildDetailRoute(
        SessionDetailScreen(
          api: widget.api,
          runId: run.id,
          pendingApprovals: widget.pendingApprovals,
        ),
      ));
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toastError(context, e);
      }
    }
  }

  Future<void> _toExisting(PantheonRun run) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ids = await _uploadFiles();
      final result = await widget.api.sendRunMessage(run.id, _message,
          queue: run.status == 'running', attachments: ids);
      if (!mounted) return;
      if (result.queued) {
        toast(context, 'Queued, sends when the turn settles.');
      }
      Navigator.of(context).pushReplacement(buildDetailRoute(
        SessionDetailScreen(
          api: widget.api,
          runId: run.id,
          pendingApprovals: widget.pendingApprovals,
        ),
      ));
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toastError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final files = widget.payload.files;
    return Scaffold(
      appBar: AppBar(title: const Text('Shared to Pantheon')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          const Overline('Message'),
          PCard(
            child: TextField(
              controller: _text,
              minLines: 2,
              maxLines: 6,
              style: PT.body,
              decoration: const InputDecoration(
                hintText: 'Add a note for your agent...',
                border: InputBorder.none,
              ),
            ),
          ),
          if (files.isNotEmpty) ...[
            Overline('Files, ${files.length}'),
            PRowCard(rows: [
              for (final f in files)
                PRow(
                  title: f.name,
                  subtitle: f.mime,
                  dotColor: P.accent,
                  trailing: Icon(
                    f.mime.startsWith('image/')
                        ? Icons.image_outlined
                        : Icons.insert_drive_file_outlined,
                    color: P.inkFaint,
                  ),
                ),
            ]),
          ],
          const SizedBox(height: 20),
          GradientButton(
            label: _busy ? 'Sending...' : 'Send to a new session',
            onTap: _busy ? null : _toNewSession,
          ),
          const Overline('Or an existing session'),
          FutureBuilder<List<PantheonRun>>(
            future: _runs,
            builder: (context, snap) {
              if (snap.connectionState == ConnectionState.waiting) {
                return const LoadingState(stage: 'Reading sessions');
              }
              if (snap.hasError) {
                return ErrorState(
                  message: snap.error.toString(),
                  onRetry: () =>
                      setState(() => _runs = widget.api.runs(limit: 30)),
                );
              }
              final runs = snap.data ?? const <PantheonRun>[];
              if (runs.isEmpty) {
                return Text('No sessions yet.', style: PT.small);
              }
              return PRowCard(rows: [
                for (final run in runs)
                  PRow(
                    title: run.displayTitle,
                    subtitle: run.status,
                    dotColor:
                        run.status == 'running' ? P.ok : P.inkFaint,
                    dotHollow: run.status != 'running',
                    onTap: _busy ? null : () => _toExisting(run),
                    trailing: Icon(Icons.chevron_right_rounded,
                        color: P.inkFaint),
                  ),
              ]);
            },
          ),
        ],
      ),
    );
  }
}

import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import 'buttons.dart';
import 'states.dart';

/// Edit a parked call's arguments before deciding. Only offered when
/// the backend marked the approval editable (shown args are the real
/// bytes). Saving re-classifies server-side and does not grant; the
/// grant/deny still happens on the approval card and binds the
/// edited args. Returns true when an edit landed.
Future<bool> showApprovalEditSheet(
  BuildContext context, {
  required PantheonApi api,
  required Approval approval,
}) async {
  final landed = await showPSheet<bool>(
    context,
    _ApprovalEditSheet(api: api, approval: approval),
  );
  return landed ?? false;
}

class _ApprovalEditSheet extends StatefulWidget {
  final PantheonApi api;
  final Approval approval;

  const _ApprovalEditSheet({required this.api, required this.approval});

  @override
  State<_ApprovalEditSheet> createState() => _ApprovalEditSheetState();
}

class _ApprovalEditSheetState extends State<_ApprovalEditSheet> {
  late final TextEditingController _controller;
  bool _busy = false;
  String? _error;
  List<String>? _capabilities;

  @override
  void initState() {
    super.initState();
    var text = widget.approval.args ?? '{}';
    try {
      final decoded = jsonDecode(text);
      text = const JsonEncoder.withIndent('  ').convert(decoded);
    } catch (_) {
      // Leave the raw bytes; validation on save will say what's wrong.
    }
    _controller = TextEditingController(text: text);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final text = _controller.text.trim();
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      setState(() => _error = 'Arguments must be valid JSON.');
      return;
    }
    if (decoded is! Map) {
      setState(() => _error = 'Arguments must be a JSON object.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.editApproval(widget.approval.id, text);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _capabilities = result.capabilities;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final caps = _capabilities;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            const SizedBox(height: 8),
            Text('Edit arguments', style: PT.sectionTitle),
            const SizedBox(height: 8),
            Text(
              '${widget.approval.tool ?? 'tool'} is parked waiting for '
              'your decision. Editing changes what a grant would run; '
              'it does not grant anything by itself.',
              style: PT.small,
            ),
            const SizedBox(height: 16),
            if (caps == null) ...[
              TextField(
                controller: _controller,
                maxLines: 10,
                minLines: 4,
                style: PT.monoSm,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: '{"command": "..."}',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: PT.small.copyWith(color: P.err)),
              ],
              const SizedBox(height: 16),
              GradientButton(
                label: _busy ? 'Saving...' : 'Save edit',
                onTap: _busy ? null : _save,
              ),
              const SizedBox(height: 8),
              TonalButton(
                label: 'Cancel',
                onTap: _busy ? null : () => Navigator.pop(context, false),
              ),
            ] else ...[
              Text(
                'Edit saved. The edited call requires: '
                '${caps.isEmpty ? 'no capabilities' : caps.join(', ')}. '
                'Grant or deny it on the approval card; a grant binds '
                'these edited arguments.',
                style: PT.small,
              ),
              const SizedBox(height: 16),
              GradientButton(
                label: 'Done',
                onTap: () => Navigator.pop(context, true),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

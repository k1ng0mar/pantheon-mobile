import 'package:flutter/material.dart';
import 'package:openui_lang/openui_lang.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import 'chat_markdown.dart';
import 'chips.dart';
import 'code_block.dart';
import 'link_preview_card.dart';
import 'simple_chart.dart';

/// Native Flutter renderer for agent-native UI protocol documents.
///
/// Dispatches on the component type; unknown types degrade to
/// [UiUnsupportedView]. Interactive components (forms, approvals) report
/// submissions through [onAction], the widget never executes actions
/// itself and performs no authorization; the runtime is the authority.
///
/// The [revision] must be the revision actually displayed; submissions
/// pin it so the runtime can reject stale documents.
class UiDocumentView extends StatelessWidget {
  final UiDocument document;
  final String uiId;
  final int revision;
  final UiActionHandler onAction;
  final PantheonApi api;
  final ValueChanged<String>? onSuggest;

  const UiDocumentView({
    super.key,
    required this.document,
    required this.uiId,
    required this.revision,
    required this.onAction,
    required this.api,
    this.onSuggest,
  });

  @override
  Widget build(BuildContext context) {
    return UiNodeView(
      node: document.root,
      uiId: uiId,
      revision: revision,
      onAction: onAction,
      api: api,
      onSuggest: onSuggest,
    );
  }
}

/// Called when the user submits an interactive action. The returned
/// [UiSubmitResult] drives the submitting/success/error/stale states.
typedef UiActionHandler = Future<UiSubmitResult> Function(
    UiActionSubmission submission);

/// Renders one [UiNode], recursing for layout/details/custom-fallback.
class UiNodeView extends StatelessWidget {
  final UiNode node;
  final String uiId;
  final int revision;
  final UiActionHandler onAction;
  final PantheonApi api;
  final ValueChanged<String>? onSuggest;

  const UiNodeView({
    super.key,
    required this.node,
    required this.uiId,
    required this.revision,
    required this.onAction,
    required this.api,
    this.onSuggest,
  });

  @override
  Widget build(BuildContext context) {
    final c = node.component;
    switch (c) {
      case UiMarkdown():
        return UiMarkdownView(markdown: c);
      case UiList():
        return UiListView(list: c);
      case UiForm():
        return UiFormView(
          nodeId: node.id,
          form: c,
          uiId: uiId,
          revision: revision,
          onAction: onAction,
        );
      case UiApproval():
        return UiApprovalView(
          nodeId: node.id,
          approval: c,
          uiId: uiId,
          revision: revision,
          onAction: onAction,
        );
      case UiTable():
        return UiTableView(table: c);
      case UiCode():
        return UiCodeView(code: c);
      case UiMetrics():
        return UiMetricsView(metrics: c);
      case UiTaskList():
        return UiTaskListView(taskList: c);
      case UiProgress():
        return UiProgressView(progress: c);
      case UiDetails():
        return UiDetailsView(
          details: c,
          uiId: uiId,
          revision: revision,
          onAction: onAction,
          api: api,
          onSuggest: onSuggest,
        );
      case UiDiff():
        return UiDiffView(diff: c);
      case UiLayout():
        return UiLayoutView(
          layout: c,
          uiId: uiId,
          revision: revision,
          onAction: onAction,
          api: api,
          onSuggest: onSuggest,
        );
      case UiRefs():
        return UiRefsView(refs: c, api: api);
      case UiSuggestions():
        return UiSuggestionsView(items: c.items, onSuggest: onSuggest);
      case UiChecklist():
        return UiChecklistView(
          nodeId: node.id,
          checklist: c,
          uiId: uiId,
          revision: revision,
          onAction: onAction,
        );
      case UiChart():
        return UiChartView(chart: c);
      case UiOpenUi():
        return UiOpenUiView(component: c);
      case UiCard():
        return UiCardView(
          nodeId: node.id,
          card: c,
          uiId: uiId,
          revision: revision,
          onAction: onAction,
        );
      case UiCustom():
        // Registered card names render natively; anything else (or a
        // payload with nothing usable) renders the fallback.
        final card = c.card;
        if (card != null) {
          return UiCardView(
            nodeId: node.id,
            card: card,
            uiId: uiId,
            revision: revision,
            onAction: onAction,
          );
        }
        return UiNodeView(
          node: c.fallback,
          uiId: uiId,
          revision: revision,
          onAction: onAction,
          api: api,
          onSuggest: onSuggest,
        );
      case UiUnsupported():
        return UiUnsupportedView(type: c.type);
    }
  }
}

Widget _title(String? title) {
  if (title == null || title.isEmpty) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child:
        Text(title, style: PT.cardTitle.copyWith(fontSize: 16, height: 1.25)),
  );
}

/// The inline-card shell the designs share (57 chart/table, 70
/// self-check, 71 connector, 75 decision, 76 evidence, 78
/// suggestion): surface fill, 24dp radius, hairline border, 18dp
/// padding. [accentBorder] is the purple outline the decision,
/// suggestion and approval cards carry.
Widget _cardShell(
    {required Widget child, bool accentBorder = false, double padding = 18}) {
  return Container(
    margin: const EdgeInsets.symmetric(vertical: 6),
    padding: EdgeInsets.all(padding),
    decoration: BoxDecoration(
      color: P.surface,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(
        color: accentBorder ? P.accent : P.border,
        width: accentBorder ? 1.5 : 1,
      ),
    ),
    child: child,
  );
}

/// Primary/secondary action pair, design shape: first action a wide
/// purple button, the rest tonal beside it. [busyLabel] replaces the
/// first label while a submission is in flight.
Widget _actionRow(
  List<UiActionRef> actions, {
  required bool busy,
  required bool done,
  required void Function(UiActionRef) onAct,
  String busyLabel = 'Working...',
}) {
  return Row(
    children: [
      for (var i = 0; i < actions.length; i++) ...[
        if (i > 0) const SizedBox(width: 10),
        Expanded(
          flex: i == 0 ? 2 : 1,
          child: i == 0
              ? FilledButton(
                  onPressed: busy || done ? null : () => onAct(actions[i]),
                  style: FilledButton.styleFrom(
                    backgroundColor: P.accent,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    textStyle: PT.label
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  child: Text(
                    busy
                        ? busyLabel
                        : actions[i].label.isEmpty
                            ? 'Continue'
                            : actions[i].label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              : GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: busy || done ? null : () => onAct(actions[i]),
                  child: Container(
                    height: 48,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: P.tonal,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      actions[i].label.isEmpty ? 'Continue' : actions[i].label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PT.label.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color:
                            actions[i].label.toLowerCase().contains('deny') ||
                                    actions[i]
                                        .label
                                        .toLowerCase()
                                        .contains('delete')
                                ? P.err
                                : P.ink,
                      ),
                    ),
                  ),
                ),
        ),
      ],
    ],
  );
}

/// markdown, reuses the chat markdown renderer.
class UiMarkdownView extends StatelessWidget {
  final UiMarkdown markdown;
  const UiMarkdownView({super.key, required this.markdown});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(markdown.title),
        ChatMarkdown(text: markdown.text, textStyle: PT.body),
      ],
    );
  }
}

/// list, simple bulleted items with optional status.
class UiListView extends StatelessWidget {
  final UiList list;
  const UiListView({super.key, required this.list});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(list.title),
        for (final item in list.items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    (item.status ?? '').toLowerCase().contains('done') ||
                            (item.status ?? '').toLowerCase().contains('ok')
                        ? '✓  '
                        : '•  ',
                    style: PT.body.copyWith(
                        color:
                            (item.status ?? '').toLowerCase().contains('fail')
                                ? P.err
                                : P.ok,
                        fontWeight: FontWeight.w700)),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      text: item.text,
                      style: PT.body,
                      children: item.status != null && item.status!.isNotEmpty
                          ? [
                              TextSpan(
                                text: '  [${item.status}]',
                                style: PT.small.copyWith(color: P.inkFaint),
                              ),
                            ]
                          : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The per-action submission state machine.
enum _ActionState { idle, submitting, success, error }

/// Interactive form. Values are collected on submit; the runtime
/// validates against the form schema. Secret fields use obscured entry
/// and are never logged.
class UiFormView extends StatefulWidget {
  final String nodeId;
  final UiForm form;
  final String uiId;
  final int revision;
  final UiActionHandler onAction;

  const UiFormView({
    super.key,
    required this.nodeId,
    required this.form,
    required this.uiId,
    required this.revision,
    required this.onAction,
  });

  @override
  State<UiFormView> createState() => _UiFormViewState();
}

class _UiFormViewState extends State<UiFormView> {
  final _formKey = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _textControllers;
  late final Map<String, bool> _bools;
  late final Map<String, String?> _selects;
  _ActionState _state = _ActionState.idle;
  String? _status;

  /// The nonce of the in-flight or last-failed submission. Retained
  /// across retries so a timeout retry reuses the same idempotency key
  /// a fresh nonce after an uncertain timeout could double-execute.
  /// Cleared on success or revision change.
  String? _activeNonce;

  @override
  void initState() {
    super.initState();
    _textControllers = {};
    _bools = {};
    _selects = {};
    _initFields();
  }

  void _initFields() {
    for (final f in widget.form.fields) {
      switch (f.fieldType) {
        case UiFieldType.text ||
              UiFieldType.longText ||
              UiFieldType.number ||
              UiFieldType.secret:
          _textControllers[f.name] =
              TextEditingController(text: f.defaultValue ?? '');
        case UiFieldType.boolean:
          _bools[f.name] = f.defaultValue == 'true';
        case UiFieldType.select:
          _selects[f.name] =
              f.defaultValue ?? (f.options.isNotEmpty ? f.options.first : null);
      }
    }
  }

  @override
  void didUpdateWidget(UiFormView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The document moved under the user (new revision, or a different
    // document now at this transcript position). Drop the old input:
    // the server rejects submissions against superseded revisions, so
    // keeping stale values would only produce confusing rejections.
    // The fields are rebuilt from the newly displayed document.
    if (oldWidget.revision != widget.revision ||
        oldWidget.uiId != widget.uiId ||
        oldWidget.nodeId != widget.nodeId) {
      for (final c in _textControllers.values) {
        c.dispose();
      }
      _textControllers.clear();
      _bools.clear();
      _selects.clear();
      _initFields();
      _state = _ActionState.idle;
      _status = null;
      _activeNonce = null;
    }
  }

  @override
  void dispose() {
    for (final c in _textControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Collect validated params. Returns null and shows the field error
  /// when a required field is missing. Types mirror the protocol:
  /// numbers stay numeric, booleans stay boolean.
  Map<String, dynamic>? _collectParams() {
    if (!(_formKey.currentState?.validate() ?? false)) return null;
    final params = <String, dynamic>{};
    for (final f in widget.form.fields) {
      switch (f.fieldType) {
        case UiFieldType.text || UiFieldType.longText || UiFieldType.secret:
          final v = _textControllers[f.name]!.text;
          if (v.isNotEmpty) params[f.name] = v;
        case UiFieldType.number:
          final v = _textControllers[f.name]!.text;
          if (v.isNotEmpty) {
            final n = num.tryParse(v);
            if (n != null) params[f.name] = n;
          }
        case UiFieldType.boolean:
          params[f.name] = _bools[f.name] ?? false;
        case UiFieldType.select:
          final v = _selects[f.name];
          if (v != null) params[f.name] = v;
      }
    }
    return params;
  }

  Future<void> _submit() async {
    if (_state == _ActionState.submitting) return; // no double taps
    final params = _collectParams();
    if (params == null) return;
    final action = widget.form.submit;
    if (!action.kind.isRemote || action.actionId.isEmpty) {
      setState(() {
        _state = _ActionState.error;
        _status = 'This action is not submittable.';
      });
      return;
    }
    setState(() {
      _state = _ActionState.submitting;
      _status = null;
    });
    // The nonce is generated per logical submission and retained across
    // retries: a timeout retry must reuse the same idempotency key.
    final nonce = _activeNonce ??= _newNonce();
    final sub = UiActionSubmission(
      uiId: widget.uiId,
      revision: widget.revision,
      nodeId: widget.nodeId,
      actionId: action.actionId,
      params: params,
      nonce: nonce,
    );
    final result = await widget.onAction(sub);
    if (!mounted) return;
    setState(() {
      switch (result.outcome) {
        case UiSubmitOutcome.executed:
          _activeNonce = null; // succeeded; a new submission gets a new key
          _state = _ActionState.success;
          _status =
              'Done${result.result != null && result.result!.isNotEmpty ? ': ${_truncate(result.result!, 200)}' : ''}';
        case UiSubmitOutcome.decided:
          _activeNonce = null;
          _state = _ActionState.success;
          _status = (result.approved ?? false) ? 'Approved' : 'Denied';
        case UiSubmitOutcome.denied:
          _state = _ActionState.error;
          _status = result.message ?? 'Action denied.';
        case UiSubmitOutcome.stale:
          _activeNonce = null; // superseded; the refresh brings a new doc
          _state = _ActionState.error;
          _status = 'This form was updated, refreshing.';
        case UiSubmitOutcome.error:
          // Keep _activeNonce: the outcome is uncertain, so a retry must
          // reuse the same key for the server's replay protection.
          _state = _ActionState.error;
          _status = result.message ?? 'Submission failed.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final submitting = _state == _ActionState.submitting;
    return _cardShell(
      padding: 14,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _title(widget.form.title),
            if (widget.form.description != null &&
                widget.form.description!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(widget.form.description!,
                    style: PT.small.copyWith(color: P.inkFaint)),
              ),
            for (final f in widget.form.fields) _field(f, submitting),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: submitting ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: P.accent,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  textStyle: PT.label
                      .copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                child: Text(submitting
                    ? 'Working...'
                    : widget.form.submit.label.isEmpty
                        ? 'Submit'
                        : widget.form.submit.label),
              ),
            ),
            if (_status != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _status!,
                  style: PT.small.copyWith(
                    color: _state == _ActionState.error ? P.err : P.ok,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _field(UiFormField f, bool submitting) {
    final label = '${f.label}${f.required ? ' *' : ''}';
    String? required(String? v) =>
        f.required && (v == null || v.isEmpty) ? 'Required' : null;

    switch (f.fieldType) {
      case UiFieldType.longText:
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextFormField(
            controller: _textControllers[f.name],
            enabled: !submitting,
            minLines: 3,
            maxLines: 6,
            decoration:
                InputDecoration(labelText: label, hintText: f.placeholder),
            validator: required,
          ),
        );
      case UiFieldType.number:
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextFormField(
            controller: _textControllers[f.name],
            enabled: !submitting,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration:
                InputDecoration(labelText: label, hintText: f.placeholder),
            validator: (v) {
              final r = required(v);
              if (r != null) return r;
              if (v != null && v.isNotEmpty && num.tryParse(v) == null) {
                return 'Enter a number';
              }
              return null;
            },
          ),
        );
      case UiFieldType.secret:
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextFormField(
            controller: _textControllers[f.name],
            enabled: !submitting,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration:
                InputDecoration(labelText: label, hintText: f.placeholder),
            validator: required,
          ),
        );
      case UiFieldType.boolean:
        return Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: InkWell(
            onTap: submitting
                ? null
                : () =>
                    setState(() => _bools[f.name] = !(_bools[f.name] ?? false)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Checkbox(
                    value: _bools[f.name] ?? false,
                    onChanged: submitting
                        ? null
                        : (v) => setState(() => _bools[f.name] = v ?? false),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(label, style: PT.body)),
                ],
              ),
            ),
          ),
        );
      case UiFieldType.select:
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: DropdownButtonFormField<String>(
            initialValue: _selects[f.name],
            decoration: InputDecoration(labelText: label),
            items: [
              for (final o in f.options)
                DropdownMenuItem(value: o, child: Text(o)),
            ],
            onChanged:
                submitting ? null : (v) => setState(() => _selects[f.name] = v),
            validator: required,
          ),
        );
      case UiFieldType.text:
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextFormField(
            controller: _textControllers[f.name],
            enabled: !submitting,
            decoration:
                InputDecoration(labelText: label, hintText: f.placeholder),
            validator: required,
          ),
        );
    }
  }
}

/// Approval card with approve/deny. Decisions go through the UI
/// protocol action path, never the legacy approvals queue.
class UiApprovalView extends StatefulWidget {
  final String nodeId;
  final UiApproval approval;
  final String uiId;
  final int revision;
  final UiActionHandler onAction;

  const UiApprovalView({
    super.key,
    required this.nodeId,
    required this.approval,
    required this.uiId,
    required this.revision,
    required this.onAction,
  });

  @override
  State<UiApprovalView> createState() => _UiApprovalViewState();
}

class _UiApprovalViewState extends State<UiApprovalView> {
  _ActionState _state = _ActionState.idle;
  String? _status;

  /// Retained across retries (see _UiFormViewState._activeNonce).
  String? _activeNonce;

  @override
  void didUpdateWidget(UiApprovalView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new revision means a new decision is required; the old
    // approved/denied state belongs to the superseded document.
    if (oldWidget.revision != widget.revision ||
        oldWidget.uiId != widget.uiId ||
        oldWidget.nodeId != widget.nodeId) {
      _state = _ActionState.idle;
      _status = null;
      _activeNonce = null;
    }
  }

  Future<void> _decide(UiActionRef action) async {
    if (_state == _ActionState.submitting || _state == _ActionState.success) {
      return; // decided cards stay decided
    }
    if (!action.kind.isRemote || action.actionId.isEmpty) return;
    setState(() {
      _state = _ActionState.submitting;
      _status = null;
    });
    final nonce = _activeNonce ??= _newNonce();
    final sub = UiActionSubmission(
      uiId: widget.uiId,
      revision: widget.revision,
      nodeId: widget.nodeId,
      actionId: action.actionId,
      params: const {},
      nonce: nonce,
    );
    final result = await widget.onAction(sub);
    if (!mounted) return;
    setState(() {
      switch (result.outcome) {
        case UiSubmitOutcome.decided:
          _activeNonce = null;
          _state = _ActionState.success;
          _status =
              (result.approved ?? false) ? 'Approved, resuming' : 'Denied';
        case UiSubmitOutcome.stale:
          _activeNonce = null;
          _state = _ActionState.error;
          _status = 'Already decided, refreshing.';
        case UiSubmitOutcome.denied:
        case UiSubmitOutcome.error:
          // Keep _activeNonce for safe retry (see _UiFormViewState).
          _state = _ActionState.error;
          _status = result.message ?? 'Decision failed.';
        case UiSubmitOutcome.executed:
          _activeNonce = null;
          _state = _ActionState.error;
          _status = 'Unexpected result.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final busy = _state == _ActionState.submitting;
    final done = _state == _ActionState.success;
    return _cardShell(
      accentBorder: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.approval.title.isEmpty
                ? 'Approval needed'
                : widget.approval.title,
            style: PT.label.copyWith(
                color: P.accent, fontWeight: FontWeight.w800, fontSize: 15),
          ),
          const SizedBox(height: 8),
          ChatMarkdown(text: widget.approval.detail, textStyle: PT.body),
          if (widget.approval.scopeHint != null &&
              widget.approval.scopeHint!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(widget.approval.scopeHint!,
                  style: PT.monoSm.copyWith(color: P.inkMuted)),
            ),
          const SizedBox(height: 14),
          _actionRow(
            [widget.approval.approve, widget.approval.deny],
            busy: busy,
            done: done,
            busyLabel: 'Approving...',
            onAct: _decide,
          ),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _status!,
                style: PT.small.copyWith(
                  color: _state == _ActionState.error ? P.err : P.ok,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// table, horizontal scroll on narrow screens.
class UiTableView extends StatelessWidget {
  final UiTable table;
  const UiTableView({super.key, required this.table});

  @override
  Widget build(BuildContext context) {
    bool numeric(String v) =>
        num.tryParse(v.replaceAll(RegExp(r'[$,%]'), '')) != null;
    return _cardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(table.title),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: IntrinsicWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      for (var i = 0; i < table.headers.length; i++)
                        Expanded(
                          flex: i == 0 ? 2 : 1,
                          child: Text(
                            table.headers[i],
                            textAlign:
                                i == 0 ? TextAlign.left : TextAlign.right,
                            style: PT.small.copyWith(
                                color: P.inkMuted, fontWeight: FontWeight.w600),
                          ),
                        ),
                    ],
                  ),
                  for (final r in table.rows) ...[
                    Divider(height: 25, color: P.divider),
                    Row(
                      children: [
                        for (var i = 0; i < table.headers.length; i++)
                          Expanded(
                            flex: i == 0 ? 2 : 1,
                            child: Text(
                              i < r.length ? r[i] : '',
                              textAlign: i == 0 ||
                                      !(i < r.length && numeric(r[i]))
                                  ? (i == 0 ? TextAlign.left : TextAlign.right)
                                  : TextAlign.right,
                              style: i == 0
                                  ? PT.label.copyWith(
                                      fontSize: 15, fontWeight: FontWeight.w700)
                                  : PT.body.copyWith(fontSize: 15),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// code, reuses the chat code block (with copy button).
class UiCodeView extends StatelessWidget {
  final UiCode code;
  const UiCodeView({super.key, required this.code});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(code.title ?? code.language),
        CodeBlock(code: code.code, languageTag: code.language ?? ''),
      ],
    );
  }
}

/// metrics, compact stat cards.
class UiMetricsView extends StatelessWidget {
  final UiMetrics metrics;
  const UiMetricsView({super.key, required this.metrics});

  @override
  Widget build(BuildContext context) {
    return _cardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(metrics.title),
          for (var i = 0; i < metrics.items.length; i++) ...[
            if (i > 0) Divider(height: 25, color: P.divider),
            Row(
              children: [
                Expanded(
                  child: Text(metrics.items[i].label,
                      style: PT.small.copyWith(color: P.inkMuted)),
                ),
                Text(metrics.items[i].value,
                    style: PT.label
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
                if (metrics.items[i].delta != null) ...[
                  const SizedBox(width: 8),
                  Text(metrics.items[i].delta!,
                      style: PT.small.copyWith(color: P.inkFaint)),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// task_list, checkbox-style rows.
class UiTaskListView extends StatelessWidget {
  final UiTaskList taskList;
  const UiTaskListView({super.key, required this.taskList});

  @override
  Widget build(BuildContext context) {
    (String, Color) glyphFor(String state) => switch (state) {
          'done' || 'completed' => ('✓', P.ok),
          'failed' || 'error' => ('×', P.err),
          'running' || 'in_progress' => ('●', P.accent),
          'skipped' => ('–', P.inkFaint),
          _ => ('○', P.inkFaint),
        };
    final done = taskList.items
        .where((t) => t.state == 'done' || t.state == 'completed')
        .length;
    return _cardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(
              taskList.title ?? '$done of ${taskList.items.length} steps done'),
          for (var i = 0; i < taskList.items.length; i++) ...[
            if (i > 0) Divider(height: 25, color: P.divider),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 24,
                  child: Text(glyphFor(taskList.items[i].state).$1,
                      style: TextStyle(
                          color: glyphFor(taskList.items[i].state).$2,
                          fontSize: 14,
                          fontWeight: FontWeight.w700)),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(taskList.items[i].label,
                          style: PT.label.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: taskList.items[i].state == 'pending'
                                  ? P.inkMuted
                                  : P.ink)),
                      if (taskList.items[i].detail != null &&
                          taskList.items[i].detail!.isNotEmpty)
                        Text(taskList.items[i].detail!,
                            style: PT.small.copyWith(color: P.inkMuted)),
                    ],
                  ),
                ),
                if (taskList.items[i].state == 'running' ||
                    taskList.items[i].state == 'in_progress')
                  Text('Current',
                      style: PT.small.copyWith(
                          color: P.accent, fontWeight: FontWeight.w700)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// progress, linear indicator with label.
class UiProgressView extends StatelessWidget {
  final UiProgress progress;
  const UiProgressView({super.key, required this.progress});

  @override
  Widget build(BuildContext context) {
    final total = progress.total.toDouble();
    final done = progress.done.toDouble().clamp(0.0, total);
    final pct = total > 0 ? done / total : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
                child: Text(progress.label,
                    style: PT.label
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w700))),
            Text(
                total > 0
                    ? '${_fmtCount(done)} of ${_fmtCount(total)} · ${(pct * 100).round()}%'
                    : '${(pct * 100).round()}%',
                style: PT.small.copyWith(color: P.inkFaint)),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 6,
            color: P.accent,
            backgroundColor: P.tonal,
          ),
        ),
      ],
    );
  }
}

/// details, expandable section.
class UiDetailsView extends StatelessWidget {
  final UiDetails details;
  final String uiId;
  final int revision;
  final UiActionHandler onAction;
  final PantheonApi api;
  final ValueChanged<String>? onSuggest;
  const UiDetailsView({
    super.key,
    required this.details,
    required this.uiId,
    required this.revision,
    required this.onAction,
    required this.api,
    this.onSuggest,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: P.border),
        borderRadius: BorderRadius.circular(P.r12),
      ),
      child: ExpansionTile(
        title: Text(details.summary.isEmpty ? 'Details' : details.summary,
            style: PT.label),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: UiNodeView(
              node: details.body,
              uiId: uiId,
              revision: revision,
              onAction: onAction,
              api: api,
              onSuggest: onSuggest,
            ),
          ),
        ],
      ),
    );
  }
}

/// diff, file hunks with add/del coloring.
class UiDiffView extends StatelessWidget {
  final UiDiff diff;
  const UiDiffView({super.key, required this.diff});

  @override
  Widget build(BuildContext context) {
    Color bgFor(String kind) {
      switch (kind) {
        case 'add':
          return P.ok.withValues(alpha: 0.12);
        case 'del':
          return P.err.withValues(alpha: 0.12);
        default:
          return Colors.transparent;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(diff.title),
        for (final f in diff.files) ...[
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 2),
            child: Text(f.path, style: PT.monoSm),
          ),
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius: BorderRadius.circular(P.r12),
              border: Border.all(color: P.border),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final h in f.hunks) ...[
                    if (h.header.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
                        child: Text(h.header,
                            style: PT.monoSm.copyWith(color: P.inkFaint)),
                      ),
                    for (final l in h.lines)
                      Container(
                        width: double.infinity,
                        color: bgFor(l.kind),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 1),
                        child: Text(
                          '${l.kind == 'add' ? '+' : l.kind == 'del' ? '-' : ' '}${l.text}',
                          style: PT.monoSm,
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// layout, stack/columns/tabs. Columns fall back to stacked on narrow
/// screens (the protocol explicitly allows this).
class UiLayoutView extends StatelessWidget {
  final UiLayout layout;
  final String uiId;
  final int revision;
  final UiActionHandler onAction;
  final PantheonApi api;
  final ValueChanged<String>? onSuggest;
  const UiLayoutView({
    super.key,
    required this.layout,
    required this.uiId,
    required this.revision,
    required this.onAction,
    required this.api,
    this.onSuggest,
  });

  @override
  Widget build(BuildContext context) {
    Widget child(UiNode n) => UiNodeView(
          node: n,
          uiId: uiId,
          revision: revision,
          onAction: onAction,
          api: api,
          onSuggest: onSuggest,
        );

    switch (layout.kind) {
      case 'tabs':
        // Segmented tabs + IndexedStack: the content decides the height,
        // so tabbed layouts never clip or waste space in the chat feed.
        // IndexedStack keeps inactive tabs alive (form input survives
        // a tab switch). An empty tab list renders nothing instead of
        // crashing the old TabController(length: 0).
        if (layout.children.isEmpty) return const SizedBox.shrink();
        return _UiTabs(
          labels: [
            for (final indexed in layout.children.indexed)
              'Tab ${indexed.$1 + 1}'
          ],
          children: [for (final n in layout.children) child(n)],
        );
      case 'columns':
        return LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 480) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final n in layout.children) child(n)],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final n in layout.children) Expanded(child: child(n)),
              ],
            );
          },
        );
      case 'stack':
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final n in layout.children) child(n)],
        );
    }
  }
}

/// refs, link list.
class UiRefsView extends StatelessWidget {
  final UiRefs refs;
  final PantheonApi api;
  const UiRefsView({super.key, required this.refs, required this.api});

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(refs.title),
        for (final r in refs.items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: () => _openUrl(r.url),
                  child: Text(r.title.isEmpty ? r.url : r.title,
                      style: PT.body.copyWith(
                          color: P.accent,
                          decoration: TextDecoration.underline)),
                ),
                if (r.note != null && r.note!.isNotEmpty)
                  Text(r.note!, style: PT.small.copyWith(color: P.inkFaint)),
                // The model already named the link when it gave a title.
                // With only a bare URL the preview is what identifies it,
                // and it resolves without holding the document back.
                if (r.title.isEmpty) LinkPreviewCard(url: r.url, api: api),
              ],
            ),
          ),
      ],
    );
  }
}

/// Tabbed layout with content-driven height: a segmented control picks
/// the visible child; [IndexedStack] keeps every tab's state alive so
/// form input and scroll positions survive tab switches.
class _UiTabs extends StatefulWidget {
  final List<String> labels;
  final List<Widget> children;
  const _UiTabs({required this.labels, required this.children});

  @override
  State<_UiTabs> createState() => _UiTabsState();
}

class _UiTabsState extends State<_UiTabs> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final labels = widget.labels;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final indexed in labels.indexed)
                Padding(
                  padding: EdgeInsets.only(
                      right: indexed.$1 == labels.length - 1 ? 0 : 8),
                  child: SegTab(
                    label: indexed.$2,
                    selected: indexed.$1 == _index,
                    onTap: () => setState(() => _index = indexed.$1),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        IndexedStack(index: _index, children: widget.children),
      ],
    );
  }
}

/// chart: drawn by the OpenUI chart widgets (CustomPainter, no chart
/// package) instead of [SimpleChart]: nine chart types, legend, tap
/// tooltips. Our `chart` model (labels + series) maps onto OpenUI's
/// series-node shape.
class UiChartView extends StatelessWidget {
  final UiChart chart;
  const UiChartView({super.key, required this.chart});

  static const _palette = [
    Color(0xFF7223FF),
    Color(0xFF1E7A46),
    Color(0xFFB26A00),
    Color(0xFF1E5EB8),
    Color(0xFF8A4BC4),
  ];

  static ChartColors get _chrome => ChartColors(
        axisText: P.inkMuted,
        grid: P.border,
        border: P.border,
      );

  List<ElementNode> get _seriesNodes => [
        for (final s in chart.series)
          ElementNode(
              'Series',
              {
                'category': s.name,
                'values': s.values,
              },
              ''),
      ];

  List<ElementNode> get _scatterNodes => [
        for (final s in chart.series)
          ElementNode(
              'ScatterSeries',
              {
                'name': s.name,
                'points': [
                  for (var i = 0; i < s.values.length; i++)
                    ElementNode(
                        'Point',
                        {
                          'x': i < chart.labels.length
                              ? double.tryParse(chart.labels[i]) ?? i
                              : i,
                          'y': s.values[i],
                        },
                        '')
                ],
              },
              '')
      ];

  @override
  Widget build(BuildContext context) {
    if (chart.series.isEmpty || chart.labels.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(chart.title ?? '${chart.chartType} chart'),
          Text('No data', style: PT.small.copyWith(color: P.inkFaint)),
        ],
      );
    }
    final first = chart.series.first;
    final Widget plot;
    switch (chart.chartType) {
      case 'line':
        plot = LineChartWidget(
            categories: chart.labels,
            series: _seriesNodes,
            palette: _palette,
            colors: _chrome,
            height: 220);
      case 'area':
        plot = LineChartWidget(
            categories: chart.labels,
            series: _seriesNodes,
            palette: _palette,
            colors: _chrome,
            height: 220,
            area: true);
      case 'horizontal_bar':
        plot = BarChartWidget(
            categories: chart.labels,
            series: _seriesNodes,
            palette: _palette,
            colors: _chrome,
            height: 220,
            horizontal: true);
      case 'stacked_bar':
        plot = BarChartWidget(
            categories: chart.labels,
            series: _seriesNodes,
            palette: _palette,
            colors: _chrome,
            height: 220,
            stacked: true);
      case 'pie':
        plot = PieChartWidget(
            labels: chart.labels,
            values: first.values,
            palette: _palette,
            colors: _chrome);
      case 'radial':
        plot = RadialChartWidget(
            labels: chart.labels,
            values: first.values,
            palette: _palette,
            colors: _chrome);
      case 'scatter':
        plot = ScatterChartWidget(
            series: _scatterNodes, palette: _palette, colors: _chrome);
      case 'radar':
        plot = RadarChartWidget(
            categories: chart.labels,
            series: _seriesNodes,
            palette: _palette,
            colors: _chrome);
      default:
        plot = BarChartWidget(
            categories: chart.labels,
            series: _seriesNodes,
            palette: _palette,
            colors: _chrome,
            height: 220);
    }
    return _cardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(chart.title ?? '${chart.chartType} chart'),
          plot,
        ],
      ),
    );
  }
}

/// Back-compat alias: the chart is no longer a fallback list.
typedef UiChartFallbackView = UiChartView;

/// openui: a raw OpenUI Lang program, rendered by the OpenUI renderer and
/// themed with our palette. Opaque to the protocol: no query tool and no
/// actions, so a program cannot run anything.
class UiOpenUiView extends StatefulWidget {
  final UiOpenUi component;
  const UiOpenUiView({super.key, required this.component});

  @override
  State<UiOpenUiView> createState() => _UiOpenUiViewState();
}

class _UiOpenUiViewState extends State<UiOpenUiView> {
  late final OpenUIController _controller;

  @override
  void initState() {
    super.initState();
    _controller = OpenUIController(
      library: openUIStandardLibrary(),
      theme: _openuiTheme(),
    );
    _controller.push(widget.component.program);
    _controller.finish();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _cardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(widget.component.title),
          OpenUIRenderer(library: _controller.library, controller: _controller),
        ],
      ),
    );
  }
}

OpenUIThemeData _openuiTheme() => OpenUIThemeData(
      colors: OpenUIColorScheme(
        primary: P.accent,
        surface: P.surface,
        onSurface: P.ink,
        textMuted: P.inkMuted,
        border: P.border,
        grid: P.border,
        success: P.ok,
        warning: P.warn,
        danger: P.err,
        info: P.info,
      ),
      chartPalette: const [
        Color(0xFF7223FF),
        Color(0xFF1E7A46),
        Color(0xFFB26A00),
        Color(0xFF1E5EB8),
        Color(0xFF8A4BC4),
      ],
    );

/// Safe fallback for unknown component types.
class UiUnsupportedView extends StatelessWidget {
  final String type;
  const UiUnsupportedView({super.key, required this.type});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: P.border),
        borderRadius: BorderRadius.circular(P.r12),
      ),
      child: Text(
        'Unsupported content ($type), update the app to view it.',
        style:
            PT.small.copyWith(color: P.inkFaint, fontStyle: FontStyle.italic),
      ),
    );
  }
}

String _fmtCount(double v) =>
    v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

/// Connector / self-check / evidence / decision / suggestion card.
/// Status drives the accent; rows are the checks/sources/options the
/// runtime sent; action refs submit through the UI-action path with
/// the displayed revision pinned, same as forms and approvals.
/// The operator's own checklist. A tick submits the declared `on_change`
/// action with the item id and its new state, optimistically, and rolls the
/// row back if the runtime refuses it.
class UiChecklistView extends StatefulWidget {
  final String nodeId;
  final UiChecklist checklist;
  final String uiId;
  final int revision;
  final UiActionHandler onAction;

  const UiChecklistView({
    super.key,
    required this.nodeId,
    required this.checklist,
    required this.uiId,
    required this.revision,
    required this.onAction,
  });

  @override
  State<UiChecklistView> createState() => _UiChecklistViewState();
}

class _UiChecklistViewState extends State<UiChecklistView> {
  late List<bool> _done;
  bool _busy = false;
  String? _error;
  String? _nonce;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(UiChecklistView old) {
    super.didUpdateWidget(old);
    if (old.revision != widget.revision || old.checklist != widget.checklist) {
      _sync();
      _error = null;
      _nonce = null;
    }
  }

  void _sync() {
    _done = [for (final i in widget.checklist.items) i.done];
  }

  UiActionRef? get _action => widget.checklist.onChange;

  Future<void> _toggle(int index) async {
    final action = _action;
    if (action == null || !action.kind.isRemote || _busy) return;
    final item = widget.checklist.items[index];
    final next = !_done[index];
    setState(() {
      _done[index] = next;
      _busy = true;
      _error = null;
    });
    final result = await widget.onAction(UiActionSubmission(
      uiId: widget.uiId,
      revision: widget.revision,
      nodeId: widget.nodeId,
      actionId: action.actionId,
      params: {'item': item.id, 'done': next},
      nonce: _nonce ??= _newNonce(),
    ));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result.outcome == UiSubmitOutcome.executed) {
        _nonce = null;
      } else {
        // The runtime is the authority: if it refused, the row goes back.
        _done[index] = !next;
        _error = result.message ?? 'That tick was refused.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.checklist;
    final rows = <Widget>[];
    String? group;
    for (var i = 0; i < c.items.length; i++) {
      final item = c.items[i];
      if (item.group != group) {
        group = item.group;
        if (group != null) {
          rows.add(Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 2),
            child: Text(group, style: PT.label.copyWith(color: P.inkFaint)),
          ));
        }
      }
      final done = _done[i];
      rows.add(
        InkWell(
          onTap: _action == null ? null : () => _toggle(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  done
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  size: 18,
                  color: done ? P.accent : P.inkFaint,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.text,
                    style: PT.body.copyWith(
                      color: done ? P.inkFaint : P.ink,
                      decoration: done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (c.title != null && c.title!.isNotEmpty)
          Text(c.title!, style: PT.label),
        ...rows,
        if (_error != null)
          Text(_error!, style: PT.small.copyWith(color: P.err)),
      ],
    );
  }
}

/// Follow-ups the operator is likely to ask next. A tap fills the composer
/// rather than sending: a transcript tap that silently sends a message is a
/// footgun, and the operator gets to edit first.
class UiSuggestionsView extends StatelessWidget {
  final List<String> items;
  final ValueChanged<String>? onSuggest;
  const UiSuggestionsView({super.key, required this.items, this.onSuggest});

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final onTap = onSuggest;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Next:', style: PT.label.copyWith(color: P.inkFaint)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final item in items)
              ActionChip(
                label: Text(item, style: PT.body.copyWith(color: P.accent)),
                onPressed: onTap == null ? null : () => onTap(item),
              ),
          ],
        ),
      ],
    );
  }
}

class UiCardView extends StatefulWidget {
  final String nodeId;
  final UiCard card;
  final String uiId;
  final int revision;
  final UiActionHandler onAction;

  const UiCardView({
    super.key,
    required this.nodeId,
    required this.card,
    required this.uiId,
    required this.revision,
    required this.onAction,
  });

  @override
  State<UiCardView> createState() => _UiCardViewState();
}

class _UiCardViewState extends State<UiCardView> {
  _ActionState _state = _ActionState.idle;
  String? _status;
  String? _activeNonce;

  @override
  void didUpdateWidget(UiCardView old) {
    super.didUpdateWidget(old);
    if (old.revision != widget.revision ||
        old.uiId != widget.uiId ||
        old.nodeId != widget.nodeId) {
      _state = _ActionState.idle;
      _status = null;
      _activeNonce = null;
    }
  }

  Future<void> _act(UiActionRef action) async {
    if (_state == _ActionState.submitting || _state == _ActionState.success) {
      return;
    }
    if (!action.kind.isRemote) return;
    setState(() {
      _state = _ActionState.submitting;
      _status = null;
    });
    final nonce = _activeNonce ??= _newNonce();
    final result = await widget.onAction(UiActionSubmission(
      uiId: widget.uiId,
      revision: widget.revision,
      nodeId: widget.nodeId,
      actionId: action.actionId,
      params: const {},
      nonce: nonce,
    ));
    if (!mounted) return;
    setState(() {
      switch (result.outcome) {
        case UiSubmitOutcome.executed:
          _activeNonce = null;
          _state = _ActionState.success;
          _status = 'Done';
        case UiSubmitOutcome.decided:
          _activeNonce = null;
          _state = _ActionState.success;
          _status = (result.approved ?? false) ? 'Approved' : 'Denied';
        case UiSubmitOutcome.stale:
          _activeNonce = null;
          _state = _ActionState.error;
          _status = 'Already decided, refreshing.';
        case UiSubmitOutcome.denied:
        case UiSubmitOutcome.error:
          _state = _ActionState.error;
          _status = result.message ?? 'Action failed.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final busy = _state == _ActionState.submitting;
    final done = _state == _ActionState.success;
    // Design shapes: connector (71) leads with an icon tile beside the
    // title; self-check (70) and evidence (76) are plain cards with
    // divided rows; decision (75) and suggestion (78) carry the purple
    // outline. No kind eyebrow or status chip: the title is the card.
    final accentBorder = card.type == 'decision' || card.type == 'suggestion';
    return _cardShell(
      accentBorder: accentBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (card.type == 'connector')
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: P.tonal,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    card.title.isEmpty
                        ? 'C'
                        : card.title.characters.first.toUpperCase(),
                    style: PT.cardTitle.copyWith(fontSize: 20),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (card.title.isNotEmpty)
                        Text(card.title,
                            style: PT.cardTitle.copyWith(fontSize: 17)),
                      Text(
                        card.status != null && card.status!.isNotEmpty
                            ? card.status!
                            : 'Connector',
                        style: PT.small.copyWith(color: P.inkMuted),
                      ),
                    ],
                  ),
                ),
              ],
            )
          else if (card.title.isNotEmpty)
            Text(card.title,
                style: PT.cardTitle.copyWith(fontSize: 17, height: 1.3)),
          if (card.body.isNotEmpty) ...[
            const SizedBox(height: 8),
            ChatMarkdown(
                text: card.body,
                textStyle: PT.body.copyWith(
                    fontSize: 15, color: P.inkSecondary, height: 1.45)),
          ],
          for (var i = 0; i < card.rows.length; i++) ...[
            if (i == 0)
              const SizedBox(height: 12)
            else
              Divider(height: 25, color: P.divider),
            _row(card.rows[i]),
          ],
          if (card.actions.isNotEmpty) ...[
            const SizedBox(height: 16),
            _actionRow(card.actions, busy: busy, done: done, onAct: _act),
          ],
          if (_status != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_status!,
                  style: PT.small.copyWith(
                      color: _state == _ActionState.error ? P.err : P.ok,
                      fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }

  /// One card row in its design's shape: self-check rows lead with a
  /// green tick, evidence rows lead with the purple source label,
  /// decision rows keep label left and value right, suggestion rows
  /// are the divided label/value pairs of design 78.
  Widget _row(UiCardRow row) {
    final card = widget.card;
    final status = (row.status ?? '').toLowerCase();
    final failed = status.contains('fail') || status.contains('error');
    if (card.type == 'evidence') {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(row.label,
                style: PT.label
                    .copyWith(color: P.accent, fontWeight: FontWeight.w800)),
          ),
          Expanded(
            child: Text(row.detail ?? row.status ?? '',
                style: PT.body.copyWith(fontSize: 15)),
          ),
        ],
      );
    }
    if (card.type == 'self_check') {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(failed ? '×  ' : '✓  ',
              style: TextStyle(
                  color: failed ? P.err : P.ok,
                  fontWeight: FontWeight.w700,
                  fontSize: 15)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(row.label, style: PT.body.copyWith(fontSize: 15)),
                if (row.detail != null && row.detail!.isNotEmpty)
                  Text(row.detail!,
                      style: PT.small.copyWith(color: P.inkMuted)),
              ],
            ),
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(row.label,
                  style: card.type == 'suggestion'
                      ? PT.small.copyWith(color: P.inkMuted)
                      : PT.label
                          .copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
              if (row.detail != null && row.detail!.isNotEmpty)
                Text(row.detail!, style: PT.small.copyWith(color: P.inkMuted)),
            ],
          ),
        ),
        if (row.status != null && row.status!.isNotEmpty)
          Text(row.status!,
              style: PT.label.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: failed
                    ? P.err
                    : status.contains('free') ||
                            status.contains('ok') ||
                            status.contains('done')
                        ? P.ok
                        : P.inkMuted,
              )),
      ],
    );
  }
}

String _truncate(String s, int max) =>
    s.length <= max ? s : '${s.substring(0, max)}...';

/// Per-tap unique nonce (UUID v4). Uniqueness, not secrecy, is the
/// requirement: the server treats the nonce as an opaque idempotency
/// key for replay protection.
String _newNonce() => const Uuid().v4();

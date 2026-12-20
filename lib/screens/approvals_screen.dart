import 'dart:async';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_preferences.dart';
import '../services/notification_service.dart';
import '../services/pantheon_api.dart';
import '../services/profile_scope.dart';
import '../theme.dart';
import '../widgets/approval_actions.dart';
import '../widgets/approval_detail.dart';
import '../widgets/approval_edit_sheet.dart';
import '../widgets/buttons.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import '../widgets/states.dart';
import 'session_detail_screen.dart';

/// The Waiting inbox: everything parked on the user, in one place —
/// approvals to grant or deny, and clarification questions to answer.
/// Standing grants (and revoking them) live behind the key icon.
class ApprovalsScreen extends StatefulWidget {
  final PantheonApi api;
  final ValueNotifier<int> pendingApprovals;

  const ApprovalsScreen(
      {super.key, required this.api, required this.pendingApprovals});

  @override
  State<ApprovalsScreen> createState() => _ApprovalsScreenState();
}

class _ApprovalsScreenState extends State<ApprovalsScreen> {
  Future<List<Approval>>? _future;
  final Set<String> _busy = {};

  /// Approval ids whose full detail the user has opened. Grant stays
  /// inert for a truncatable detail until its id lands here.
  final Set<String> _expanded = {};

  /// Clarification questions parked on other sessions.
  List<({PantheonRun run, PendingInput question})> _questions = const [];
  final Set<String> _leaving = {};

  /// Approvals can arrive from the dashboard, the runtime, or another
  /// device while this screen sits open: re-fetch periodically so a
  /// decision can't be made against a stale list.
  Timer? _pollTimer;

  /// Approval ids already seen: the poller notifies only for newly
  /// parked ones.
  final Set<String> _seenApprovalIds = {};

  @override
  void initState() {
    super.initState();
    _load();
    _pollTimer =
        Timer.periodic(const Duration(seconds: 10), (_) => _quietRefresh());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  void _load() {
    unawaited(_loadQuestions());
    setState(() {
      _leaving.clear();
      _future = widget.api.approvals().then((list) {
        widget.pendingApprovals.value =
            AppPreferences.instance.visibleApprovalCount(list.map((a) => a.id));
        // Seed the seen set so the initial load doesn't notify for
        // approvals that were already parked.
        _seenApprovalIds
          ..clear()
          ..addAll(list.map((a) => a.id));
        return list;
      });
    });
  }

  /// Questions wait on sessions parked `awaiting_input`; the runs
  /// list carries no question text, so detail is fetched only for
  /// those sessions (capped — a waiting inbox is short by nature).
  Future<void> _loadQuestions() async {
    try {
      final runs = await widget.api.runs(limit: 100);
      final waiting = runs.where((r) => r.status == 'awaiting_input').take(20);
      final found = <({PantheonRun run, PendingInput question})>[];
      for (final r in waiting) {
        try {
          final detail = await widget.api.runDetail(r.id);
          for (final q in detail.pendingInput) {
            found.add((run: detail, question: q));
          }
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() => _questions = found);
      // The badge means approvals waiting, nothing else. Questions
      // wait here too, but they never join the count.
    } catch (_) {}
  }

  /// Refresh the list without the loading skeleton: fetch first, then
  /// swap in an already-completed future. Skipped while a decision is
  /// in flight (its completion refreshes anyway) and silent on failure
  /// the next tick retries and the manual refresh button stays.
  Future<void> _quietRefresh() async {
    if (!mounted || _busy.isNotEmpty) return;
    try {
      final list = await widget.api.approvals();
      if (!mounted) return;
      widget.pendingApprovals.value =
          AppPreferences.instance.visibleApprovalCount(list.map((a) => a.id));
      // Alertable event: newly parked approvals. The delivery path
      // consults the stored notification prefs before showing anything.
      for (final a in list) {
        if (AppPreferences.instance.isLater(a.id)) continue;
        if (_seenApprovalIds.add(a.id)) {
          unawaited(NotificationService.instance.notify(
            event: NotificationService.eventApprovalParked,
            sessionId: a.runId.isNotEmpty ? a.runId : null,
            approvalId: a.id,
            title: 'Approval needed',
            body: '${a.displayRun} is parked waiting for your decision.',
          ));
        }
      }
      setState(() {
        _future = Future.value(list);
      });
      unawaited(_loadQuestions());
    } catch (_) {}
  }

  /// Later: the signature interaction's other half. The card leaves
  /// the queue for a few hours, the badge drops with it, and it
  /// stays reachable in the Saved for later section below. The
  /// approval still waits on the server. The receipt can undo it.
  Future<void> _later(Approval a) async {
    await AppPreferences.instance.setLater(a.id, later: true);
    if (widget.pendingApprovals.value > 0) {
      widget.pendingApprovals.value--;
    }
    if (!mounted) return;
    setState(() => _leaving.add(a.id));
    await Future.delayed(const Duration(milliseconds: 280));
    if (!mounted) return;
    toastUndo(
      context,
      'Saved for later. It still waits on you.',
      onUndo: () async {
        await AppPreferences.instance.setLater(a.id, later: false);
        if (mounted) _load();
      },
    );
    _load();
  }

  Future<void> _decide(Approval a, bool grant) async {
    // Granting with offered tiers: pick the tier in-sheet. Deny and the
    // tierless fallback keep the plain confirm sheet.
    final tiers = grant ? a.availableTiers : const <String>[];
    String? mode;
    if (tiers.isEmpty) {
      final ok = await showPSheet<bool>(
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
                Text(grant ? 'Grant this approval?' : 'Deny this approval?',
                    style: PT.sectionTitle),
                const SizedBox(height: 8),
                Text('${a.tool ?? 'tool'} on "${a.displayRun}"',
                    style: PT.small),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: TonalButton(
                          label: 'Cancel',
                          onTap: () => Navigator.pop(context, false)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GradientButton(
                        label: grant ? 'Grant' : 'Deny',
                        onTap: () => Navigator.pop(context, true),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      if (ok != true || !mounted) return;
    } else {
      final picked = await showPSheet<String>(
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
                Text('Choose how to grant', style: PT.sectionTitle),
                const SizedBox(height: 8),
                Text('${a.tool ?? 'tool'} on "${a.displayRun}"',
                    style: PT.small),
                const SizedBox(height: 16),
                for (final tier in tiers) ...[
                  _tierRow(context, tier, () => Navigator.pop(context, tier)),
                  const SizedBox(height: 8),
                ],
                TonalButton(
                    label: 'Cancel', onTap: () => Navigator.pop(context)),
              ],
            ),
          ),
        ),
      );
      if (picked == null || !mounted) return;
      mode = picked;
    }
    setState(() => _busy.add(a.id));
    try {
      await widget.api.decideApproval(a.id, grant, mode: mode);
      if (!mounted) return;
      // Animate the card out, then refresh.
      setState(() {
        _leaving.add(a.id);
        _busy.remove(a.id);
      });
      await Future.delayed(const Duration(milliseconds: 280));
      if (!mounted) return;
      // Decision receipt. No undo: a recorded grant/deny cannot be
      // un-decided from here, and the receipt must not pretend it can.
      actionReceipt(context, _decideToast(grant, mode));
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed: $e')),
      );
      setState(() => _busy.remove(a.id));
    }
  }

  String _decideToast(bool grant, String? mode) {
    if (!grant) return 'Approval denied.';
    return switch (mode) {
      'session' => 'Granted for this session.',
      'always' => 'Won\'t ask for this again.',
      _ => 'Approval granted.',
    };
  }

  /// One grant-tier row in the tier picker sheet: label + hint, taps
  /// through to grant with that tier.
  Widget _tierRow(BuildContext context, String tier, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: P.tonal,
          borderRadius: BorderRadius.circular(P.r16),
          border: Border.all(color: P.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(ApprovalActions.tierLabel(tier), style: PT.rowTitle),
                  const SizedBox(height: 2),
                  Text(ApprovalActions.tierHint(tier), style: PT.small),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Icon(Icons.chevron_right_rounded,
                color: P.inkSecondary, size: 22, weight: 1.6),
          ],
        ),
      ),
    );
  }

  /// Standing grants: the durable "always" grants, oldest first, each
  /// revocable. Stale backends (no `/api/approvals/grants`) get the
  /// upgrade toast instead of an error sheet.
  Future<void> _showGrants() async {
    List<StandingGrant> grants;
    try {
      grants = await widget.api.standingGrants();
    } on PantheonStaleBackendException catch (e) {
      if (mounted) toast(context, e.toString());
      return;
    } catch (e) {
      if (mounted) toast(context, 'Failed: $e');
      return;
    }
    if (!mounted) return;
    await showPSheet(
      context,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: StatefulBuilder(
            builder: (context, setSheetState) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SheetHandle(),
                const SizedBox(height: 8),
                Text('Standing grants', style: PT.sectionTitle),
                const SizedBox(height: 8),
                Text(
                  '"Always allow" decisions live here. Revoke one and the '
                  'next identical request parks for approval again.',
                  style: PT.small,
                ),
                const SizedBox(height: 16),
                if (grants.isEmpty)
                  Text('No standing grants yet.', style: PT.small)
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: grants.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, i) {
                        final g = grants[i];
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: P.tonal,
                            borderRadius: BorderRadius.circular(P.r16),
                            border: Border.all(color: P.border),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(g.tool, style: PT.rowTitle),
                                    if (g.argsPreview.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(g.argsPreview,
                                          style: PT.monoSm,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis),
                                    ],
                                    const SizedBox(height: 2),
                                    Text('granted ${timeAgo(g.createdMs)}',
                                        style: PT.faint),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded,
                                    weight: 1.6),
                                color: P.err,
                                tooltip: 'Revoke',
                                onPressed: () async {
                                  try {
                                    await widget.api.revokeGrant(g.id);
                                    setSheetState(() => grants.removeAt(i));
                                    if (context.mounted) {
                                      actionReceipt(context, 'Grant revoked.');
                                    }
                                  } catch (e) {
                                    if (context.mounted) {
                                      toast(context, 'Failed: $e');
                                    }
                                  }
                                },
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
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Waiting'),
        actions: [
          IconButton(
            icon: Icon(Icons.key_rounded, color: P.inkSecondary, weight: 1.6),
            tooltip: 'Standing grants',
            onPressed: _showGrants,
          ),
          IconButton(
            icon:
                Icon(Icons.refresh_rounded, color: P.inkSecondary, weight: 1.6),
            onPressed: _load,
          ),
        ],
      ),
      body: FutureBuilder<List<Approval>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return _skeleton();
          }
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn\'t load waiting items',
              body: snap.error.toString(),
              ctaLabel: 'Retry',
              onCta: _load,
            );
          }
          final all = snap.data!;
          final scoped = [
            for (final a in all)
              if (ProfileScope.instance.includes(a.agent)) a,
          ];
          final list = [
            for (final a in scoped)
              if (!AppPreferences.instance.isLater(a.id)) a,
          ];
          final later = [
            for (final a in scoped)
              if (AppPreferences.instance.isLater(a.id)) a,
          ];
          final laterCount = later.length;
          if (list.isEmpty && _questions.isEmpty) {
            if (laterCount > 0) {
              return EmptyState(
                icon: Icons.schedule_rounded,
                title: 'Saved for later',
                body: laterCount == 1
                    ? '1 approval is put off for a few hours. It still '
                        'waits on the server.'
                    : '$laterCount approvals are put off for a few '
                        'hours. They still wait on the server.',
                ctaLabel: 'Show them now',
                onCta: () async {
                  for (final a in all) {
                    await AppPreferences.instance.setLater(a.id, later: false);
                  }
                  if (mounted) _load();
                },
              );
            }
            return const EmptyState(
              icon: Icons.check_circle_outline_rounded,
              title: 'All clear',
              body: 'Nothing is waiting on you right now.',
            );
          }
          return RefreshIndicator(
            onRefresh: () async => _load(),
            color: P.accent,
            backgroundColor: P.surface,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                if (list.isNotEmpty) ...[
                  _sectionLabel('Needs you, ${list.length}'),
                  for (var i = 0; i < list.length; i++)
                    StaggerItem(index: i, child: _card(list[i])),
                ],
                if (_questions.isNotEmpty) ...[
                  _sectionLabel('Questions'),
                  for (final item in _questions) _questionCard(item),
                ],
                if (later.isNotEmpty) ...[
                  _sectionLabel('Saved for later, ${later.length}'),
                  for (final a in later) _laterCard(a),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _sectionLabel(String label) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 10),
        child: Text(label, style: PT.sectionTitle.copyWith(fontSize: 22)),
      );

  /// One parked question; tapping opens its session, where the
  /// clarification card answers it in context.
  Widget _questionCard(({PantheonRun run, PendingInput question}) item) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PCard(
        borderColor: P.accent.withValues(alpha: 0.65),
        child: InkWell(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => SessionDetailScreen(
              api: widget.api,
              runId: item.run.id,
              pendingApprovals: widget.pendingApprovals,
            ),
          )),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Needs your input',
                  style: PT.label.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: P.accent)),
              const SizedBox(height: 10),
              Text(item.question.question, style: PT.rowTitle),
              const SizedBox(height: 4),
              Text(
                item.run.displayTitle,
                style: PT.meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (item.question.options.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  item.question.options.map((o) => o.label).join(' · '),
                  style: PT.small,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// A put-off approval, still reachable while others are pending:
  /// what it is, and Show now to bring it back into the queue.
  Widget _laterCard(Approval a) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PCard(
        child: Row(
          children: [
            Icon(Icons.schedule_rounded, color: P.inkMuted, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(a.tool ?? 'tool call', style: PT.rowTitle),
                  const SizedBox(height: 2),
                  Text(a.displayRun,
                      style: PT.meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            TextButton(
              onPressed: () async {
                await AppPreferences.instance.setLater(a.id, later: false);
                if (mounted) _load();
              },
              child: const Text('Show now'),
            ),
          ],
        ),
      ),
    );
  }

  /// One approval, design 07 shape: purple-bordered card, purple
  /// "Approval needed" kicker, the request in plain words, the exact
  /// args under it, then Approve / Edit / Deny in one row. Approve
  /// is the purple fill and stays inert until a truncatable request
  /// has been opened in full; Edit only renders when the backend
  /// says the args are the real bytes.
  Widget _card(Approval a) {
    final busy = _busy.contains(a.id);
    final leaving = _leaving.contains(a.id);
    final grantReady =
        approvalGrantReady(a.args ?? '', _expanded.contains(a.id));
    final who = (a.agent != null && a.agent!.isNotEmpty)
        ? '${a.agent} · ${a.displayRun}'
        : a.displayRun;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 260),
      opacity: leaving ? 0 : 1,
      child: AnimatedSlide(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeIn,
        offset: leaving ? const Offset(0.6, 0) : Offset.zero,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: PCard(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
            borderColor: P.accent.withValues(alpha: 0.65),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Approval needed',
                  style: PT.label.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: P.accent,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '${a.tool ?? 'Tool call'} on "$who"',
                  style: PT.body.copyWith(fontSize: 16, height: 1.4),
                ),
                if (a.args != null && a.args!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ApprovalDetail(
                    text: a.args!,
                    onExpandedChanged: (open) => setState(() =>
                        open ? _expanded.add(a.id) : _expanded.remove(a.id)),
                  ),
                ],
                const SizedBox(height: 8),
                Text('Requested ${timeAgo(a.runCreatedMs)}', style: PT.faint),
                const SizedBox(height: 16),
                if (busy)
                  SizedBox(
                    height: 52,
                    child: Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: P.accent),
                      ),
                    ),
                  )
                else ...[
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: _cardAction(
                          'Approve',
                          filled: true,
                          enabled: grantReady,
                          // Tier choice, when offered, is confirmed
                          // in-sheet by _decide.
                          onTap: () => _decide(a, true),
                        ),
                      ),
                      if (a.editable) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: _cardAction(
                            'Edit',
                            onTap: () async {
                              final landed = await showApprovalEditSheet(
                                context,
                                api: widget.api,
                                approval: a,
                              );
                              if (landed && mounted) _load();
                            },
                          ),
                        ),
                      ],
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: _cardAction(
                          'Deny',
                          destructive: true,
                          onTap: () => _decide(a, false),
                        ),
                      ),
                    ],
                  ),
                  if (!grantReady) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Open the full request above before approving.',
                      style: PT.meta,
                    ),
                  ],
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => _later(a),
                      child: Text('Later',
                          style: PT.label.copyWith(color: P.inkMuted)),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _cardAction(
    String label, {
    required VoidCallback onTap,
    bool filled = false,
    bool destructive = false,
    bool enabled = true,
  }) {
    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Container(
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: filled ? P.accent : P.tonal,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            label,
            style: PT.label.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: filled
                  ? Colors.white
                  : destructive
                      ? P.err
                      : P.ink,
            ),
          ),
        ),
      ),
    );
  }

  Widget _skeleton() {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: 3,
      itemBuilder: (_, __) => const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: Shimmer(width: double.infinity, height: 190, radius: 16),
      ),
    );
  }
}

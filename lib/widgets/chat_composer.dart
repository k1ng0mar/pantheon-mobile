import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// Reserved chat composer (the owning screen holds layout space
/// for it in a column; it never overlays the transcript): a single tonal pill holding the message field
/// and a compact toolbar (attach, model/mode, mic, send/stop).
///
/// This is presentation only, all behavior (send, stop, attachments,
/// voice notes, model picking) lives in the owning screen and arrives
/// here as callbacks. [above] renders staged attachments, chips and
/// similar rows between the transcript and the pill; [replacing] swaps
/// the field+toolbar for a transient state (voice-note recording,
/// transcription) while keeping the pill chrome.
///
/// The hint contract mirrors [sessionComposerDecoration]: the
/// placeholder stays on one line with an ellipsis so long agent names
/// never wrap, while typed text grows to [maxLines] lines.
class ChatComposer extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final String agentName;

  /// False while a send is in flight (field disabled).
  final bool enabled;

  /// True when the field holds no text (send dims and is inert).
  final bool composerEmpty;

  /// True while the send request itself is in flight (spinner).
  final bool sending;

  /// True while a turn is running (send becomes stop).
  final bool live;

  final bool returnSends;
  final bool reduceMotion;

  /// Compact `Mode · provider · model` label; null hides the button.
  final String? modelModeLabel;
  final bool planMode;
  final VoidCallback? onExitPlanMode;
  final double? contextFraction;

  /// Fraction of the context window used, 0..1. Draws a purple
  /// progress ring around the composer pill. Null when the limit is
  /// unknown: plain border, no invented percent.

  final VoidCallback onSend;
  final VoidCallback onStop;
  final VoidCallback onStopLongPress;
  final VoidCallback onAttach;
  final VoidCallback onMic;
  final VoidCallback onModelTap;

  /// Long-press on the model chip: swap Plan/Build in place.
  final VoidCallback? onModelLongPress;

  /// Rows rendered above the pill (attachments, chips, find bar...).
  final Widget? above;

  /// Replaces field+toolbar inside the pill (voice note, transcribing).
  final Widget? replacing;

  /// Spinner shown on the send button while the send request is in
  /// flight. The screen passes its preference-aware glyph here.
  final Widget? sendingGlyph;

  static const double _buttonSize = 44;

  const ChatComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.agentName,
    required this.enabled,
    required this.composerEmpty,
    required this.sending,
    required this.live,
    required this.returnSends,
    required this.reduceMotion,
    required this.onSend,
    required this.onStop,
    required this.onStopLongPress,
    required this.onAttach,
    required this.onMic,
    required this.onModelTap,
    this.onModelLongPress,
    this.modelModeLabel,
    this.planMode = false,
    this.onExitPlanMode,
    this.contextFraction,
    this.above,
    this.replacing,
    this.sendingGlyph,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (above != null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: above!,
          ),
        ],
        Semantics(
          container: true,
          explicitChildNodes: true,
          label: contextFraction == null
              ? null
              : 'Context ${(contextFraction!.clamp(0.0, 1.0) * 100).round()}% full',
          child: Container(
            margin: const EdgeInsets.fromLTRB(20, 0, 20, 0),
            decoration: BoxDecoration(
              color: P.surface,
              borderRadius: BorderRadius.circular(26),
              // Lavender border is the context meter's track; the
              // ring painter draws the filled arc over it.
              border: Border.all(
                  color: P.isDark ? P.border : const Color(0xFFDDD4F2)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: CustomPaint(
              foregroundPainter: contextFraction == null
                  ? null
                  : _ContextRingPainter(
                      fraction: contextFraction!.clamp(0.0, 1.0),
                      color: P.accent,
                    ),
              child: replacing ?? _fieldAndToolbar(context),
            ),
          ),
        ),
      ],
    );
  }

  Widget _fieldAndToolbar(BuildContext context) {
    final stopLive = !sending && live;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: controller,
          focusNode: focusNode,
          enabled: enabled,
          minLines: 1,
          maxLines: 5,
          textInputAction:
              returnSends ? TextInputAction.send : TextInputAction.newline,
          onSubmitted: returnSends ? (_) => onSend() : null,
          style: PT.body.copyWith(fontSize: 16),
          decoration: _pillDecoration(context),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
          child: Row(
            children: [
              _iconButton(
                icon: Icons.add_rounded,
                tooltip: 'Add to chat',
                onTap: onAttach,
              ),
              if (modelModeLabel != null) ...[
                const SizedBox(width: 2),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _modelModeButton(context),
                  ),
                ),
              ] else
                const Spacer(),
              _iconButton(
                icon: Icons.mic_rounded,
                tooltip: 'Record voice note',
                onTap: onMic,
                color: P.accent,
              ),
              const SizedBox(width: 2),
              _sendButton(stopLive),
            ],
          ),
        ),
      ],
    );
  }

  /// Borderless field decoration: the pill supplies the fill, so the
  /// field itself paints nothing. Hint keeps the single-line ellipsis
  /// contract.
  InputDecoration _pillDecoration(BuildContext context) {
    final themeHint = Theme.of(context).inputDecorationTheme.hintStyle;
    return InputDecoration(
      hintText: planMode ? 'Ask about the plan…' : 'Message $agentName…',
      hintMaxLines: 1,
      hintStyle: (themeHint ?? const TextStyle())
          .copyWith(overflow: TextOverflow.ellipsis),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      filled: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    );
  }

  /// Provider/model chip with room to read both. Tap opens model and
  /// mode config; long-press swaps Plan/Build in place.
  Widget _modelModeButton(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Model $modelModeLabel. Tap for model and mode, '
          'long-press to swap Plan and Build',
      child: GestureDetector(
        onTap: onModelTap,
        onLongPress: onModelLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  modelModeLabel!,
                  style: PT.label
                      .copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.expand_more_rounded, size: 16, color: P.inkMuted),
            ],
          ),
        ),
      ),
    );
  }

  Widget _iconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color? color,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: _buttonSize,
          height: _buttonSize,
          child: Icon(icon,
              size: 22,
              color: color ?? P.inkSecondary,
              weight: 1.6,
              semanticLabel: tooltip),
        ),
      ),
    );
  }

  /// Send morphs into stop while a turn is in flight: tap stops at
  /// once, long-press opens the in-flight sheet (stop / steer / queue).
  /// Empty and idle, it dims instead of disappearing.
  Widget _sendButton(bool stopLive) {
    return GestureDetector(
      onTap: stopLive ? onStop : (composerEmpty ? null : onSend),
      onLongPress: stopLive ? onStopLongPress : null,
      child: AnimatedOpacity(
        duration: Duration(milliseconds: reduceMotion ? 0 : 150),
        opacity: sending ? 0.5 : 1,
        child: Container(
          width: _buttonSize,
          height: _buttonSize,
          decoration: stopLive
              ? const BoxDecoration(
                  color: Colors.black,
                  shape: BoxShape.circle,
                )
              : composerEmpty
                  ? BoxDecoration(
                      color: P.isDark
                          ? const Color(0xFF2A1B4D)
                          : const Color(0xFFF1EBFC),
                      shape: BoxShape.circle,
                    )
                  : const BoxDecoration(
                      gradient: P.gradient,
                      shape: BoxShape.circle,
                    ),
          alignment: Alignment.center,
          child: sending
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: sendingGlyph ?? const _SendGlyph(),
                )
              : stopLive
                  ? Icon(Icons.stop_rounded,
                      color: Colors.white, size: 20, semanticLabel: 'Stop')
                  : Icon(Icons.arrow_upward_rounded,
                      color: composerEmpty ? P.accent : Colors.white,
                      size: 22,
                      semanticLabel: 'Send'),
        ),
      ),
    );
  }
}

/// Tiny spinner glyph used while the send request is in flight.
class _SendGlyph extends StatelessWidget {
  const _SendGlyph();

  @override
  Widget build(BuildContext context) {
    return const CircularProgressIndicator(
      strokeWidth: 2,
      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
    );
  }
}

/// Purple progress ring tracing the composer pill's rounded border,
/// starting at top centre and filling clockwise with the context
/// fraction. Painted in the foreground so it sits on the border.
class _ContextRingPainter extends CustomPainter {
  final double fraction;
  final Color color;

  const _ContextRingPainter({required this.fraction, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 1.0;
    final rect = Rect.fromLTWH(
        inset, inset, size.width - inset * 2, size.height - inset * 2);
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(25)));
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final metric = metrics.first;
    // RRect paths start at the top-left corner area; rotate the start
    // to top centre by extracting from that offset and wrapping.
    final start = size.width / 2;
    final total = metric.length;
    // Track first, then the filled arc with a visible minimum.
    final track = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4;
    canvas.drawPath(path, track);
    final want = total * fraction.clamp(0.015, 1.0);
    final paint = Paint()
      ..color = color.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    var remaining = want;
    var from = math.min(start, total);
    while (remaining > 0) {
      final take = math.min(remaining, total - from);
      if (take > 0) {
        canvas.drawPath(metric.extractPath(from, from + take), paint);
      }
      remaining -= take;
      from = 0;
      if (take <= 0) break;
    }
  }

  @override
  bool shouldRepaint(_ContextRingPainter old) =>
      old.fraction != fraction || old.color != color;
}

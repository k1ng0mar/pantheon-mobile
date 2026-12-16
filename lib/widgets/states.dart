import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../services/app_preferences.dart';
import '../services/error_messages.dart';
import '../theme.dart';

/// Empty state, from the design's empty screen: a 64dp purple-wash
/// tile, a Clash title, one plain sentence, and one action. A
/// secondary action sits beside it as a tonal button (offline:
/// Retry connection, Server settings). [isError] tints the tile red
/// for unreachable and failed states.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final String? ctaLabel;
  final VoidCallback? onCta;
  final String? secondaryCtaLabel;
  final VoidCallback? onSecondaryCta;
  final bool isError;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.ctaLabel,
    this.onCta,
    this.secondaryCtaLabel,
    this.onSecondaryCta,
    this.isError = false,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding:
            const EdgeInsets.fromLTRB(P.pagePadding, 32, P.pagePadding, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: isError ? P.err.withValues(alpha: 0.1) : P.accentSoft,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(icon,
                  size: 30, color: isError ? P.err : P.accent, weight: 1.6),
            ),
            const SizedBox(height: 22),
            Text(title,
                style: PT.screenTitle.copyWith(fontSize: 22),
                textAlign: TextAlign.center),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Text(body,
                  style: PT.sub.copyWith(height: 1.55),
                  textAlign: TextAlign.center),
            ),
            if (ctaLabel != null) ...[
              const SizedBox(height: 24),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _button(ctaLabel!, onCta, primary: true),
                  if (secondaryCtaLabel != null) ...[
                    const SizedBox(width: 10),
                    _button(secondaryCtaLabel!, onSecondaryCta, primary: false),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _button(String label, VoidCallback? onTap, {required bool primary}) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(P.buttonRadius),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          decoration: BoxDecoration(
            color: primary ? P.accentFill : P.tonal,
            borderRadius: BorderRadius.circular(P.buttonRadius),
          ),
          child: Text(label,
              style: PT.label.copyWith(
                  color: primary ? Colors.white : P.ink, fontSize: 15)),
        ),
      ),
    );
  }
}

/// Centered loading indicator with a named stage. When the total is
/// known, pass [done]/[total] and it shows real progress with its
/// denominator ("3 of 12") instead of an indeterminate spinner; when
/// it is not known, the stage name alone carries the state.
class LoadingState extends StatelessWidget {
  final String label;

  /// Named stage, e.g. "Reading sessions". Defaults to [label].
  final String? stage;
  final int? done;
  final int? total;

  const LoadingState(
      {super.key,
      this.label = 'Loading...',
      this.stage,
      this.done,
      this.total});

  bool get _hasProgress => done != null && total != null && total! > 0;

  @override
  Widget build(BuildContext context) {
    // Named loading card, no bare spinner: what is opening, and a
    // 5dp progress track under it.
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(P.pagePadding),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 26),
          decoration: BoxDecoration(
            color: P.surface,
            borderRadius: BorderRadius.circular(P.cardRadius),
            border: Border.all(color: P.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(stage ?? label,
                  style: PT.rowTitle, textAlign: TextAlign.center),
              if (_hasProgress) ...[
                const SizedBox(height: 6),
                Text('$done of $total',
                    style: PT.small.copyWith(color: P.inkMuted)),
              ],
              const SizedBox(height: 18),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: _hasProgress ? (done! / total!).clamp(0.0, 1.0) : null,
                  minHeight: 5,
                  color: P.accentFill,
                  backgroundColor: P.tonal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The failure shapes the chat can act on differently. Classification
/// is from the real error text the backend returned; anything that
/// does not match a known shape stays [generic] and shows its text.
enum TurnErrorKind { providerKey, modelUnavailable, rateLimited, generic }

TurnErrorKind classifyTurnError(String text) {
  final t = text.toLowerCase();
  if (t.contains('rate limit') ||
      t.contains('rate_limit') ||
      t.contains('too many requests') ||
      t.contains('429')) {
    return TurnErrorKind.rateLimited;
  }
  if (t.contains('api key') ||
      t.contains('api_key') ||
      t.contains('unauthorized') ||
      t.contains('invalid x-api-key') ||
      t.contains('authentication') ||
      t.contains('401') ||
      t.contains('403')) {
    return TurnErrorKind.providerKey;
  }
  if (t.contains('model') &&
      (t.contains('not found') ||
          t.contains('unavailable') ||
          t.contains('does not exist') ||
          t.contains('not available') ||
          t.contains('404'))) {
    return TurnErrorKind.modelUnavailable;
  }
  return TurnErrorKind.generic;
}

/// Error card for a failed turn: names the failure shape, shows the
/// backend's own words, and offers the actions that can actually fix
/// it (retry always; keys for a provider-key failure; model picker
/// for an unavailable model). Actions the caller cannot provide are
/// simply absent, never dead buttons.
class TurnErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  final VoidCallback? onContinue;
  final VoidCallback? onFixKeys;
  final VoidCallback? onPickModel;
  final bool retrying;

  const TurnErrorCard({
    super.key,
    required this.message,
    this.onRetry,
    this.onContinue,
    this.onFixKeys,
    this.onPickModel,
    this.retrying = false,
  });

  @override
  Widget build(BuildContext context) {
    final kind = classifyTurnError(message);
    final described = describeError(message);
    final title =
        message.trim().isEmpty ? 'The last turn failed' : described.title;
    final hint = message.trim().isEmpty
        ? 'Retry it, or continue from the partial reply.'
        : '${described.cause} ${described.action}';
    Widget action(String label, VoidCallback? onTap, {bool primary = false}) =>
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 42),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: primary && onTap != null ? P.accentFill : P.surface,
              border: Border.all(
                  color:
                      primary && onTap != null ? P.accentFill : P.borderStrong),
            ),
            child: Text(label,
                style: PT.label.copyWith(
                    color: onTap == null
                        ? P.inkFaint
                        : primary
                            ? Colors.white
                            : P.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700)),
          ),
        );
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.all(P.cardPadding),
      decoration: BoxDecoration(
        // The design's error card: pale red ground, hairline red edge.
        color:
            P.isDark ? P.err.withValues(alpha: 0.12) : const Color(0xFFFDF3F2),
        borderRadius: BorderRadius.circular(P.cardRadius),
        border: Border.all(
            color: P.isDark
                ? P.err.withValues(alpha: 0.45)
                : const Color(0xFFF0D5D3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline_rounded, size: 18, color: P.err),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: PT.rowTitle.copyWith(color: P.err)),
                    const SizedBox(height: 6),
                    Text(hint,
                        style: PT.small.copyWith(
                            height: 1.6,
                            color: P.isDark
                                ? P.inkSecondary
                                : const Color(0xFF5C3A38))),
                    if (message.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      _ErrorDetails(raw: message.trim()),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (kind == TurnErrorKind.providerKey && onFixKeys != null)
                action('Open Keys', onFixKeys),
              if (kind == TurnErrorKind.modelUnavailable && onPickModel != null)
                action('Pick model', onPickModel),
              if (onRetry != null)
                action(retrying ? 'Retrying...' : 'Retry turn',
                    retrying ? null : onRetry,
                    primary: true),
              if (onContinue != null) action('Continue', onContinue),
            ],
          ),
        ],
      ),
    );
  }
}

/// Centered error message with an optional retry action.
class ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  const ErrorState({super.key, required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.cloud_off_outlined,
      isError: true,
      title: 'Something went wrong',
      body: message,
      ctaLabel: onRetry != null ? 'Retry' : null,
      onCta: onRetry,
    );
  }
}

/// Shimmer skeleton block.
class Shimmer extends StatefulWidget {
  final double width;
  final double height;
  final double radius;

  const Shimmer(
      {super.key, required this.width, required this.height, this.radius = 8});

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1400))
      ..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => ShaderMask(
        shaderCallback: (bounds) => LinearGradient(
          colors: [P.tonal, P.borderStrong, P.tonal],
          stops: [0.0, _c.value, 1.0],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ).createShader(bounds),
        child: Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: P.tonal,
            borderRadius: BorderRadius.circular(widget.radius),
          ),
        ),
      ),
    );
  }
}

/// Structured skeleton card: avatar/title/subtitle lines inside a
/// card outline, so loading reads as content shape, not blank slabs.
class SkeletonCard extends StatelessWidget {
  final bool avatar;
  final int lines;
  const SkeletonCard({super.key, this.avatar = true, this.lines = 2});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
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
              if (avatar) ...[
                const Shimmer(width: 44, height: 44, radius: 14),
                const SizedBox(width: 12),
              ],
              const Expanded(child: Shimmer(width: 160, height: 16, radius: 6)),
              const SizedBox(width: 12),
              const Shimmer(width: 48, height: 14, radius: 6),
            ],
          ),
          for (var i = 0; i < lines; i++) ...[
            const SizedBox(height: 12),
            Shimmer(
                width: i == lines - 1 ? 180 : double.infinity,
                height: 13,
                radius: 6),
          ],
        ],
      ),
    );
  }
}

/// Staggered list entrance: fade + rise, delayed per index.
class StaggerItem extends StatefulWidget {
  final int index;
  final Widget child;

  const StaggerItem({super.key, required this.index, required this.child});

  @override
  State<StaggerItem> createState() => _StaggerItemState();
}

class _StaggerItemState extends State<StaggerItem> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    final delay = Duration(milliseconds: (widget.index * 55).clamp(0, 440));
    Future.delayed(delay, () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AppPreferences.instance.reduceMotion,
      builder: (_, reduceMotion, __) {
        // Reduce motion: no entrance animation, render the child directly.
        if (reduceMotion) return widget.child;
        return AnimatedOpacity(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOut,
          opacity: _visible ? 1 : 0,
          child: AnimatedSlide(
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
            offset: _visible ? Offset.zero : const Offset(0, 0.12),
            child: widget.child,
          ),
        );
      },
    );
  }
}

/// Animated count for KPI numbers. Increases count up; a decrease
/// springs down with a slight overshoot and settles (storyboard
/// decrement), instead of rewinding flatly. Reduce-motion is still.
class CountUp extends StatefulWidget {
  final num value;
  final String Function(num) format;
  final TextStyle style;

  const CountUp(
      {super.key,
      required this.value,
      required this.format,
      required this.style});

  @override
  State<CountUp> createState() => _CountUpState();
}

class _CountUpState extends State<CountUp> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late double _from;
  late double _to;

  @override
  void initState() {
    super.initState();
    _from = 0;
    _to = widget.value.toDouble();
    _c = AnimationController(vsync: this, value: 0);
    _animate();
  }

  void _animate() {
    if (AppPreferences.instance.reduceMotion.value) {
      _c.value = 1;
      return;
    }
    if (_to < _from) {
      // Decrement: underdamped spring, overshoots below the target
      // then settles on it.
      _c.animateWith(SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 90, damping: 11),
        0,
        1,
        0,
      ));
    } else {
      _c.animateTo(1,
          duration: const Duration(milliseconds: 900),
          curve: Curves.easeOutCubic);
    }
  }

  @override
  void didUpdateWidget(CountUp old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value) return;
    _from = _from + (_to - _from) * _c.value;
    _to = widget.value.toDouble();
    _c.value = 0;
    _animate();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Text(widget.format(_from + (_to - _from) * _c.value),
          style: widget.style),
    );
  }
}

/// Bottom sheet: 28dp top radius, drag handle, 90% max height.
Future<T?> showPSheet<T>(BuildContext context, Widget child) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: P.surface,
    barrierColor: P.scrim,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(P.r28)),
    ),
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(ctx).height * 0.9,
      ),
      child: child,
    ),
  );
}

/// Drag handle pill for custom sheets.
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 40,
        height: 5,
        margin: const EdgeInsets.only(top: 12, bottom: 8),
        decoration: BoxDecoration(
          color: P.borderStrong,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}

/// Three-dot typing indicator (an alternative to the spinner).
class DotsLoading extends StatefulWidget {
  final Color? color;
  final double size;

  const DotsLoading({super.key, this.color, this.size = 6});

  @override
  State<DotsLoading> createState() => _DotsLoadingState();
}

class _DotsLoadingState extends State<DotsLoading>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200))
      ..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? P.accent;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Builder(builder: (_) {
              final phase = (_c.value + i / 3) % 1.0;
              final opacity =
                  0.25 + 0.75 * (0.5 + 0.5 * math.sin(phase * 2 * math.pi));
              return Opacity(
                opacity: opacity,
                child: Container(
                  width: widget.size,
                  height: widget.size,
                  decoration:
                      BoxDecoration(shape: BoxShape.circle, color: color),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

/// Pulsing dot loading indicator (an alternative to the spinner).
class PulseLoading extends StatefulWidget {
  final Color? color;
  final double size;

  const PulseLoading({super.key, this.color, this.size = 12});

  @override
  State<PulseLoading> createState() => _PulseLoadingState();
}

class _PulseLoadingState extends State<PulseLoading>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1100))
      ..repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? P.accent;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Opacity(
        opacity: 0.35 + 0.65 * _c.value,
        child: Transform.scale(
          scale: 0.7 + 0.3 * _c.value,
          child: Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
        ),
      ),
    );
  }
}

class _ErrorDetails extends StatefulWidget {
  final String raw;
  const _ErrorDetails({required this.raw});
  @override
  State<_ErrorDetails> createState() => _ErrorDetailsState();
}

class _ErrorDetailsState extends State<_ErrorDetails> {
  bool _open = false;
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: () => setState(() => _open = !_open),
          child: Text(_open ? 'Hide details' : 'Details',
              style: PT.label.copyWith(color: P.accent, fontSize: 12.5)),
        ),
        if (_open) ...[
          const SizedBox(height: 4),
          SelectableText(widget.raw,
              style: PT.monoSm.copyWith(color: P.inkMuted)),
        ],
      ],
    );
  }
}

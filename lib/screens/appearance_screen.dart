import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../services/app_preferences.dart';
import '../services/native_bridge.dart';
import '../theme.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/forms.dart';
import '../widgets/temple_mark.dart';
import 'app_lock_screen.dart';

/// Appearance: theme, custom colors, typography, chat, loading indicator,
/// density, motion, and haptics.
///
/// Every control takes effect immediately app-wide (theme mode drives
/// `MaterialApp.themeMode` + the brightness-aware `P` palette, text size a
/// root `MediaQuery.textScaler`, density `visualDensity`, and the rest are
/// read at build time by the widgets they affect).

// Local design tokens for this screen: white card per section on the
// lavender wash, small-caps labels, one segmented style everywhere.
Color get _track =>
    P.isDark ? const Color(0xFF2A1B4D) : const Color(0xFFF4F1FA);
Color get _cardBorder => P.isDark ? P.border : const Color(0xFFECE5F8);
Color get _hairline => P.isDark ? P.divider : const Color(0xFFF6F2FD);
Color get _labelColor => P.isDark ? P.inkFaint : const Color(0xFFA39BB5);
Color get _subColor => P.isDark ? P.inkMuted : const Color(0xFF8B8499);
Color get _inactiveSeg => P.isDark ? P.inkSecondary : const Color(0xFF5F5875);

Widget _label(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(2, 24, 2, 10),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontFamily: PT.bodyFamily,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.5,
          color: _labelColor,
        ),
      ),
    );

Widget _card({required Widget child, EdgeInsetsGeometry? padding}) => Container(
      padding: padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: _cardBorder),
        boxShadow: P.isDark
            ? null
            : [
                BoxShadow(
                  color: const Color(0xFF4B00CD).withValues(alpha: 0.05),
                  blurRadius: 30,
                  offset: const Offset(0, 12),
                ),
              ],
      ),
      child: child,
    );

/// The one segmented control: lavender track, active segment solid
/// purple with white semibold text, inactive grey.
class _Seg<T> extends StatelessWidget {
  final List<(T, String, IconData?)> options;
  final T value;
  final ValueChanged<T> onChanged;

  const _Seg({
    required this.options,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _track,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          for (final (v, label, icon) in options)
            Expanded(
              child: InkWell(
                onTap: () => onChanged(v),
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: value == v ? P.accentFill : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null) ...[
                        Icon(icon,
                            size: 17,
                            color: value == v ? Colors.white : _inactiveSeg),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: PT.bodyFamily,
                            fontSize: 14,
                            fontWeight:
                                value == v ? FontWeight.w600 : FontWeight.w500,
                            color: value == v ? Colors.white : _inactiveSeg,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Toggle row inside a grouped card: name and sub left, purple switch
/// right, hairline under unless it is the last row.
Widget _toggleRow({
  required String title,
  required String subtitle,
  required bool value,
  required ValueChanged<bool> onChanged,
  bool last = false,
}) {
  return InkWell(
    onTap: () => onChanged(!value),
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: last
          ? null
          : BoxDecoration(
              border: Border(bottom: BorderSide(color: _hairline)),
            ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: PT.rowTitle
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: PT.meta.copyWith(fontSize: 12.5, color: _subColor)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Switch(
            value: value,
            activeTrackColor: P.accentFill,
            onChanged: onChanged,
          ),
        ],
      ),
    ),
  );
}

class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final prefs = AppPreferences.instance;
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
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
          children: [
            Text('Appearance', style: PT.sectionTitle.copyWith(fontSize: 26)),
            const SizedBox(height: 5),
            Text('Preview updates as you change it.',
                style: PT.small.copyWith(color: _subColor, fontSize: 13.5)),
            _label('Theme'),
            ValueListenableBuilder<ThemeMode>(
              valueListenable: prefs.themeMode,
              builder: (_, mode, __) => _Seg<ThemeMode>(
                options: const [
                  (ThemeMode.system, 'System', null),
                  (ThemeMode.light, 'Light', null),
                  (ThemeMode.dark, 'Dark', null),
                ],
                value: mode,
                onChanged: prefs.setThemeMode,
              ),
            ),
            const SizedBox(height: 14),
            const _AppearancePreview(),
            _label('Text size'),
            _card(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: ValueListenableBuilder<double>(
                valueListenable: prefs.textScale,
                builder: (_, scale, __) => Row(
                  children: [
                    Text('A',
                        style:
                            PT.small.copyWith(color: _subColor, fontSize: 13)),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          tickMarkShape: SliderTickMarkShape.noTickMark,
                          trackHeight: 5,
                        ),
                        child: Slider(
                          value: scale,
                          min: 0.8,
                          max: 1.4,
                          divisions: 12,
                          activeColor: P.accentFill,
                          inactiveColor: P.isDark
                              ? const Color(0xFF3A2A66)
                              : const Color(0xFFE7DEF9),
                          label: '${(scale * 100).round()}%',
                          onChanged: (v) => prefs
                              .setTextScale(double.parse(v.toStringAsFixed(2))),
                        ),
                      ),
                    ),
                    Text('A',
                        style: PT.rowTitle.copyWith(
                            fontSize: 20, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
            _label('Text style'),
            ValueListenableBuilder<String>(
              valueListenable: prefs.bodyFont,
              builder: (_, font, __) => _Seg<String>(
                options: const [
                  ('Satoshi', 'Satoshi', null),
                  ('Inter', 'Inter', null),
                  ('SpaceGrotesk', 'Grotesk', null),
                  ('JetBrainsMono', 'Mono', null),
                ],
                value: font,
                onChanged: prefs.setBodyFont,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Purple stays purple in every theme. Dark lifts it '
              'slightly so it keeps its contrast.',
              style: PT.small.copyWith(color: _subColor, height: 1.5),
            ),
            _label('Custom colors'),
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
              child: Text(
                'Accent stays Pantheon purple #7223FF. Background, '
                'surface and tonal are yours.',
                style: PT.small.copyWith(color: _subColor, height: 1.55),
              ),
            ),
            _card(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Column(
                children: [
                  _HexColorField(
                      label: 'Background',
                      notifier: prefs.customBg,
                      onSet: prefs.setCustomBg),
                  _HexColorField(
                      label: 'Surface',
                      notifier: prefs.customSurface,
                      onSet: prefs.setCustomSurface),
                  _HexColorField(
                      label: 'Tonal',
                      notifier: prefs.customTonal,
                      onSet: prefs.setCustomTonal,
                      last: true),
                ],
              ),
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: () => prefs.resetCustomColors(),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _track,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text('Reset custom colors',
                    style: PT.label.copyWith(
                        color: _inactiveSeg,
                        fontSize: 15,
                        fontWeight: FontWeight.w600)),
              ),
            ),
            _label('Chat style'),
            ValueListenableBuilder<String>(
              valueListenable: prefs.bubbleStyle,
              builder: (_, style, __) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Seg<String>(
                    options: const [
                      ('default', 'Default', Icons.chat_outlined),
                      ('bubbles', 'Bubbles', Icons.chat_bubble_outline_rounded),
                    ],
                    value: style,
                    onChanged: prefs.setBubbleStyle,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(2, 9, 2, 0),
                    child: Text(
                      style == 'bubbles'
                          ? 'iOS-style bubbles on both sides.'
                          : 'Assistant replies run edge to edge; your messages stay in bubbles.',
                      style: PT.meta.copyWith(fontSize: 12.5, color: _subColor),
                    ),
                  ),
                ],
              ),
            ),
            _label('Spacing'),
            ValueListenableBuilder<String>(
              valueListenable: prefs.chatDensity,
              builder: (_, density, __) => _Seg<String>(
                options: const [
                  ('comfortable', 'Comfortable', null),
                  ('compact', 'Compact', null),
                ],
                value: density,
                onChanged: prefs.setChatDensity,
              ),
            ),
            _label('Bubble tint'),
            ValueListenableBuilder<String>(
              valueListenable: prefs.chatBg,
              builder: (_, bg, __) => _Seg<String>(
                options: const [
                  ('default', 'Default', null),
                  ('tinted', 'Tinted', null),
                  ('dim', 'Dim', null),
                ],
                value: bg,
                onChanged: prefs.setChatBg,
              ),
            ),
            _label('Chat'),
            _card(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Column(
                children: [
                  ValueListenableBuilder<bool>(
                    valueListenable: prefs.showTimestamps,
                    builder: (_, show, __) => _toggleRow(
                      title: 'Timestamps',
                      subtitle: 'Show a time under each message',
                      value: show,
                      onChanged: prefs.setShowTimestamps,
                    ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: prefs.dateDividers,
                    builder: (_, dividers, __) => _toggleRow(
                      title: 'Date dividers',
                      subtitle: 'Day separator rows in chat',
                      value: dividers,
                      onChanged: prefs.setDateDividers,
                      last: true,
                    ),
                  ),
                ],
              ),
            ),
            _label('Timestamps'),
            ValueListenableBuilder<String>(
              valueListenable: prefs.timestampFormat,
              builder: (_, format, __) => _Seg<String>(
                options: const [
                  ('relative', 'Relative', null),
                  ('absolute', 'Absolute', null),
                ],
                value: format,
                onChanged: prefs.setTimestampFormat,
              ),
            ),
            _label('Enter key'),
            ValueListenableBuilder<bool>(
              valueListenable: prefs.returnSends,
              builder: (_, send, __) => _Seg<bool>(
                options: const [
                  (true, 'Send', Icons.send_rounded),
                  (false, 'Newline', Icons.keyboard_return_rounded),
                ],
                value: send,
                onChanged: prefs.setReturnSends,
              ),
            ),
            _label('Agent'),
            _card(child: const _AgentProfileRow()),
            _label('Code blocks'),
            ValueListenableBuilder<String>(
              valueListenable: prefs.codeTheme,
              builder: (_, theme, __) => _Seg<String>(
                options: const [
                  ('github', 'GitHub', null),
                  ('dracula', 'Dracula', null),
                  ('atom-one-dark', 'Atom One', null),
                ],
                value: theme,
                onChanged: prefs.setCodeTheme,
              ),
            ),
            _label('Loading'),
            ValueListenableBuilder<String>(
              valueListenable: prefs.loadingStyle,
              builder: (_, style, __) => _Seg<String>(
                options: const [
                  ('spinner', 'Spinner', Icons.refresh_rounded),
                  ('dots', 'Dots', Icons.more_horiz_rounded),
                  ('pulse', 'Pulse', Icons.circle_outlined),
                ],
                value: style,
                onChanged: prefs.setLoadingStyle,
              ),
            ),
            _label('Density'),
            ValueListenableBuilder<bool>(
              valueListenable: prefs.compactDensity,
              builder: (_, compact, __) => _card(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Column(
                  children: [
                    _radioRow(
                      title: 'Comfortable',
                      subtitle: 'Roomier rows and spacing',
                      selected: !compact,
                      onTap: () => prefs.setCompactDensity(false),
                    ),
                    _radioRow(
                      title: 'Compact',
                      subtitle: 'Denser rows, more on screen',
                      selected: compact,
                      onTap: () => prefs.setCompactDensity(true),
                      last: true,
                    ),
                  ],
                ),
              ),
            ),
            _label('Motion and feedback'),
            _card(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Column(
                children: [
                  ValueListenableBuilder<bool>(
                    valueListenable: prefs.reduceMotion,
                    builder: (_, reduce, __) => _toggleRow(
                      title: 'Reduce motion',
                      subtitle: 'Disable entrance animations and transitions',
                      value: reduce,
                      onChanged: prefs.setReduceMotion,
                    ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: prefs.hapticsEnabled,
                    builder: (_, haptics, __) => _toggleRow(
                      title: 'Haptic feedback',
                      subtitle: 'Vibrate on send, turn complete, and errors',
                      value: haptics,
                      onChanged: prefs.setHapticsEnabled,
                      last: true,
                    ),
                  ),
                ],
              ),
            ),
            _label('App icon'),
            const _AppIconPicker(),
            _label('App lock'),
            const AppLockSettings(),
          ],
        ),
      ),
    );
  }
}

/// Density radio row: name and sub left, purple ring and dot when
/// selected, hairline under unless last.
Widget _radioRow({
  required String title,
  required String subtitle,
  required bool selected,
  required VoidCallback onTap,
  bool last = false,
}) {
  return InkWell(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: last
          ? null
          : BoxDecoration(
              border: Border(bottom: BorderSide(color: _hairline)),
            ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: PT.rowTitle
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: PT.meta.copyWith(fontSize: 12.5, color: _subColor)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? P.accentFill
                    : (P.isDark ? P.borderStrong : const Color(0xFFDDD4F2)),
                width: 2,
              ),
            ),
            child: selected
                ? Container(
                    width: 12,
                    height: 12,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: P.accentFill,
                    ),
                  )
                : null,
          ),
        ],
      ),
    ),
  );
}

/// Agent profile image row: circular preview, gallery pick, remove/reset.
/// The picked path persists in [AppPreferences.agentAvatarPath]; the chat
/// avatar reads it live.
class _AgentProfileRow extends StatefulWidget {
  const _AgentProfileRow();

  @override
  State<_AgentProfileRow> createState() => _AgentProfileRowState();
}

class _AgentProfileRowState extends State<_AgentProfileRow> {
  bool _picking = false;

  Future<void> _pick() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file != null) {
        // ImagePicker hands back a temp/cache path the OS can purge, so
        // copy the image into our own documents directory and persist
        // THAT path instead.
        final dir = await getApplicationDocumentsDirectory();
        final ext =
            file.name.contains('.') ? '.${file.name.split('.').last}' : '';
        final target = File('${dir.path}/avatar$ext');
        await File(file.path).copy(target.path);
        await AppPreferences.instance.setAgentAvatarPath(target.path);
      }
    } catch (e) {
      if (mounted) toastError(context, e);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: AppPreferences.instance.agentAvatarPath,
      builder: (_, path, __) => Row(
        children: [
          const AgentAvatar(size: 52),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Profile image',
                    style: PT.rowTitle
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                  path == null ? 'Default avatar' : 'Custom image set',
                  style: PT.meta.copyWith(fontSize: 12.5, color: _subColor),
                ),
              ],
            ),
          ),
          if (path != null)
            TextButton(
              onPressed: () => AppPreferences.instance.setAgentAvatarPath(null),
              child: Text('Remove', style: PT.label.copyWith(color: P.warn)),
            ),
          InkWell(
            onTap: _picking ? null : _pick,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: P.isDark
                    ? const Color(0xFF2A1B4D)
                    : const Color(0xFFF1EBFC),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(_picking ? 'Picking...' : 'Choose',
                  style: PT.label.copyWith(
                      color: P.accent,
                      fontSize: 14,
                      fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }
}

/// A hex color input row: filled swatch, label, #RRGGBB field, clear.
/// Empty input (or the X) clears back to the palette default.
class _HexColorField extends StatefulWidget {
  final String label;
  final ValueNotifier<Color?> notifier;
  final Future<void> Function(Color?) onSet;
  final bool last;

  const _HexColorField(
      {required this.label,
      required this.notifier,
      required this.onSet,
      this.last = false});

  @override
  State<_HexColorField> createState() => _HexColorFieldState();
}

class _HexColorFieldState extends State<_HexColorField> {
  late final TextEditingController _ctrl;
  String? _error;

  static String _hexOf(Color? c) {
    if (c == null) return '';
    final v = c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase();
    return '#${(c.a * 255).round() == 0xFF ? v.substring(2) : v}';
  }

  static Color? _parse(String s) {
    var h = s.trim().replaceAll('#', '');
    if (h.length == 6) h = 'FF$h';
    if (h.length != 8) return null;
    final v = int.tryParse(h, radix: 16);
    return v == null ? null : Color(v);
  }

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: _hexOf(widget.notifier.value));
    widget.notifier.addListener(_sync);
  }

  void _sync() {
    final hex = _hexOf(widget.notifier.value);
    if (_ctrl.text != hex) _ctrl.text = hex;
  }

  @override
  void dispose() {
    widget.notifier.removeListener(_sync);
    _ctrl.dispose();
    super.dispose();
  }

  void _apply() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) {
      setState(() => _error = null);
      widget.onSet(null);
      return;
    }
    final c = _parse(text);
    if (c == null) {
      setState(() => _error = '#RRGGBB');
      return;
    }
    setState(() => _error = null);
    widget.onSet(c);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Color?>(
      valueListenable: widget.notifier,
      builder: (_, color, __) => Container(
        padding: const EdgeInsets.symmetric(vertical: 13),
        decoration: widget.last
            ? null
            : BoxDecoration(
                border: Border(bottom: BorderSide(color: _hairline)),
              ),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color ?? _track,
                border: Border.all(color: _cardBorder),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
                child: Text(widget.label,
                    style: PT.rowTitle
                        .copyWith(fontSize: 15, fontWeight: FontWeight.w600))),
            SizedBox(
              width: 104,
              child: TextField(
                controller: _ctrl,
                style: PT.mono.copyWith(fontSize: 13.5, color: _inactiveSeg),
                decoration: InputDecoration(
                  hintText: '#8B5CFF',
                  hintStyle:
                      PT.mono.copyWith(fontSize: 13.5, color: _labelColor),
                  errorText: _error,
                  filled: true,
                  fillColor: _track,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: P.accentFill),
                  ),
                ),
                onSubmitted: (_) => _apply(),
              ),
            ),
            if (color != null)
              IconButton(
                icon: const Icon(Icons.clear_rounded, size: 18),
                color: P.inkFaint,
                onPressed: () {
                  _ctrl.clear();
                  setState(() => _error = null);
                  widget.onSet(null);
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// Live preview: a miniature chat + button in the current theme,
/// colors, font and bubble style, so changes are visible before
/// leaving the screen. Rebuilds off the appearance notifier.
class _AppearancePreview extends StatelessWidget {
  const _AppearancePreview();

  @override
  Widget build(BuildContext context) {
    final prefs = AppPreferences.instance;
    return ListenableBuilder(
      listenable: prefs.appearance,
      builder: (_, __) => _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: P.accentFill,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const TempleMark(size: 28, color: Colors.white),
                ),
                const SizedBox(width: 13),
                Text('Pantheon',
                    style: PT.rowTitle
                        .copyWith(fontSize: 15.5, fontWeight: FontWeight.w600)),
                const SizedBox(width: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: P.isDark
                        ? P.ok.withValues(alpha: 0.18)
                        : const Color(0xFFE7F6EC),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text('CONNECTED',
                      style: TextStyle(
                        fontFamily: PT.bodyFamily,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: P.isDark
                            ? const Color(0xFF4ADE80)
                            : const Color(0xFF15803D),
                      )),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 240),
                padding:
                    const EdgeInsets.symmetric(horizontal: 17, vertical: 11),
                decoration: const BoxDecoration(
                  color: P.accentFill,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(20),
                    topRight: Radius.circular(20),
                    bottomLeft: Radius.circular(20),
                    bottomRight: Radius.circular(6),
                  ),
                ),
                child: Text('Run the gate check',
                    style:
                        PT.body.copyWith(color: Colors.white, fontSize: 14.5)),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Done. Three fixes in tree, desktop compile still needs CI.',
              style: PT.body.copyWith(fontSize: 14.5, height: 1.55),
            ),
          ],
        ),
      ),
    );
  }
}

/// Alternate app icons: purple (default), black, white. The switch is
/// native (Android activity-alias / iOS alternate icon); the picker
/// reads the current icon back from the platform instead of trusting
/// a stored guess.
class _AppIconPicker extends StatefulWidget {
  const _AppIconPicker();

  @override
  State<_AppIconPicker> createState() => _AppIconPickerState();
}

class _AppIconPickerState extends State<_AppIconPicker> {
  String _current = 'default';
  bool _busy = false;

  static const _options = <(String, String, Color, Color)>[
    ('default', 'Purple', P.accentDeep, Colors.white),
    ('black', 'Black', Color(0xFF111111), Colors.white),
    ('white', 'White', Colors.white, P.accentDeep),
  ];

  @override
  void initState() {
    super.initState();
    NativeBridge.instance.appIcon().then((v) {
      if (mounted) setState(() => _current = v);
    });
  }

  Future<void> _pick(String name) async {
    if (_busy || name == _current) return;
    setState(() => _busy = true);
    final ok = await NativeBridge.instance.setAppIcon(name);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _current = name;
    });
    if (ok) {
      actionReceipt(
          context, 'App icon changed. The launcher may take a moment.');
    } else {
      toast(context, 'This device would not change the icon.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return _card(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      child: Row(
        children: [
          for (final (name, label, bg, mark) in _options)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _pick(name),
                child: Column(
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: _current == name ? P.accentFill : _cardBorder,
                          width: _current == name ? 2.5 : 1,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: TempleMark(size: 40, color: mark),
                    ),
                    const SizedBox(height: 9),
                    Text(label,
                        style: PT.meta.copyWith(
                            fontSize: 13,
                            color: _current == name ? P.accent : _subColor,
                            fontWeight: _current == name
                                ? FontWeight.w600
                                : FontWeight.w400)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

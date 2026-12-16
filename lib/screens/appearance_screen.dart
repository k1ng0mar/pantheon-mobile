import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../services/app_preferences.dart';
import '../services/native_bridge.dart';
import '../theme.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/buttons.dart';
import '../widgets/chips.dart';
import '../widgets/forms.dart';
import '../widgets/pantheon_card.dart';
import 'app_lock_screen.dart';

/// Appearance: theme, custom colors, typography, chat, loading indicator,
/// density, motion, and haptics.
///
/// Every control takes effect immediately app-wide (theme mode drives
/// `MaterialApp.themeMode` + the brightness-aware `P` palette, text size a
/// root `MediaQuery.textScaler`, density `visualDensity`, and the rest are
/// read at build time by the widgets they affect).

Widget _label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(text,
          style:
              PT.rowTitle.copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
    );

Widget _section(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(0, 30, 0, 12),
      child: Text(text, style: PT.sectionTitle.copyWith(fontSize: 23)),
    );

class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final prefs = AppPreferences.instance;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: Icon(Icons.chevron_left_rounded,
              size: 30, color: P.ink, weight: 1.6),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          Text('Appearance', style: PT.sectionTitle.copyWith(fontSize: 24)),
          const SizedBox(height: 2),
          Text('Preview updates as you change it',
              style: PT.small.copyWith(color: P.inkMuted)),
          const SizedBox(height: 26),
          _label('Theme'),
          ValueListenableBuilder<ThemeMode>(
            valueListenable: prefs.themeMode,
            builder: (_, mode, __) => SegmentedPill<ThemeMode>(
              options: const [
                (ThemeMode.system, 'System'),
                (ThemeMode.light, 'Light'),
                (ThemeMode.dark, 'Dark'),
              ],
              value: mode,
              onChanged: prefs.setThemeMode,
            ),
          ),
          const SizedBox(height: 20),
          const _AppearancePreview(),
          const SizedBox(height: 26),
          _label('Text size'),
          ValueListenableBuilder<double>(
            valueListenable: prefs.textScale,
            builder: (_, scale, __) => Row(
              children: [
                Text('A', style: PT.small.copyWith(color: P.inkMuted)),
                Expanded(
                  child: Slider(
                    value: scale,
                    min: 0.8,
                    max: 1.4,
                    divisions: 12,
                    activeColor: P.accent,
                    inactiveColor: P.tonal,
                    label: '${(scale * 100).round()}%',
                    onChanged: (v) =>
                        prefs.setTextScale(double.parse(v.toStringAsFixed(2))),
                  ),
                ),
                Text('A',
                    style: PT.rowTitle
                        .copyWith(fontSize: 20, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _label('Text style'),
          ValueListenableBuilder<String>(
            valueListenable: prefs.bodyFont,
            builder: (_, font, __) => SegmentedPill<String>(
              options: const [
                ('Satoshi', 'Satoshi'),
                ('Inter', 'Inter'),
                ('SpaceGrotesk', 'Grotesk'),
                ('JetBrainsMono', 'Mono'),
              ],
              value: font,
              onChanged: prefs.setBodyFont,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Purple stays purple in every theme. Dark lifts it '
            'slightly so it keeps its contrast.',
            style: PT.small.copyWith(color: P.inkMuted, height: 1.5),
          ),
          _section('Custom colors'),
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Row(
              children: [
                Container(
                  width: 22,
                  height: 22,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: P.accentDeep,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Accent is Pantheon purple #7223FF, locked. '
                    'Background, surface and tonal stay yours.',
                    style: PT.small,
                  ),
                ),
              ],
            ),
          ),
          PCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _HexColorField(
                    label: 'Background',
                    notifier: prefs.customBg,
                    onSet: prefs.setCustomBg),
                const Divider(height: 1, indent: 14, endIndent: 14),
                _HexColorField(
                    label: 'Surface',
                    notifier: prefs.customSurface,
                    onSet: prefs.setCustomSurface),
                const Divider(height: 1, indent: 14, endIndent: 14),
                _HexColorField(
                    label: 'Tonal',
                    notifier: prefs.customTonal,
                    onSet: prefs.setCustomTonal),
              ],
            ),
          ),
          const SizedBox(height: 10),
          TonalButton(
              label: 'Reset custom colors',
              onTap: () => prefs.resetCustomColors()),
          _section('Chat'),
          PCard(
            child: ValueListenableBuilder<String>(
              valueListenable: prefs.bubbleStyle,
              builder: (_, style, __) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                          value: 'default',
                          label: Text('Default'),
                          icon: Icon(Icons.chat_outlined, size: 18)),
                      ButtonSegment(
                          value: 'bubbles',
                          label: Text('Bubbles'),
                          icon: Icon(Icons.chat_bubble_outline_rounded,
                              size: 18)),
                    ],
                    selected: {style},
                    onSelectionChanged: (s) => prefs.setBubbleStyle(s.first),
                    showSelectedIcon: false,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    style == 'bubbles'
                        ? 'iOS-style bubbles on both sides.'
                        : 'Assistant replies run edge to edge; your messages stay in bubbles.',
                    style: PT.faint,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          PCard(
            child: ValueListenableBuilder<String>(
              valueListenable: prefs.chatDensity,
              builder: (_, density, __) => SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                      value: 'comfortable', label: Text('Comfortable')),
                  ButtonSegment(value: 'compact', label: Text('Compact')),
                ],
                selected: {density},
                onSelectionChanged: (s) => prefs.setChatDensity(s.first),
                showSelectedIcon: false,
              ),
            ),
          ),
          const SizedBox(height: 12),
          PCard(
            child: ValueListenableBuilder<String>(
              valueListenable: prefs.chatBg,
              builder: (_, bg, __) => SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'default', label: Text('Default')),
                  ButtonSegment(value: 'tinted', label: Text('Tinted')),
                  ButtonSegment(value: 'dim', label: Text('Dim')),
                ],
                selected: {bg},
                onSelectionChanged: (s) => prefs.setChatBg(s.first),
                showSelectedIcon: false,
              ),
            ),
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<bool>(
            valueListenable: prefs.showTimestamps,
            builder: (_, show, __) => PRowCard(
              rows: [
                PRow(
                  title: 'Timestamps',
                  subtitle: 'Show a time under each message',
                  dotColor: P.info,
                  onTap: () => prefs.setShowTimestamps(!show),
                  trailing: Switch(
                      value: show,
                      activeTrackColor: P.accent,
                      onChanged: prefs.setShowTimestamps),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          PCard(
            child: ValueListenableBuilder<String>(
              valueListenable: prefs.timestampFormat,
              builder: (_, format, __) => SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                      value: 'relative', label: Text('Relative (2m ago)')),
                  ButtonSegment(
                      value: 'absolute', label: Text('Absolute (10:29pm)')),
                ],
                selected: {format},
                onSelectionChanged: (s) => prefs.setTimestampFormat(s.first),
                showSelectedIcon: false,
              ),
            ),
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<bool>(
            valueListenable: prefs.dateDividers,
            builder: (_, dividers, __) => PRowCard(
              rows: [
                PRow(
                  title: 'Date dividers',
                  subtitle: 'Day separator rows in chat',
                  dotColor: P.info,
                  onTap: () => prefs.setDateDividers(!dividers),
                  trailing: Switch(
                      value: dividers,
                      activeTrackColor: P.accent,
                      onChanged: prefs.setDateDividers),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          PCard(
            child: ValueListenableBuilder<bool>(
              valueListenable: prefs.returnSends,
              builder: (_, send, __) => SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                      value: true,
                      label: Text('Send'),
                      icon: Icon(Icons.send_rounded, size: 18)),
                  ButtonSegment(
                      value: false,
                      label: Text('Newline'),
                      icon: Icon(Icons.keyboard_return_rounded, size: 18)),
                ],
                selected: {send},
                onSelectionChanged: (s) => prefs.setReturnSends(s.first),
                showSelectedIcon: false,
              ),
            ),
          ),
          _section('Agent'),
          const PCard(child: _AgentProfileRow()),
          _section('Code blocks'),
          PCard(
            child: ValueListenableBuilder<String>(
              valueListenable: prefs.codeTheme,
              builder: (_, theme, __) => SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'github', label: Text('GitHub')),
                  ButtonSegment(value: 'dracula', label: Text('Dracula')),
                  ButtonSegment(
                      value: 'atom-one-dark', label: Text('Atom One Dark')),
                ],
                selected: {theme},
                onSelectionChanged: (s) => prefs.setCodeTheme(s.first),
                showSelectedIcon: false,
              ),
            ),
          ),
          _section('Loading indicator'),
          PCard(
            child: ValueListenableBuilder<String>(
              valueListenable: prefs.loadingStyle,
              builder: (_, style, __) => SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                      value: 'spinner',
                      label: Text('Spinner'),
                      icon: Icon(Icons.refresh_rounded, size: 18)),
                  ButtonSegment(
                      value: 'dots',
                      label: Text('Dots'),
                      icon: Icon(Icons.more_horiz_rounded, size: 18)),
                  ButtonSegment(
                      value: 'pulse',
                      label: Text('Pulse'),
                      icon: Icon(Icons.circle_outlined, size: 18)),
                ],
                selected: {style},
                onSelectionChanged: (s) => prefs.setLoadingStyle(s.first),
                showSelectedIcon: false,
              ),
            ),
          ),
          _section('Density'),
          ValueListenableBuilder<bool>(
            valueListenable: prefs.compactDensity,
            builder: (_, compact, __) => RadioGroup<bool>(
              groupValue: compact,
              onChanged: (v) => prefs.setCompactDensity(v ?? false),
              child: PRowCard(
                rows: [
                  PRow(
                    title: 'Comfortable',
                    subtitle: 'Roomier rows and spacing',
                    dotColor: P.ok,
                    onTap: () => prefs.setCompactDensity(false),
                    trailing: const Radio<bool>(value: false),
                  ),
                  PRow(
                    title: 'Compact',
                    subtitle: 'Denser rows, more on screen',
                    dotColor: P.info,
                    onTap: () => prefs.setCompactDensity(true),
                    trailing: const Radio<bool>(value: true),
                  ),
                ],
              ),
            ),
          ),
          _section('Motion & feedback'),
          ValueListenableBuilder<bool>(
            valueListenable: prefs.reduceMotion,
            builder: (_, reduce, __) => PRowCard(
              rows: [
                PRow(
                  title: 'Reduce motion',
                  subtitle: 'Disable entrance animations and transitions',
                  dotColor: P.warn,
                  onTap: () => prefs.setReduceMotion(!reduce),
                  trailing:
                      Switch(value: reduce, onChanged: prefs.setReduceMotion),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _section('App icon'),
          const _AppIconPicker(),
          _section('App lock'),
          const AppLockSettings(),
          _section('Feedback'),
          ValueListenableBuilder<bool>(
            valueListenable: prefs.hapticsEnabled,
            builder: (_, haptics, __) => PRowCard(
              rows: [
                PRow(
                  title: 'Haptic feedback',
                  subtitle: 'Vibrate on send, turn complete, and errors',
                  dotColor: P.accent,
                  onTap: () => prefs.setHapticsEnabled(!haptics),
                  trailing: Switch(
                      value: haptics, onChanged: prefs.setHapticsEnabled),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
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
          const AgentAvatar(size: 46),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Profile image', style: PT.rowTitle),
                const SizedBox(height: 2),
                Text(
                  path == null ? 'Default avatar' : 'Custom image set',
                  style: PT.faint,
                ),
              ],
            ),
          ),
          if (path != null)
            TextButton(
              onPressed: () => AppPreferences.instance.setAgentAvatarPath(null),
              child: Text('Remove', style: PT.label.copyWith(color: P.warn)),
            ),
          TonalButton(
            label: _picking ? 'Picking...' : 'Choose',
            onTap: _picking ? null : _pick,
          ),
        ],
      ),
    );
  }
}

/// A hex color input row: label, preview swatch, #RRGGBB field, clear.
/// Empty input (or the X) clears back to the palette default.
class _HexColorField extends StatefulWidget {
  final String label;
  final ValueNotifier<Color?> notifier;
  final Future<void> Function(Color?) onSet;

  const _HexColorField(
      {required this.label, required this.notifier, required this.onSet});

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
      builder: (_, color, __) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color ?? P.tonal,
                border: Border.all(color: P.borderStrong),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(widget.label, style: PT.rowTitle)),
            SizedBox(
              width: 104,
              child: TextField(
                controller: _ctrl,
                style: PT.mono,
                decoration: InputDecoration(
                  hintText: '#8B5CFF',
                  errorText: _error,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
      builder: (_, __) => PCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: P.accentDeep,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text('P',
                      style: TextStyle(
                        fontFamily: PT.displayFamily,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      )),
                ),
                const SizedBox(width: 10),
                Text('Pantheon',
                    style: PT.rowTitle
                        .copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(width: 10),
                Expanded(
                  child:
                      Text('Connected', style: PT.label.copyWith(color: P.ok)),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 240),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  gradient: P.gradient,
                  borderRadius: BorderRadius.circular(P.r18),
                ),
                child: Text('Run the gate check',
                    style: PT.body.copyWith(color: Colors.white, fontSize: 14)),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Done. Three fixes in tree, desktop compile still needs CI.',
              style: PT.body.copyWith(fontSize: 14),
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
    return PCard(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final (name, label, bg, mark) in _options)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _pick(name),
              child: Column(
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _current == name ? P.accent : P.borderStrong,
                        width: _current == name ? 2.5 : 1,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Icon(Icons.temple_buddhist_rounded,
                        color: mark, size: 30),
                  ),
                  const SizedBox(height: 6),
                  Text(label,
                      style: PT.meta.copyWith(
                          color: _current == name ? P.accent : null,
                          fontWeight:
                              _current == name ? FontWeight.w700 : null)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

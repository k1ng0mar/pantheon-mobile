import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import 'states.dart';

/// One import request from the skill import sheet. [source] selects how
/// the value is sent to `POST /api/skills/import`: a GitHub repo goes as
/// `{repo, subpath?}`, a local file as `{upload}` after the bytes are
/// uploaded, everything else as a `{url}` (registry schemes carry their
/// prefix).
class SkillImportRequest {
  final String source; // repo | clawhub | hermes | claude | npx | url | file
  final String value;
  final String? subpath;
  final List<int>? fileBytes;

  const SkillImportRequest({
    required this.source,
    required this.value,
    this.subpath,
    this.fileBytes,
  });

  bool get isRepo => source == 'repo';
  bool get isFile => source == 'file';

  /// The `url` payload for non-repo, non-file sources.
  String get url => switch (source) {
        'clawhub' => 'clawhub:$value',
        'hermes' => 'hermes:$value',
        'claude' => 'claude:$value',
        // Accept a pasted `npx skills add ...` command as-is, or a bare
        // owner/repo with the npx: scheme.
        'npx' => value.trimLeft().startsWith('npx') ? value : 'npx:$value',
        _ => value,
      };

  String get confirmBody => switch (source) {
        'repo' =>
          'Pantheon will clone $value and install every SKILL.md it finds.',
        'clawhub' =>
          'Pantheon will fetch the ClawHub bundle for "$value" and install it.',
        'hermes' =>
          'Pantheon will fetch the Hermes skill at "$value" and install it.',
        'claude' =>
          'Pantheon will fetch the Claude skill at "$value" and install it.',
        'npx' =>
          'Pantheon will resolve the GitHub repo behind this npx source and install its skills.',
        'file' => 'Pantheon will install the skill from "$value".',
        _ => 'Pantheon will fetch $value and install the SKILL.md.',
      };
}

/// The sources a skill can come from. ClawHub, Hermes, Claude and
/// plain SKILL.md links all sit under Others: the pasted link (or its
/// `clawhub:` / `hermes:` / `claude:` prefix) tells the sheet which
/// adapter path to take, so nobody has to pick a marketplace first.
const _sources = <({String id, String label})>[
  (id: 'repo', label: 'GitHub'),
  (id: 'others', label: 'Others'),
  (id: 'npx', label: 'npx'),
  (id: 'file', label: 'File'),
];

/// Bottom sheet that collects a skill import from any supported source.
/// Returns null on cancel.
Future<SkillImportRequest?> showSkillImportSheet(BuildContext context) {
  return showPSheet<SkillImportRequest>(context, const _SkillImportSheet());
}

class _SkillImportSheet extends StatefulWidget {
  const _SkillImportSheet();

  @override
  State<_SkillImportSheet> createState() => _SkillImportSheetState();
}

class _SkillImportSheetState extends State<_SkillImportSheet> {
  String _source = 'repo';
  final _value = TextEditingController();
  final _subpath = TextEditingController();
  PlatformFile? _picked;
  String? _error;

  @override
  void dispose() {
    _value.dispose();
    _subpath.dispose();
    super.dispose();
  }

  /// What an Others paste resolves to, or null when it cannot be told
  /// apart from a bare slug. Registry prefixes and http(s) links are
  /// unambiguous; a bare `owner/name` could be any marketplace, so the
  /// sheet asks for the prefix instead of guessing.
  ({String source, String value})? _detect(String raw) {
    final v = raw.trim();
    for (final prefix in ['clawhub', 'hermes', 'claude']) {
      if (v.startsWith('$prefix:')) {
        final rest = v.substring(prefix.length + 1).trim();
        if (rest.isNotEmpty) return (source: prefix, value: rest);
        return null;
      }
    }
    if (v.startsWith('npx ') || v.startsWith('npx:')) {
      return (source: 'npx', value: v);
    }
    final uri = Uri.tryParse(v);
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      if (uri.host == 'github.com' || uri.host == 'www.github.com') {
        return (source: 'repo', value: v);
      }
      return (source: 'url', value: v);
    }
    return null;
  }

  Future<void> _pickFile() async {
    setState(() => _error = null);
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['md', 'markdown', 'zip'],
      withData: true,
    );
    if (!mounted) return;
    final f = result?.files.singleOrNull;
    if (f == null) return;
    if (f.bytes == null) {
      setState(() => _error = 'Could not read that file. Try another.');
      return;
    }
    setState(() => _picked = f);
  }

  void _submit() {
    if (_source == 'file') {
      final f = _picked;
      if (f == null || f.bytes == null) {
        setState(() => _error = 'Choose a .md or .zip skill file first.');
        return;
      }
      Navigator.of(context).pop(SkillImportRequest(
        source: 'file',
        value: f.name,
        fileBytes: f.bytes,
      ));
      return;
    }
    final v = _value.text.trim();
    if (v.isEmpty) {
      setState(() => _error = _source == 'others'
          ? 'Paste a skill link first.'
          : 'Enter a ${_fieldLabel.toLowerCase()} first.');
      return;
    }
    if (_source == 'others') {
      final detected = _detect(v);
      if (detected == null) {
        setState(() =>
            _error = 'Could not tell where that comes from. Paste a link, or '
                'prefix it: clawhub:slug, hermes:path, claude:path.');
        return;
      }
      Navigator.of(context).pop(SkillImportRequest(
        source: detected.source,
        value: detected.value,
        subpath: detected.source == 'repo' ? _subpath.text.trim() : null,
      ));
      return;
    }
    Navigator.of(context).pop(SkillImportRequest(
      source: _source,
      value: v,
      subpath: _source == 'repo' ? _subpath.text.trim() : null,
    ));
  }

  String get _fieldLabel => switch (_source) {
        'repo' => 'Repo URL',
        'npx' => 'npx source',
        _ => 'Skill link',
      };

  String get _hint => switch (_source) {
        'repo' => 'https://github.com/owner/repo',
        'npx' => 'npx skills add owner/repo --skill name',
        _ => 'Paste any skill link',
      };

  InputDecoration _field(String hint) => InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: P.isDark ? P.tonal : P.accentSoft.withValues(alpha: 0.45),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: P.accent, width: 1.5),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 17, vertical: 17),
      );

  Widget _label(String text, {bool optional = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Text(text,
              style: PT.label.copyWith(fontSize: 12.5, color: P.inkSecondary)),
          if (optional)
            Text('  optional',
                style: PT.small.copyWith(fontSize: 12.5, color: P.inkFaint)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final detected = _source == 'others' ? _detect(_value.text) : null;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            20, 8, 20, 24 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text('Import skill',
                        style: PT.sectionTitle.copyWith(fontSize: 20)),
                  ),
                  GestureDetector(
                    onTap: () => Navigator.of(context).maybePop(),
                    child:
                        Icon(Icons.close_rounded, size: 20, color: P.inkFaint),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text('From a marketplace, a repo, a link, or a local file.',
                  style: PT.small.copyWith(color: P.inkMuted)),
              const SizedBox(height: 18),
              Wrap(
                spacing: 9,
                runSpacing: 9,
                children: [
                  for (final s in _sources)
                    GestureDetector(
                      onTap: () => setState(() {
                        _source = s.id;
                        _error = null;
                      }),
                      child: Container(
                        height: 42,
                        padding: const EdgeInsets.symmetric(horizontal: 17),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          color: _source == s.id
                              ? P.accentFill
                              : P.accentSoft.withValues(alpha: 0.55),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          s.label,
                          style: PT.label.copyWith(
                            fontSize: 14,
                            color:
                                _source == s.id ? Colors.white : P.inkSecondary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 22),
              if (_source == 'file') ...[
                _label('Skill file'),
                if (_picked != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      '${_picked!.name}  ·  ${(_picked!.size / 1024).toStringAsFixed(1)} KB',
                      style: PT.small.copyWith(color: P.inkSecondary),
                    ),
                  ),
                GestureDetector(
                  onTap: _pickFile,
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      color: P.accentSoft.withValues(alpha: 0.45),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      _picked == null
                          ? 'Choose .md or .zip file'
                          : 'Choose a different file',
                      style: PT.label.copyWith(color: P.inkSecondary),
                    ),
                  ),
                ),
              ] else ...[
                _label(_fieldLabel),
                TextField(
                  controller: _value,
                  autofocus: true,
                  keyboardType:
                      _source == 'npx' ? TextInputType.text : TextInputType.url,
                  style: PT.body.copyWith(fontSize: 15),
                  decoration: _field(_hint),
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: (_) => _submit(),
                ),
                if (detected != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 11),
                    child: Row(
                      children: [
                        Icon(Icons.check_rounded, size: 16, color: P.ok),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                              'Source detected. Pantheon handles the format.',
                              style: PT.small.copyWith(color: P.inkMuted)),
                        ),
                      ],
                    ),
                  ),
                if (_source == 'repo' || _source == 'others') ...[
                  const SizedBox(height: 16),
                  _label('Subpath', optional: true),
                  TextField(
                    controller: _subpath,
                    style: PT.body.copyWith(fontSize: 15),
                    decoration: _field('skills/my-skill'),
                  ),
                ],
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_error!, style: PT.small.copyWith(color: P.err)),
                ),
              const SizedBox(height: 16),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
                decoration: BoxDecoration(
                  color: P.accentSoft.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.shield_outlined, size: 18, color: P.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Imported skills land in Pantheon, switched on. '
                        'Read it before you use it.',
                        style: PT.small
                            .copyWith(color: P.inkSecondary, height: 1.5),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              GestureDetector(
                onTap: _submit,
                child: Container(
                  height: 56,
                  decoration: BoxDecoration(
                    color: P.accentFill,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  alignment: Alignment.center,
                  child: Text('Import',
                      style:
                          PT.label.copyWith(fontSize: 16, color: Colors.white)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

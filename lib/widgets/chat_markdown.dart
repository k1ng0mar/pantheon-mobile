import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';
import 'simple_chart.dart';

/// Compact markdown renderer for chat messages: headings, bold/italic,
/// inline code, lists, and real tables, not monospace dumps.
///
/// Fenced code blocks never reach this widget: [MessageContent] splits
/// them out first and renders them as [CodeBlock] (which owns its copy
/// button). Every other segment renders here.
///
/// Selection menus are supplied per text block via [contextMenuBuilder]
/// so the chat's Copy / Copy Markdown / Quote in reply menu survives.
class ChatMarkdown extends StatelessWidget {
  /// Server origin + token for resolving relative markdown images
  /// (e.g. `/api/uploads/<id>`), which need the dashboard token header.
  /// Set by the session screen; absolute http(s) and data: images work
  /// without it.
  static String? imageBaseUrl;
  static String? imageToken;

  final String text;
  final TextStyle textStyle;

  /// (context, editableState) → toolbar, mirroring SelectableText's
  /// contextMenuBuilder signature.
  final Widget Function(BuildContext, EditableTextState)? contextMenuBuilder;

  const ChatMarkdown({
    super.key,
    required this.text,
    required this.textStyle,
    this.contextMenuBuilder,
  });

  TextStyle get _mono => PT.monoSm.copyWith(
        color: P.ink,
        backgroundColor: P.tonal,
      );

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  /// Inline spans: **bold**, *italic*, `code`, [label](url).
  List<InlineSpan> _inline(String src) {
    final spans = <InlineSpan>[];
    final re = RegExp(
        r'!\[([^\]]*?)\]\(([^)\s]+?)\)|\*\*(.+?)\*\*|__([^_]+?)__|`([^`]+?)`|\[([^\]]+?)\]\(([^)]+?)\)|\*([^*\n]+?)\*');
    var pos = 0;
    for (final m in re.allMatches(src)) {
      if (m.start > pos) {
        spans.add(TextSpan(text: src.substring(pos, m.start)));
      }
      if (m.group(2) != null) {
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: MarkdownImage(url: m.group(2)!, alt: m.group(1) ?? ''),
        ));
      } else if (m.group(3) != null || m.group(4) != null) {
        spans.add(TextSpan(
          text: m.group(3) ?? m.group(4),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ));
      } else if (m.group(5) != null) {
        spans.add(TextSpan(text: m.group(5), style: _mono));
      } else if (m.group(6) != null) {
        final url = m.group(7)!;
        spans.add(TextSpan(
          text: m.group(6),
          style:
              TextStyle(color: P.accent, decoration: TextDecoration.underline),
          recognizer: TapGestureRecognizer()..onTap = () => _openUrl(url),
        ));
      } else {
        spans.add(TextSpan(
          text: m.group(8),
          style: const TextStyle(fontStyle: FontStyle.italic),
        ));
      }
      pos = m.end;
    }
    if (pos < src.length) {
      spans.add(TextSpan(text: src.substring(pos)));
    }
    return spans;
  }

  static final _headingRe = RegExp(r'^(#{1,3})\s+(.*)$');
  static final _listRe = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$');
  static final _tableSepRe =
      RegExp(r'^\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$');

  static bool _isTableRow(String line) =>
      line.trim().startsWith('|') && line.trim().endsWith('|');

  static List<String> _splitRow(String line) {
    var t = line.trim();
    if (t.startsWith('|')) t = t.substring(1);
    if (t.endsWith('|')) t = t.substring(0, t.length - 1);
    return t.split('|').map((c) => c.trim()).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: _blocks(),
    );
  }

  List<Widget> _blocks() {
    final lines = text.split('\n');
    final out = <Widget>[];
    final para = <String>[];

    void flushPara() {
      if (para.isEmpty) return;
      final t = para.join('\n').trim();
      para.clear();
      if (t.isEmpty) return;
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SelectableText.rich(
          TextSpan(children: _inline(t), style: textStyle),
          contextMenuBuilder: contextMenuBuilder,
        ),
      ));
    }

    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final h = _headingRe.firstMatch(line);
      if (h != null) {
        flushPara();
        out.add(_heading(h.group(1)!.length, h.group(2)!));
        i++;
        continue;
      }
      if (line.trim().isEmpty) {
        flushPara();
        i++;
        continue;
      }
      if (_isTableRow(line) &&
          i + 1 < lines.length &&
          _tableSepRe.hasMatch(lines[i + 1])) {
        flushPara();
        final header = _splitRow(line);
        i += 2;
        final body = <List<String>>[];
        while (i < lines.length && _isTableRow(lines[i])) {
          body.add(_splitRow(lines[i]));
          i++;
        }
        out.add(_table(header, body));
        continue;
      }
      if (_listRe.hasMatch(line)) {
        flushPara();
        final items = <_ListItem>[];
        while (i < lines.length) {
          final m = _listRe.firstMatch(lines[i]);
          if (m == null) break;
          items.add(_ListItem(
            ordered: RegExp(r'^\d').hasMatch(m.group(2)!),
            text: m.group(3)!,
          ));
          i++;
        }
        out.add(_list(items));
        continue;
      }
      para.add(line);
      i++;
    }
    flushPara();
    return out;
  }

  Widget _heading(int level, String raw) {
    final size = level == 1
        ? 20.0
        : level == 2
            ? 17.0
            : 15.0;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: SelectableText.rich(
        TextSpan(
          children: _inline(raw.trim()),
          style:
              textStyle.copyWith(fontSize: size, fontWeight: FontWeight.w700),
        ),
        contextMenuBuilder: contextMenuBuilder,
      ),
    );
  }

  Widget _list(List<_ListItem> items) {
    var num = 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final it in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 22,
                    child: Text(
                      it.ordered ? '${++num}.' : '•',
                      style: textStyle.copyWith(color: P.inkSecondary),
                    ),
                  ),
                  Expanded(
                    child: SelectableText.rich(
                      TextSpan(children: _inline(it.text), style: textStyle),
                      contextMenuBuilder: contextMenuBuilder,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _table(List<String> header, List<List<String>> body) {
    final width = header.length;
    List<String> pad(List<String> cells) {
      final c = List<String>.from(cells);
      while (c.length < width) {
        c.add('');
      }
      return c.take(width).toList();
    }

    TableRow row(List<String> cells, {required bool head}) {
      final style =
          head ? textStyle.copyWith(fontWeight: FontWeight.w700) : textStyle;
      return TableRow(
        decoration: head ? BoxDecoration(color: P.tonal) : null,
        children: [
          for (final c in pad(cells))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Text.rich(
                TextSpan(children: _inline(c), style: style),
              ),
            ),
        ],
      );
    }

    final table = Container(
      decoration: BoxDecoration(
        border: Border.all(color: P.border),
        borderRadius: BorderRadius.circular(P.r8),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(P.r8),
        child: Table(
          border: TableBorder(
            horizontalInside: BorderSide(color: P.border, width: 1),
            verticalInside: BorderSide(color: P.border, width: 1),
          ),
          children: [
            row(header, head: true),
            for (final b in body) row(b, head: false),
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _ChartableTable(header: header, body: body, table: table),
    );
  }
}

class _ListItem {
  final bool ordered;
  final String text;
  _ListItem({required this.ordered, required this.text});
}

/// A markdown image (`![alt](url)`): absolute http(s), `data:` URIs,
/// and server-relative paths (resolved against
/// [ChatMarkdown.imageBaseUrl] with the token header, for upload URLs).
/// A failed load degrades to a tappable alt-text link, never a hole.
class MarkdownImage extends StatelessWidget {
  final String url;
  final String alt;

  const MarkdownImage({super.key, required this.url, this.alt = ''});

  @override
  Widget build(BuildContext context) {
    Widget fallback() => GestureDetector(
          onTap: () async {
            final uri = Uri.tryParse(_resolvedUrl());
            if (uri != null) {
              try {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              } catch (_) {}
            }
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: P.tonal,
              borderRadius: BorderRadius.circular(P.r8),
              border: Border.all(color: P.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.image_not_supported_outlined,
                    size: 16, color: P.inkSecondary),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(alt.isEmpty ? url : alt,
                      style: PT.small.copyWith(color: P.accent),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
        );

    Widget image;
    if (url.startsWith('data:image/')) {
      final comma = url.indexOf(',');
      if (comma < 0) return fallback();
      try {
        image = Image.memory(base64Decode(url.substring(comma + 1)),
            fit: BoxFit.contain);
      } catch (_) {
        return fallback();
      }
    } else {
      final resolved = _resolvedUrl();
      final uri = Uri.tryParse(resolved);
      if (uri == null || !uri.hasScheme) return fallback();
      final token = ChatMarkdown.imageToken;
      final sameServer = ChatMarkdown.imageBaseUrl != null &&
          resolved.startsWith(ChatMarkdown.imageBaseUrl!);
      image = Image.network(
        resolved,
        fit: BoxFit.contain,
        headers: (sameServer && token != null && token.isNotEmpty)
            ? {'x-pantheon-token': token}
            : null,
        errorBuilder: (_, __, ___) => fallback(),
        loadingBuilder: (_, child, progress) => progress == null
            ? child
            : Container(
                height: 120,
                alignment: Alignment.center,
                child: CircularProgressIndicator(color: P.accent),
              ),
      );
    }
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      constraints: const BoxConstraints(maxHeight: 320),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(P.r8),
        border: Border.all(color: P.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(P.r8),
        child: Semantics(label: alt.isEmpty ? 'Image' : alt, child: image),
      ),
    );
  }

  String _resolvedUrl() {
    if (url.startsWith('http://') ||
        url.startsWith('https://') ||
        url.startsWith('data:')) {
      return url;
    }
    final base = ChatMarkdown.imageBaseUrl;
    if (base == null || base.isEmpty) return url;
    final b = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return url.startsWith('/') ? '$b$url' : '$b/$url';
  }
}

/// A markdown table that can flip to a bar chart when it carries a
/// numeric column: first column labels, first all-numeric later column
/// values. The chart is drawn from the table's own numbers.
class _ChartableTable extends StatefulWidget {
  final List<String> header;
  final List<List<String>> body;
  final Widget table;

  const _ChartableTable(
      {required this.header, required this.body, required this.table});

  @override
  State<_ChartableTable> createState() => _ChartableTableState();
}

class _ChartableTableState extends State<_ChartableTable> {
  bool _chart = false;

  static double? _num(String cell) {
    final cleaned = cell.replaceAll(RegExp(r'[$,%\s]'), '');
    return double.tryParse(cleaned);
  }

  /// (labels, values, column title) when a numeric column exists.
  ({List<String> labels, List<double> values, String title})? get _data {
    if (widget.body.length < 2 || widget.header.length < 2) return null;
    for (var col = 1; col < widget.header.length; col++) {
      final values = <double>[];
      var ok = true;
      for (final row in widget.body) {
        final v = col < row.length ? _num(row[col]) : null;
        if (v == null) {
          ok = false;
          break;
        }
        values.add(v);
      }
      if (ok) {
        return (
          labels: [for (final r in widget.body) r.isEmpty ? '' : r.first],
          values: values,
          title: widget.header[col],
        );
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data == null) return widget.table;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: GestureDetector(
            onTap: () => setState(() => _chart = !_chart),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: P.tonal,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: P.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                      _chart
                          ? Icons.table_chart_outlined
                          : Icons.bar_chart_rounded,
                      size: 14,
                      color: P.accent),
                  const SizedBox(width: 5),
                  Text(_chart ? 'Table' : 'Chart · ${data.title}',
                      style: PT.meta.copyWith(color: P.accent)),
                ],
              ),
            ),
          ),
        ),
        if (_chart)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: P.border),
              borderRadius: BorderRadius.circular(P.r8),
            ),
            child: SimpleChart(
                type: 'bar', labels: data.labels, values: data.values),
          )
        else
          widget.table,
      ],
    );
  }
}

/// Long pasted text in a user bubble, collapsed to a chip until tapped.
/// [child] is the full rendered message, shown when expanded.
class PastedTextChip extends StatefulWidget {
  final String text;
  final Widget child;
  final bool onDark;

  const PastedTextChip(
      {super.key,
      required this.text,
      required this.child,
      this.onDark = false});

  /// Long enough that the bubble would bury the conversation.
  static bool shouldCollapse(String text) =>
      text.trim().split('\n').length > 12 || text.length > 1200;

  @override
  State<PastedTextChip> createState() => _PastedTextChipState();
}

class _PastedTextChipState extends State<PastedTextChip> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final lines = widget.text.trim().split('\n').length;
    final fg = widget.onDark ? Colors.white : P.ink;
    final chip = GestureDetector(
      onTap: () => setState(() => _open = !_open),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: widget.onDark ? Colors.white.withValues(alpha: 0.18) : P.tonal,
          borderRadius: BorderRadius.circular(P.r8),
          border: Border.all(
              color: widget.onDark
                  ? Colors.white.withValues(alpha: 0.35)
                  : P.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.content_paste_rounded, size: 15, color: fg),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Pasted text · $lines lines',
                style: PT.label.copyWith(color: fg, fontSize: 13),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                size: 17, color: fg),
          ],
        ),
      ),
    );
    if (!_open) {
      final preview = widget.text.trim().split('\n').first.trim();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          chip,
          if (preview.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(preview,
                style: PT.small.copyWith(
                    color: widget.onDark
                        ? Colors.white.withValues(alpha: 0.85)
                        : P.inkSecondary),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [chip, const SizedBox(height: 8), widget.child],
    );
  }
}

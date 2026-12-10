import 'package:flutter/gestures.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// `[[id]]`, `[[id|label]]`, `[[id#^anchor|label]]`.
class _WikiLinkSyntax extends md.InlineSyntax {
  _WikiLinkSyntax()
    : super(r'\[\[([a-z0-9]+)(?:#\^?([A-Za-z0-9-]+))?(?:\|([^\]\n]*))?\]\]');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final element = md.Element.text('wikilink', match[3] ?? '')
      ..attributes['id'] = match[1]!;
    if (match[2] != null) element.attributes['anchor'] = match[2]!;
    parser.addNode(element);
    return true;
  }
}

final _anchorSuffix = RegExp(r'[ \t]+\^[A-Za-z0-9-]+[ \t]*$', multiLine: true);
final _anchorLine = RegExp(r'^[ \t]*\^[A-Za-z0-9-]+[ \t]*$', multiLine: true);

/// Markdown source with block anchors removed, for display.
String withoutAnchors(String source) =>
    source.replaceAll(_anchorLine, '').replaceAll(_anchorSuffix, '');

typedef WikiLinkTap = void Function(String id, String? anchor);
typedef TitleLookup = String? Function(String id);

/// Renders one markdown block (or a few) with the app's typography.
class MarkdownView extends StatefulWidget {
  const MarkdownView({
    super.key,
    required this.source,
    required this.onWikiLink,
    required this.titleOf,
    this.textScale = 1,
    this.highlights = const [],
  });

  final String source;
  final WikiLinkTap onWikiLink;
  final TitleLookup titleOf;
  final double textScale;

  /// Rendered text to mark, such as the words comment threads quote. Each
  /// line is looked for on its own, since a selection can span paragraphs.
  final List<String> highlights;

  @override
  State<MarkdownView> createState() => _MarkdownViewState();
}

class _MarkdownViewState extends State<MarkdownView> {
  final _recognizers = <GestureRecognizer>[];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final nodes = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      inlineSyntaxes: [_WikiLinkSyntax()],
      encodeHtml: false,
    ).parse(withoutAnchors(widget.source));
    final r = _Renderer(context, this);
    final children = r.blocks(nodes);
    if (children.length == 1) return children.single;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }
}

class _Renderer {
  _Renderer(this.context, this.state)
    : theme = Theme.of(context),
      scheme = Theme.of(context).colorScheme;

  final BuildContext context;
  final _MarkdownViewState state;
  final ThemeData theme;
  final ColorScheme scheme;

  TextStyle get body => theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurface);

  TextStyle heading(int level) {
    const sizes = [26.0, 21.0, 17.5, 15.5, 14.5, 14.0];
    return body.copyWith(
      fontSize: sizes[level - 1],
      fontWeight: level <= 2 ? FontWeight.w700 : FontWeight.w600,
      height: 1.3,
      letterSpacing: level <= 2 ? -0.3 : 0,
    );
  }

  List<Widget> blocks(List<md.Node> nodes) {
    final out = <Widget>[];
    final inline = <md.Node>[];
    void flushInline() {
      if (inline.isEmpty) return;
      out.add(_text(List.of(inline), body));
      inline.clear();
    }

    for (final node in nodes) {
      if (node is md.Element && _isBlock(node.tag)) {
        flushInline();
        out.add(block(node));
      } else {
        inline.add(node);
      }
    }
    flushInline();
    // Space between sibling blocks, like paragraph margins.
    return [
      for (var i = 0; i < out.length; i++)
        if (i == 0) out[i] else Padding(padding: const EdgeInsets.only(top: 8), child: out[i]),
    ];
  }

  static bool _isBlock(String tag) => const {
    'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'p', 'ul', 'ol', 'li', 'blockquote',
    'pre', 'table', 'hr',
  }.contains(tag);

  Widget block(md.Element e) {
    switch (e.tag) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        return _text(e.children ?? [], heading(int.parse(e.tag.substring(1))));
      case 'ul' || 'ol':
        return _list(e);
      case 'blockquote':
        return Container(
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: scheme.outlineVariant, width: 3)),
          ),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: scheme.onSurfaceVariant),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: blocks(e.children ?? []),
            ),
          ),
        );
      case 'pre':
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            e.textContent.trimRight(),
            style: body.copyWith(fontFamily: monoFont, fontSize: 12.5, height: 1.5),
          ),
        );
      case 'table':
        return _table(e);
      case 'hr':
        return const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Divider());
      default:
        return _text(e.children ?? [], body);
    }
  }

  Widget _list(md.Element list) {
    final ordered = list.tag == 'ol';
    var number = int.tryParse(list.attributes['start'] ?? '') ?? 1;
    final items = <Widget>[];
    for (final li in (list.children ?? []).whereType<md.Element>()) {
      final checkbox = li.children?.whereType<md.Element>().where((c) => c.tag == 'input').firstOrNull;
      final Widget marker;
      if (checkbox != null) {
        marker = Icon(
          checkbox.attributes['checked'] != null ? Icons.check_box_outlined : Icons.check_box_outline_blank,
          size: 16,
          color: scheme.onSurfaceVariant,
        );
      } else {
        marker = Text(
          ordered ? '${number++}.' : '•',
          style: body.copyWith(color: scheme.onSurfaceVariant),
        );
      }
      final content = (li.children ?? []).where((c) => !(c is md.Element && c.tag == 'input')).toList();
      items.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: ordered ? 24 : 16, child: marker),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _tight(blocks(content)),
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < items.length; i++)
          Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 3), child: items[i]),
      ],
    );
  }

  /// List items get less space between their paragraphs and nested lists.
  List<Widget> _tight(List<Widget> children) => [
    for (final c in children)
      c is Padding && c.padding == const EdgeInsets.only(top: 8)
          ? Padding(padding: const EdgeInsets.only(top: 3), child: c.child)
          : c,
  ];

  Widget _table(md.Element table) {
    final rows = <TableRow>[];
    for (final section in (table.children ?? []).whereType<md.Element>()) {
      for (final tr in (section.children ?? []).whereType<md.Element>()) {
        final header = section.tag == 'thead';
        rows.add(
          TableRow(
            decoration: header ? BoxDecoration(color: scheme.surfaceContainerLow) : null,
            children: [
              for (final cell in (tr.children ?? []).whereType<md.Element>())
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  child: _text(
                    cell.children ?? [],
                    header ? body.copyWith(fontWeight: FontWeight.w600) : body,
                  ),
                ),
            ],
          ),
        );
      }
    }
    final columns = rows.isEmpty ? 0 : rows.map((r) => r.children.length).reduce((a, b) => a > b ? a : b);
    for (var i = 0; i < rows.length; i++) {
      final missing = columns - rows[i].children.length;
      if (missing > 0) {
        rows[i] = TableRow(
          decoration: rows[i].decoration,
          children: [...rows[i].children, for (var j = 0; j < missing; j++) const SizedBox()],
        );
      }
    }
    return Table(
      border: TableBorder.all(color: scheme.outlineVariant),
      defaultColumnWidth: const IntrinsicColumnWidth(flex: 1),
      children: rows,
    );
  }

  Widget _text(List<md.Node> nodes, TextStyle style) {
    var spans = _spans(nodes, style);
    final ranges = _highlightRanges(
      TextSpan(children: spans).toPlainText(includeSemanticsLabels: false),
    );
    if (ranges.isNotEmpty) spans = _mark(spans, ranges);
    return Text.rich(TextSpan(style: style, children: spans));
  }

  /// Where the first occurrence of each highlighted line is in [text].
  List<(int, int)> _highlightRanges(String text) {
    final out = <(int, int)>[];
    for (final quote in state.widget.highlights) {
      for (final line in quote.split('\n')) {
        final needle = line.trim();
        if (needle.isEmpty) continue;
        final at = text.indexOf(needle);
        if (at >= 0) out.add((at, at + needle.length));
      }
    }
    return out;
  }

  /// [spans] with the characters in [ranges] given a highlight background.
  /// Pieces keep their span's recognizer, so links stay clickable.
  List<InlineSpan> _mark(List<InlineSpan> spans, List<(int, int)> ranges) {
    final mark = TextStyle(backgroundColor: highlightColor);
    var offset = 0;
    bool marked(int i) => ranges.any((r) => i >= r.$1 && i < r.$2);

    InlineSpan visit(InlineSpan span) {
      if (span is! TextSpan) return span;
      final pieces = <InlineSpan>[];
      final text = span.text ?? '';
      var i = 0;
      while (i < text.length) {
        final on = marked(offset + i);
        var j = i + 1;
        while (j < text.length && marked(offset + j) == on) {
          j++;
        }
        pieces.add(
          TextSpan(
            text: text.substring(i, j),
            style: on ? mark : null,
            recognizer: span.recognizer,
            mouseCursor: span.mouseCursor,
          ),
        );
        i = j;
      }
      offset += text.length;
      return TextSpan(
        style: span.style,
        recognizer: span.recognizer,
        mouseCursor: span.mouseCursor,
        children: [...pieces, ...?span.children?.map(visit)],
      );
    }

    return [for (final s in spans) visit(s)];
  }

  Color get highlightColor => theme.brightness == Brightness.dark
      ? const Color(0x66C9A227)
      : const Color(0xFFFFE3A3);

  List<InlineSpan> _spans(List<md.Node> nodes, TextStyle style) {
    final out = <InlineSpan>[];
    for (final node in nodes) {
      if (node is md.Text) {
        out.add(TextSpan(text: node.text));
        continue;
      }
      if (node is! md.Element) continue;
      final children = node.children ?? const <md.Node>[];
      switch (node.tag) {
        case 'strong':
          final s = style.copyWith(fontWeight: FontWeight.w600);
          out.add(TextSpan(style: s, children: _spans(children, s)));
        case 'em':
          final s = style.copyWith(fontStyle: FontStyle.italic);
          out.add(TextSpan(style: s, children: _spans(children, s)));
        case 'del':
          final s = style.copyWith(decoration: TextDecoration.lineThrough);
          out.add(TextSpan(style: s, children: _spans(children, s)));
        case 'code':
          out.add(
            TextSpan(
              text: node.textContent,
              style: style.copyWith(
                fontFamily: monoFont,
                fontSize: (style.fontSize ?? 14) * 0.88,
                backgroundColor: scheme.surfaceContainer,
              ),
            ),
          );
        case 'br':
          out.add(const TextSpan(text: '\n'));
        case 'img':
          out.add(TextSpan(text: '[image: ${node.attributes['alt'] ?? ''}]'));
        case 'a':
          final href = node.attributes['href'] ?? '';
          final s = style.copyWith(color: scheme.primary, decoration: TextDecoration.underline);
          out.add(
            TextSpan(
              style: s,
              children: _spans(children, s),
              mouseCursor: SystemMouseCursors.click,
              recognizer: _tap(() => _copyHint(href)),
            ),
          );
        case 'wikilink':
          final id = node.attributes['id']!;
          final anchor = node.attributes['anchor'];
          final label = node.textContent.isNotEmpty
              ? node.textContent
              : (state.widget.titleOf(id) ?? id);
          final exists = state.widget.titleOf(id) != null;
          final s = style.copyWith(
            color: exists ? scheme.primary : scheme.error,
            fontWeight: FontWeight.w500,
            decoration: exists ? null : TextDecoration.lineThrough,
          );
          out.add(
            TextSpan(
              text: label,
              style: s,
              mouseCursor: SystemMouseCursors.click,
              recognizer: _tap(() => state.widget.onWikiLink(id, anchor)),
            ),
          );
        default:
          out.addAll(_spans(children, style));
      }
    }
    return out;
  }

  GestureRecognizer _tap(VoidCallback onTap) {
    final r = TapGestureRecognizer()..onTap = onTap;
    state._recognizers.add(r);
    return r;
  }

  void _copyHint(String href) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(href), duration: const Duration(seconds: 3)),
    );
  }
}

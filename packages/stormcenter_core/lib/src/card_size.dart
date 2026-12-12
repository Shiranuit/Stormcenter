import 'dart:math' as math;

import 'kanban.dart';
import 'markdown.dart';
import 'model.dart';

/// Default size of an artifact card on a whiteboard.
const cardWidth = 320.0;
const cardHeight = 220.0;

/// A Kanban column's width, the gap between columns and the space around
/// them, on its page and on a whiteboard card alike.
const kanbanColumnWidth = 290.0, kanbanColumnGap = 12.0, kanbanPadding = 10.0;

/// A Kanban card that shows only counts: a group's tile at its narrowest
/// usual width and its height, the title above the tiles, and the whole
/// card's height (its padding, the title, the tiles), all at scale 1.
const kanbanCountWidth = 170.0, kanbanCountTileHeight = 80.0, kanbanCountTitleHeight = 30.0;
const kanbanCountsHeight = 8 + 2 * kanbanPadding + kanbanCountTitleHeight + kanbanCountTileHeight;

/// The size a whiteboard card for [kanban] needs to show all its columns
/// at board scale (a card draws them as large as text on any other card),
/// and up to [cards] cards of its longest column. Estimated: about 120 a
/// card, under the card's and the column's headers.
(double, double) estimateKanbanCardSize(Kanban kanban, {int cards = 5}) {
  final n = math.max(kanban.columns.length, 1);
  final width = n * (kanbanColumnWidth + kanbanColumnGap) - kanbanColumnGap + 2 * kanbanPadding + 8;
  final longest = kanban.columns.fold(0, (m, c) => math.max(m, c.cards.length));
  final height = 56 + 2 * kanbanPadding + 8 + 44 + math.min(longest, cards) * 120 + (longest > cards ? 24 : 0);
  return (width.roundToDouble(), height.clamp(320, 1000).roundToDouble());
}

/// The most lines a card's title takes (at its usual size): enough for a
/// title that states the idea in a sentence.
const cardTitleLines = 4;

/// The height a card of [width] needs to show document [a]'s title whole
/// and its opening (the first paragraph, under a heading if it starts with
/// one), with the note that the text goes on when there is more. A card
/// this size can be read on a whiteboard; double-clicking reads the rest.
double estimateLeadHeight(Artifact a, {double width = cardWidth}) =>
    estimateCardHeight(a, width: width, lead: true, max: 600);

/// Width of a document card placed on a whiteboard by the agent, and the
/// most it grows tall (3:2): one width for every card, so they line up in
/// columns whatever their length, about 60 characters a line.
const documentCardWidth = 480.0, documentCardMaxHeight = 720.0;

/// The size a document card is placed at when no size is given: as tall
/// as its whole text at [documentCardWidth], up to [documentCardMaxHeight];
/// a longer one says it goes on, and double-clicking reads the rest.
(double, double) defaultCardSize(Artifact a) =>
    (documentCardWidth, estimateCardHeight(a, width: documentCardWidth, max: documentCardMaxHeight));

/// The height a card [w] wide for document [a] needs to show what it would
/// at its usual size (its text, up to [documentCardMaxHeight]), when that
/// is more than [h]: the card hides text. Null when nothing is hidden.
double? cutCardNeeds(Artifact a, double w, double h) {
  final needs = estimateCardHeight(a, width: w, max: documentCardMaxHeight);
  return needs > h + 12 ? needs : null;
}

/// Widths a long document's card may grow to, to show it all.
const fitWidths = [400.0, 480.0, 560.0, 640.0, 800.0, 1040.0, 1280.0];

/// How much taller than wide a fitted card may be before it widens.
const fitRatio = 1.25;

/// The size a card for document [a] needs to show it all: [cardWidth] wide
/// and as tall as its text, or, when that would be over [fitRatio] times
/// its width, the narrowest of [fitWidths] at which it no longer is (else
/// the widest). Estimated, as [estimateCardHeight].
(double, double) estimateCardSize(Artifact a) {
  final h = estimateCardHeight(a, max: 2400);
  if (h <= cardWidth * fitRatio) return (cardWidth, h);
  (double, double)? last;
  for (final w in fitWidths) {
    last = (w, estimateCardHeight(a, width: w, max: 2400));
    if (last.$2 <= w * fitRatio) return last;
  }
  return last!;
}

/// The height a whiteboard card of [width] needs to show document [a]
/// whole (as far as a card shows: its first 6000 characters), estimated
/// from its text without drawing it, between [min] and [max]. The app
/// measures exactly when it can; this serves where it cannot, such as the
/// MCP server.
double estimateCardHeight(Artifact a, {double width = cardWidth, double min = 120, double max = 900, bool lead = false}) {
  // Card text: Inter 14 px, lines 21.7 px, about 7.1 px a character. The
  // text column loses the card's padding and the block-handle gutter.
  const line = 21.7, char = 7.1;
  final column = width - 40;
  int lines(String text, double w, {double charWidth = char}) {
    final perLine = (w / charWidth).floor().clamp(8, 400);
    var n = 0;
    for (final l in text.split('\n')) {
      n += l.isEmpty ? 0 : (l.length / perLine).ceil();
    }
    return n < 1 ? 1 : n;
  }

  // Header: title (15 px, up to [cardTitleLines] lines), a row of status,
  // tags and fields, padding.
  final titleLines = lines(a.title, width - 60, charWidth: 8.2).clamp(1, cardTitleLines);
  final badges = a.tags.isNotEmpty || a.status != null || a.fields.isNotEmpty;
  var height = 18 + titleLines * 19.0 + (badges ? 30 : 0);

  final body = a.body.length > 6000 ? a.body.substring(0, 6000) : a.body;
  final doc = MarkdownDoc(body);
  var shown = 0;
  for (final b in doc.blocks) {
    // Its opening only: then the note that it goes on.
    if (lead && shown > 0) {
      height += 26;
      break;
    }
    if (b.type != BlockType.heading) shown++;
    final text = _plain(doc.blockText(b));
    height += 8 +
        switch (b.type) {
          BlockType.heading => lines(text, column, charWidth: b.level <= 2 ? 11 : 8.6) * (b.level <= 2 ? 27.0 : 22.0) + 4,
          BlockType.listItem => lines(text, column - 18) * line,
          BlockType.quote => lines(text, column - 16) * line,
          BlockType.code => text.split('\n').length * 18.75 + 24,
          BlockType.table => _tableHeight(text, column),
          BlockType.rule => 17,
          BlockType.embed => line,
          BlockType.paragraph => lines(text, column) * line,
        };
  }
  // The body's bottom padding.
  height += 22;
  return height.clamp(min, max).roundToDouble();
}

/// Rows of a markdown table, each as tall as its fullest cell.
double _tableHeight(String text, double width) {
  final rows = [
    for (final l in text.split('\n'))
      if (!RegExp(r'^\s*\|?\s*:?-+').hasMatch(l) && l.trim().isNotEmpty) l,
  ];
  if (rows.isEmpty) return 0;
  final columns = rows.first.split('|').where((c) => c.trim().isNotEmpty).length.clamp(1, 12);
  final cellWidth = width / columns - 16;
  final perLine = (cellWidth / 7.1).floor().clamp(4, 200);
  var height = 0.0;
  for (final r in rows) {
    var tallest = 1;
    for (final c in r.split('|')) {
      final n = (_plain(c).trim().length / perLine).ceil();
      if (n > tallest) tallest = n;
    }
    height += tallest * 20 + 10;
  }
  return height;
}

/// Markdown reduced to the characters it shows.
String _plain(String md) => md
    .replaceAll(RegExp(r'^\s*(#{1,6}|[-*+]|\d+[.)]|>)\s+', multiLine: true), '')
    .replaceAllMapped(RegExp(r'\[\[[a-z0-9]+(?:#[^|\]]*)?\|([^\]]*)\]\]'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
    .replaceAll(RegExp(r'\^[a-z0-9]{6}\b'), '')
    .replaceAll(RegExp(r'[*_`]'), '');

/// The size a shape needs to show [text] whole: wrapped at about 260 units
/// (or, given [width], to that width), with room for its outline. [shape]
/// is a Mermaid shape name (rect, diamond, triangle, ellipse, hexagon), or
/// a board's (polygon, with [sides]). [fontSize] is the text's, 15 by
/// default as in the app. Estimated from the length of the text, as
/// draw_mermaid sizes its shapes.
(double, double) estimateShapeSize(String text, String? shape, {int? sides, double? width, double? fontSize}) {
  final k = (fontSize ?? 15) / 15;
  final charWidth = 8.2 * k, lineHeight = 20.0 * k;
  final (fw, fh) = switch (shape == 'polygon' ? 'polygon$sides' : shape) {
    'diamond' || 'polygon4' => (1.45, 1.6),
    'triangle' || 'polygon3' => (1.5, 1.7),
    'ellipse' || 'circle' => (1.2, 1.25),
    'hexagon' || 'polygon6' => (1.25, 1.0),
    _ => (1.0, 1.0),
  };
  final wrapAt = width == null ? 260.0 : math.max(40.0, width / fw - 40);
  var rows = 0;
  var widest = 0.0;
  for (final l in text.split('\n')) {
    final w = l.length * charWidth;
    rows += math.max(1, (w / wrapAt).ceil());
    widest = math.max(widest, math.min(w, wrapAt));
  }
  final w = width ?? math.max(120.0, widest + 40) * fw;
  final h = math.max(60.0, rows * lineHeight + 30) * fh;
  return (w.roundToDouble(), h.roundToDouble());
}

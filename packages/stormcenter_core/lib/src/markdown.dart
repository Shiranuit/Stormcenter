import 'ids.dart';

enum BlockType { heading, paragraph, listItem, quote, table, code, rule, embed }

class Block {
  const Block(this.type, this.start, this.end, {this.level = 0, this.anchor});

  final BlockType type;

  /// First line index of the block.
  final int start;

  /// Line index just past the block.
  final int end;

  /// Heading level (1-6), 0 for other blocks.
  final int level;
  final String? anchor;
}

class Link {
  const Link(this.target, {this.anchor, this.label, this.embed = false});

  final String target;
  final String? anchor;
  final String? label;
  final bool embed;
}

final _blank = RegExp(r'^\s*$');
final _fence = RegExp(r'^\s{0,3}(`{3,}|~{3,})');
final _heading = RegExp(r'^(#{1,6})(?:\s|$)');
final _rule = RegExp(r'^\s{0,3}([-*_])(?:\s*\1){2,}\s*$');
final _listItem = RegExp(r'^(\s*)(?:[-*+]|\d{1,9}[.)])(?:\s|$)');
final _quote = RegExp(r'^\s{0,3}>');
final _table = RegExp(r'^\s*\|');
final _embedLine = RegExp(r'^\s*!\[\[[^\]\n]+\]\](?:\s+\^[A-Za-z0-9-]+)?\s*$');
final _trailingAnchor = RegExp(r'(?:^|\s)\^([A-Za-z0-9-]+)\s*$');
final _anchorOnlyLine = RegExp(r'^\s*\^([A-Za-z0-9-]+)\s*$');
final _link = RegExp(
  r'(!?)\[\[([a-z0-9]+)(?:#\^?([A-Za-z0-9-]+))?(?:\|([^\]\n]*))?\]\]',
);

int _indent(String line) => line.length - line.trimLeft().length;

/// A markdown body split into blocks, with Obsidian-style `^anchor` ids.
///
/// Edits go through methods that change [lines]. They clear the cached
/// [blocks], so block indices from before an edit are stale afterwards.
class MarkdownDoc {
  MarkdownDoc(String body) : lines = body.split('\n');

  final List<String> lines;
  List<Block>? _blocks;

  List<Block> get blocks => _blocks ??= _parse();

  String get text => lines.join('\n');

  String blockText(Block b) => lines.sublist(b.start, b.end).join('\n');

  Block? blockByAnchor(String anchor) {
    for (final b in blocks) {
      if (b.anchor == anchor) return b;
    }
    return null;
  }

  /// First block containing [snippet], exact match preferred over a
  /// case-insensitive one.
  Block? blockContaining(String snippet) {
    for (final b in blocks) {
      if (blockText(b).contains(snippet)) return b;
    }
    final lower = snippet.toLowerCase();
    for (final b in blocks) {
      if (blockText(b).toLowerCase().contains(lower)) return b;
    }
    return null;
  }

  Block? headingNamed(String title) {
    final wanted = title.trim().toLowerCase();
    for (final b in blocks) {
      if (b.type == BlockType.heading &&
          headingTitle(b).toLowerCase() == wanted) {
        return b;
      }
    }
    return null;
  }

  String headingTitle(Block b) => lines[b.start]
      .replaceFirst(_heading, '')
      .replaceFirst(_trailingAnchor, '')
      .trim();

  /// Line range a block owns. A heading owns everything up to the next
  /// heading of the same or higher level, without trailing blank lines.
  (int, int) sectionRange(Block b) {
    var end = b.end;
    if (b.type == BlockType.heading) {
      end = lines.length;
      for (final other in blocks) {
        if (other.start > b.start &&
            other.type == BlockType.heading &&
            other.level <= b.level) {
          end = other.start;
          break;
        }
      }
    }
    while (end > b.start + 1 && _blank.hasMatch(lines[end - 1])) {
      end--;
    }
    return (b.start, end);
  }

  List<String> anchorsIn(int start, int end) => [
    for (final b in blocks)
      if (b.start >= start && b.end <= end && b.anchor != null) b.anchor!,
  ];

  /// Returns the block's anchor, adding one if it has none.
  String ensureAnchor(Block b, {Set<String> taken = const {}}) {
    if (b.anchor != null) return b.anchor!;
    final existing = {for (final x in blocks) ?x.anchor, ...taken};
    var anchor = newAnchor();
    while (existing.contains(anchor)) {
      anchor = newAnchor();
    }
    if (b.type == BlockType.rule) {
      throw ArgumentError('A horizontal rule cannot carry an anchor');
    }
    if (b.type == BlockType.code) {
      // An unclosed fence would swallow the anchor line: close it first.
      final opener = _fence.firstMatch(lines[b.start])!.group(1)!;
      final closed =
          b.end - b.start > 1 &&
          lines
              .sublist(b.start + 1, b.end)
              .any((l) => l.trimLeft().startsWith(opener));
      if (!closed) {
        lines.insert(b.end, opener);
        lines.insert(b.end + 1, '^$anchor');
        _blocks = null;
        return anchor;
      }
    }
    if (b.type == BlockType.code || b.type == BlockType.table) {
      // Appending to a fence or table row would corrupt it; Obsidian puts the
      // anchor on its own line right after such blocks.
      lines.insert(b.end, '^$anchor');
    } else {
      final last = b.end - 1;
      lines[last] = '${lines[last].trimRight()} ^$anchor';
    }
    _blocks = null;
    return anchor;
  }

  void replaceLines(int start, int end, List<String> replacement) {
    lines.replaceRange(start, end, replacement);
    _blocks = null;
  }

  List<Block> _parse() {
    final out = <Block>[];
    final n = lines.length;
    var i = 0;

    int attachAnchorLine(int end) =>
        end < n && _anchorOnlyLine.hasMatch(lines[end]) ? end + 1 : end;

    String? anchorOf(int end) {
      final m = _trailingAnchor.firstMatch(lines[end - 1]);
      return m?.group(1);
    }

    while (i < n) {
      final line = lines[i];
      if (_blank.hasMatch(line)) {
        i++;
        continue;
      }

      final fence = _fence.firstMatch(line);
      if (fence != null) {
        final marker = fence.group(1)!;
        var j = i + 1;
        while (j < n && !lines[j].trimLeft().startsWith(marker)) {
          j++;
        }
        final end = attachAnchorLine(j < n ? j + 1 : n);
        out.add(
          Block(
            BlockType.code,
            i,
            end,
            anchor: end > j + 1 ? anchorOf(end) : null,
          ),
        );
        i = end;
        continue;
      }

      final heading = _heading.firstMatch(line);
      if (heading != null) {
        out.add(
          Block(
            BlockType.heading,
            i,
            i + 1,
            level: heading.group(1)!.length,
            anchor: anchorOf(i + 1),
          ),
        );
        i++;
        continue;
      }

      if (_embedLine.hasMatch(line)) {
        out.add(Block(BlockType.embed, i, i + 1, anchor: anchorOf(i + 1)));
        i++;
        continue;
      }

      if (_rule.hasMatch(line)) {
        out.add(Block(BlockType.rule, i, i + 1));
        i++;
        continue;
      }

      final item = _listItem.firstMatch(line);
      if (item != null && _indent(line) <= 3) {
        final indent = _indent(line);
        var j = i + 1;
        var lastContent = i;
        while (j < n) {
          final l = lines[j];
          if (_blank.hasMatch(l)) {
            var k = j + 1;
            while (k < n && _blank.hasMatch(lines[k])) {
              k++;
            }
            if (k < n && _indent(lines[k]) > indent) {
              j = k;
              continue;
            }
            break;
          }
          if (_indent(l) <= indent &&
              (_listItem.hasMatch(l) ||
                  _heading.hasMatch(l) ||
                  _fence.hasMatch(l) ||
                  _quote.hasMatch(l) ||
                  _rule.hasMatch(l) ||
                  _embedLine.hasMatch(l))) {
            break;
          }
          lastContent = j;
          j++;
        }
        final end = lastContent + 1;
        out.add(Block(BlockType.listItem, i, end, anchor: anchorOf(end)));
        i = end;
        continue;
      }

      if (_quote.hasMatch(line) || _table.hasMatch(line)) {
        final isQuote = _quote.hasMatch(line);
        final pattern = isQuote ? _quote : _table;
        var j = i + 1;
        while (j < n && pattern.hasMatch(lines[j])) {
          j++;
        }
        final end = isQuote ? j : attachAnchorLine(j);
        out.add(
          Block(
            isQuote ? BlockType.quote : BlockType.table,
            i,
            end,
            anchor: isQuote || end > j ? anchorOf(end) : null,
          ),
        );
        i = end;
        continue;
      }

      var j = i + 1;
      while (j < n &&
          !_blank.hasMatch(lines[j]) &&
          !_heading.hasMatch(lines[j]) &&
          !_fence.hasMatch(lines[j]) &&
          !_quote.hasMatch(lines[j]) &&
          !_embedLine.hasMatch(lines[j]) &&
          !(_listItem.hasMatch(lines[j]) && _indent(lines[j]) <= 3)) {
        j++;
      }
      out.add(Block(BlockType.paragraph, i, j, anchor: anchorOf(j)));
      i = j;
    }
    return out;
  }
}

List<Link> extractLinks(String body) => [
  for (final m in _link.allMatches(body))
    Link(
      m.group(2)!,
      anchor: m.group(3),
      label: m.group(4),
      embed: m.group(1) == '!',
    ),
];

String embedLine(String id, String title) =>
    '![[$id|${title.replaceAll(RegExp(r'[\]\|\n]'), ' ')}]]';

/// Shifts heading levels in [lines] so that [fromLevel] becomes [toLevel],
/// clamped to 1..6. Lines inside code fences are left alone.
List<String> shiftHeadings(List<String> lines, int fromLevel, int toLevel) {
  final delta = toLevel - fromLevel;
  if (delta == 0) return lines;
  var inFence = false;
  return [
    for (final line in lines)
      () {
        if (_fence.hasMatch(line)) inFence = !inFence;
        final m = inFence ? null : _heading.firstMatch(line);
        if (m == null) return line;
        final level = (m.group(1)!.length + delta).clamp(1, 6);
        return '${'#' * level}${line.substring(m.group(1)!.length)}';
      }(),
  ];
}

String stripAnchor(String line) => line.replaceFirst(_trailingAnchor, '');

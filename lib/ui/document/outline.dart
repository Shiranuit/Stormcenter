import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

/// A heading of a document, as its outline lists it.
typedef OutlineEntry = ({int block, int level, String title});

/// The headings of [doc] down to `###`, in order, each with the index of
/// its block and its title as plain text.
List<OutlineEntry> outlineOf(MarkdownDoc doc) => [
  for (final (i, b) in doc.blocks.indexed)
    if (b.type == BlockType.heading && b.level <= 3)
      (block: i, level: b.level, title: plainHeading(doc.headingTitle(b))),
];

/// [title] without its Markdown: link targets and emphasis marks go, so
/// `[[id|Label]]` reads Label and `**Why**` reads Why.
String plainHeading(String title) => title
    .replaceAllMapped(RegExp(r'!?\[\[([^\]|]+)\|([^\]]+)\]\]'), (m) => m[2]!)
    .replaceAllMapped(RegExp(r'!?\[\[([^\]]+)\]\]'), (m) => m[1]!)
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
    .replaceAll(RegExp(r'[*_`~]'), '')
    .trim();

/// A document's table of contents: its headings, the section being read
/// marked, and a click on one scrolls to it. [compact] shows a button
/// that opens the list as a menu, for a window too narrow to keep it in
/// view beside the text.
class DocumentOutline extends StatelessWidget {
  const DocumentOutline({
    super.key,
    required this.entries,
    required this.active,
    required this.onJump,
    this.compact = false,
    this.maxHeight = double.infinity,
  });

  final List<OutlineEntry> entries;

  /// The block index of the heading whose section is being read.
  final int? active;
  final void Function(int block) onJump;
  final bool compact;
  final double maxHeight;

  int get _top => entries.map((e) => e.level).reduce((a, b) => a < b ? a : b);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (compact) {
      return PopupMenuButton<int>(
        tooltip: 'Contents',
        icon: Icon(Icons.toc, color: scheme.onSurfaceVariant),
        onSelected: onJump,
        itemBuilder: (_) => [
          for (final e in entries)
            PopupMenuItem(
              value: e.block,
              height: 36,
              child: Padding(
                padding: EdgeInsets.only(left: (e.level - _top) * 14.0),
                child: Text(
                  e.title,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: e.block == active ? FontWeight.w600 : null,
                  ),
                ),
              ),
            ),
        ],
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 12, bottom: 6),
              child: Text(
                'CONTENTS',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 0.8,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            for (final e in entries) _entry(context, e),
          ],
        ),
      ),
    );
  }

  Widget _entry(BuildContext context, OutlineEntry e) {
    final scheme = Theme.of(context).colorScheme;
    final on = e.block == active;
    return InkWell(
      onTap: () => onJump(e.block),
      borderRadius: BorderRadius.circular(4),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: on ? scheme.primary : scheme.outlineVariant,
              width: 2,
            ),
          ),
        ),
        padding: EdgeInsets.fromLTRB(10 + (e.level - _top) * 12.0, 4, 6, 4),
        child: Text(
          e.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: e.level == _top ? 13 : 12.5,
            height: 1.3,
            color: on ? scheme.primary : scheme.onSurfaceVariant,
            fontWeight: on ? FontWeight.w600 : null,
          ),
        ),
      ),
    );
  }
}

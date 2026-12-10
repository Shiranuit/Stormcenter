import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

IconData kindIcon(ArtifactKind kind) => switch (kind) {
  ArtifactKind.folder => Icons.folder_outlined,
  ArtifactKind.document => Icons.notes_rounded,
  ArtifactKind.board => Icons.dashboard_outlined,
  ArtifactKind.kanban => Icons.view_kanban_outlined,
  ArtifactKind.image => Icons.image_outlined,
  ArtifactKind.pdf => Icons.picture_as_pdf_outlined,
  ArtifactKind.video => Icons.movie_outlined,
  ArtifactKind.audio => Icons.graphic_eq_rounded,
  ArtifactKind.file => Icons.insert_drive_file_outlined,
};

// ------------------------------------------------------------ built-in tags

/// Icon of a built-in tag (see [BuiltInTag]), or null for other tags.
IconData? builtInTagIcon(String tag) => switch (tag) {
  BuiltInTag.question => Icons.help_outline_rounded,
  BuiltInTag.answered => Icons.mark_chat_read_outlined,
  BuiltInTag.parked => Icons.pause_circle_outline_rounded,
  BuiltInTag.decided => Icons.check_circle_outline_rounded,
  BuiltInTag.dropped => Icons.remove_circle_outline_rounded,
  _ => null,
};

/// Default colours of the built-in tags; tags.json can still override them.
const builtInTagColors = {
  BuiltInTag.question: Color(0xFFD08700),
  BuiltInTag.answered: Color(0xFF3A9AD9),
  BuiltInTag.parked: Color(0xFF6B7FA8),
  BuiltInTag.decided: Color(0xFF2E9A5C),
  BuiltInTag.dropped: Color(0xFFC0504D),
};

/// The built-in tag that best says where [a] stands, if any. A document
/// tagged both question and answered reads as answered.
String? stateTag(Artifact a) {
  for (final t in const [
    BuiltInTag.dropped,
    BuiltInTag.decided,
    BuiltInTag.answered,
    BuiltInTag.question,
    BuiltInTag.parked,
  ]) {
    if (a.hasTag(t)) return t;
  }
  return null;
}

/// Icon for an artifact in lists: its state tag when it has one, its kind
/// otherwise.
Widget artifactIcon(Artifact a, ColorScheme scheme, {double size = 16}) {
  final state = stateTag(a);
  if (state == null) {
    return Icon(kindIcon(a.kind), size: size, color: scheme.onSurfaceVariant);
  }
  return Icon(builtInTagIcon(state), size: size, color: builtInTagColors[state]);
}

/// Name of each kind in menus and dialogs.
String kindLabel(ArtifactKind kind) => switch (kind) {
  ArtifactKind.folder => 'Folder',
  ArtifactKind.document => 'Document',
  ArtifactKind.board => 'Whiteboard',
  ArtifactKind.kanban => 'Kanban',
  ArtifactKind.image => 'Image',
  ArtifactKind.pdf => 'PDF',
  ArtifactKind.video => 'Video',
  ArtifactKind.audio => 'Audio',
  ArtifactKind.file => 'File',
};

// ------------------------------------------------------------------- tags

/// Colours offered for tags. A tag without a chosen colour gets one of these
/// picked from its name, so it looks the same every time.
const tagPalette = [
  Color(0xFFD9534F), Color(0xFFE8833A), Color(0xFFD4A017), Color(0xFF7CB342),
  Color(0xFF2E9A5C), Color(0xFF26A69A), Color(0xFF3A9AD9), Color(0xFF3F6FD8),
  Color(0xFF7E57C2), Color(0xFFB85BB5), Color(0xFFD8578C), Color(0xFF8D7B6B),
];

Color tagColor(Project project, String tag) {
  final chosen = project.tagColors[tag];
  if (chosen != null) return Color(int.parse('FF${chosen.substring(1)}', radix: 16));
  final builtIn = builtInTagColors[tag];
  if (builtIn != null) return builtIn;
  // FNV-1a: short names that differ in one letter still spread out.
  var hash = 0x811c9dc5;
  for (final unit in tag.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return tagPalette[hash % tagPalette.length];
}

String colorHex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// A tag as a coloured chip. [onTap] usually shows everything with the tag.
class TagChip extends StatelessWidget {
  const TagChip({
    super.key,
    required this.tag,
    required this.color,
    this.onTap,
    this.onDeleted,
    this.dense = false,
    this.count,
  });

  final String tag;

  /// Shown after the name, e.g. how many documents carry the tag.
  final int? count;
  final Color color;
  final VoidCallback? onTap;
  final VoidCallback? onDeleted;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = dark ? Color.lerp(color, Colors.white, 0.35)! : Color.lerp(color, Colors.black, 0.25)!;
    return Material(
      color: color.withValues(alpha: dark ? 0.22 : 0.14),
      shape: StadiumBorder(side: BorderSide(color: color.withValues(alpha: 0.45))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(dense ? 6 : 8, dense ? 1 : 3, onDeleted == null ? (dense ? 6 : 8) : 2, dense ? 1 : 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (builtInTagIcon(tag) case final icon?) ...[
                Icon(icon, size: dense ? 11 : 13, color: fg),
                const SizedBox(width: 3),
              ],
              Text(
                count == null ? '#$tag' : '#$tag $count',
                style: TextStyle(fontSize: dense ? 11 : 12, fontWeight: FontWeight.w500, color: fg),
              ),
              if (onDeleted != null)
                InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onDeleted,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(Icons.close_rounded, size: 13, color: fg),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

TextStyle? titleStyleFor(Artifact a, TextStyle? base, ColorScheme scheme) =>
    a.hasTag(BuiltInTag.dropped)
        ? base?.copyWith(
            decoration: TextDecoration.lineThrough,
            color: scheme.onSurfaceVariant,
          )
        : base;

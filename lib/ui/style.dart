import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../state/workspace.dart';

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

// ---------------------------------------------------- types and statuses

/// The icons a type or a status can name in `fields.json`.
IconData? iconNamed(String? name) => switch (name) {
  'question' => Icons.help_outline_rounded,
  'answered' => Icons.mark_chat_read_outlined,
  'leaning' => Icons.trending_up_rounded,
  'idea' => Icons.lightbulb_outline_rounded,
  'decided' => Icons.check_circle_outline_rounded,
  'parked' => Icons.pause_circle_outline_rounded,
  'dropped' => Icons.remove_circle_outline_rounded,
  'flag' => Icons.flag_outlined,
  'star' => Icons.star_outline_rounded,
  'book' => Icons.menu_book_outlined,
  'list' => Icons.list_alt_rounded,
  'source' => Icons.source_outlined,
  'person' => Icons.person_outline_rounded,
  'place' => Icons.place_outlined,
  _ => null,
};

/// `#rrggbb` as a colour, or null.
Color? hexColor(String? hex) => hex != null && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)
    ? Color(int.parse('FF${hex.substring(1)}', radix: 16))
    : null;

const _builtInSchema = ProjectSchema(types: ProjectSchema.builtInTypes);

/// The open project's types and fields (the built-in ones outside a
/// workspace).
ProjectSchema schemaOf(BuildContext context) => WorkspaceScope.maybeRead(context)?.project.schema ?? _builtInSchema;

/// Where [a] stands: its status, as its type defines it.
FieldOption? statusOf(ProjectSchema schema, Artifact a) => schema.type(a.type)?.status(a.status);

Color statusColor(FieldOption status, ColorScheme scheme) => hexColor(status.color) ?? scheme.outline;
IconData statusIcon(FieldOption status) => iconNamed(status.icon) ?? Icons.circle_outlined;

/// Icon for an artifact in lists: its status when it has one, else its
/// type's icon, else its kind's.
Widget artifactIcon(BuildContext context, Artifact a, {double size = 16}) {
  final scheme = Theme.of(context).colorScheme;
  final schema = schemaOf(context);
  if (statusOf(schema, a) case final status?) {
    return Icon(statusIcon(status), size: size, color: statusColor(status, scheme));
  }
  if (schema.type(a.type) case final t? when iconNamed(t.icon) != null) {
    return Icon(iconNamed(t.icon), size: size, color: hexColor(t.color) ?? scheme.onSurfaceVariant);
  }
  return Icon(kindIcon(a.kind), size: size, color: kindColor(a.kind) ?? scheme.onSurfaceVariant);
}

/// The colour of a kind's icon, so whiteboards, Kanbans, folders and files
/// stand out from documents (which take their status's or type's colour).
/// Null: the plain icon colour.
Color? kindColor(ArtifactKind kind) => switch (kind) {
  ArtifactKind.folder => const Color(0xFFC9A04E),
  ArtifactKind.board => const Color(0xFF3D9BE0),
  ArtifactKind.kanban => const Color(0xFF2FAE9A),
  ArtifactKind.image || ArtifactKind.pdf || ArtifactKind.video || ArtifactKind.audio || ArtifactKind.file =>
    const Color(0xFFD9785B),
  _ => null,
};

/// Looks of the built-in statuses, for places that name them directly
/// (New question, the Questions and Parked tabs).
const questionIcon = Icons.help_outline_rounded;
const questionColor = Color(0xFFD08700);
const leaningColor = Color(0xFF8E6AC8);
const parkedIcon = Icons.pause_circle_outline_rounded;
const parkedColor = Color(0xFF6B7FA8);

/// A choice in an artifact's menu that changes where it stands.
typedef StatusMove = ({String value, String label, FieldOption? to});

/// The moves open to [a], for its menus: its type's transitions from its
/// status, or making a plain document an idea. Apply one with
/// [applyStatusMove].
List<StatusMove> statusMoves(ProjectSchema schema, Artifact a) {
  if (a.kind != ArtifactKind.document) return const [];
  final type = schema.type(a.type);
  if (type == null) {
    return a.type == null ? [(value: 'type:${ProjectSchema.idea}', label: 'Make it an idea', to: null)] : const [];
  }
  return [
    for (final m in type.movesFrom(a.status))
      if (type.status(m.to) case final to?) (value: 'status:${m.to}', label: m.label, to: to),
  ];
}

IconData statusMoveIcon(StatusMove m) => m.to == null ? Icons.lightbulb_outline_rounded : statusIcon(m.to!);
Color? statusMoveColor(StatusMove m, ColorScheme scheme) => m.to == null ? null : statusColor(m.to!, scheme);

/// Applies a [statusMoves] choice; false if [value] isn't one.
bool applyStatusMove(Workspace ws, String id, String value) {
  if (value.startsWith('status:')) {
    final to = value.substring(7);
    final label = ws.project.schema.type(ws.project.artifact(id)?.type)?.status(to)?.name ?? to;
    ws.mutate(label: label, (p) => p.setStatus(id, to));
    return true;
  }
  if (value.startsWith('type:')) {
    ws.mutate(label: 'Set type', (p) => p.setFields(id, type: value.substring(5)));
    return true;
  }
  return false;
}

/// [artifact]'s status as a badge that opens the moves its type allows.
class StatusButton extends StatelessWidget {
  const StatusButton({super.key, required this.artifact});
  final Artifact artifact;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final status = statusOf(ws.project.schema, artifact);
    if (status == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<String>(
      tooltip: '',
      onSelected: (v) => applyStatusMove(ws, artifact.id, v),
      itemBuilder: (_) => [
        for (final m in statusMoves(ws.project.schema, artifact))
          PopupMenuItem(
            value: m.value,
            height: 34,
            child: Row(
              children: [
                Icon(statusMoveIcon(m), size: 16, color: statusMoveColor(m, scheme)),
                const SizedBox(width: 10),
                Text(m.label),
              ],
            ),
          ),
      ],
      child: StatusBadge(status: status, dense: false),
    );
  }
}

/// "Open", "Decided"...: a status in its colour, its meaning on hover.
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, required this.status, this.dense = true});
  final FieldOption status;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final color = statusColor(status, Theme.of(context).colorScheme);
    final badge = Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 7 : 9, vertical: dense ? 2 : 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(statusIcon(status), size: dense ? 12 : 14, color: color),
          const SizedBox(width: 3),
          Text(
            status.name,
            style: TextStyle(fontSize: dense ? 11.5 : 12.5, fontWeight: FontWeight.w600, color: color),
          ),
        ],
      ),
    );
    if (status.description == null) return badge;
    return Tooltip(
      message: '${status.name}: ${status.description}',
      waitDuration: const Duration(milliseconds: 400),
      constraints: const BoxConstraints(maxWidth: 360),
      child: badge,
    );
  }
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

/// What colours [a]'s card: its first tag, else the first of its choice
/// values (fields in the order they are defined) whose option has a
/// colour. A key naming it (`#tag` or `field:value`) and the colour.
(String, Color)? topicOf(Project project, Artifact a) {
  if (a.tags.firstOrNull case final t?) return ('#$t', tagColor(project, t));
  for (final f in project.schema.fieldsFor(a.type)) {
    if (f.kind != FieldKind.choice && f.kind != FieldKind.choices) continue;
    final v = a.fields[f.key];
    for (final value in v is List ? v : [?v]) {
      if (hexColor(f.options.where((o) => o.value == '$value').firstOrNull?.color) case final c?) {
        return ('${f.key}:$value', c);
      }
    }
  }
  return null;
}

Color tagColor(Project project, String tag) {
  if (hexColor(project.tagColors[tag]) case final chosen?) return chosen;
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
    return TagTooltip(tag: tag, child: Material(
      color: color.withValues(alpha: dark ? 0.22 : 0.14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(5),
        side: BorderSide(color: color.withValues(alpha: 0.45)),
      ),
      child: InkWell(
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(dense ? 6 : 8, dense ? 1 : 3, onDeleted == null ? (dense ? 6 : 8) : 2, dense ? 1 : 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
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
    ));
  }
}

/// Shows what [tag] means (its description) when hovering [child].
class TagTooltip extends StatelessWidget {
  const TagTooltip({super.key, required this.tag, required this.child});
  final String tag;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final description = WorkspaceScope.maybeRead(context)?.project.tagDescription(tag);
    if (description == null) return child;
    return Tooltip(
      message: '#$tag: $description',
      waitDuration: const Duration(milliseconds: 400),
      constraints: const BoxConstraints(maxWidth: 360),
      child: child,
    );
  }
}

/// [base], struck through for a status that strikes titles (dropped).
TextStyle? titleStyleFor(BuildContext context, Artifact a, TextStyle? base) =>
    statusOf(schemaOf(context), a)?.strike == true
        ? base?.copyWith(
            decoration: TextDecoration.lineThrough,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          )
        : base;

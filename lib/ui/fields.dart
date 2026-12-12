import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../state/workspace.dart';
import 'dialogs.dart';
import 'style.dart';
import 'templates.dart' show newDocumentFieldFlow;
import 'toast.dart';

// ------------------------------------------------------------------ values

/// How a field's value reads: "P1", "Combat, UI", "2027-01-31", "Yes".
String fieldText(Project project, FieldDef f, Object? value) => switch (value) {
  null => '',
  final List l => l.map((v) => f.option('$v')?.name ?? '$v').join(', '),
  final bool b => b ? 'Yes' : 'No',
  final String id when f.kind == FieldKind.link => project.artifact(id)?.title ?? id,
  final v when f.isChoice => f.option('$v')?.name ?? '$v',
  final num n => n == n.roundToDouble() ? '${n.toInt()}' : '$n',
  final v => '$v',
};

String fieldKindLabel(FieldKind kind) => switch (kind) {
  FieldKind.text => 'Text',
  FieldKind.number => 'Number',
  FieldKind.date => 'Date',
  FieldKind.choice => 'One choice',
  FieldKind.choices => 'Several choices',
  FieldKind.checkbox => 'Checkbox',
  FieldKind.link => 'Link to a document',
};

/// A small rounded label in [color] (the outline colour when null).
class _Pill extends StatelessWidget {
  const _Pill(this.text, {this.color, this.big = false});
  final String text;
  final Color? color;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.outline;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = color == null ? scheme.onSurfaceVariant : (dark ? Color.lerp(c, Colors.white, 0.35)! : Color.lerp(c, Colors.black, 0.25)!);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: big ? 8 : 6, vertical: big ? 2 : 1),
      decoration: BoxDecoration(
        color: c.withValues(alpha: color == null ? 0.08 : 0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.withValues(alpha: 0.55)),
      ),
      child: Text(text, style: TextStyle(fontSize: big ? 12.5 : 11, fontWeight: FontWeight.w500, color: fg)),
    );
  }
}

/// A field's value on a card: each option a chip in its colour, anything
/// else "Name value". What the value means shows on hover.
class FieldBadge extends StatelessWidget {
  const FieldBadge({super.key, required this.field, required this.value, this.big = false});
  final FieldDef field;
  final Object value;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final project = WorkspaceScope.maybeRead(context)?.project;
    Widget tip(String message, Widget child) => Tooltip(
      message: message,
      waitDuration: const Duration(milliseconds: 400),
      constraints: const BoxConstraints(maxWidth: 360),
      child: child,
    );
    if (field.isChoice) {
      final values = value is List ? value as List : [value];
      return Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final v in values)
            if (field.option('$v') case final o)
              tip(
                '${field.name}: ${o?.name ?? v}${o?.description == null ? '' : ' (${o!.description})'}',
                _Pill(o?.name ?? '$v', color: hexColor(o?.color), big: big),
              ),
        ],
      );
    }
    if (field.kind == FieldKind.checkbox) {
      return value == true ? tip(field.description ?? field.name, _Pill(field.name, big: big)) : const SizedBox.shrink();
    }
    final text = project == null ? '$value' : fieldText(project, field, value);
    return tip(field.description ?? field.name, _Pill('${field.name} $text', big: big));
  }
}

/// The badges of [a]'s fields shown on cards, leaving out [skip] (a
/// Kanban column's own field, which its header already says).
List<Widget> cardFieldBadges(ProjectSchema schema, Artifact a, {String? skip}) => [
  for (final f in schema.fieldsOf(a))
    if (f.onCards && f.key != skip)
      if (a.fields[f.key] case final v? when v != false && !(v is List && v.isEmpty)) FieldBadge(field: f, value: v),
];

// ------------------------------------------------------------------- panel

/// A document's type, status and fields, each editable in place.
class FieldsPanel extends StatelessWidget {
  const FieldsPanel({super.key, required this.artifact});
  final Artifact artifact;

  /// Whether [a] has a panel: every document has (its template, its
  /// fields, a field of its own to add).
  static bool shows(ProjectSchema schema, Artifact a) => a.kind == ArtifactKind.document;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final schema = ws.project.schema;
    final a = artifact;
    final type = schema.type(a.type);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PropertyRow(label: 'Template', tooltip: type?.description, child: _TypeValue(artifact: a)),
          // A question's status is in its own bar.
          if (type != null && type.statuses.isNotEmpty && !a.isQuestion)
            PropertyRow(label: 'Status', child: StatusButton(artifact: a)),
          for (final f in schema.fieldsFor(a.type))
            PropertyRow(label: f.name, tooltip: f.description, child: FieldEditor(artifact: a, field: f)),
          // Its fields of its own, after its template's: their name opens a
          // menu to edit or remove them.
          for (final f in schema.fieldsOf(a).skip(schema.fieldsFor(a.type).length))
            PropertyRow(
              label: f.name,
              tooltip: '${f.description == null ? '' : '${f.description}\n'}A field of this document only. Click to edit or remove it.',
              onLabel: (label, at) => _ownFieldMenu(label, at, a, f),
              child: FieldEditor(artifact: a, field: f),
            ),
          _TemplateActions(artifact: a),
        ],
      ),
    );
  }
}

/// Bring the document in line with its template (or make it one of a
/// template), or start a template from it.
class _TemplateActions extends StatelessWidget {
  const _TemplateActions({required this.artifact});
  final Artifact artifact;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final a = artifact;
    final own = ws.project.template(a.type);
    final style = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      textStyle: const TextStyle(fontSize: 12.5),
      foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    void apply(BuildContext button, String key) {
      final r = ws.mutate(label: 'Apply template', (p) => p.applyTemplate(a.id, key));
      if (r != null && button.mounted) {
        showToast(
          button,
          r.added.isEmpty ? 'It already follows ${ws.project.template(key)?.title ?? key}.' : 'Added ${r.added.join(', ')}.',
          duration: const Duration(seconds: 4),
        );
      }
    }

    return Wrap(
      children: [
        TextButton.icon(
          style: style,
          icon: const Icon(Icons.add_rounded, size: 15),
          label: const Text('Add a field'),
          onPressed: () => newDocumentFieldFlow(context, a),
        ),
        if (own != null)
          Builder(
            builder: (button) => TextButton.icon(
              style: style,
              icon: const Icon(Icons.auto_fix_high_outlined, size: 15),
              label: const Text('Bring in line with its template'),
              onPressed: () => apply(button, own.key),
            ),
          ),
        TextButton.icon(
          style: style,
          icon: const Icon(Icons.post_add_rounded, size: 15),
          label: const Text('Save as template…'),
          onPressed: () async {
            final name = (await promptText(context, title: 'New template from "${a.title}"', hint: 'e.g. Character', action: 'Add'))?.trim();
            if (name == null || name.isEmpty) return;
            final made = ws.mutate(label: 'Add template', (p) {
              final from = p.template(a.type);
              return p.defineTemplate(
                DocTemplate(
                  key: p.freshTemplateKey(name),
                  name: name,
                  icon: from?.icon,
                  color: from?.color,
                  // Its template's fields and rules, and its own; its values to start with.
                  fields: [
                    ...?from?.fields,
                    for (final f in a.ownFields)
                      if (from?.field(f.key) == null) f,
                  ],
                  rules: from?.rules ?? const [],
                  values: {...?from?.values, ...a.fields},
                  tags: a.tags,
                  // Its sections, emptied: the skeleton, not this document's text.
                  body: [for (final sec in templateSections(a.body)) '## ${sec.heading}\n'].join('\n'),
                ),
              );
            });
            if (made != null) ws.openTemplate(made.key);
          },
        ),
      ],
    );
  }
}

class PropertyRow extends StatelessWidget {
  const PropertyRow({super.key, required this.label, required this.child, this.tooltip, this.onLabel});
  final String label;
  final String? tooltip;
  final Widget child;

  /// A click on the label, with where it was.
  final void Function(BuildContext label, Offset at)? onLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final Widget text = onLabel == null
        ? Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant))
        : Builder(
            builder: (cell) => InkWell(
              borderRadius: BorderRadius.circular(4),
              onTapUp: (d) => onLabel!(cell, d.globalPosition),
              onTap: () {},
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant, decoration: TextDecoration.underline, decorationStyle: TextDecorationStyle.dotted),
              ),
            ),
          );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 30),
      child: Row(
        children: [
          SizedBox(
            width: 120,
            child: tooltip == null ? text : Tooltip(message: tooltip!, waitDuration: const Duration(milliseconds: 400), child: text),
          ),
          Flexible(child: Align(alignment: Alignment.centerLeft, child: child)),
        ],
      ),
    );
  }
}

/// What a value cell shows: its content, or a muted "Empty".
class PropertyCell extends StatelessWidget {
  const PropertyCell({super.key, this.child, this.onTapUp, this.onClear});
  final Widget? child;
  final void Function(TapUpDetails)? onTapUp;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTapUp: onTapUp,
            onTap: onTapUp == null ? null : () {},
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: child ?? Text('Empty', style: TextStyle(fontSize: 13, color: scheme.outline)),
            ),
          ),
        ),
        if (child != null && onClear != null)
          IconButton(
            tooltip: 'Clear',
            visualDensity: VisualDensity.compact,
            iconSize: 14,
            onPressed: onClear,
            icon: Icon(Icons.close_rounded, color: scheme.outline),
          ),
      ],
    );
  }
}

Future<String?> menuAt(BuildContext context, Offset at, List<PopupMenuEntry<String>> items) => showMenu<String>(
  context: context,
  position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
  // Wide enough for the options' descriptions.
  constraints: const BoxConstraints(minWidth: 200, maxWidth: 400),
  items: items,
);

PopupMenuItem<String> optionItem(String value, String name, {Color? color, String? description, IconData? icon}) =>
    PopupMenuItem(
      value: value,
      height: description == null ? 34 : 44,
      child: _OptionLabel(name: name, color: color, description: description, icon: icon),
    );

/// An option of a field that takes several: ticked when set.
PopupMenuItem<String> _checkedOptionItem(String value, String name, {required bool checked, Color? color, String? description}) =>
    PopupMenuItem(
      value: value,
      height: description == null ? 34 : 44,
      child: Row(
        children: [
          SizedBox(width: 22, child: checked ? const Icon(Icons.check_rounded, size: 17) : null),
          const SizedBox(width: 4),
          Flexible(child: _OptionLabel(name: name, color: color, description: description)),
        ],
      ),
    );

/// An option in a menu: its colour or icon, its name and the first line of
/// its description; hovering it shows the whole description.
class _OptionLabel extends StatelessWidget {
  const _OptionLabel({required this.name, this.color, this.description, this.icon});
  final String name;
  final Color? color;
  final String? description;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final row = Row(
      children: [
        if (icon != null)
          Icon(icon, size: 16, color: color)
        else
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: color ?? Colors.transparent,
              shape: BoxShape.circle,
              border: Border.all(color: color ?? scheme.outline),
            ),
          ),
        const SizedBox(width: 10),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name),
              if (description != null)
                Text(
                  description!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ],
    );
    final padded = description == null ? row : Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: row);
    // Two lines show most descriptions whole; a longer one shows on hover.
    if (description == null || description!.length < 110) return padded;
    return Tooltip(
      message: description,
      waitDuration: const Duration(milliseconds: 350),
      constraints: const BoxConstraints(maxWidth: 360),
      child: padded,
    );
  }
}

const _none = '\u0000none';
const _otherValue = '\u0000other';

/// Shows the type menu for [artifact] at [at] and applies the choice.
Future<void> pickTypeFlow(BuildContext context, Artifact artifact, Offset at) async {
  final ws = WorkspaceScope.read(context);
  final choice = await menuAt(context, at, [
    for (final t in ws.project.schema.types.values)
      optionItem(
        t.key,
        t.name,
        icon: iconNamed(t.icon) ?? Icons.label_outline_rounded,
        color: hexColor(t.color),
        description: t.description,
      ),
    if (artifact.type != null) const PopupMenuDivider(),
    if (artifact.type != null) optionItem(_none, 'Plain document', icon: Icons.block_rounded),
  ]);
  if (choice == null || choice == artifact.type) return;
  ws.mutate(
    label: 'Set type',
    (p) => choice == _none ? p.setFields(artifact.id, clearType: true) : p.setFields(artifact.id, type: choice),
  );
}

class _TypeValue extends StatelessWidget {
  const _TypeValue({required this.artifact});
  final Artifact artifact;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final type = ws.project.schema.type(artifact.type);
    return PropertyCell(
      onTapUp: (d) => pickTypeFlow(context, artifact, d.globalPosition),
      child: type == null
          ? Text('Plain document', style: TextStyle(fontSize: 13, color: scheme.outline))
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(iconNamed(type.icon) ?? Icons.label_outline_rounded, size: 15, color: hexColor(type.color) ?? scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Text(type.name, style: const TextStyle(fontSize: 13)),
              ],
            ),
    );
  }
}

/// One field's value on a document, edited in place.
class FieldEditor extends StatelessWidget {
  const FieldEditor({super.key, required this.artifact, required this.field});
  final Artifact artifact;
  final FieldDef field;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    return FieldValueEditor(
      field: field,
      value: artifact.fields[field.key],
      exclude: {artifact.id},
      onSet: (v) => ws.mutate(label: 'Set ${field.name}', (p) => p.setFields(artifact.id, values: {field.key: v})),
    );
  }
}

/// A field's [value] (a document's, a template's), edited in place: a menu
/// for choices, a date picker, a checkbox, a search for links (leaving out
/// [exclude]), a prompt for the rest. [onSet] gets the new value, null to
/// clear it.
class FieldValueEditor extends StatelessWidget {
  const FieldValueEditor({super.key, required this.field, required this.value, required this.onSet, this.exclude = const {}});
  final FieldDef field;
  final Object? value;
  final void Function(Object? value) onSet;
  final Set<String> exclude;

  void _set(Workspace ws, Object? value) => onSet(value);

  Future<String?> _other(BuildContext context) async {
    final text = await promptText(context, title: field.name, hint: 'A new value', action: 'Set');
    final v = text?.trim();
    return v == null || v.isEmpty ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final f = field;
    final value = this.value;
    final set = value != null && !(value is List && value.isEmpty);

    switch (f.kind) {
      case FieldKind.checkbox:
        return SizedBox(
          height: 30,
          child: Checkbox(value: value == true, onChanged: (v) => _set(ws, v == true ? true : null)),
        );
      case FieldKind.choice || FieldKind.choices:
        final many = f.kind == FieldKind.choices;
        final current = [if (value is List) ...value.map((v) => '$v') else if (value != null) '$value'];
        return PropertyCell(
          child: set ? FieldBadge(field: f, value: value, big: true) : null,
          onClear: () => _set(ws, null),
          onTapUp: (d) async {
            final choice = await menuAt(context, d.globalPosition, [
              for (final o in f.options)
                if (many)
                  _checkedOptionItem(
                    o.value,
                    o.name,
                    checked: current.contains(o.value),
                    color: hexColor(o.color),
                    description: o.description,
                  )
                else
                  optionItem(o.value, o.name, color: hexColor(o.color), description: o.description),
              for (final v in current.where((v) => f.option(v) == null))
                if (many) _checkedOptionItem(v, v, checked: true),
              if (f.open) ...[const PopupMenuDivider(), optionItem(_otherValue, 'Other value…', icon: Icons.add_rounded)],
            ]);
            if (choice == null || !context.mounted) return;
            final picked = choice == _otherValue ? await _other(context) : choice;
            if (picked == null) return;
            if (!many) return _set(ws, picked);
            _set(ws, current.contains(picked) ? (current..remove(picked)) : [...current, picked]);
          },
        );
      case FieldKind.date:
        return PropertyCell(
          child: set ? Text('$value', style: const TextStyle(fontSize: 13)) : null,
          onClear: () => _set(ws, null),
          onTapUp: (_) async {
            final picked = await showDatePicker(
              context: context,
              initialDate: DateTime.tryParse('$value') ?? DateTime.now(),
              firstDate: DateTime(1900),
              lastDate: DateTime(2200),
            );
            if (picked == null) return;
            String two(int n) => n.toString().padLeft(2, '0');
            _set(ws, '${picked.year}-${two(picked.month)}-${two(picked.day)}');
          },
        );
      case FieldKind.link:
        final target = value is String ? ws.project.artifact(value) : null;
        return PropertyCell(
          child: set
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (target != null) ...[artifactIcon(context, target, size: 15), const SizedBox(width: 6)],
                    Flexible(
                      child: Text(
                        target?.title ?? '$value (missing)',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.primary),
                      ),
                    ),
                  ],
                )
              : null,
          onClear: () => _set(ws, null),
          onTapUp: (_) async {
            if (target != null) return ws.open(target.id);
            final picked = await pickArtifact(context, title: f.name, exclude: exclude);
            if (picked != null) _set(ws, picked);
          },
        );
      case FieldKind.text || FieldKind.number:
        return PropertyCell(
          child: set ? Text(fieldText(ws.project, f, value), style: const TextStyle(fontSize: 13)) : null,
          onClear: () => _set(ws, null),
          onTapUp: (_) async {
            final text = await promptText(
              context,
              title: f.name,
              initial: set ? fieldText(ws.project, f, value) : null,
              hint: f.description,
              action: 'Set',
            );
            if (text == null) return;
            final t = text.trim();
            if (t.isEmpty) return _set(ws, null);
            if (f.kind == FieldKind.text) return _set(ws, t);
            final n = num.tryParse(t);
            n == null ? ws.onError('${f.name} takes a number') : _set(ws, n);
          },
        );
    }
  }
}

/// Picks an artifact by searching; its id, or null.
Future<String?> pickArtifact(BuildContext context, {required String title, Set<String> exclude = const {}}) {
  final ws = WorkspaceScope.read(context);
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => WorkspaceScope(
      workspace: ws,
      child: Dialog(
        alignment: const Alignment(0, -0.6),
        child: SizedBox(
          width: 560,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(dialogContext).textTheme.titleMedium),
                const SizedBox(height: 8),
                ArtifactSearch(exclude: exclude, onPick: (hit) => Navigator.pop(dialogContext, hit.artifact.id)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

// ------------------------------------------------------ fields of its own

/// The menu of [f], a field of [a]'s own: edit it, or remove it with its
/// value.
Future<void> _ownFieldMenu(BuildContext context, Offset at, Artifact a, FieldDef f) async {
  final ws = WorkspaceScope.read(context);
  final picked = await menuAt(context, at, [
    optionItem('edit', 'Edit field…', icon: Icons.edit_outlined),
    optionItem('remove', 'Remove from this document', icon: Icons.delete_outline_rounded),
  ]);
  if (!context.mounted) return;
  switch (picked) {
    case 'edit':
      final changed = await showDialog<FieldDef>(context: context, builder: (_) => _OwnFieldDialog(field: f));
      if (changed != null) ws.mutate(label: 'Edit field', (p) => p.setFields(a.id, ownFields: {f.key: changed}));
    case 'remove':
      ws.mutate(label: 'Remove field', (p) => p.setFields(a.id, ownFields: {f.key: null}));
  }
}

/// A field of a document's own: its name, what it records, its values (a
/// choice), whether it shows on cards. Its kind stays; rules are a
/// template's.
class _OwnFieldDialog extends StatefulWidget {
  const _OwnFieldDialog({required this.field});
  final FieldDef field;

  @override
  State<_OwnFieldDialog> createState() => _OwnFieldDialogState();
}

class _OwnFieldDialogState extends State<_OwnFieldDialog> {
  late final _name = TextEditingController(text: widget.field.name);
  late final _about = TextEditingController(text: widget.field.description ?? '');
  late final _values = TextEditingController(
    text: [for (final o in widget.field.options) o.description == null ? o.name : '${o.name}: ${o.description}'].join('\n'),
  );
  late var _onCards = widget.field.onCards;
  late var _open = widget.field.open;

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    _values.dispose();
    super.dispose();
  }

  static String _keyOf(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');

  /// The values, one per line as `Name` or `Name: meaning`: one already
  /// there (by name or value) keeps its value and colour.
  List<FieldOption> _options() {
    final f = widget.field;
    final out = <FieldOption>[];
    for (final line in _values.text.split('\n')) {
      final colon = line.indexOf(':');
      final name = (colon < 0 ? line : line.substring(0, colon)).trim();
      final meaning = colon < 0 ? null : line.substring(colon + 1).trim();
      if (name.isEmpty) continue;
      final old = f.options.where((o) => o.name.toLowerCase() == name.toLowerCase() || o.value == name).firstOrNull;
      final value = old?.value ?? _keyOf(name);
      if (value.isEmpty || out.any((o) => o.value == value)) continue;
      out.add(
        FieldOption(
          value,
          label: name == value ? null : name,
          description: meaning == null || meaning.isEmpty ? null : meaning,
          color: old?.color ?? colorHex(tagPalette[(f.options.length + out.length) % tagPalette.length]),
          strike: old?.strike ?? false,
        ),
      );
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.field;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text('${f.name} · ${fieldKindLabel(f.kind).toLowerCase()}'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(controller: _name, autofocus: true, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: 10),
            TextField(controller: _about, decoration: const InputDecoration(labelText: 'What it records')),
            if (f.isChoice) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _values,
                minLines: 3,
                maxLines: 10,
                decoration: const InputDecoration(labelText: 'Values', hintText: 'One per line: Name, or Name: what it means', alignLabelWithHint: true),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Other values'),
                subtitle: const Text('A value outside the list is accepted too'),
                value: _open,
                onChanged: (v) => setState(() => _open = v),
              ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('On cards'),
              subtitle: const Text('Shown on whiteboard and Kanban cards'),
              value: _onCards,
              onChanged: (v) => setState(() => _onCards = v),
            ),
            Text('A field of this document only: rules are a template\'s.', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            final about = _about.text.trim();
            Navigator.pop(
              context,
              FieldDef(
                key: f.key,
                kind: f.kind,
                label: name.isEmpty || name == f.key ? null : name,
                description: about.isEmpty ? null : about,
                options: f.isChoice ? _options() : const [],
                open: f.isChoice && _open,
                onCards: _onCards,
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

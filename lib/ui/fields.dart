import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../state/workspace.dart';
import 'dialogs.dart';
import 'filter_editor.dart' show filterPropertyIcon;
import 'style.dart';
import 'type_page.dart' show editFieldMoves, freshValue;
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
  for (final f in schema.fields.values)
    if (f.onCards && f.key != skip && f.appliesTo(a.type))
      if (a.fields[f.key] case final v? when v != false && !(v is List && v.isEmpty)) FieldBadge(field: f, value: v),
];

// ------------------------------------------------------------------- panel

/// A document's type, status and fields, each editable in place.
class FieldsPanel extends StatelessWidget {
  const FieldsPanel({super.key, required this.artifact});
  final Artifact artifact;

  /// Whether [a] has a panel: a typed document, or one that can carry
  /// fields.
  static bool shows(ProjectSchema schema, Artifact a) =>
      a.kind == ArtifactKind.document && (a.type != null || a.fields.isNotEmpty || schema.fieldsFor(null).isNotEmpty);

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
          PropertyRow(label: 'Type', tooltip: type?.description, child: _TypeValue(artifact: a)),
          // A question's status is in its own bar.
          if (type != null && type.statuses.isNotEmpty && !a.isQuestion)
            PropertyRow(label: 'Status', child: StatusButton(artifact: a)),
          for (final f in schema.fieldsFor(a.type))
            PropertyRow(label: f.name, tooltip: f.description, child: FieldEditor(artifact: a, field: f)),
          _TemplateActions(artifact: a),
        ],
      ),
    );
  }
}

/// Apply a template to the document, or start one from it.
class _TemplateActions extends StatelessWidget {
  const _TemplateActions({required this.artifact});
  final Artifact artifact;

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final a = artifact;
    final fitting = [
      for (final t in ws.project.templates)
        if (t.type == null || a.type == null || t.type == a.type) t,
    ];
    final style = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      textStyle: const TextStyle(fontSize: 12.5),
      foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Row(
      children: [
        if (fitting.isNotEmpty)
          Builder(
            builder: (button) => TextButton.icon(
              style: style,
              icon: const Icon(Icons.auto_fix_high_outlined, size: 15),
              label: const Text('Apply a template…'),
              onPressed: () async {
                final box = button.findRenderObject()! as RenderBox;
                final at = box.localToGlobal(box.size.bottomLeft(Offset.zero));
                final key = await menuAt(button, at, [
                  for (final t in fitting)
                    optionItem(t.key, t.title, icon: Icons.description_outlined, description: t.description),
                ]);
                if (key == null) return;
                final r = ws.mutate(label: 'Apply template', (p) => p.applyTemplate(a.id, key));
                if (r != null && button.mounted) {
                  showToast(
                    button,
                    r.added.isEmpty
                        ? 'It already follows ${ws.project.template(key)?.title ?? key}.'
                        : 'Added ${r.added.join(', ')}.',
                    duration: const Duration(seconds: 4),
                  );
                }
              },
            ),
          ),
        TextButton.icon(
          style: style,
          icon: const Icon(Icons.post_add_rounded, size: 15),
          label: const Text('Save as template…'),
          onPressed: () => editTemplateFlow(
            context,
            null,
            from: DocTemplate(
              key: '',
              type: a.type,
              tags: a.tags,
              // Its sections, emptied: the skeleton, not this document's text.
              body: [for (final sec in templateSections(a.body)) '## ${sec.heading}\n'].join('\n'),
            ),
          ),
        ),
      ],
    );
  }
}

class PropertyRow extends StatelessWidget {
  const PropertyRow({super.key, required this.label, required this.child, this.tooltip});
  final String label;
  final String? tooltip;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant));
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
    if (artifact.type != null) optionItem(_none, 'No type', icon: Icons.block_rounded),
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
          ? null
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

// ----------------------------------------------------- types and fields dialog

/// The project's types and fields: fields can be added, changed and
/// removed here.
Future<void> showFieldsDialog(BuildContext context) {
  final ws = WorkspaceScope.read(context);
  return showDialog<void>(
    context: context,
    builder: (_) => WorkspaceScope(workspace: ws, child: const _FieldsDialog()),
  );
}

class _FieldsDialog extends StatelessWidget {
  const _FieldsDialog();

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final schema = ws.project.schema;
    final section = TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: scheme.onSurfaceVariant);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);

    String summary(FieldDef f) => [
      fieldKindLabel(f.kind),
      if (f.isChoice) f.options.map((o) => o.name).join(', ') + (f.open ? ', …' : ''),
      if (f.types.isNotEmpty) 'for ${f.types.map((t) => schema.type(t)?.name ?? t).join(', ')}',
      if (f.onCards) 'on cards',
      if (f.transitions case final moves?) '${moves.length} move${moves.length == 1 ? '' : 's'}',
    ].join(' · ');

    return AlertDialog(
      title: const Text('Types, fields and templates'),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('FIELDS', style: section),
              const SizedBox(height: 4),
              if (schema.fields.isEmpty)
                Text('None yet. A field is a value documents can carry: a priority, a milestone, an owner…', style: muted),
              for (final f in schema.fields.values)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(f.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(summary(f), maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (f.kind == FieldKind.choice && f.options.length > 1)
                        IconButton(
                          tooltip: 'Moves between its values',
                          icon: const Icon(Icons.alt_route_rounded, size: 18),
                          onPressed: () => editFieldMoves(context, f.key),
                        ),
                      IconButton(
                        tooltip: 'Edit ${f.name}',
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => editFieldFlow(context, f),
                      ),
                      IconButton(
                        tooltip: 'Remove ${f.name}',
                        icon: const Icon(Icons.delete_outline_rounded, size: 18),
                        onPressed: () async {
                          final ok = await confirm(
                            context,
                            title: 'Remove the field "${f.name}"?',
                            message: 'Documents keep their values in their files, unshown.',
                            action: 'Remove',
                            destructive: true,
                          );
                          if (ok) ws.mutate(label: 'Remove field', (p) => p.removeField(f.key));
                        },
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: () => editFieldFlow(context, null),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add a field'),
              ),
              const SizedBox(height: 16),
              Text('TEMPLATES', style: section),
              const SizedBox(height: 4),
              if (ws.project.templates.isEmpty)
                Text('None yet. A template is the skeleton new documents of a kind start from.', style: muted),
              for (final t in ws.project.templates)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(t.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    [
                      if (t.type != null) '${schema.type(t.type)?.name ?? t.type}${t.isDefault ? ' (default)' : ''}',
                      if (t.tags.isNotEmpty) t.tags.map((x) => '#$x').join(' '),
                      if (t.sections.isNotEmpty) t.sections.join(' / '),
                      ?t.description,
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Edit ${t.title}',
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => editTemplateFlow(context, t),
                      ),
                      IconButton(
                        tooltip: 'Remove ${t.title}',
                        icon: const Icon(Icons.delete_outline_rounded, size: 18),
                        onPressed: () async {
                          final ok = await confirm(
                            context,
                            title: 'Remove the template "${t.title}"?',
                            message: 'Documents made from it stay as they are.',
                            action: 'Remove',
                            destructive: true,
                          );
                          if (ok) ws.mutate(label: 'Remove template', (p) => p.removeTemplate(t.key));
                        },
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: () => editTemplateFlow(context, null),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add a template'),
              ),
              const SizedBox(height: 16),
              Text('TYPES', style: section),
              const SizedBox(height: 4),
              for (final t in schema.types.values)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  onTap: () => openTypeFlow(context, t.key),
                  trailing: Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
                  leading: Icon(iconNamed(t.icon) ?? Icons.label_outline_rounded, color: hexColor(t.color), size: 20),
                  title: Text(t.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [for (final s in t.statuses) StatusBadge(status: s)],
                  ),
                ),
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: () => addTypeFlow(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add a type'),
              ),
            ],
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}

/// Adds a field ([field] null) or changes one, through a dialog.
/// Edits [field], or makes a new one (for documents of type [forType]
/// only, when given). Returns the field saved.
Future<FieldDef?> editFieldFlow(BuildContext context, FieldDef? field, {String? forType}) async {
  final ws = WorkspaceScope.read(context);
  final result = await showDialog<FieldDef>(
    context: context,
    builder: (_) => WorkspaceScope(workspace: ws, child: _FieldEditorDialog(field: field, forType: forType)),
  );
  if (result == null) return null;
  final ok = ws.mutate(label: field == null ? 'Add field' : 'Edit field', (p) {
    p.defineField(result);
    return true;
  });
  return ok == true ? result : null;
}

class _FieldEditorDialog extends StatefulWidget {
  const _FieldEditorDialog({this.field, this.forType});
  final FieldDef? field;
  final String? forType;

  @override
  State<_FieldEditorDialog> createState() => _FieldEditorDialogState();
}

class _FieldEditorDialogState extends State<_FieldEditorDialog> {
  late final _name = TextEditingController(text: widget.field?.name ?? '');
  late final _description = TextEditingController(text: widget.field?.description ?? '');
  late final _options = TextEditingController(
    text: [
      for (final o in widget.field?.options ?? const <FieldOption>[])
        o.description == null ? o.value : '${o.value}: ${o.description}',
    ].join('\n'),
  );
  late var _kind = widget.field?.kind ?? FieldKind.choice;
  late var _open = widget.field?.open ?? false;
  late var _onCards = widget.field?.onCards ?? true;
  late final _types = {...?widget.field?.types, if (widget.field == null) ?widget.forType};
  late final _min = TextEditingController(text: _number(widget.field?.min));
  late final _max = TextEditingController(text: _number(widget.field?.max));
  late var _whole = widget.field?.whole ?? false;
  late final _needed = {...?widget.field?.requiredIn};

  static String _number(num? n) => n == null ? '' : (n == n.roundToDouble() ? '${n.round()}' : '$n');

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _options.dispose();
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  /// The statuses the field can be needed in: those of the types it is
  /// for (every type when for every document), each value once.
  List<({String value, String name})> _statuses(Project project) {
    final seen = <String>{};
    return [
      for (final t in project.schema.types.values)
        if (_types.isEmpty || _types.contains(t.key))
          for (final st in t.statuses)
            if (seen.add(st.value)) (value: st.value, name: st.name),
    ];
  }

  static String keyOf(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^[-0-9]+|-+$'), '');

  void _submit() {
    final name = _name.text.trim();
    final key = widget.field?.key ?? keyOf(name);
    if (key.isEmpty) return;
    final old = {for (final o in widget.field?.options ?? const <FieldOption>[]) o.value: o};
    final lines = _options.text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    final options = [
      for (final (i, line) in lines.indexed)
        if (line.split(RegExp(r':\s+')) case [final value, ...final rest])
          FieldOption(
            value.trim(),
            label: old[value.trim()]?.label,
            description: rest.isEmpty ? null : rest.join(': '),
            // New options get a colour of their own.
            color: old[value.trim()]?.color ?? colorHex(tagPalette[(i * 5) % tagPalette.length]),
          ),
    ];
    final choice = _kind == FieldKind.choice || _kind == FieldKind.choices;
    final number = _kind == FieldKind.number;
    final statuses = {for (final st in _statuses(WorkspaceScope.read(context).project)) st.value};
    Navigator.pop(
      context,
      FieldDef(
        min: number ? num.tryParse(_min.text.trim()) : null,
        max: number ? num.tryParse(_max.text.trim()) : null,
        whole: number && _whole,
        // Only statuses its types still have.
        requiredIn: [for (final v in _needed) if (statuses.contains(v)) v],
        key: key,
        kind: _kind,
        label: name.isEmpty ? null : name,
        description: _description.text.trim().isEmpty ? null : _description.text.trim(),
        options: choice ? options : const [],
        open: choice && _open,
        types: _types.toList(),
        onCards: _onCards,
        // Its moves stay, less any to or from a value it no longer offers.
        transitions: _kind != FieldKind.choice
            ? null
            : switch (WorkspaceScope.read(context).project.schema.fields[key]?.transitions) {
                null => null,
                final moves => [
                  for (final m in moves)
                    if (options.any((o) => o.value == m.to) && m.from.every((v) => options.any((o) => o.value == v))) m,
                ],
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final label = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant);
    final choice = _kind == FieldKind.choice || _kind == FieldKind.choices;
    return AlertDialog(
      title: Text(widget.field == null ? 'New field' : 'Edit ${widget.field!.name}'),
      content: SizedBox(
        width: 820,
        child: SingleChildScrollView(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // What it is, then who it is for and its rules, side by side.
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _name,
                      autofocus: true,
                      decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Priority'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _description,
                      decoration: const InputDecoration(labelText: 'What it means (optional)'),
                    ),
                    const SizedBox(height: 14),
                    Text('Kind', style: label),
                    DropdownButton<FieldKind>(
                      value: _kind,
                      isExpanded: true,
                      items: [
                        for (final k in FieldKind.values) DropdownMenuItem(value: k, child: Text(fieldKindLabel(k))),
                      ],
                      // Changing the kind of a field in use would strand its values.
                      onChanged: widget.field == null ? (k) => setState(() => _kind = k ?? _kind) : null,
                    ),
                    if (choice) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: _options,
                        minLines: 3,
                        maxLines: 8,
                        decoration: const InputDecoration(
                          labelText: 'Options, one per line',
                          hintText: 'P1: this milestone\nP2: the next one',
                          alignLabelWithHint: true,
                        ),
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _open,
                        onChanged: (v) => setState(() => _open = v ?? false),
                        title: const Text('Accept other values too'),
                      ),
                    ],
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: _onCards,
                      onChanged: (v) => setState(() => _onCards = v ?? false),
                      title: const Text('Show on cards'),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 28),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('For', style: label),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        FilterChip(
                          label: const Text('Every document'),
                          selected: _types.isEmpty,
                          onSelected: (_) => setState(_types.clear),
                        ),
                        for (final t in ws.project.schema.types.values)
                          FilterChip(
                            label: Text(t.name),
                            selected: _types.contains(t.key),
                            onSelected: (on) => setState(() => on ? _types.add(t.key) : _types.remove(t.key)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text('Rules', style: label),
                    Text(
                      'Checked on every change, by you or by Claude.',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                    if (_kind == FieldKind.number) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _min,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                              decoration: const InputDecoration(labelText: 'At least', hintText: 'No lowest value', isDense: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _max,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                              decoration: const InputDecoration(labelText: 'At most', hintText: 'No highest value', isDense: true),
                            ),
                          ),
                        ],
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _whole,
                        onChanged: (v) => setState(() => _whole = v ?? false),
                        title: const Text('Whole numbers only'),
                      ),
                    ],
                    if (_kind == FieldKind.choice) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(Icons.alt_route_rounded, size: 17, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              switch (ws.project.schema.fields[widget.field?.key]?.transitions) {
                                null => 'Any value can become any other.',
                                final moves => '${moves.length} move${moves.length == 1 ? '' : 's'} drawn between its values.',
                              },
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                          TextButton(
                            // The moves are drawn on the field as saved.
                            onPressed: widget.field == null
                                ? null
                                : () async {
                                    await editFieldMoves(context, widget.field!.key);
                                    if (mounted) setState(() {});
                                  },
                            child: Text(widget.field == null ? 'Add the field first' : 'Draw the moves…'),
                          ),
                        ],
                      ),
                    ],
                    if (_statuses(ws.project) case final statuses when statuses.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text('Needs a value when the document is', style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final st in statuses)
                            FilterChip(
                              label: Text(st.name),
                              selected: _needed.contains(st.value),
                              onSelected: (on) => setState(() => on ? _needed.add(st.value) : _needed.remove(st.value)),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: Text(widget.field == null ? 'Add' : 'Save')),
      ],
    );
  }
}

/// Asks for a name, makes a type with two statuses (draft, done) and opens
/// its page.
Future<void> addTypeFlow(BuildContext context) async {
  final ws = WorkspaceScope.read(context);
  final name = (await promptText(context, title: 'New type', hint: 'e.g. Character', action: 'Add'))?.trim();
  if (name == null || name.isEmpty || !context.mounted) return;
  final key = freshValue(ws.project.schema.types.keys, name);
  ws.mutate(
    label: 'Add type',
    (p) => p.defineType(
      TypeDef(key: key, label: name, statuses: const [FieldOption('draft'), FieldOption('done')]),
    ),
  );
  if (ws.project.schema.types.containsKey(key) && context.mounted) await openTypeFlow(context, key);
}

/// The project's types as a tree: a type unfolds to its statuses, its
/// fields and its templates, a template to the fields its documents get
/// (with the values it sets). A type or template clicked opens its page
/// and unfolds; a field clicked opens its settings and rules.
class TypeList extends StatefulWidget {
  const TypeList({super.key});

  @override
  State<TypeList> createState() => _TypeListState();
}

class _TypeListState extends State<TypeList> {
  void _toggle(Workspace ws, String key) =>
      setState(() => ws.schemaOpen.contains(key) ? ws.schemaOpen.remove(key) : ws.schemaOpen.add(key));

  /// Opens a page and unfolds its row; a second click on the row of the
  /// page already open folds it.
  void _openAndToggle(Workspace ws, String key, bool isOpen, VoidCallback open) {
    if (isOpen) {
      _toggle(ws, key);
    } else {
      setState(() => ws.schemaOpen.add(key));
      open();
    }
  }

  /// The fields documents of [type] get (null: those for every document),
  /// as rows under [indent]; with [template], the values it sets.
  List<Widget> _fields(Workspace ws, String? type, double indent, {DocTemplate? template}) {
    final fields = [
      for (final f in ws.project.schema.fields.values)
        if (type == null ? f.types.isEmpty : f.appliesTo(type)) f,
    ];
    return [
      for (final f in fields)
        _SchemaRow(
          indent: indent,
          icon: filterPropertyIcon(ws.project, f.key),
          title: f.name,
          detail: [
            if (template != null) _presetLabel(ws.project, f, template.fields[f.key]) else fieldKindLabel(f.kind).toLowerCase(),
            ...f.rules,
          ].join(' · '),
          tooltip: [
            ?f.description,
            if (f.rules.isNotEmpty) 'Rules: ${f.rules.join('; ')}',
            'Click to change it and its rules.',
          ].join('\n'),
          onTap: () => editFieldFlow(context, f),
        ),
      if (template == null)
        _SchemaRow(
          indent: indent,
          icon: Icons.add_rounded,
          title: 'New field',
          muted: true,
          onTap: () => editFieldFlow(context, null, forType: type),
        ),
      if (template != null && fields.isEmpty)
        _SchemaRow(indent: indent, icon: Icons.remove_rounded, title: 'No fields yet', muted: true),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final types = ws.project.schema.types.values.toList();
    final open = ws.schemaOpen;

    List<Widget> templates(String? type, double indent) => [
      for (final tpl in templatesOf(ws.project, type)) ...[
        TemplateRow(
          template: tpl,
          indent: indent,
          expanded: open.contains('template:${tpl.key}'),
          onToggle: () => _toggle(ws, 'template:${tpl.key}'),
          onTap: () => _openAndToggle(
            ws,
            'template:${tpl.key}',
            ws.openedTemplate == tpl.key && open.contains('template:${tpl.key}'),
            () => editTemplateFlow(context, tpl),
          ),
        ),
        if (open.contains('template:${tpl.key}')) ..._fields(ws, type, indent + 22, template: tpl),
      ],
      NewTemplateButton(type: type, indent: indent),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
      children: [
        Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(
                  'TYPES AND TEMPLATES',
                  style: TextStyle(fontSize: 11.5, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () => addTypeFlow(context),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('New type'),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Text(
            'What documents are, the statuses they move through, their fields and the templates they start from. '
            'Click a type or a template to open it; a field, to set its rules.',
            style: muted,
          ),
        ),
        for (final t in types) ...[
          _SchemaRow(
            expanded: open.contains('type:${t.key}'),
            onToggle: () => _toggle(ws, 'type:${t.key}'),
            icon: iconNamed(t.icon) ?? Icons.label_outline_rounded,
            iconColor: hexColor(t.color),
            title: t.name,
            strong: true,
            detail: [
              '${t.statuses.length} status${t.statuses.length == 1 ? '' : 'es'}',
              if (templatesOf(ws.project, t.key).length case final n when n > 0) '$n template${n == 1 ? '' : 's'}',
            ].join(' · '),
            tooltip: t.description,
            selected: ws.openedType == t.key,
            onTap: () => _openAndToggle(ws, 'type:${t.key}', ws.openedType == t.key && open.contains('type:${t.key}'), () => ws.openType(t.key)),
          ),
          if (open.contains('type:${t.key}')) ...[
            _SchemaRow(
              indent: 22,
              icon: Icons.alt_route_rounded,
              title: 'Statuses',
              detail: [
                t.statuses.map((x) => x.name).join(' → '),
                t.transitions == null ? 'any move' : '${t.transitions!.length} moves',
              ].join(' · '),
              tooltip: 'Its statuses and the moves between them: click to open them.',
              onTap: () => ws.openType(t.key),
            ),
            _SchemaRow(
              indent: 22,
              expanded: open.contains('fields:${t.key}'),
              onToggle: () => _toggle(ws, 'fields:${t.key}'),
              icon: Icons.tune_rounded,
              title: 'Fields',
              detail: '${ws.project.schema.fields.values.where((f) => f.appliesTo(t.key)).length}',
              tooltip: 'What documents of this type record, and the rules on each.',
              onTap: () => _toggle(ws, 'fields:${t.key}'),
            ),
            if (open.contains('fields:${t.key}')) ..._fields(ws, t.key, 44),
            ...templates(t.key, 22),
          ],
          const SizedBox(height: 2),
        ],
        const Divider(height: 16),
        _SchemaRow(
          expanded: open.contains('type:'),
          onToggle: () => _toggle(ws, 'type:'),
          icon: Icons.description_outlined,
          title: 'Plain documents',
          strong: true,
          detail: [
            if (templatesOf(ws.project, null).length case final n when n > 0) '$n template${n == 1 ? '' : 's'}',
          ].join(),
          tooltip: 'Documents without a type: the fields every document gets, and their templates.',
          onTap: () => _toggle(ws, 'type:'),
        ),
        if (open.contains('type:')) ...[
          _SchemaRow(
            indent: 22,
            expanded: open.contains('fields:'),
            onToggle: () => _toggle(ws, 'fields:'),
            icon: Icons.tune_rounded,
            title: 'Fields',
            detail: '${ws.project.schema.fields.values.where((f) => f.types.isEmpty).length}',
            tooltip: 'The fields every document gets.',
            onTap: () => _toggle(ws, 'fields:'),
          ),
          if (open.contains('fields:')) ..._fields(ws, null, 44),
          ...templates(null, 22),
        ],
      ],
    );
  }
}

/// What a template sets [f] to, in words; "—" when it leaves it empty.
String _presetLabel(Project project, FieldDef f, Object? value) => switch (value) {
  null => '—',
  final bool b => b ? 'Yes' : 'No',
  final List<Object?> l => l.map((v) => f.option('$v')?.name ?? '$v').join(', '),
  final String v when f.kind == FieldKind.link => project.artifact(v)?.title ?? v,
  final v => f.option('$v')?.name ?? '$v',
};

/// A row of the Types and templates tree: a chevron when it folds
/// ([expanded] non-null), an icon, its title and a muted detail.
class _SchemaRow extends StatelessWidget {
  const _SchemaRow({
    required this.icon,
    required this.title,
    this.indent = 0,
    this.expanded,
    this.onToggle,
    this.iconColor,
    this.detail,
    this.tooltip,
    this.selected = false,
    this.strong = false,
    this.muted = false,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final double indent;
  final bool? expanded;
  final VoidCallback? onToggle;
  final Color? iconColor;
  final String? detail;
  final String? tooltip;
  final bool selected;
  final bool strong;
  final bool muted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final row = Material(
      color: selected ? scheme.secondaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(indent + 2, 5, 6, 5),
          child: Row(
            children: [
              SizedBox(
                width: 20,
                child: expanded == null
                    ? null
                    : InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: onToggle,
                        child: Icon(
                          expanded! ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                          size: 17,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
              ),
              Icon(icon, size: 16, color: muted ? scheme.outline : iconColor ?? scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Flexible(
                flex: 0,
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: strong ? 13.5 : 13,
                    fontWeight: strong ? FontWeight.w600 : null,
                    color: muted ? scheme.onSurfaceVariant : null,
                  ),
                ),
              ),
              if (detail != null && detail!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    detail!,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              ] else
                const Spacer(),
            ],
          ),
        ),
      ),
    );
    return tooltip == null || tooltip!.isEmpty
        ? row
        : Tooltip(message: tooltip!, waitDuration: const Duration(milliseconds: 700), child: row);
  }
}

/// The templates of type [type] (null: those without a known type), the
/// default first.
List<DocTemplate> templatesOf(Project project, String? type) => [
  for (final t in project.templates)
    if (type == null ? project.schema.type(t.type) == null : t.type == type) t,
]..sort((a, b) => (b.isDefault ? 1 : 0) - (a.isDefault ? 1 : 0));

/// Opens type [key]'s page (its statuses and moves); any dialog open over
/// the workspace closes.
Future<void> openTypeFlow(BuildContext context, String key) async {
  final ws = WorkspaceScope.read(context);
  Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
  ws.openType(key);
}

/// Opens [template]'s page; with none, first adds one (prefilled from
/// [from]) named after it, or "Untitled template". Any dialog open over
/// the workspace closes.
Future<void> editTemplateFlow(BuildContext context, DocTemplate? template, {DocTemplate? from}) async {
  final ws = WorkspaceScope.read(context);
  var key = template?.key;
  if (key == null) {
    final name = from?.name != null ? '${from!.title} (copy)' : 'Untitled template';
    key = ws.mutate(
      label: 'Add template',
      (p) => p.defineTemplate(
        DocTemplate(
          key: p.freshTemplateKey(name),
          name: name,
          description: from?.description,
          type: from?.type,
          status: from?.status,
          tags: from?.tags ?? const [],
          fields: from?.fields ?? const {},
          body: from?.body ?? '',
        ),
      ),
    )?.key;
    if (key == null) return;
  }
  if (context.mounted) Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
  ws.openTemplate(key);
}

/// A new template for documents of type [type] (none: plain documents),
/// opened on its page. The first template of a type becomes its default.
Future<void> newTemplateFor(BuildContext context, String? type) async {
  final ws = WorkspaceScope.read(context);
  final first = type != null && !ws.project.templates.any((t) => t.type == type);
  final name = type == null ? 'Untitled template' : '${ws.project.schema.type(type)?.name ?? type} template';
  final key = ws.mutate(
    label: 'Add template',
    (p) => p.defineTemplate(
      DocTemplate(key: p.freshTemplateKey(name), name: name, type: type, status: null, isDefault: first),
    ),
  )?.key;
  if (key == null) return;
  if (context.mounted) Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
  ws.openTemplate(key);
}

/// A template in a list (under its type): its name, whether it is the
/// default, what it is for; click to open it, right-click or ⋯ for the
/// rest (start a document, duplicate, default, remove).
class TemplateRow extends StatelessWidget {
  const TemplateRow({super.key, required this.template, this.indent = 0, this.expanded, this.onToggle, this.onTap});
  final DocTemplate template;
  final double indent;

  /// Whether its fields show under it, in a tree; null: no chevron.
  final bool? expanded;
  final VoidCallback? onToggle;

  /// What a click does; by default, opens its page.
  final VoidCallback? onTap;

  Future<void> _menu(BuildContext context, Offset at) async {
    final t = template;
    final ws = WorkspaceScope.read(context);
    final type = ws.project.schema.type(t.type);
    final choice = await menuAt(context, at, [
      optionItem('edit', 'Open', icon: Icons.open_in_new_rounded),
      optionItem('new', 'New document from it…', icon: Icons.note_add_outlined),
      optionItem('copy', 'Duplicate', icon: Icons.copy_rounded),
      if (type != null)
        optionItem(
          'default',
          t.isDefault ? 'Stop being the default' : 'Make it the default for ${type.name.toLowerCase()}s',
          icon: t.isDefault ? Icons.star_rounded : Icons.star_outline_rounded,
        ),
      const PopupMenuDivider(),
      optionItem('remove', 'Remove…', icon: Icons.delete_outline_rounded),
    ]);
    if (!context.mounted) return;
    switch (choice) {
      case 'edit':
        await editTemplateFlow(context, t);
      case 'new':
        await createFlow(context, template: t.key);
      case 'copy':
        await editTemplateFlow(context, null, from: t);
      case 'default':
        ws.mutate(label: 'Template default', (p) => p.defineTemplate(t.copyWith(isDefault: !t.isDefault)));
      case 'remove':
        final ok = await confirm(
          context,
          title: 'Remove the template "${t.title}"?',
          message: 'Documents made from it stay as they are.',
          action: 'Remove',
          destructive: true,
        );
        if (ok) ws.mutate(label: 'Remove template', (p) => p.removeTemplate(t.key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = template;
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final type = ws.project.schema.type(t.type);
    return Builder(
      builder: (row) => Padding(
        padding: EdgeInsets.only(left: indent),
        child: Material(
          // The template whose page is open.
          color: ws.openedTemplate == t.key ? scheme.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onTap ?? () => editTemplateFlow(context, t),
            onSecondaryTapUp: (d) => _menu(row, d.globalPosition),
            child: Padding(
              padding: EdgeInsets.fromLTRB(expanded == null ? 8 : 2, 4, 2, 4),
              child: Row(
                children: [
                  if (expanded != null)
                    SizedBox(
                      width: 20,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: onToggle,
                        child: Icon(
                          expanded! ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                          size: 17,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  Icon(Icons.description_outlined, size: 15, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Tooltip(
                      message: [
                        ?t.description,
                        if (t.tags.isNotEmpty) t.tags.map((x) => '#$x').join(' '),
                        if (t.sections.isNotEmpty) 'Sections: ${t.sections.join(' / ')}',
                      ].join('\n'),
                      waitDuration: const Duration(milliseconds: 600),
                      child: Row(
                        children: [
                          Flexible(
                            // The name before the tags, which give way first.
                            flex: 3,
                            child: Text(t.title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                          ),
                          if (t.isDefault) ...[
                            const SizedBox(width: 6),
                            Tooltip(
                              message: 'New ${type?.name.toLowerCase() ?? t.type}s start from it',
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: scheme.secondaryContainer,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text('default', style: TextStyle(fontSize: 10.5, color: scheme.onSecondaryContainer)),
                              ),
                            ),
                          ],
                          if (t.tags.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(t.tags.map((x) => '#$x').join(' '), overflow: TextOverflow.ellipsis, style: muted),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  Builder(
                    builder: (button) => IconButton(
                      tooltip: 'More',
                      visualDensity: VisualDensity.compact,
                      iconSize: 17,
                      icon: const Icon(Icons.more_horiz_rounded),
                      onPressed: () {
                        final box = button.findRenderObject()! as RenderBox;
                        _menu(button, box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small "+ New template" under a type's templates.
class NewTemplateButton extends StatelessWidget {
  const NewTemplateButton({super.key, required this.type, this.indent = 0});
  final String? type;
  final double indent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(left: indent),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: scheme.onSurfaceVariant,
            visualDensity: VisualDensity.compact,
            textStyle: const TextStyle(fontSize: 12.5),
          ),
          onPressed: () => newTemplateFor(context, type),
          icon: const Icon(Icons.add_rounded, size: 15),
          label: const Text('New template'),
        ),
      ),
    );
  }
}

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

import '../state/workspace.dart';
import 'dialogs.dart';
import 'style.dart';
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
          _Row(label: 'Type', tooltip: type?.description, child: _TypeValue(artifact: a)),
          // A question's status is in its own bar.
          if (type != null && type.statuses.isNotEmpty && !a.isQuestion)
            _Row(label: 'Status', child: StatusButton(artifact: a)),
          for (final f in schema.fieldsFor(a.type))
            _Row(label: f.name, tooltip: f.description, child: FieldEditor(artifact: a, field: f)),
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
                final key = await _menuAt(button, at, [
                  for (final t in fitting)
                    _optionItem(t.key, t.title, icon: Icons.description_outlined, description: t.description),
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

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.child, this.tooltip});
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
class _Cell extends StatelessWidget {
  const _Cell({this.child, this.onTapUp, this.onClear});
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

Future<String?> _menuAt(BuildContext context, Offset at, List<PopupMenuEntry<String>> items) => showMenu<String>(
  context: context,
  position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
  // Wide enough for the options' descriptions.
  constraints: const BoxConstraints(minWidth: 200, maxWidth: 400),
  items: items,
);

PopupMenuItem<String> _optionItem(String value, String name, {Color? color, String? description, IconData? icon}) =>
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
  final choice = await _menuAt(context, at, [
    for (final t in ws.project.schema.types.values)
      _optionItem(
        t.key,
        t.name,
        icon: iconNamed(t.icon) ?? Icons.label_outline_rounded,
        color: hexColor(t.color),
        description: t.description,
      ),
    if (artifact.type != null) const PopupMenuDivider(),
    if (artifact.type != null) _optionItem(_none, 'No type', icon: Icons.block_rounded),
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
    return _Cell(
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

/// One field's value on a document, edited in place: a menu for choices,
/// a date picker, a checkbox, a search for links, a prompt for the rest.
class FieldEditor extends StatelessWidget {
  const FieldEditor({super.key, required this.artifact, required this.field});
  final Artifact artifact;
  final FieldDef field;

  void _set(Workspace ws, Object? value) =>
      ws.mutate(label: 'Set ${field.name}', (p) => p.setFields(artifact.id, values: {field.key: value}));

  Future<String?> _other(BuildContext context) async {
    final text = await promptText(context, title: field.name, hint: 'A new value', action: 'Set');
    final v = text?.trim();
    return v == null || v.isEmpty ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final f = field;
    final value = artifact.fields[f.key];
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
        return _Cell(
          child: set ? FieldBadge(field: f, value: value, big: true) : null,
          onClear: () => _set(ws, null),
          onTapUp: (d) async {
            final choice = await _menuAt(context, d.globalPosition, [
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
                  _optionItem(o.value, o.name, color: hexColor(o.color), description: o.description),
              for (final v in current.where((v) => f.option(v) == null))
                if (many) _checkedOptionItem(v, v, checked: true),
              if (f.open) ...[const PopupMenuDivider(), _optionItem(_otherValue, 'Other value…', icon: Icons.add_rounded)],
            ]);
            if (choice == null || !context.mounted) return;
            final picked = choice == _otherValue ? await _other(context) : choice;
            if (picked == null) return;
            if (!many) return _set(ws, picked);
            _set(ws, current.contains(picked) ? (current..remove(picked)) : [...current, picked]);
          },
        );
      case FieldKind.date:
        return _Cell(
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
        return _Cell(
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
            final picked = await pickArtifact(context, title: f.name, exclude: {artifact.id});
            if (picked != null) _set(ws, picked);
          },
        );
      case FieldKind.text || FieldKind.number:
        return _Cell(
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
                  leading: Icon(iconNamed(t.icon) ?? Icons.label_outline_rounded, color: hexColor(t.color), size: 20),
                  title: Text(t.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [for (final s in t.statuses) StatusBadge(status: s)],
                  ),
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
Future<void> editFieldFlow(BuildContext context, FieldDef? field) async {
  final ws = WorkspaceScope.read(context);
  final result = await showDialog<FieldDef>(
    context: context,
    builder: (_) => WorkspaceScope(workspace: ws, child: _FieldEditorDialog(field: field)),
  );
  if (result == null) return;
  ws.mutate(label: field == null ? 'Add field' : 'Edit field', (p) => p.defineField(result));
}

class _FieldEditorDialog extends StatefulWidget {
  const _FieldEditorDialog({this.field});
  final FieldDef? field;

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
  late final _types = {...?widget.field?.types};

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _options.dispose();
    super.dispose();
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
    Navigator.pop(
      context,
      FieldDef(
        key: key,
        kind: _kind,
        label: name.isEmpty ? null : name,
        description: _description.text.trim().isEmpty ? null : _description.text.trim(),
        options: choice ? options : const [],
        open: choice && _open,
        types: _types.toList(),
        onCards: _onCards,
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
        width: 480,
        child: SingleChildScrollView(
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
              const SizedBox(height: 6),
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

/// Adds a template ([template] null; [from] prefills it) or changes one,
/// through a dialog.
Future<void> editTemplateFlow(BuildContext context, DocTemplate? template, {DocTemplate? from}) async {
  final ws = WorkspaceScope.read(context);
  final result = await showDialog<DocTemplate>(
    context: context,
    builder: (_) => WorkspaceScope(workspace: ws, child: _TemplateEditorDialog(template: template, from: from)),
  );
  if (result == null) return;
  ws.mutate(label: template == null ? 'Add template' : 'Edit template', (p) => p.defineTemplate(result));
}

class _TemplateEditorDialog extends StatefulWidget {
  const _TemplateEditorDialog({this.template, this.from});
  final DocTemplate? template;
  final DocTemplate? from;

  @override
  State<_TemplateEditorDialog> createState() => _TemplateEditorDialogState();
}

class _TemplateEditorDialogState extends State<_TemplateEditorDialog> {
  late final DocTemplate? _start = widget.template ?? widget.from;
  late final _name = TextEditingController(text: widget.template?.title ?? '');
  late final _description = TextEditingController(text: _start?.description ?? '');
  late final _tags = TextEditingController(text: _start?.tags.join(', ') ?? '');
  late final _body = TextEditingController(text: _start?.body ?? '');
  late String? _type = _start?.type;
  late String? _status = _start?.status;
  late final Map<String, Object?> _values = {...?_start?.fields};
  late bool _default = _start?.isDefault ?? false;

  /// Text fields' controllers, by field key.
  final _texts = <String, TextEditingController>{};

  @override
  void dispose() {
    for (final c in [_name, _description, _tags, _body, ..._texts.values]) {
      c.dispose();
    }
    super.dispose();
  }

  void _setType(ProjectSchema schema, String? type) => setState(() {
    _type = type;
    // A status, and the values of fields the new type doesn't have, go.
    if (schema.type(type)?.status(_status) == null) _status = null;
    final keep = {for (final f in schema.fieldsFor(type)) f.key};
    _values.removeWhere((k, _) => !keep.contains(k));
  });

  void _submit() {
    final name = _name.text.trim();
    final key = widget.template?.key ?? _FieldEditorDialogState.keyOf(name);
    if (key.isEmpty) return;
    Navigator.pop(
      context,
      DocTemplate(
        key: key,
        name: name.isEmpty ? null : name,
        description: _description.text.trim().isEmpty ? null : _description.text.trim(),
        type: _type,
        status: _type == null ? null : _status,
        tags: [for (final t in _tags.text.split(RegExp(r'[,\s]+'))) if (t.trim().isNotEmpty) t.trim().replaceFirst('#', '')],
        fields: {
          for (final e in _values.entries)
            if (e.value != null && e.value != '' && !(e.value is List && (e.value as List).isEmpty)) e.key: e.value,
        },
        body: _body.text,
        isDefault: _type != null && _default,
      ),
    );
  }

  /// An editor for [f]'s value in the template.
  Widget _fieldEditor(FieldDef f) {
    final v = _values[f.key];
    switch (f.kind) {
      case FieldKind.choice:
        final options = [...f.options.map((o) => o.value), if (v != null && !f.options.any((o) => o.value == '$v')) '$v'];
        return DropdownButton<String?>(
          value: v == null ? null : '$v',
          isExpanded: true,
          isDense: true,
          items: [
            const DropdownMenuItem(value: null, child: Text('Not set')),
            for (final o in options)
              DropdownMenuItem(value: o, child: Text(f.options.where((x) => x.value == o).firstOrNull?.name ?? o)),
          ],
          onChanged: (x) => setState(() => _values[f.key] = x),
        );
      case FieldKind.choices:
        final chosen = [for (final x in v is List ? v : const []) '$x'];
        return Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final o in f.options)
              FilterChip(
                label: Text(o.name),
                visualDensity: VisualDensity.compact,
                selected: chosen.contains(o.value),
                onSelected: (on) => setState(
                  () => _values[f.key] = on ? [...chosen, o.value] : [for (final c in chosen) if (c != o.value) c],
                ),
              ),
          ],
        );
      case FieldKind.checkbox:
        return Align(
          alignment: Alignment.centerLeft,
          child: Checkbox(value: v == true, onChanged: (x) => setState(() => _values[f.key] = x == true ? true : null)),
        );
      case FieldKind.link:
        return Text('Set on each document', style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant));
      case FieldKind.text || FieldKind.number || FieldKind.date:
        final c = _texts.putIfAbsent(f.key, () => TextEditingController(text: v == null ? '' : '$v'));
        return TextField(
          controller: c,
          decoration: InputDecoration(
            isDense: true,
            hintText: switch (f.kind) {
              FieldKind.date => 'YYYY-MM-DD',
              FieldKind.number => 'A number',
              _ => 'Not set',
            },
          ),
          onChanged: (x) {
            final t = x.trim();
            _values[f.key] = t.isEmpty ? null : (f.kind == FieldKind.number ? (num.tryParse(t) ?? t) : t);
          },
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final schema = ws.project.schema;
    final scheme = Theme.of(context).colorScheme;
    final label = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant);
    final def = schema.type(_type);
    final fields = schema.fieldsFor(_type).toList();
    Widget row(String name, Widget child, {String? tooltip}) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 130,
            child: Tooltip(message: tooltip ?? '', child: Text(name, style: label)),
          ),
          Expanded(child: child),
        ],
      ),
    );
    return AlertDialog(
      title: Text(widget.template == null ? 'New template' : 'Edit ${widget.template!.title}'),
      content: SizedBox(
        width: 760,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Mechanic'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _description,
                decoration: const InputDecoration(labelText: 'What documents made from it are for (optional)'),
              ),
              const SizedBox(height: 14),
              row(
                'Type',
                DropdownButton<String?>(
                  value: _type,
                  isExpanded: true,
                  isDense: true,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('No type')),
                    for (final t in schema.types.values) DropdownMenuItem(value: t.key, child: Text(t.name)),
                  ],
                  onChanged: (v) => _setType(schema, v),
                ),
              ),
              if (def != null && def.statuses.isNotEmpty)
                row(
                  'Starts as',
                  DropdownButton<String?>(
                    value: _status,
                    isExpanded: true,
                    isDense: true,
                    items: [
                      DropdownMenuItem(value: null, child: Text('${def.status(def.start)?.name ?? 'First status'} (the type\'s first)')),
                      for (final st in def.statuses) DropdownMenuItem(value: st.value, child: Text(st.name)),
                    ],
                    onChanged: (v) => setState(() => _status = v),
                  ),
                ),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _type != null && _default,
                onChanged: _type == null ? null : (v) => setState(() => _default = v ?? false),
                title: Text(
                  _type == null ? 'Default for its type' : 'Default for new ${def?.name.toLowerCase() ?? _type}s',
                ),
              ),
              TextField(
                controller: _tags,
                decoration: const InputDecoration(labelText: 'Tags (optional)', hintText: 'combat, mechanic'),
              ),
              if (fields.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text('FIELD VALUES', style: label.copyWith(fontSize: 11.5, letterSpacing: 0.6)),
                const SizedBox(height: 6),
                for (final f in fields) row(f.name, _fieldEditor(f), tooltip: f.description),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _body,
                minLines: 10,
                maxLines: 24,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                decoration: const InputDecoration(
                  labelText: 'Body',
                  hintText: '## What it is\n\n_One sentence._\n\n## Why\n',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: Text(widget.template == null ? 'Add' : 'Save')),
      ],
    );
  }
}

/// The Templates tab: every template, to edit, start a document from, make
/// a type's default or remove; and New template.
class TemplateList extends StatelessWidget {
  const TemplateList({super.key});

  Future<void> _menu(BuildContext context, DocTemplate t, Offset at) async {
    final ws = WorkspaceScope.read(context);
    final type = ws.project.schema.type(t.type);
    final choice = await _menuAt(context, at, [
      const PopupMenuItem(value: 'edit', height: 34, child: Text('Edit…')),
      const PopupMenuItem(value: 'new', height: 34, child: Text('New document from it…')),
      const PopupMenuItem(value: 'copy', height: 34, child: Text('Duplicate')),
      if (type != null)
        PopupMenuItem(
          value: 'default',
          height: 34,
          child: Text(t.isDefault ? 'Stop being the default' : 'Make it the default for ${type.name.toLowerCase()}s'),
        ),
      const PopupMenuDivider(),
      const PopupMenuItem(value: 'remove', height: 34, child: Text('Remove…')),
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
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final templates = ws.project.templates;
    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
      children: [
        Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(
                  'TEMPLATES',
                  style: TextStyle(fontSize: 11.5, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () => editTemplateFlow(context, null),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('New template'),
            ),
          ],
        ),
        if (templates.isEmpty)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              'A template is the skeleton a kind of document starts from: its type and status, tags, field values '
              'and text. One per type can be its default.',
              style: muted,
            ),
          ),
        for (final t in templates)
          Builder(
            builder: (row) {
              final type = ws.project.schema.type(t.type);
              return Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(6),
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => editTemplateFlow(context, t),
                  onSecondaryTapUp: (d) => _menu(row, t, d.globalPosition),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 7, 4, 7),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            iconNamed(type?.icon) ?? Icons.description_outlined,
                            size: 16,
                            color: hexColor(type?.color) ?? scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      t.title,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                                    ),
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
                                ],
                              ),
                              Text(
                                [
                                  type?.name ?? 'No type',
                                  if (t.tags.isNotEmpty) t.tags.map((x) => '#$x').join(' '),
                                ].join(' · '),
                                style: muted,
                              ),
                              if (t.description != null) Text(t.description!, style: muted),
                              if (t.sections.isNotEmpty)
                                Text('Sections: ${t.sections.join(' / ')}', style: muted, maxLines: 2, overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        ),
                        Builder(
                          builder: (button) => IconButton(
                            tooltip: 'More',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.more_horiz_rounded, size: 18),
                            onPressed: () {
                              final box = button.findRenderObject()! as RenderBox;
                              _menu(button, t, box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

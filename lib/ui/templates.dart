import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import '../state/workspace.dart';
import 'dialogs.dart';
import 'fields.dart';
import 'filter_editor.dart' show filterPropertyIcon;
import 'style.dart';
import 'toast.dart';
import 'type_page.dart';

/// The templates as a tree: each template, a kind of document, unfolds to
/// its fields (the status first) and its rules. A template clicked opens
/// its page (its name, its starting values, its text); a field, its values
/// and the rules on it; a rule, its settings.
class TemplateTree extends StatefulWidget {
  const TemplateTree({super.key});

  @override
  State<TemplateTree> createState() => _TemplateTreeState();
}

class _TemplateTreeState extends State<TemplateTree> {
  void _toggle(Workspace ws, String key) =>
      setState(() => ws.schemaOpen.contains(key) ? ws.schemaOpen.remove(key) : ws.schemaOpen.add(key));

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final open = ws.schemaOpen;
    final field = ws.openedField;
    final rule = ws.openedRule;

    Widget heading(String text, double indent) => Padding(
      padding: EdgeInsets.fromLTRB(indent + 24, 6, 0, 2),
      child: Text(text, style: TextStyle(fontSize: 10.5, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: scheme.outline)),
    );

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
              onPressed: () => newTemplateFlow(context),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('New template'),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Text(
            'Each kind of document: the fields it has (its status is one), the rules on them, and the text it starts with.',
            style: muted,
          ),
        ),
        for (final t in ws.project.templates) ...[
          SchemaRow(
            expanded: open.contains('template:${t.key}'),
            onToggle: () => _toggle(ws, 'template:${t.key}'),
            icon: iconNamed(t.icon) ?? Icons.description_outlined,
            iconColor: hexColor(t.color),
            title: t.title,
            strong: true,
            detail: [
              '${t.fields.length} field${t.fields.length == 1 ? '' : 's'}',
              if (t.rules.isNotEmpty) '${t.rules.length} rule${t.rules.length == 1 ? '' : 's'}',
            ].join(' · '),
            tooltip: t.description,
            selected: ws.openedTemplate == t.key,
            onTap: () {
              // A click opens it and unfolds it; again, on its open page, folds it.
              final key = 'template:${t.key}';
              if (ws.openedTemplate == t.key && open.contains(key)) {
                _toggle(ws, key);
              } else {
                setState(() => open.add(key));
                ws.openTemplate(t.key);
              }
            },
            onMenu: (row, at) => templateMenu(row, at, t),
          ),
          if (open.contains('template:${t.key}')) ...[
            heading('FIELDS', 22),
            for (final f in t.fields)
              SchemaRow(
                indent: 22,
                icon: filterPropertyIcon(ws.project, f.key),
                iconColor: f.key == DocTemplate.status ? hexColor(t.color) : null,
                title: f.name,
                detail: [
                  if (f.isChoice) '${f.options.length} ${f.key == DocTemplate.status ? 'status' : 'value'}${f.options.length == 1 ? '' : (f.key == DocTemplate.status ? 'es' : 's')}' else fieldKindLabel(f.kind).toLowerCase(),
                  if (t.values[f.key] case final v?) 'starts ${presetLabel(ws.project, f, v)}',
                ].join(' · '),
                tooltip: f.description,
                selected: field?.template == t.key && field?.field == f.key,
                onTap: () => ws.openField(t.key, f.key),
              ),
            SchemaRow(indent: 22, icon: Icons.add_rounded, title: 'New field', muted: true, onTap: () => newFieldFlow(context, t.key)),
            heading('RULES', 22),
            for (final r in t.rules)
              SchemaRow(
                indent: 22,
                icon: ruleIcon(r.kind),
                title: ruleText(t, r),
                selected: rule?.template == t.key && rule?.kind == r.kind && rule?.field == r.field,
                onTap: () => ws.openRule(t.key, r.kind, r.field),
              ),
            Builder(
              builder: (row) => SchemaRow(
                indent: 22,
                icon: Icons.add_rounded,
                title: 'New rule',
                muted: true,
                onTap: () => newRuleMenu(row, t),
              ),
            ),
            const SizedBox(height: 4),
          ],
          const SizedBox(height: 2),
        ],
      ],
    );
  }
}

/// The rules each field of [t] can still take, as a menu under [anchor];
/// the one picked is made and opened.
Future<void> newRuleMenu(BuildContext anchor, DocTemplate t) async {
  final ws = WorkspaceScope.read(anchor);
  final options = [
    for (final f in t.fields)
      for (final k in rulesFor(t, f)) (f, k),
  ];
  final box = anchor.findRenderObject()! as RenderBox;
  final at = box.localToGlobal(box.size.bottomLeft(Offset.zero));
  if (options.isEmpty) {
    showToast(anchor, 'Every field already has the rules it can take. Add a field first.');
    return;
  }
  final choice = await menuAt(anchor, at, [
    for (final (f, k) in options) optionItem('${k.name} ${f.key}', '${f.name}: ${ruleKindLabel(k).toLowerCase()}', icon: ruleIcon(k)),
  ]);
  if (choice == null) return;
  final [kind, key] = choice.split(' ');
  addRuleFlow(ws, t.key, RuleKind.parse(kind)!, key);
}

/// Open, start a document, duplicate or remove template [t].
Future<void> templateMenu(BuildContext context, Offset at, DocTemplate t) async {
  final ws = WorkspaceScope.read(context);
  final choice = await menuAt(context, at, [
    optionItem('open', 'Open', icon: Icons.open_in_new_rounded),
    optionItem('new', 'New ${t.title.toLowerCase()}…', icon: Icons.note_add_outlined),
    optionItem('copy', 'Duplicate', icon: Icons.copy_rounded),
    const PopupMenuDivider(),
    optionItem('remove', 'Remove…', icon: Icons.delete_outline_rounded),
  ]);
  if (!context.mounted) return;
  switch (choice) {
    case 'open':
      ws.openTemplate(t.key);
    case 'new':
      await newDocumentOf(context, t.key);
    case 'copy':
      duplicateTemplate(ws, t);
    case 'remove':
      await removeTemplateFlow(context, t);
  }
}

/// A new document of template [key] (a question asks its question).
Future<void> newDocumentOf(BuildContext context, String key) =>
    key == ProjectSchema.question ? createFlow(context, idea: key) : createFlow(context, type: key);

/// A copy of [t] under a new key, opened.
void duplicateTemplate(Workspace ws, DocTemplate t) {
  final made = ws.mutate(label: 'Duplicate template', (p) {
    final name = '${t.title} (copy)';
    return p.defineTemplate(t.copyWith(key: p.freshTemplateKey(name), name: name));
  });
  if (made != null) {
    ws.schemaOpen.add('template:${made.key}');
    ws.openTemplate(made.key);
  }
}

/// Asks, then removes [t]; its documents keep their type.
Future<void> removeTemplateFlow(BuildContext context, DocTemplate t) async {
  final ws = WorkspaceScope.read(context);
  final count = ws.project.artifacts.where((a) => a.type == t.key).length;
  final ok = await confirm(
    context,
    title: 'Remove the template "${t.title}"?',
    message: count == 0
        ? 'No document is a ${t.title.toLowerCase()}.'
        : '$count document${count == 1 ? ' is' : 's are'} a ${t.title.toLowerCase()}: they keep their status and values, shown as of an unknown template.',
    action: 'Remove',
    destructive: true,
  );
  if (!ok) return;
  if (ws.openedTemplate == t.key || ws.openedField?.template == t.key || ws.openedRule?.template == t.key) ws.closeTemplate();
  ws.closeField();
  ws.closeRule();
  ws.mutate(label: 'Remove template', (p) => p.removeTemplate(t.key));
}

/// Asks for a name and makes a template of it, with a status of two
/// (Draft, Done), then opens it.
Future<void> newTemplateFlow(BuildContext context) async {
  final ws = WorkspaceScope.read(context);
  final name = (await promptText(context, title: 'New template', hint: 'e.g. Character', action: 'Add'))?.trim();
  if (name == null || name.isEmpty || !context.mounted) return;
  final made = ws.mutate(
    label: 'Add template',
    (p) => p.defineTemplate(
      DocTemplate(
        key: p.freshTemplateKey(name),
        name: name,
        fields: [
          FieldDef(
            key: DocTemplate.status,
            kind: FieldKind.choice,
            label: 'Status',
            options: [
              FieldOption('draft', label: 'Draft', color: colorHex(tagPalette[0])),
              FieldOption('done', label: 'Done', color: colorHex(tagPalette[5 % tagPalette.length])),
            ],
          ),
        ],
      ),
    ),
  );
  if (made == null) return;
  ws.schemaOpen.add('template:${made.key}');
  ws.openTemplate(made.key);
}

/// Asks for a new field's name and kind, adds it to template [key] and
/// opens its page. A key another template has gives that field, the same
/// one: its kind and values come with it.
Future<void> newFieldFlow(BuildContext context, String key) async {
  final ws = WorkspaceScope.read(context);
  final made = await showDialog<FieldDef>(
    context: context,
    builder: (_) => WorkspaceScope(workspace: ws, child: _NewFieldDialog(template: key)),
  );
  if (made == null) return;
  saveTemplate(ws, key, 'Add field', (t) => t.copyWith(fields: [...t.fields, made]));
  if (ws.project.template(key)?.field(made.key) != null) ws.openField(key, made.key);
}

/// A new field's name and kind; the rest is set on its page.
class _NewFieldDialog extends StatefulWidget {
  const _NewFieldDialog({required this.template});
  final String template;

  @override
  State<_NewFieldDialog> createState() => _NewFieldDialogState();
}

class _NewFieldDialogState extends State<_NewFieldDialog> {
  final _name = TextEditingController();
  var _kind = FieldKind.choice;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  static String keyOf(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^[-0-9]+|-+$'), '');

  static const _about = {
    FieldKind.text: 'A line of text: an owner, a note',
    FieldKind.number: 'A number: an estimate, a cost',
    FieldKind.date: 'A day: a deadline',
    FieldKind.choice: 'One value from a list: a priority, a stage',
    FieldKind.choices: 'Several values from a list: platforms',
    FieldKind.checkbox: 'Yes or no',
    FieldKind.link: 'Another document: a milestone, a parent',
  };

  static IconData _icon(FieldKind k) => switch (k) {
    FieldKind.choice => Icons.arrow_drop_down_circle_outlined,
    FieldKind.choices => Icons.checklist_rounded,
    FieldKind.number => Icons.tag_rounded,
    FieldKind.date => Icons.event_outlined,
    FieldKind.checkbox => Icons.check_box_outlined,
    FieldKind.link => Icons.link_rounded,
    FieldKind.text => Icons.short_text_rounded,
  };

  /// Why the name can't be used, if it can't.
  String? _problem(Project project, String key) {
    if (key.isEmpty) return null;
    if (project.template(widget.template)?.field(key) != null) return 'It already has a field "$key"';
    if (ProjectSchema.reserved.contains(key) && key != DocTemplate.status) return '"$key" is taken by the document itself';
    if (key == DocTemplate.status) return 'Name the status field "Status" from an existing one, or pick another name';
    return null;
  }

  void _submit() {
    final project = WorkspaceScope.read(context).project;
    final name = _name.text.trim();
    final key = keyOf(name);
    if (key.isEmpty || _problem(project, key) != null) return;
    // The same key elsewhere is the same field: it comes as it is there.
    if (project.schema.fields[key] case final shared?) {
      Navigator.pop(context, FieldDef(key: key, kind: shared.kind, label: shared.label ?? name, description: shared.description, options: shared.options, open: shared.open, onCards: shared.onCards));
      return;
    }
    final list = _kind == FieldKind.choice || _kind == FieldKind.choices;
    Navigator.pop(
      context,
      FieldDef(
        key: key,
        kind: _kind,
        label: name,
        onCards: true,
        // Two values to start from, renamed on its page.
        options: list
            ? [
                FieldOption('option-1', label: 'Option 1', color: colorHex(tagPalette[0])),
                FieldOption('option-2', label: 'Option 2', color: colorHex(tagPalette[5 % tagPalette.length])),
              ]
            : const [],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final key = keyOf(_name.text.trim());
    final problem = _problem(ws.project, key);
    final shared = problem == null ? ws.project.schema.fields[key] : null;
    final t = ws.project.template(widget.template);
    return AlertDialog(
      title: Text('New field for ${t?.title ?? widget.template}'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(labelText: 'Name', hintText: 'e.g. Priority', errorText: problem),
            ),
            const SizedBox(height: 14),
            if (shared != null)
              Text(
                '${shared.name} is a field of ${shared.types.map((k) => ws.project.schema.type(k)?.name ?? k).join(', ')} already '
                '(${fieldKindLabel(shared.kind).toLowerCase()}): it comes with its values, the same field everywhere.',
                style: const TextStyle(fontSize: 13),
              )
            else ...[
              Text('Kind', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final k in FieldKind.values)
                    ChoiceChip(
                      avatar: Icon(_icon(k), size: 16),
                      label: Text(fieldKindLabel(k)),
                      selected: _kind == k,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _kind = k),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(_about[_kind] ?? '', style: const TextStyle(fontSize: 13)),
            ],
            const SizedBox(height: 4),
            Text('Its values, its starting value and its rules are set on its page next.', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: key.isEmpty || problem != null ? null : _submit, child: const Text('Add')),
      ],
    );
  }
}

/// What a template starts [f] at, in words.
String presetLabel(Project project, FieldDef f, Object? value) => switch (value) {
  null => '—',
  final bool b => b ? 'Yes' : 'No',
  final List<Object?> l => l.map((v) => f.option('$v')?.name ?? '$v').join(', '),
  final String v when f.kind == FieldKind.link => project.artifact(v)?.title ?? v,
  final v => f.option('$v')?.name ?? '$v',
};

/// A row of the template tree: a chevron when it folds ([expanded]
/// non-null), an icon, its title and a muted detail; [onMenu] on a right
/// click.
class SchemaRow extends StatelessWidget {
  const SchemaRow({
    super.key,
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
    this.onMenu,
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
  final void Function(BuildContext row, Offset at)? onMenu;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final row = Builder(
      builder: (row) => Material(
        color: selected ? scheme.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          onSecondaryTapUp: onMenu == null ? null : (d) => onMenu!(row, d.globalPosition),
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
                          child: Icon(expanded! ? Icons.expand_more_rounded : Icons.chevron_right_rounded, size: 17, color: scheme.onSurfaceVariant),
                        ),
                ),
                Icon(icon, size: 16, color: muted ? scheme.outline : iconColor ?? scheme.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  // The title whole when it fits in most of the row, then
                  // the detail in what is left.
                  child: LayoutBuilder(
                    builder: (context, box) => Row(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: box.maxWidth * (detail == null || detail!.isEmpty ? 1 : 0.7)),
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
                            child: Text(detail!, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (onMenu != null)
                  Builder(
                    builder: (button) => InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: () {
                        final box = button.findRenderObject()! as RenderBox;
                        onMenu!(button, box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Icon(Icons.more_horiz_rounded, size: 17, color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return tooltip == null || tooltip!.isEmpty ? row : Tooltip(message: tooltip!, waitDuration: const Duration(milliseconds: 700), child: row);
  }
}

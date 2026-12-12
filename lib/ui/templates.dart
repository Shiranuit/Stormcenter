import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import '../state/workspace.dart';
import 'dialogs.dart';
import 'field_form.dart';
import 'fields.dart';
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
    final rule = ws.openedRule;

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
            'Each kind of document. Its page holds its fields (the status is one) and the text it starts with; the rules on its fields are under it here.',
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
            detail: '${t.rules.length} rule${t.rules.length == 1 ? '' : 's'}',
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
  final made = await showFieldForm(context, template: key);
  if (made == null) return;
  final f = made.field;
  saveTemplate(
    ws,
    key,
    'Add field',
    (t) => t.copyWith(
      fields: [...t.fields, f],
      values: {...t.values, if (made.value != null) f.key: made.value},
      rules: [...t.rules, ?made.range],
    ),
  );
}

/// A field of [a]'s own, set up whole in one form, with its value here.
Future<void> newDocumentFieldFlow(BuildContext context, Artifact a) async {
  final ws = WorkspaceScope.read(context);
  final made = await showFieldForm(context, document: a);
  if (made == null) return;
  final f = made.field;
  ws.mutate(
    label: 'Add field',
    (p) => p.setFields(a.id, ownFields: {f.key: f}, values: {if (made.value != null) f.key: made.value}),
  );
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

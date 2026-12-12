import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:re_editor/re_editor.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import '../state/workspace.dart';
import 'dialogs.dart';
import 'document/markdown_view.dart';
import 'editor/markdown_editor.dart';
import 'fields.dart';
import 'style.dart';

/// A template as a page: its name and purpose, its properties (type, the
/// status it starts in, whether it is its type's default, tags, and the
/// value of each field its type has), each edited in place, and the body
/// documents made from it start with.
class TemplatePage extends StatefulWidget {
  const TemplatePage({super.key, required this.templateKey});
  final String templateKey;

  @override
  State<TemplatePage> createState() => _TemplatePageState();
}

class _TemplatePageState extends State<TemplatePage> {
  late String _key = widget.templateKey;
  final _title = TextEditingController();
  final _titleFocus = FocusNode();
  final _purpose = TextEditingController();
  final _purposeFocus = FocusNode();
  CodeLineEditingController? _body;
  final _bodyFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _titleFocus.addListener(() {
      if (!_titleFocus.hasFocus) _rename();
    });
    _purposeFocus.addListener(() {
      if (!_purposeFocus.hasFocus) _savePurpose();
    });
    _bodyFocus.addListener(() {
      if (_bodyFocus.hasFocus || _body == null) return;
      // After the focus change finishes: removing the editor while its own
      // focus listeners run breaks re_editor.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_bodyFocus.hasFocus) _closeBody(save: true);
      });
    });
    _load();
  }

  @override
  void didUpdateWidget(TemplatePage old) {
    super.didUpdateWidget(old);
    if (old.templateKey != widget.templateKey) {
      _closeBody(save: true);
      _key = widget.templateKey;
      _load();
    }
  }

  void _load() {
    final t = WorkspaceScope.read(context).project.template(_key);
    _title.text = t?.title ?? '';
    _purpose.text = t?.description ?? '';
    // A template just made: its name is the first thing to give.
    if (t != null && t.title.startsWith('Untitled template')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _titleFocus.requestFocus();
        _title.selection = TextSelection(baseOffset: 0, extentOffset: _title.text.length);
      });
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _titleFocus.dispose();
    _purpose.dispose();
    _purposeFocus.dispose();
    _body?.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  Workspace get _ws => WorkspaceScope.read(context);
  DocTemplate? get _t => _ws.project.template(_key);

  /// Saves [t] changed by [change]; one undo step named [label].
  void _save(String label, DocTemplate Function(DocTemplate t) change) {
    final t = _t;
    if (t == null) return;
    _ws.mutate(label: label, (p) => p.defineTemplate(change(t)));
  }

  /// A field for this template's documents: a new one, or one the project
  /// has that doesn't apply to its type yet (it then applies to it too).
  Future<void> _addProperty(BuildContext anchor, DocTemplate t, ProjectSchema schema) async {
    final shown = {for (final f in schema.fieldsFor(t.type)) f.key};
    final others = [
      if (t.type != null)
        for (final f in schema.fields.values)
          if (!shown.contains(f.key)) f,
    ];
    final box = anchor.findRenderObject()! as RenderBox;
    final choice = await menuAt(anchor, box.localToGlobal(box.size.bottomLeft(Offset.zero)), [
      optionItem('\u0000new', 'New field…', icon: Icons.add_rounded),
      for (final f in others) optionItem(f.key, '${f.name} (a field of ${f.types.join(', ')})', icon: Icons.tune_rounded),
    ]);
    if (choice == null || !mounted) return;
    if (choice == '\u0000new') {
      await editFieldFlow(context, null, forType: t.type);
      return;
    }
    final f = schema.fields[choice]!;
    _ws.mutate(
      label: 'Edit field',
      (p) => p.defineField(
        FieldDef(
          key: f.key,
          kind: f.kind,
          label: f.label,
          description: f.description,
          options: f.options,
          open: f.open,
          types: [...f.types, t.type!],
          onCards: f.onCards,
          transitions: f.transitions,
        ),
      ),
    );
  }

  /// Renames it. While its key still follows its name (as for a template
  /// just made), the key, its file's name, follows the new name too.
  void _rename() {
    final t = _t;
    final name = _title.text.trim();
    if (t == null || name.isEmpty || name == t.title) {
      if (name.isEmpty) _title.text = t?.title ?? '';
      return;
    }
    final followed = _slug(t.title);
    final follows = t.key == followed || RegExp('^${RegExp.escape(followed)}-[0-9]+\$').hasMatch(t.key);
    final renamed = _ws.mutate(label: 'Rename template', (p) {
      final named = p.defineTemplate(_copy(t, name: name));
      if (!follows) return named;
      final key = p.freshTemplateKey(name);
      return key == t.key || _slug(name) == followed ? named : p.renameTemplate(t.key, key);
    });
    if (renamed != null && renamed.key != _key) {
      _key = renamed.key;
      _ws.openTemplate(_key);
    }
  }

  void _savePurpose() {
    final text = _purpose.text.trim();
    if (text == (_t?.description ?? '')) return;
    _save('Edit template', (t) => _copy(t, description: text));
  }

  void _openBody(DocTemplate t) {
    setState(() => _body = CodeLineEditingController.fromText(t.body.trimRight()));
    WidgetsBinding.instance.addPostFrameCallback((_) => _bodyFocus.requestFocus());
  }

  void _closeBody({required bool save}) {
    final body = _body;
    if (body == null) return;
    if (save) {
      final text = body.text.trimRight();
      if (text != (_t?.body.trimRight() ?? '')) _save('Edit template', (t) => _copy(t, body: text.isEmpty ? '' : '$text\n'));
    }
    if (mounted) setState(() => _body = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => body.dispose());
  }

  Future<void> _pickType(BuildContext anchor, Offset at, DocTemplate t) async {
    final schema = _ws.project.schema;
    final choice = await menuAt(anchor, at, [
      for (final type in schema.types.values)
        optionItem(
          type.key,
          type.name,
          icon: iconNamed(type.icon) ?? Icons.label_outline_rounded,
          color: hexColor(type.color),
          description: type.description,
        ),
      if (t.type != null) ...[const PopupMenuDivider(), optionItem('', 'No type', icon: Icons.block_rounded)],
    ]);
    if (choice == null || choice == (t.type ?? '')) return;
    final type = choice.isEmpty ? null : choice;
    // A status, and the values of fields the new type doesn't have, go.
    final keep = {for (final f in schema.fieldsFor(type)) f.key};
    _save(
      'Set template type',
      (t) => _copy(
        t,
        type: type,
        clearType: type == null,
        status: schema.type(type)?.status(t.status) == null ? null : t.status,
        clearStatus: schema.type(type)?.status(t.status) == null,
        fields: {for (final e in t.fields.entries) if (keep.contains(e.key)) e.key: e.value},
        isDefault: type != null && t.isDefault,
      ),
    );
  }

  Future<void> _pickStatus(BuildContext anchor, Offset at, DocTemplate t, TypeDef type) async {
    final first = type.status(type.start);
    final choice = await menuAt(anchor, at, [
      optionItem('', "The type's first: ${first?.name ?? type.start}", icon: Icons.first_page_rounded),
      const PopupMenuDivider(),
      for (final st in type.statuses) optionItem(st.value, st.name, color: hexColor(st.color), description: st.description),
    ]);
    if (choice == null) return;
    _save('Set template status', (t) => _copy(t, status: choice.isEmpty ? null : choice, clearStatus: choice.isEmpty));
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final t = ws.project.template(_key);
    if (t == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('This template no longer exists.', style: TextStyle(color: scheme.onSurfaceVariant)),
            TextButton(onPressed: ws.closeTemplate, child: const Text('Back')),
          ],
        ),
      );
    }
    if (!_titleFocus.hasFocus && _title.text != t.title) _title.text = t.title;
    if (!_purposeFocus.hasFocus && _purpose.text != (t.description ?? '')) _purpose.text = t.description ?? '';
    final schema = ws.project.schema;
    final type = schema.type(t.type);
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);

    Widget action(IconData icon, String label, VoidCallback onPressed, {String? tooltip}) => Tooltip(
      message: tooltip ?? '',
      child: TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(label),
        style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant, visualDensity: VisualDensity.compact),
      ),
    );

    final properties = <Widget>[
      PropertyRow(
        label: 'Type',
        tooltip: 'What documents made from it are: an idea, a question…',
        child: Builder(
          builder: (cell) => PropertyCell(
            onTapUp: (d) => _pickType(cell, d.globalPosition, t),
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
          ),
        ),
      ),
      if (type != null && type.statuses.isNotEmpty)
        PropertyRow(
          label: 'Starts as',
          tooltip: 'The status documents made from it start in',
          child: Builder(
            builder: (cell) {
              final st = type.status(t.status);
              return PropertyCell(
                onTapUp: (d) => _pickStatus(cell, d.globalPosition, t, type),
                onClear: st == null ? null : () => _save('Set template status', (t) => _copy(t, clearStatus: true)),
                child: st == null
                    ? Text("${type.status(type.start)?.name ?? type.start} (the type's first)", style: muted)
                    : Text(st.name, style: TextStyle(fontSize: 13, color: hexColor(st.color))),
              );
            },
          ),
        ),
      if (type != null)
        PropertyRow(
          label: 'Default',
          tooltip: 'New ${type.name.toLowerCase()}s start from it when no template is named',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(
                value: t.isDefault,
                onChanged: (v) => _save('Template default', (t) => _copy(t, isDefault: v ?? false)),
              ),
              Text('New ${type.name.toLowerCase()}s start from it', style: muted),
            ],
          ),
        ),
      PropertyRow(
        label: 'Tags',
        child: Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final tag in t.tags)
              TagChip(
                tag: tag,
                color: tagColor(ws.project, tag),
                onDeleted: () => _save('Edit template', (t) => _copy(t, tags: [...t.tags]..remove(tag))),
              ),
            IconButton(
              tooltip: 'Add a tag',
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              icon: Icon(Icons.add_rounded, color: scheme.onSurfaceVariant),
              onPressed: () async {
                final tag = await pickTag(context, exclude: t.tags.toSet());
                if (tag == null || t.tags.contains(tag)) return;
                _save('Edit template', (t) => _copy(t, tags: [...t.tags, tag]));
              },
            ),
          ],
        ),
      ),
      for (final f in schema.fieldsFor(t.type))
        PropertyRow(
          label: f.name,
          tooltip: f.description,
          child: FieldValueEditor(
            field: f,
            value: t.fields[f.key],
            onSet: (v) => _save('Set ${f.name}', (t) {
              final fields = {...t.fields};
              final empty = v == null || v == '' || (v is List && v.isEmpty);
              empty ? fields.remove(f.key) : fields[f.key] = v;
              return _copy(t, fields: fields);
            }),
          ),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: Builder(
          builder: (button) => TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant, visualDensity: VisualDensity.compact),
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('Add a property'),
            onPressed: () => _addProperty(button, t, schema),
          ),
        ),
      ),
    ];

    final body = _body;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 24, 120),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Padding(
            padding: const EdgeInsets.only(left: 28, top: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (type != null) ...[
                      // Its type, to go back to: a template belongs to it.
                      InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: () => ws.openType(type.key),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(iconNamed(type.icon) ?? Icons.category_outlined, size: 14, color: hexColor(type.color) ?? scheme.onSurfaceVariant),
                              const SizedBox(width: 4),
                              Text(type.name, style: muted),
                            ],
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 14, color: scheme.onSurfaceVariant),
                    ],
                    Icon(Icons.description_outlined, size: 14, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text('Template', style: muted),
                    if (t.isDefault && type != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(6)),
                        child: Text(
                          'default for ${type.name.toLowerCase()}s',
                          style: TextStyle(fontSize: 11, color: scheme.onSecondaryContainer),
                        ),
                      ),
                    ],
                  ],
                ),
                TextField(
                  controller: _title,
                  focusNode: _titleFocus,
                  onSubmitted: (_) => _titleFocus.unfocus(),
                  textInputAction: TextInputAction.done,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    height: 1.25,
                  ),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    filled: false,
                    hintText: 'Name',
                    contentPadding: EdgeInsets.symmetric(vertical: 6),
                  ),
                ),
                TextField(
                  controller: _purpose,
                  focusNode: _purposeFocus,
                  maxLines: null,
                  onSubmitted: (_) => _purposeFocus.unfocus(),
                  textInputAction: TextInputAction.done,
                  style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    filled: false,
                    isDense: true,
                    hintText: 'What documents made from it are for',
                    contentPadding: EdgeInsets.symmetric(vertical: 4),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 2,
                  children: [
                    action(Icons.note_add_outlined, 'New document from it', () => createFlow(context, template: t.key)),
                    action(Icons.copy_rounded, 'Duplicate', () => editTemplateFlow(context, null, from: t)),
                    action(Icons.delete_outline_rounded, 'Remove', () async {
                      final ok = await confirm(
                        context,
                        title: 'Remove the template "${t.title}"?',
                        message: 'Documents made from it stay as they are.',
                        action: 'Remove',
                        destructive: true,
                      );
                      if (!ok) return;
                      ws.closeTemplate();
                      ws.mutate(label: 'Remove template', (p) => p.removeTemplate(t.key));
                    }),
                  ],
                ),
                const Divider(height: 20),
                ...properties,
                const Divider(height: 28),
                if (body != null)
                  CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.escape): () => _closeBody(save: false),
                      const SingleActivator(LogicalKeyboardKey.enter, control: true): () => _bodyFocus.unfocus(),
                    },
                    child: MarkdownEditor(
                      controller: body,
                      focusNode: _bodyFocus,
                      grow: true,
                      minLines: 6,
                      maxLines: 40,
                      reservedKeys: const [
                        SingleActivator(LogicalKeyboardKey.enter, control: true),
                        SingleActivator(LogicalKeyboardKey.escape),
                      ],
                      hint: 'Markdown. Ctrl+Enter or click away to save, Esc to cancel.',
                    ),
                  )
                else
                  MouseRegion(
                    cursor: SystemMouseCursors.text,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _openBody(t),
                      child: t.body.trim().isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text('Empty. Click to write it: ## What it is, ## Why…', style: TextStyle(color: scheme.outline)),
                            )
                          : MarkdownView(
                              source: t.body,
                              titleOf: (id) => ws.project.artifact(id)?.title,
                              onWikiLink: (id, anchor) => ws.open(id, anchor: anchor),
                            ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const _keep = Object();

/// [t] with what is given changed.
DocTemplate _copy(
  DocTemplate t, {
  String? name,
  String? description,
  String? type,
  bool clearType = false,
  String? status,
  bool clearStatus = false,
  List<String>? tags,
  Map<String, Object?>? fields,
  String? body,
  Object isDefault = _keep,
}) => DocTemplate(
  key: t.key,
  name: name ?? t.name,
  description: description ?? t.description,
  type: clearType ? null : type ?? t.type,
  status: clearStatus || clearType ? null : status ?? t.status,
  tags: tags ?? t.tags,
  fields: fields ?? t.fields,
  body: body ?? t.body,
  isDefault: isDefault == _keep ? t.isDefault : isDefault as bool,
);

String _slug(String name) =>
    name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');

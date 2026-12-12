import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:re_editor/re_editor.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import '../state/workspace.dart';
import 'dialogs.dart';
import 'document/markdown_view.dart';
import 'editor/markdown_editor.dart';
import 'fields.dart';
import 'filter_editor.dart' show filterPropertyIcon;
import 'style.dart';
import 'templates.dart';
import 'type_page.dart';

/// A template as a page: a kind of document, its name, icon, colour and
/// purpose; its fields and the rules on them (each opening its own page);
/// what new documents start with (tags and values); and the text they
/// start with. Every change is saved at once.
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

  void _save(String label, DocTemplate Function(DocTemplate t) change) => saveTemplate(_ws, _key, label, change);

  /// Renames it. Its key (what its documents name as their type) stays.
  void _rename() {
    final t = _t;
    final name = _title.text.trim();
    if (t == null || name.isEmpty || name == t.title) {
      if (name.isEmpty) _title.text = t?.title ?? '';
      return;
    }
    _save('Rename template', (t) => t.copyWith(name: name));
  }

  void _savePurpose() {
    final text = _purpose.text.trim();
    if (text == (_t?.description ?? '')) return;
    _save('Edit template', (t) => t.copyWith(description: text));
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
      if (text != (_t?.body.trimRight() ?? '')) _save('Edit template', (t) => t.copyWith(body: text.isEmpty ? '' : '$text\n'));
    }
    if (mounted) setState(() => _body = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => body.dispose());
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
    final muted = TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant);
    final count = ws.project.artifacts.where((a) => a.type == t.key).length;
    final color = hexColor(t.color);

    Widget action(IconData icon, String label, VoidCallback onPressed) => TextButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant, visualDensity: VisualDensity.compact),
    );

    // A field: its name (picked, it shows in the side panel), its kind, and
    // the value new documents start with.
    final picked = ws.openedField?.template == t.key ? ws.openedField?.field : null;
    Widget fieldRow(FieldDef f) => Container(
      margin: const EdgeInsets.symmetric(vertical: 1),
      decoration: BoxDecoration(
        color: picked == f.key ? scheme.secondaryContainer.withValues(alpha: 0.6) : null,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 190,
            child: Tooltip(
              message: f.description ?? '',
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => ws.openField(t.key, f.key),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                  child: Row(
                    children: [
                      Icon(
                        filterPropertyIcon(ws.project, f.key),
                        size: 16,
                        color: f.key == DocTemplate.status ? color ?? scheme.onSurfaceVariant : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(f.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 110,
            child: Text('${fieldKindLabel(f.kind)}${f.required ? ' · required' : ''}', overflow: TextOverflow.ellipsis, style: muted),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FieldValueEditor(
                field: f,
                value: t.values[f.key],
                onSet: (v) => _save('Set starting value', (t) {
                  final values = {...t.values};
                  final empty = v == null || v == '' || (v is List && v.isEmpty);
                  empty ? values.remove(f.key) : values[f.key] = v;
                  return t.copyWith(values: values);
                }),
              ),
            ),
          ),
          IconButton(
            tooltip: picked == f.key ? 'Close' : 'Edit in the side panel',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            icon: Icon(picked == f.key ? Icons.close_rounded : Icons.tune_rounded, color: scheme.onSurfaceVariant),
            onPressed: () => picked == f.key ? ws.closeField() : ws.openField(t.key, f.key),
          ),
        ],
      ),
    );

    final body = _body;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 24, 120),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Padding(
            padding: const EdgeInsets.only(left: 28, top: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.description_outlined, size: 14, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text('Template · $count document${count == 1 ? '' : 's'}', style: muted),
                  ],
                ),
                Row(
                  children: [
                    Builder(
                      builder: (anchor) => IconButton(
                        tooltip: 'Its icon',
                        icon: Icon(iconNamed(t.icon) ?? Icons.description_outlined, size: 26, color: color ?? scheme.onSurfaceVariant),
                        onPressed: () async {
                          final icon = await pickIconName(anchor, current: t.icon, color: color);
                          if (icon != null) _save('Template icon', (t) => t.copyWith(icon: icon));
                        },
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: TextField(
                        controller: _title,
                        focusNode: _titleFocus,
                        onSubmitted: (_) => _titleFocus.unfocus(),
                        textInputAction: TextInputAction.done,
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4, height: 1.25),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          filled: false,
                          hintText: 'Name',
                          contentPadding: EdgeInsets.symmetric(vertical: 6),
                        ),
                      ),
                    ),
                  ],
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
                    hintText: 'What documents of it are',
                    contentPadding: EdgeInsets.symmetric(vertical: 4),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Text('Colour', style: muted),
                    const SizedBox(width: 10),
                    Flexible(
                      child: ColorSwatches(
                        selected: t.color,
                        onPick: (hex) => _save('Template colour', (t) => t.copyWith(color: hex, clearColor: hex == null)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 2,
                  children: [
                    action(Icons.note_add_outlined, 'New ${t.title.toLowerCase()}', () => newDocumentOf(context, t.key)),
                    action(Icons.copy_rounded, 'Duplicate', () => duplicateTemplate(ws, t)),
                    action(Icons.delete_outline_rounded, 'Remove', () => removeTemplateFlow(context, t)),
                  ],
                ),
                const Divider(height: 24),

                pageSection(
                  context,
                  'FIELDS',
                  'What its documents record, and what a new ${t.title.toLowerCase()} starts with. The status is where one stands. Click a field to edit it, with its values, in the side panel; its rules are under the template in the tree.',
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 190,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                          child: Row(
                            children: [
                              Icon(Icons.sell_outlined, size: 16, color: scheme.onSurfaceVariant),
                              const SizedBox(width: 8),
                              const Text('Tags', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(width: 110, child: Text('Tags', style: muted)),
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final tag in t.tags)
                              TagChip(
                                tag: tag,
                                color: tagColor(ws.project, tag),
                                onDeleted: () => _save('Edit template', (t) => t.copyWith(tags: [...t.tags]..remove(tag))),
                              ),
                            IconButton(
                              tooltip: 'Add a tag',
                              visualDensity: VisualDensity.compact,
                              iconSize: 16,
                              icon: Icon(Icons.add_rounded, color: scheme.onSurfaceVariant),
                              onPressed: () async {
                                final tag = await pickTag(context, exclude: t.tags.toSet());
                                if (tag == null || t.tags.contains(tag)) return;
                                _save('Edit template', (t) => t.copyWith(tags: [...t.tags, tag]));
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                for (final f in t.effectiveFields.values) fieldRow(f),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant, visualDensity: VisualDensity.compact),
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Add a field'),
                    onPressed: () => newFieldFlow(context, t.key),
                  ),
                ),
                const Divider(height: 28),

                pageSection(context, 'TEXT', 'The text a new ${t.title.toLowerCase()} starts with, usually its ## sections.'),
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

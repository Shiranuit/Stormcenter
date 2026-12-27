import 'package:material_ui/material_ui.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

import '../state/workspace.dart';
import 'fields.dart';
import 'style.dart';

/// What [showFieldForm] gives back: the field, the value it starts with
/// (a template's) or holds (a document's own), and its range (a template's
/// number field).
typedef FieldFormResult = ({FieldDef field, Object? value, FieldRule? range});

/// A field set up whole in one place: its name, what it records, its kind,
/// its values (a choice), its range and whether it is required (a
/// template's), and its starting value (a template's) or its value (a
/// document's own). [template] or [document] says whose it is; [editing]
/// is the field to change (its kind then stays).
Future<FieldFormResult?> showFieldForm(BuildContext context, {String? template, Artifact? document, FieldDef? editing}) {
  final ws = WorkspaceScope.read(context);
  return showDialog<FieldFormResult>(
    context: context,
    builder: (_) => WorkspaceScope(
      workspace: ws,
      child: _FieldForm(template: template, document: document, editing: editing),
    ),
  );
}

/// [name] as a field key: lowercase words joined by `-`.
String fieldKeyOf(String name) =>
    name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^[-0-9]+|-+$'), '');

class _FieldForm extends StatefulWidget {
  const _FieldForm({this.template, this.document, this.editing});
  final String? template;
  final Artifact? document;
  final FieldDef? editing;

  @override
  State<_FieldForm> createState() => _FieldFormState();
}

/// A value being edited: its name and what it means; [value] and [color]
/// kept from the field it came from.
class _Row {
  _Row({String name = '', String meaning = '', this.value, this.color, this.strike = false})
    : name = TextEditingController(text: name),
      meaning = TextEditingController(text: meaning);
  final TextEditingController name;
  final TextEditingController meaning;
  final String? value;
  String? color;
  final bool strike;

  void dispose() {
    name.dispose();
    meaning.dispose();
  }
}

class _FieldFormState extends State<_FieldForm> {
  late final _name = TextEditingController(text: widget.editing?.name ?? '');
  late final _about = TextEditingController(text: widget.editing?.description ?? '');
  final _min = TextEditingController();
  final _max = TextEditingController();
  late var _kind = widget.editing?.kind ?? FieldKind.choice;
  late var _open = widget.editing?.open ?? false;
  late var _onCards = widget.editing?.onCards ?? true;
  late var _required = widget.editing?.required ?? false;
  var _whole = false;
  Object? _value;
  final _rows = <_Row>[];

  /// The key another template or document already has, whose field this
  /// one then is.
  String? _sharedKey;

  bool get _forTemplate => widget.template != null;
  bool get _isList => _kind == FieldKind.choice || _kind == FieldKind.choices;

  @override
  void initState() {
    super.initState();
    final f = widget.editing;
    if (f != null) {
      _rows.addAll([
        for (final o in f.options) _Row(name: o.name, meaning: o.description ?? '', value: o.value, color: o.color, strike: o.strike),
      ]);
      final doc = widget.document;
      if (doc != null) _value = doc.fields[f.key];
    } else {
      _addRow('Option 1');
      _addRow('Option 2');
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _about, _min, _max]) {
      c.dispose();
    }
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _addRow([String name = '']) =>
      _rows.add(_Row(name: name, color: colorHex(tagPalette[(_rows.length * 5) % tagPalette.length])));

  /// The values as written: empty rows left out, each with a value of its
  /// own (kept from before, else from its name).
  List<FieldOption> _options() {
    final out = <FieldOption>[];
    for (final r in _rows) {
      final name = r.name.text.trim();
      if (name.isEmpty) continue;
      final value = r.value ?? fieldKeyOf(name);
      if (value.isEmpty || out.any((o) => o.value == value)) continue;
      final meaning = r.meaning.text.trim();
      out.add(
        FieldOption(
          value,
          label: name == value ? null : name,
          description: meaning.isEmpty ? null : meaning,
          color: r.color,
          strike: r.strike,
        ),
      );
    }
    return out;
  }

  String get _key => widget.editing?.key ?? fieldKeyOf(_name.text.trim());

  /// The field as the form has it now.
  FieldDef _field() {
    final name = _name.text.trim();
    final about = _about.text.trim();
    return FieldDef(
      key: _key,
      kind: _kind,
      label: name.isEmpty || name == _key ? null : name,
      description: about.isEmpty ? null : about,
      options: _isList ? _options() : const [],
      open: _isList && _open,
      onCards: _onCards,
      required: _forTemplate && _required,
    );
  }

  /// Why the name can't be used, if it can't.
  String? _problem(Project project) {
    if (widget.editing != null) return null;
    final key = _key;
    if (key.isEmpty) return null;
    final doc = widget.document;
    if (project.template(widget.template ?? doc?.type)?.field(key) != null) {
      return doc == null ? 'It already has a field "$key"' : 'Its template has a field "$key"';
    }
    if (doc != null && doc.ownFields.any((f) => f.key == key)) return 'It already has a field "$key"';
    if (key == DocTemplate.status) return 'Pick another name: a template has one status';
    if (ProjectSchema.reserved.contains(key)) return '"$key" is taken by the document itself';
    return null;
  }

  /// A name that another template or document has: the form takes that
  /// field's kind and values (the same field everywhere).
  void _nameChanged(Project project) {
    if (widget.editing != null) return setState(() {});
    final key = _key;
    final shared = _problem(project) == null ? project.schema.fields[key] : null;
    if (shared != null && _sharedKey != key) {
      _sharedKey = key;
      _kind = shared.kind;
      _open = shared.open;
      for (final r in _rows) {
        r.dispose();
      }
      _rows
        ..clear()
        ..addAll([
          for (final o in shared.options) _Row(name: o.name, meaning: o.description ?? '', value: o.value, color: o.color, strike: o.strike),
        ]);
      if (_about.text.trim().isEmpty && shared.description != null) _about.text = shared.description!;
    } else if (shared == null && _sharedKey != null) {
      _sharedKey = null;
    }
    setState(() {});
  }

  bool _blank(Object? v) => v == null || (v is String && v.trim().isEmpty) || (v is List && v.isEmpty);

  /// Why it can't be saved yet, if it can't.
  String? _blocker(Project project) {
    if (_key.isEmpty) return 'Give it a name';
    if (_problem(project) case final p?) return p;
    if (_isList && _options().isEmpty && !_open) return 'Give it a value, or accept others';
    final min = num.tryParse(_min.text.trim()), max = num.tryParse(_max.text.trim());
    if (min != null && max != null && min > max) return 'The lowest is above the highest';
    if (_forTemplate && _required && _blank(_value)) return 'Required: give it a starting value';
    return null;
  }

  void _submit() {
    final project = WorkspaceScope.read(context).project;
    if (_blocker(project) != null) return;
    final f = _field();
    final min = num.tryParse(_min.text.trim()), max = num.tryParse(_max.text.trim());
    final range = _forTemplate && _kind == FieldKind.number && (min != null || max != null || _whole)
        ? FieldRule(kind: RuleKind.range, field: f.key, min: min, max: max, whole: _whole)
        : null;
    // A value no longer offered isn't kept.
    var value = _value;
    if (f.kind == FieldKind.choice && value is String && !f.open && f.option(value) == null) value = null;
    if (value is List) value = [for (final v in value) if (f.open || f.option('$v') != null) v];
    Navigator.pop(context, (field: f, value: _blank(value) ? null : value, range: range));
  }

  static const _about0 = {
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

  Widget _label(String text) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
    );
  }

  Widget _valueRow(_Row r) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          // Its colour: a click takes the next one.
          InkWell(
            customBorder: const CircleBorder(),
            onTap: () => setState(() {
              final at = tagPalette.indexWhere((c) => colorHex(c) == r.color);
              r.color = colorHex(tagPalette[(at + 1) % tagPalette.length]);
            }),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: hexColor(r.color) ?? scheme.outline, shape: BoxShape.circle),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            flex: 2,
            child: TextField(
              controller: r.name,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(isDense: true, hintText: 'Value'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: TextField(
              controller: r.meaning,
              decoration: const InputDecoration(isDense: true, hintText: 'What it means (optional)'),
            ),
          ),
          IconButton(
            tooltip: 'Remove this value',
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            icon: Icon(Icons.close_rounded, color: scheme.outline),
            onPressed: () => setState(() {
              _rows.remove(r);
              r.dispose();
            }),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ws = WorkspaceScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final small = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final doc = widget.document;
    final t = ws.project.template(widget.template);
    final editing = widget.editing;
    final problem = _problem(ws.project);
    final shared = editing == null && problem == null ? ws.project.schema.fields[_key] : null;
    final blocker = _blocker(ws.project);
    final f = _field();
    final whose = doc == null ? (t?.title ?? widget.template ?? '') : '"${doc.title}"';
    return AlertDialog(
      title: Text(editing == null ? 'New field for $whose' : '${editing.name} · ${fieldKindLabel(editing.kind).toLowerCase()}'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                autofocus: true,
                onChanged: (_) => _nameChanged(ws.project),
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(labelText: 'Name', hintText: 'e.g. Priority', errorText: problem),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _about,
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'What it records', hintText: 'Shown on hover, and to AI agents'),
              ),
              if (editing == null) ...[
                _label('Kind'),
                if (shared != null)
                  Text(
                    '${shared.name} is a field of ${shared.types.isEmpty ? 'other documents' : shared.types.map((k) => ws.project.schema.type(k)?.name ?? k).join(', ')} already '
                    '(${fieldKindLabel(shared.kind).toLowerCase()}): it is the same field everywhere, so it keeps its kind and comes with its values.',
                    style: const TextStyle(fontSize: 13),
                  )
                else ...[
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
                          onSelected: (_) => setState(() {
                            _kind = k;
                            _value = null;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(_about0[_kind] ?? '', style: const TextStyle(fontSize: 13)),
                ],
              ],
              if (_isList) ...[
                _label('Values'),
                for (final r in _rows) _valueRow(r),
                Row(
                  children: [
                    TextButton.icon(
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('Add a value'),
                      onPressed: () => setState(() => _addRow()),
                    ),
                    const Spacer(),
                    Text('Other values too', style: small),
                    Switch(value: _open, onChanged: (v) => setState(() => _open = v)),
                  ],
                ),
              ],
              if (_forTemplate && _kind == FieldKind.number) ...[
                _label('Range'),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _min,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(isDense: true, labelText: 'Lowest', hintText: 'none'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _max,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(isDense: true, labelText: 'Highest', hintText: 'none'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text('Whole numbers', style: small),
                    Switch(value: _whole, onChanged: (v) => setState(() => _whole = v)),
                  ],
                ),
              ],
              _label(_forTemplate ? 'New documents start with' : (editing == null ? 'Its value here' : 'Its value')),
              Row(
                children: [
                  Flexible(
                    child: FieldValueEditor(
                      key: ValueKey('${f.kind} ${f.options.map((o) => o.value).join(',')}'),
                      field: f,
                      value: _value,
                      onSet: (v) => setState(() => _value = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(child: Text('On cards: shown on whiteboard and Kanban cards', style: small)),
                  Switch(value: _onCards, onChanged: (v) => setState(() => _onCards = v)),
                ],
              ),
              if (_forTemplate)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Required: never empty. Documents start with the value above and can\'t clear it, so a value with moves changes only by them.',
                        style: small,
                      ),
                    ),
                    Switch(value: _required, onChanged: (v) => setState(() => _required = v)),
                  ],
                ),
              const SizedBox(height: 8),
              Text(
                _forTemplate
                    ? 'Rules on it (moves between its values, statuses that need it) are added under the template in the tree.'
                    : 'A field of this document only, beside its template\'s. Rules are a template\'s.',
                style: small,
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (blocker != null && _key.isNotEmpty)
          Padding(padding: const EdgeInsets.only(right: 8), child: Text(blocker, style: TextStyle(fontSize: 12, color: scheme.error))),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: blocker == null ? _submit : null, child: Text(editing == null ? 'Add' : 'Save')),
      ],
    );
  }
}

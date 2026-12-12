import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'schema.dart';

/// A kind of document, kept as `templates/<key>.md`: what it is called
/// (name, icon, colour), the fields its documents carry (its status is
/// one, a choice), the values they start with, the rules on those fields,
/// its tags and the skeleton of its text. A document of it names it as its
/// `type`.
///
/// ```markdown
/// ---
/// name: "Mechanic"
/// description: "Something the player does."
/// icon: "bolt"
/// fields: {"status": {"type": "choice", "options": ["proposal", "decided"]}, "priority": {"type": "choice", "options": ["P1", "P2"]}}
/// values: {"status": "proposal", "priority": "P2"}
/// rules: [{"rule": "moves", "field": "status", "moves": [{"from": ["proposal"], "to": "decided", "label": "Decide"}]}]
/// tags: ["mechanic"]
/// ---
/// ## What the player does
/// ```
class DocTemplate {
  const DocTemplate({
    required this.key,
    this.name,
    this.description,
    this.icon,
    this.color,
    this.fields = const [],
    this.values = const {},
    this.rules = const [],
    this.tags = const [],
    this.body = '',
    this.legacy,
  });

  /// Its file name, and the `type` of its documents: lowercase words
  /// joined by `-`.
  final String key;
  final String? name;

  /// What documents of it are.
  final String? description;

  /// An icon name the app knows, and a colour (`#rrggbb`).
  final String? icon;
  final String? color;

  /// The fields its documents carry, in order; `status` among them is
  /// where a document stands. Rules live apart, in [rules].
  final List<FieldDef> fields;

  /// The values new documents start with (`status` included: where they
  /// start; without it, the first status).
  final Map<String, Object?> values;

  /// What is checked on its fields, each rule on one of them.
  final List<FieldRule> rules;
  final List<String> tags;
  final String body;

  /// Set when read from a file of the old shape (a template of a type),
  /// which the project converts.
  final LegacyTemplate? legacy;

  /// The key every template's status field has.
  static const status = 'status';

  String get title => name ?? _humanize(key);

  FieldDef? field(String key) => fields.where((f) => f.key == key).firstOrNull;
  FieldDef? get statusField => field(status);

  /// Its rules on field [key].
  List<FieldRule> rulesOn(String key) => [for (final r in rules) if (r.field == key) r];

  /// Its rule of [kind] on field [key], if any.
  FieldRule? rule(RuleKind kind, String key) => rules.where((r) => r.kind == kind && r.field == key).firstOrNull;

  /// The `##` headings of [body], in order: the sections a document made
  /// from it should have.
  List<String> get sections => [for (final s in templateSections(body)) s.heading];

  /// Its fields with their rules folded in (moves, range, statuses that
  /// need them), as the checks use them.
  Map<String, FieldDef> get effectiveFields => {
    for (final f in fields)
      f.key: () {
        final moves = rule(RuleKind.moves, f.key);
        final range = rule(RuleKind.range, f.key);
        final needed = rule(RuleKind.needed, f.key);
        return FieldDef(
          key: f.key,
          kind: f.kind,
          label: f.label,
          description: f.description,
          options: f.options,
          open: f.open,
          onCards: f.onCards,
          types: [key],
          transitions: moves?.moves,
          min: range?.min,
          max: range?.max,
          whole: range?.whole ?? false,
          requiredIn: needed?.when ?? const [],
          required: f.required,
          neededValues: needed?.values ?? const [],
        );
      }(),
  };

  DocTemplate copyWith({
    String? key,
    String? name,
    String? description,
    String? icon,
    String? color,
    bool clearColor = false,
    List<FieldDef>? fields,
    Map<String, Object?>? values,
    List<FieldRule>? rules,
    List<String>? tags,
    String? body,
  }) => DocTemplate(
    key: key ?? this.key,
    name: name ?? this.name,
    description: description == null ? this.description : (description.isEmpty ? null : description),
    icon: icon ?? this.icon,
    color: clearColor ? null : color ?? this.color,
    fields: fields ?? this.fields,
    values: values ?? this.values,
    rules: rules ?? this.rules,
    tags: tags ?? this.tags,
    body: body ?? this.body,
  );

  /// [t] as a template: its statuses become the status field, its moves
  /// a rule; [fields], [values], [rules] and the rest are added.
  factory DocTemplate.ofType(
    TypeDef t, {
    String? key,
    String? name,
    String? description,
    List<FieldDef> fields = const [],
    Map<String, Object?> values = const {},
    List<FieldRule> rules = const [],
    List<String> tags = const [],
    String body = '',
  }) => DocTemplate(
    key: key ?? t.key,
    name: name ?? (key == null || key == t.key ? t.label : null),
    description: description ?? t.description,
    icon: t.icon,
    color: t.color,
    fields: [
      if (t.statuses.isNotEmpty) FieldDef(key: status, kind: FieldKind.choice, label: 'Status', options: t.statuses),
      for (final f in fields)
        if (f.key != status) f,
    ],
    values: {if (t.start != null) status: t.start, ...values},
    rules: [
      if (t.transitions != null) FieldRule(kind: RuleKind.moves, field: status, moves: t.transitions!),
      for (final r in rules)
        if (r.field != status) r,
    ],
    tags: tags,
    body: body,
  );

  static final _frontmatter = RegExp(r'^---\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)');

  /// Reads a template file, of either shape; throws [FormatException] when
  /// it can't.
  factory DocTemplate.parse(String key, String text) {
    final match = _frontmatter.firstMatch(text);
    final yaml = match == null ? null : loadYaml(match.group(1)!);
    if (match != null && yaml != null && yaml is! Map) throw const FormatException('frontmatter is not a map');
    final m = yaml is Map ? yaml : const {};
    String? text0(Object? v) => v == null || '$v'.trim().isEmpty ? null : '$v'.trim();
    final tags = m['tags'];
    final fields = m['fields'] is Map ? _plain(m['fields']) as Map<String, Object?> : const <String, Object?>{};
    // The old shape: a template of a type, whose `fields` held values.
    final old = m.containsKey('type') || m.containsKey('default') || fields.values.any((v) => v is! Map);
    final values = m['values'] is Map ? _plain(m['values']) as Map<String, Object?> : const <String, Object?>{};
    return DocTemplate(
      key: key,
      name: text0(m['name']),
      description: text0(m['description']),
      icon: text0(m['icon']),
      color: text0(m['color']),
      fields: old
          ? const []
          : [for (final e in fields.entries) FieldDef.fromJson(e.key, (e.value as Map).cast())],
      values: old ? const {} : values,
      rules: [
        if (m['rules'] is List)
          for (final r in _plain(m['rules']) as List)
            if (r is Map) FieldRule.fromJson(r.cast()),
      ],
      tags: tags is List ? [for (final t in tags) '$t'] : const [],
      body: match == null ? text : text.substring(match.end),
      legacy: old
          ? LegacyTemplate(type: text0(m['type']), status: text0(m['status']), values: fields, isDefault: m['default'] == true)
          : null,
    );
  }

  String serialize() {
    final b = StringBuffer('---\n');
    if (name != null) b.writeln('name: ${jsonEncode(name)}');
    if (description != null) b.writeln('description: ${jsonEncode(description)}');
    if (icon != null) b.writeln('icon: ${jsonEncode(icon)}');
    if (color != null) b.writeln('color: ${jsonEncode(color)}');
    if (tags.isNotEmpty) b.writeln('tags: ${jsonEncode(tags)}');
    // Block YAML, one thing a line, so that the file reads (and diffs) well.
    if (fields.isNotEmpty) _yaml(b, 'fields', {for (final f in fields) f.key: f.toJson()}, 0);
    if (values.isNotEmpty) _yaml(b, 'values', values, 0);
    if (rules.isNotEmpty) _yaml(b, 'rules', [for (final r in rules) r.toJson()], 0);
    b
      ..writeln('---')
      ..write(body);
    if (body.isNotEmpty && !body.endsWith('\n')) b.writeln();
    return b.toString();
  }
}

/// What an old template file said beyond the new shape: the type it was
/// for, the status its documents started in, its field values, whether it
/// was its type's default.
class LegacyTemplate {
  const LegacyTemplate({this.type, this.status, this.values = const {}, this.isDefault = false});
  final String? type;
  final String? status;
  final Map<String, Object?> values;
  final bool isDefault;
}

/// The templates every project has unless it redefines them: question
/// and idea, from [ProjectSchema.builtInTypes].
final builtInTemplates = {for (final t in ProjectSchema.builtInTypes.values) t.key: DocTemplate.ofType(t)};

/// The `##` sections of [body]: each heading with its text (the heading
/// line included), up to the next heading of level 1 or 2.
List<({String heading, String text})> templateSections(String body) {
  final out = <({String heading, String text})>[];
  final lines = body.split('\n');
  String? heading;
  final current = <String>[];
  var inFence = false;
  void flush() {
    if (heading != null) out.add((heading: heading, text: current.join('\n').trimRight()));
    current.clear();
  }

  for (final line in lines) {
    if (line.trimLeft().startsWith('```')) inFence = !inFence;
    final m = inFence ? null : RegExp(r'^(#{1,2}) +(.+?)\s*#*\s*$').firstMatch(line);
    if (m != null) {
      flush();
      heading = m[1]!.length == 2 ? m[2]! : null;
    }
    if (heading != null) current.add(line);
  }
  flush();
  return out;
}

/// Writes [key]: [value] as block YAML at [indent]: maps and lists of maps
/// one entry a line, other values as JSON (a valid YAML flow value).
void _yaml(StringBuffer b, String key, Object? value, int indent) {
  final pad = ' ' * indent;
  final k = RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(key) ? key : jsonEncode(key);
  if (value is Map && value.isNotEmpty) {
    b.writeln('$pad$k:');
    for (final e in value.entries) {
      _yaml(b, '${e.key}', e.value, indent + 2);
    }
  } else if (value is List && value.any((x) => x is Map && x.isNotEmpty)) {
    b.writeln('$pad$k:');
    for (final x in value) {
      if (x is Map && x.isNotEmpty) {
        final item = StringBuffer();
        for (final e in x.entries) {
          _yaml(item, '${e.key}', e.value, indent + 4);
        }
        // The first entry on the dash's line.
        b.write('$pad  - ${item.toString().substring(indent + 4)}');
      } else {
        b.writeln('$pad  - ${jsonEncode(x)}');
      }
    }
  } else {
    b.writeln('$pad$k: ${jsonEncode(value)}');
  }
}

Object? _plain(Object? v) => switch (v) {
  YamlList() || List() => [for (final x in v as List) _plain(x)],
  YamlMap() || Map() => {for (final e in (v as Map).entries) '${e.key}': _plain(e.value)},
  _ => v,
};

String _humanize(String key) {
  final words = key.replaceAll(RegExp(r'[-_]+'), ' ').trim();
  return words.isEmpty ? key : '${words[0].toUpperCase()}${words.substring(1)}';
}

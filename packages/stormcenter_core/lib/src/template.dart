import 'dart:convert';

import 'package:yaml/yaml.dart';

/// A starting point for new documents, kept as `templates/<key>.md`: what
/// they are (type, status), how they are labelled (tags, field values) and
/// the skeleton of their text, usually the `##` sections they should have.
///
/// ```markdown
/// ---
/// name: "Mechanic"
/// description: "Something the player does."
/// type: "idea"
/// tags: ["mechanic"]
/// fields: {"priority":"P2"}
/// default: true
/// ---
/// ## What the player does
/// ```
class DocTemplate {
  const DocTemplate({
    required this.key,
    this.name,
    this.description,
    this.type,
    this.status,
    this.tags = const [],
    this.fields = const {},
    this.body = '',
    this.isDefault = false,
  });

  /// Its file name and how tools name it: lowercase words joined by `-`.
  final String key;
  final String? name;

  /// What documents made from it are for.
  final String? description;
  final String? type;

  /// Where new documents start; null: the type's first status.
  final String? status;
  final List<String> tags;
  final Map<String, Object?> fields;
  final String body;

  /// Used for new documents of its [type] when no template is named.
  final bool isDefault;

  String get title => name ?? _humanize(key);

  /// The `##` headings of [body], in order: the sections a document made
  /// from it should have.
  List<String> get sections => [for (final s in templateSections(body)) s.heading];

  DocTemplate copyWith({bool? isDefault}) => DocTemplate(
    key: key,
    name: name,
    description: description,
    type: type,
    status: status,
    tags: tags,
    fields: fields,
    body: body,
    isDefault: isDefault ?? this.isDefault,
  );

  static final _frontmatter = RegExp(r'^---\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)');

  /// Reads a template file; throws [FormatException] when it can't.
  factory DocTemplate.parse(String key, String text) {
    final match = _frontmatter.firstMatch(text);
    final yaml = match == null ? null : loadYaml(match.group(1)!);
    if (match != null && yaml != null && yaml is! Map) throw const FormatException('frontmatter is not a map');
    final m = yaml is Map ? yaml : const {};
    String? text0(Object? v) => v == null || '$v'.trim().isEmpty ? null : '$v'.trim();
    final tags = m['tags'];
    final fields = m['fields'];
    return DocTemplate(
      key: key,
      name: text0(m['name']),
      description: text0(m['description']),
      type: text0(m['type']),
      status: text0(m['status']),
      tags: tags is List ? [for (final t in tags) '$t'] : const [],
      fields: fields is Map ? {for (final e in fields.entries) '${e.key}': _plain(e.value)} : const {},
      body: match == null ? text : text.substring(match.end),
      isDefault: m['default'] == true,
    );
  }

  String serialize() {
    final b = StringBuffer('---\n');
    if (name != null) b.writeln('name: ${jsonEncode(name)}');
    if (description != null) b.writeln('description: ${jsonEncode(description)}');
    if (type != null) b.writeln('type: ${jsonEncode(type)}');
    if (status != null) b.writeln('status: ${jsonEncode(status)}');
    if (tags.isNotEmpty) b.writeln('tags: ${jsonEncode(tags)}');
    if (fields.isNotEmpty) b.writeln('fields: ${jsonEncode(fields)}');
    if (isDefault) b.writeln('default: true');
    b
      ..writeln('---')
      ..write(body);
    if (body.isNotEmpty && !body.endsWith('\n')) b.writeln();
    return b.toString();
  }
}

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

Object? _plain(Object? v) => switch (v) {
  YamlList() || List() => [for (final x in v as List) _plain(x)],
  YamlMap() || Map() => {for (final e in (v as Map).entries) '${e.key}': _plain(e.value)},
  _ => v,
};

String _humanize(String key) {
  final words = key.replaceAll(RegExp(r'[-_]+'), ' ').trim();
  return words.isEmpty ? key : '${words[0].toUpperCase()}${words.substring(1)}';
}

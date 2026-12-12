import 'model.dart';
import 'project.dart';
import 'schema.dart';

/// What a piece of a search is (see [Project.parseQuery]).
enum QueryPartKind {
  /// A word searched in titles, bodies and tags.
  word,

  /// `"words side by side"`.
  phrase,

  /// `key:value` on a property the search knows.
  filter,

  /// `#tag`.
  tag,

  /// `OR`, `AND`.
  operator,

  /// `(`, `)`, `-(`.
  group,
}

/// A piece of a search, for colouring it as it is typed.
class QueryPart {
  const QueryPart(this.start, this.end, this.kind, {this.key, this.value, this.negated = false});

  /// Its place in the text, [start] inclusive, [end] exclusive.
  final int start;
  final int end;
  final QueryPartKind kind;

  /// A filter's property (`status`, `priority`...), `tags` for a tag.
  final String? key;

  /// A filter's value as typed (quotes taken off), a tag's name.
  final String? value;

  /// Led by `-`: excluded.
  final bool negated;
}

/// A completion for the piece of a search being typed: [text] replaces the
/// text from [start] to [end].
class QuerySuggestion {
  const QuerySuggestion(this.start, this.end, this.text, this.label, {this.detail, this.key, this.value});

  final int start;
  final int end;

  /// What goes in its place: `status:open ` (a finished term ends with a
  /// space), `priority:` (a property, waiting for its value).
  final String text;

  /// How the list shows it: `Open`, `priority:`.
  final String label;

  /// What it is: `status of Question`, `field`, `folder`.
  final String? detail;

  /// For a value: its property and value, to colour it.
  final String? key;
  final String? value;
}

/// Colouring and completing what is typed in a search box.
extension QueryAssist on Project {
  /// The properties a search can filter on, with what each is.
  List<({String key, String detail})> queryKeys() => [
    (key: 'status', detail: 'where it stands'),
    (key: 'type', detail: 'what it is'),
    (key: 'tag', detail: 'a tag, as #tag'),
    (key: 'in', detail: 'inside a folder'),
    (key: 'kind', detail: 'document, board, kanban…'),
    (key: 'title', detail: 'words of the title'),
    for (final f in schema.fields.values) (key: f.key, detail: 'field: ${f.name}'),
    (key: 'created', detail: 'a day: created:>=2026-06-01'),
    (key: 'updated', detail: 'a day: updated:>2026-12-01'),
  ];

  /// The values property [key] can take, for picking: a status of any
  /// type (each once), a type, a kind, a tag, a folder's title, a field's
  /// options (checked / not checked for a checkbox). Empty for free values.
  List<({String v, String label, String? detail})> queryValues(String key) {
    final values = <({String v, String label, String? detail})>[];
    switch (key) {
      case 'status':
        final seen = <String>{};
        for (final t in schema.types.values) {
          for (final s in t.statuses) {
            if (seen.add(s.value)) values.add((v: s.value, label: s.name, detail: 'status of ${t.name}'));
          }
        }
      case 'type':
        for (final t in schema.types.values) {
          values.add((v: t.key, label: t.name, detail: 'type'));
        }
      case 'kind':
        for (final k in ArtifactKind.values) {
          values.add((v: k.name, label: k.name, detail: 'kind'));
        }
      case 'tag' || 'tags':
        // By group, so pickers can head each with its name.
        for (final (group, tags) in tagSections(tagCounts().keys.toList()..sort())) {
          for (final t in tags) {
            values.add((v: t, label: '#$t', detail: group?.name ?? 'tag'));
          }
        }
      case 'in':
        for (final a in artifacts.where((a) => a.kind == ArtifactKind.folder)) {
          values.add((v: a.title, label: a.title, detail: 'folder'));
        }
      default:
        final f = schema.fields[key];
        if (f != null && f.kind == FieldKind.checkbox) {
          values.addAll([(v: 'true', label: 'checked', detail: f.name), (v: 'false', label: 'not checked', detail: f.name)]);
        }
        for (final o in f?.options ?? const <FieldOption>[]) {
          values.add((v: o.value, label: o.name, detail: f!.name));
        }
    }
    return values;
  }

  bool _knownKey(String key) =>
      const {'status', 'type', 'tag', 'tags', 'in', 'kind', 'title', 'created', 'updated'}.contains(key) ||
      schema.fields.containsKey(key);

  /// [text] cut into its pieces, in order (spaces left out).
  List<QueryPart> queryParts(String text) {
    final out = <QueryPart>[];
    var i = 0;
    while (i < text.length) {
      final c = text[i];
      if (c.trim().isEmpty) {
        i++;
      } else if (c == '(' || c == ')') {
        out.add(QueryPart(i, i + 1, QueryPartKind.group));
        i++;
      } else if (c == '-' && i + 1 < text.length && text[i + 1] == '(') {
        out.add(QueryPart(i, i + 2, QueryPartKind.group, negated: true));
        i += 2;
      } else {
        final start = i;
        var quoted = false;
        while (i < text.length && (quoted || (text[i].trim().isNotEmpty && text[i] != '(' && text[i] != ')'))) {
          if (text[i] == '"') quoted = !quoted;
          i++;
        }
        out.add(_part(text.substring(start, i), start, i));
      }
    }
    return out;
  }

  QueryPart _part(String token, int start, int end) {
    if (token == 'OR' || token == 'AND') return QueryPart(start, end, QueryPartKind.operator);
    final negated = token.startsWith('-') && token.length > 1;
    final t = negated ? token.substring(1) : token;
    if (t.startsWith('#') && t.length > 1) {
      return QueryPart(start, end, QueryPartKind.tag, key: 'tags', value: t.substring(1), negated: negated);
    }
    if (t.startsWith('"')) return QueryPart(start, end, QueryPartKind.phrase, negated: negated);
    final m = RegExp(r'^([a-z][a-z0-9-]*):(.*)$').firstMatch(t);
    if (m != null && _knownKey(m[1]!)) {
      var value = m[2]!;
      if (value.startsWith('"')) value = value.replaceAll('"', '');
      return QueryPart(start, end, QueryPartKind.filter, key: m[1] == 'tag' ? 'tags' : m[1], value: value, negated: negated);
    }
    return QueryPart(start, end, QueryPartKind.word, negated: negated);
  }

  /// Completions for the term ending at [caret] in [text]: a property's
  /// values after `key:` (each of a list after a comma, after a comparison
  /// sign), tags after `#`, properties for a word that starts one, and
  /// `OR` between terms. At most [limit], best first.
  List<QuerySuggestion> suggestQuery(String text, int caret, {int limit = 8}) {
    caret = caret.clamp(0, text.length);
    var start = caret;
    var quotes = 0;
    while (start > 0) {
      final c = text[start - 1];
      if (c == '"') quotes++;
      if (quotes.isEven && (c.trim().isEmpty || c == '(' || c == ')')) break;
      start--;
    }
    var end = caret;
    while (end < text.length && text[end].trim().isNotEmpty && text[end] != '(' && text[end] != ')') {
      end++;
    }
    final typed = text.substring(start, caret);
    final not = typed.startsWith('-') ? '-' : '';
    final term = typed.substring(not.length);
    final out = <QuerySuggestion>[];
    bool starts(String s, String p) => s.toLowerCase().startsWith(p.toLowerCase());
    bool has(String s, String p) => s.toLowerCase().contains(p.toLowerCase());
    // Prefix matches first, then the rest that contain it.
    List<T> ranked<T>(Iterable<T> all, String Function(T) name, String p) => [
      ...all.where((x) => starts(name(x), p)),
      ...all.where((x) => !starts(name(x), p) && has(name(x), p)),
    ];

    if (term.startsWith('#')) {
      final p = term.substring(1);
      final tags = tagCounts().keys.toList()..sort();
      for (final t in ranked(tags, (t) => t, p)) {
        out.add(QuerySuggestion(start, end, '$not#$t ', '#$t', detail: tagGroupOf(t)?.name ?? 'tag', key: 'tags', value: t));
      }
    } else if (RegExp(r'^([a-z][a-z0-9-]*):').firstMatch(term) case final m? when _knownKey(m[1]!)) {
      final key = m[1]!;
      var rest = term.substring(m.end);
      // Before the value being typed: earlier values of a list, a comparison.
      final lead = RegExp(r'^(>=|<=|>|<)?(?:[^,]*,)*').firstMatch(rest)![0]!;
      final p = rest.substring(lead.length).replaceAll('"', '');
      String quote(String v) => v.contains(RegExp(r'\s')) ? '"$v"' : v;
      void value(String v, String label, {String? detail}) =>
          out.add(QuerySuggestion(start, end, '$not$key:$lead${quote(v)} ', label, detail: detail, key: key == 'tag' ? 'tags' : key, value: v));
      final values = [...queryValues(key)];
      if (lead.isEmpty && key != 'title' && key != 'in' && key != 'kind') {
        values.addAll([(v: 'any', label: 'any', detail: 'has a value'), (v: 'none', label: 'none', detail: 'left empty')]);
      }
      for (final x in ranked(values, (x) => '${x.v} ${x.label}', p)) {
        value(x.v, x.label, detail: x.detail);
      }
    } else if (term.isNotEmpty && !term.startsWith('"')) {
      for (final k in ranked(queryKeys(), (k) => k.key, term).where((k) => starts(k.key, term))) {
        out.add(QuerySuggestion(start, end, k.key == 'tag' ? '$not#' : '$not${k.key}:', k.key == 'tag' ? '#' : '${k.key}:', detail: k.detail));
      }
      final before = text.substring(0, start).trim();
      if (not.isEmpty && before.isNotEmpty && !before.endsWith('(') && starts('OR', term) && term.toUpperCase() != 'OR') {
        out.add(QuerySuggestion(start, end, 'OR ', 'OR', detail: 'either term'));
      }
    }
    return out.take(limit).toList();
  }
}

import 'project.dart';
import 'query_assist.dart';
import 'schema.dart';

/// How a rule tests its property (see [QueryRule]).
enum RuleOp {
  /// Any of the values (`status:open,leaning`, `#combat`).
  isAnyOf,

  /// None of the values (`-status:dropped`).
  isNoneOf,

  /// No value (`priority:none`).
  empty,

  /// Some value (`priority:any`).
  notEmpty,
  gt,
  gte,
  lt,
  lte,

  /// The words, in the text (`key` `text`) or the title (`key` `title`).
  contains,
  notContains,

  /// Inside the folder (`in:Combat`).
  inFolder;

  bool get needsValues => this != empty && this != notEmpty;
}

/// A filter as rules a person edits one at a time (as Notion does), in and
/// out of the search syntax ([Project.parseQuery]).
sealed class QueryItem {}

/// One test on one property: `key` a property of [QueryAssist.queryKeys],
/// or `text` for words anywhere.
class QueryRule extends QueryItem {
  QueryRule(this.key, this.op, [List<String>? values]) : values = values ?? [];

  String key;
  RuleOp op;
  final List<String> values;

  /// As search syntax; empty while it lacks the values it needs.
  String toQuery() {
    if (op.needsValues && values.isEmpty) return '';
    String q(String v) => v.contains(RegExp(r'[\s,()"]')) ? '"${v.replaceAll('"', '')}"' : v;
    final k = key == 'tags' ? 'tag' : key;
    final list = values.map(q).join(',');
    return switch (op) {
      RuleOp.contains when key == 'text' => values.map(q).join(' '),
      RuleOp.notContains => values.map((v) => '-${q(v)}').join(' '),
      RuleOp.contains => 'title:${q(values.join(' '))}',
      RuleOp.inFolder => 'in:${q(values.first)}',
      RuleOp.isAnyOf when key == 'tags' && values.length == 1 => '#${values.single}',
      RuleOp.isNoneOf when key == 'tags' && values.length == 1 => '-#${values.single}',
      RuleOp.isAnyOf => '$k:$list',
      RuleOp.isNoneOf => '-$k:$list',
      RuleOp.empty => '$k:none',
      RuleOp.notEmpty => '$k:any',
      RuleOp.gt => '$k:>${q(values.first)}',
      RuleOp.gte => '$k:>=${q(values.first)}',
      RuleOp.lt => '$k:<${q(values.first)}',
      RuleOp.lte => '$k:<=${q(values.first)}',
    };
  }
}

/// Rules that must all hold, or (when [any]) of which one must. A group
/// holds rules and, at the top, groups of rules: one level, as Notion has.
class QueryGroup extends QueryItem {
  QueryGroup({this.any = false, List<QueryItem>? items}) : items = items ?? [];

  bool any;
  final List<QueryItem> items;

  /// Every rule in it, its groups' too.
  Iterable<QueryRule> get rules sync* {
    for (final i in items) {
      switch (i) {
        case QueryRule():
          yield i;
        case QueryGroup():
          yield* i.rules;
      }
    }
  }

  /// Whether it is only rules that must all hold: shown as a row of chips.
  bool get simple => (!any || items.length < 2) && items.every((i) => i is QueryRule);

  /// As search syntax: `a b`, `a OR b`, `x (a OR b)`, `(a b) OR c`.
  String toQuery() {
    final parts = [
      for (final i in items)
        switch (i) {
          QueryRule() => i.toQuery(),
          QueryGroup() => () {
            final inner = i.toQuery();
            final count = i.items.where((x) => switch (x) {
              QueryRule() => x.toQuery().isNotEmpty,
              QueryGroup() => x.toQuery().isNotEmpty,
            }).length;
            return count > 1 ? '($inner)' : inner;
          }(),
        },
    ].where((x) => x.isNotEmpty).toList();
    return parts.join(any ? ' OR ' : ' ');
  }
}

/// Reading a filter as rules, and the rules a property takes.
extension QueryRules on Project {
  /// The operators that suit property [key], the first being its default.
  List<RuleOp> ruleOps(String key) {
    const choice = [RuleOp.isAnyOf, RuleOp.isNoneOf, RuleOp.empty, RuleOp.notEmpty];
    const compare = [RuleOp.gt, RuleOp.gte, RuleOp.lt, RuleOp.lte];
    return switch (key) {
      'text' => const [RuleOp.contains, RuleOp.notContains],
      'title' => const [RuleOp.contains],
      'in' => const [RuleOp.inFolder],
      'kind' => const [RuleOp.isAnyOf],
      'status' || 'type' || 'tags' => choice,
      'created' || 'updated' => compare,
      _ => switch (schema.fields[key]?.kind) {
        FieldKind.checkbox => const [RuleOp.isAnyOf],
        FieldKind.number || FieldKind.date => [...choice, ...compare],
        _ => choice,
      },
    };
  }

  /// [text] as rules, or null when it says what rules can't (groups
  /// within groups, AND and OR mixed at one level, an excluded group):
  /// then it is edited as text.
  QueryGroup? queryRules(String text) {
    final parts = queryParts(text);
    var at = 0;
    QueryRule? rule(QueryPart part) {
      final piece = text.substring(part.start, part.end);
      final neg = part.negated;
      switch (part.kind) {
        case QueryPartKind.word || QueryPartKind.phrase:
          final word = (neg ? piece.substring(1) : piece).replaceAll('"', '');
          return QueryRule('text', neg ? RuleOp.notContains : RuleOp.contains, [word]);
        case QueryPartKind.tag:
          return QueryRule('tags', neg ? RuleOp.isNoneOf : RuleOp.isAnyOf, [part.value!]);
        case QueryPartKind.filter:
          final key = part.key!;
          final raw = piece.substring(piece.indexOf(':') + 1);
          final items = [for (final m in RegExp(r'"([^"]*)"|([^,]+)').allMatches(raw)) m[1] ?? m[2]!];
          final v = items.length == 1 ? items.single : raw;
          if (key == 'in' || key == 'title' || key == 'kind') {
            if (neg || items.isEmpty) return null;
            return QueryRule(key, key == 'in' ? RuleOp.inFolder : key == 'title' ? RuleOp.contains : RuleOp.isAnyOf, [
              if (key == 'kind') ...items else v,
            ]);
          }
          if (v.toLowerCase() == 'none') return QueryRule(key, neg ? RuleOp.notEmpty : RuleOp.empty);
          if (v.toLowerCase() == 'any') return QueryRule(key, neg ? RuleOp.empty : RuleOp.notEmpty);
          if (RegExp(r'^(>=|<=|>|<)(.+)$').firstMatch(v) case final m?) {
            if (neg) return null;
            final op = switch (m[1]) {
              '>' => RuleOp.gt,
              '>=' => RuleOp.gte,
              '<' => RuleOp.lt,
              _ => RuleOp.lte,
            };
            return QueryRule(key, op, [m[2]!.replaceAll('"', '')]);
          }
          if (items.isEmpty) return null;
          return QueryRule(key, neg ? RuleOp.isNoneOf : RuleOp.isAnyOf, items);
        case QueryPartKind.operator || QueryPartKind.group:
          return null;
      }
    }

    // Items joined all by spaces (AND) or all by OR, until a ")" or the end.
    QueryGroup? sequence({required bool inner}) {
      final group = QueryGroup();
      bool? any;
      var expectItem = true;
      while (at < parts.length) {
        final p = parts[at];
        final piece = text.substring(p.start, p.end);
        if (p.kind == QueryPartKind.group && piece == ')') {
          if (!inner) return null;
          break;
        }
        if (p.kind == QueryPartKind.operator) {
          if (expectItem) return null;
          final or = piece == 'OR';
          if (any != null && any != or) return null;
          any = or;
          expectItem = true;
          at++;
          continue;
        }
        if (!expectItem) {
          // Side by side: AND.
          if (any == true) return null;
          any = false;
        }
        if (p.kind == QueryPartKind.group) {
          if (p.negated || inner) return null;
          at++;
          final g = sequence(inner: true);
          if (g == null) return null;
          if (at < parts.length) at++; // Its ")".
          group.items.add(g);
        } else {
          final r = rule(p);
          if (r == null) return null;
          group.items.add(r);
          at++;
        }
        expectItem = false;
      }
      group.any = any ?? false;
      return group;
    }

    final top = sequence(inner: false);
    if (top == null || at < parts.length) return null;
    // A lone group is the top itself.
    if (top.items.length == 1 && top.items.single is QueryGroup) return top.items.single as QueryGroup;
    return top;
  }
}

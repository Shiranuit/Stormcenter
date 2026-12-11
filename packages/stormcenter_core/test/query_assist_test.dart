import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late Project project;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_assist');
    project = Project.create(p.join(dir.path, 'proj'), name: 'Test');
    project.defineField(
      const FieldDef(key: 'priority', kind: FieldKind.choice, options: [FieldOption('P1'), FieldOption('P2')]),
    );
    project.createArtifact(title: 'Voxel engine', kind: ArtifactKind.folder);
    project.createArtifact(title: 'A', tags: ['biomes', 'combat']);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  List<String> texts(String text, [int? caret]) =>
      [for (final s in project.suggestQuery(text, caret ?? text.length)) s.text];

  test('a search is cut into coloured parts', () {
    const q = 'type:idea -#biomes OR (priority:P1,P2 "a phrase") -(status:dropped) words nope:x';
    final parts = project.queryParts(q);
    String show(QueryPart x) => '${x.kind.name}${x.negated ? '-' : ''}:${q.substring(x.start, x.end)}';
    expect(parts.map(show), [
      'filter:type:idea',
      'tag-:-#biomes',
      'operator:OR',
      'group:(',
      'filter:priority:P1,P2',
      'phrase:"a phrase"',
      'group:)',
      'group-:-(',
      'filter:status:dropped',
      'group:)',
      'word:words',
      'word:nope:x',
    ]);
    expect(parts.first.key, 'type');
    expect(parts[1].value, 'biomes');
  });

  test('suggestions complete properties, their values, tags and OR', () {
    expect(project.find(project.parseQuery('#combat priority:'), limit: 0).total, 1, reason: 'a property without its value asks nothing yet');
    expect(texts('sta'), ['status:']);
    expect(texts('pri'), ['priority:']);
    expect(texts('status:le'), ['status:leaning ']);
    expect(texts('-status:dro'), ['-status:dropped ']);
    expect(texts('priority:P1,'), ['priority:P1,P1 ', 'priority:P1,P2 ']);
    expect(texts('priority:'), ['priority:P1 ', 'priority:P2 ', 'priority:any ', 'priority:none ']);
    expect(texts('#bi'), ['#biomes ']);
    expect(texts('in:vox'), ['in:"Voxel engine" ']);
    expect(texts('type:idea o'), ['OR ']);
    expect(texts('o'), isEmpty, reason: 'OR needs a term before it');
    final s = project.suggestQuery('type:idea sta #combat', 13).single;
    expect((s.start, s.end, s.text), (10, 13, 'status:'), reason: 'the term at the caret');
  });

  test('a filter reads as rules and back, when rules can say it', () {
    project.defineField(
      const FieldDef(key: 'milestone', kind: FieldKind.choice, options: [FieldOption('M1 Readable world'), FieldOption('M2')]),
    );
    String round(String q) => project.queryRules(q)!.toQuery();
    for (final q in [
      'status:open,leaning priority:P1',
      '-status:dropped #biomes -#combat',
      'priority:none priority:any',
      'created:>=2026-06-01 in:"Voxel engine" title:"sky islands"',
      'milestone:"M1 Readable world",M2',
      'type:idea OR #biomes OR priority:P1',
      'status:open (priority:P1 OR #biomes)',
      '(type:idea #biomes) OR (type:question status:open)',
      'dragon "fire breath" -ice',
    ]) {
      expect(round(q), q);
    }
    final g = project.queryRules('status:open (priority:P1 OR #biomes)')!;
    expect((g.any, g.items.length, g.simple), (false, 2, false));
    expect(project.queryRules('status:open priority:P1')!.simple, isTrue);
    expect(project.queryRules('a b OR c'), isNull, reason: 'AND and OR mixed at one level');
    expect(project.queryRules('((a OR b) c) OR d'), isNull, reason: 'groups within groups');
    expect(project.queryRules('-(a OR b)'), isNull, reason: 'an excluded group');
    expect(project.find(project.parseQuery('milestone:"M1 Readable world",M2'), limit: 0).total, 0);

    final rules = QueryGroup(items: [QueryRule('status', RuleOp.isAnyOf), QueryRule('milestone', RuleOp.isAnyOf, ['M1 Readable world'])]);
    expect(rules.toQuery(), 'milestone:"M1 Readable world"', reason: 'a rule without its values says nothing yet');
    expect(project.ruleOps('created'), [RuleOp.gt, RuleOp.gte, RuleOp.lt, RuleOp.lte]);
  });
}

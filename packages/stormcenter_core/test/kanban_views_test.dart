import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late Project project;
  late Artifact kanban;
  late Artifact a, b, c;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_views');
    project = Project.create(p.join(dir.path, 'proj'), name: 'Test');
    project.defineField(
      const FieldDef(
        key: 'build-state',
        kind: FieldKind.choice,
        options: [FieldOption('planned'), FieldOption('building'), FieldOption('done')],
      ),
    );
    project.defineField(const FieldDef(key: 'estimate', kind: FieldKind.number));
    project.defineField(const FieldDef(key: 'milestone', kind: FieldKind.text));
    a = project.createArtifact(title: 'Alpha', type: ProjectSchema.question, fields: {'build-state': 'planned', 'estimate': 2});
    b = project.createArtifact(title: 'Beta', type: ProjectSchema.question, fields: {'build-state': 'building', 'estimate': 5, 'milestone': 'M1'});
    c = project.createArtifact(title: 'Gamma', type: ProjectSchema.idea, tags: ['combat'], fields: {'estimate': 8, 'milestone': 'M2'});
    project.createArtifact(title: 'Delta', type: ProjectSchema.idea, fields: {'build-state': 'done'});
    kanban = project.createArtifact(title: 'Plan', kind: ArtifactKind.kanban);
    for (final x in [a, b, c]) {
      project.placeOnKanban(kanban.id, x.id);
    }
  });
  tearDown(() => dir.deleteSync(recursive: true));

  List<String> titles(Iterable<String> ids) => [for (final id in ids) project.require(id).title];
  Map<String, List<String>> board(ViewGroups v) => {for (final g in v.groups) g.title: titles(g.cards)};

  test('the search language takes any of several values, comparisons and any value', () {
    List<String> found(String q) => titles(project.find(project.parseQuery(q), limit: 0).hits.map((h) => h.artifact.id))..sort();
    expect(found('build-state:planned,building'), ['Alpha', 'Beta']);
    expect(found('-build-state:planned,building build-state:any'), ['Delta']);
    expect(found('estimate:>4'), ['Beta', 'Gamma']);
    expect(found('estimate:<=5 estimate:>=2'), ['Alpha', 'Beta']);
    expect(found('milestone:any'), ['Beta', 'Gamma']);
    expect(found('-milestone:none kind:document'), ['Beta', 'Gamma']);
    expect(found('created:>2000-01-01 title:delta'), ['Delta']);
  });

  test('the search language takes OR, groups and excluded groups', () {
    List<String> found(String q) => titles(project.find(project.parseQuery(q), limit: 0).hits.map((h) => h.artifact.id))..sort();
    expect(found('build-state:planned OR #combat'), ['Alpha', 'Gamma'], reason: 'across properties');
    expect(found('estimate:any build-state:building OR #combat'), ['Beta', 'Gamma'], reason: 'OR binds before the space');
    expect(found('(type:question estimate:<3) OR (milestone:M2 #combat)'), ['Alpha', 'Gamma']);
    expect(found('kind:document -(type:question OR milestone:any)'), ['Delta']);
    expect(found('alpha OR beta OR "gam"'), ['Alpha', 'Beta', 'Gamma'], reason: 'words too');
    expect(found('(alpha OR beta) estimate:>3'), ['Beta']);
    expect(found('milestone:"M1" OR milestone:"M2"'), ['Beta', 'Gamma'], reason: 'quotes kept whole');
    expect(found('(alpha OR beta) AND estimate:>3)'), ['Beta'], reason: 'AND as a space; a stray ) dropped');
    expect(found('(alpha OR beta'), ['Alpha', 'Beta'], reason: 'an unclosed group closes at the end');
    expect(found('estimate:>=2 OR'), ['Alpha', 'Beta', 'Gamma'], reason: 'a trailing OR is ignored');
    expect(project.parseQuery('(#a OR #b) status:open').filtersOnly, isTrue);
    expect(project.parseQuery('#a OR word').filtersOnly, isFalse);
  });

  test('without views, a Kanban shows its columns', () {
    final v = project.resolveView(kanban.id);
    expect(v.view.group, isNull);
    expect(board(v), {'Now': ['Alpha', 'Beta', 'Gamma'], 'Next': <String>[], 'Later': <String>[]});
  });

  test('a view groups by a field, in its options order, with the rest under none', () {
    project.saveKanbanView(kanban.id, KanbanView(id: 'v1', name: 'Build', group: 'build-state'));
    final saved = project.readKanban(kanban.id);
    expect(saved.views.map((v) => v.name), ['Columns', 'Build'], reason: 'the columns stay a view');
    final v = project.resolveView(kanban.id, view: 'v1');
    expect(board(v), {
      'Planned': ['Alpha'],
      'Building': ['Beta'],
      'Done': <String>[],
      'No build state': ['Gamma'],
    });
    expect(v.total, 3);
  });

  test('a view filters, draws from the scope, sorts, hides and cuts into lanes', () {
    project.saveKanbanView(
      kanban.id,
      KanbanView(
        id: 'v1',
        name: 'All',
        source: KanbanSource.scope,
        group: 'build-state',
        subgroup: 'type',
        filter: 'estimate:2,5 -gamma',
        sort: [const KanbanSort('estimate', descending: true)],
        hidden: ['done'],
        hideEmpty: true,
      ),
    );
    var v = project.resolveView(kanban.id, view: 'All');
    expect(board(v), {'Planned': ['Alpha'], 'Building': ['Beta']});
    expect(v.lanes.map((l) => l.title), ['Question']);

    // Delta is in scope though not on the Kanban.
    final view = project.readKanban(kanban.id).view('All')!..filter = '';
    project.saveKanbanView(kanban.id, view);
    v = project.resolveView(kanban.id, view: 'All');
    expect(board(v)['No build state'], ['Gamma']);
    expect(v.lanes.map((l) => l.title), ['Idea', 'Question']);
    expect(v.groups.first.lanes.map((l) => titles(l.cards)), [<String>[], ['Alpha']]);

    view.sort.clear();
    view.sort.add(const KanbanSort('estimate', descending: true));
    view.group = null;
    view.subgroup = null;
    project.saveKanbanView(kanban.id, view);
    expect(board(project.resolveView(kanban.id, view: 'All'))['Not on this Kanban'], ['Delta']);
  });

  test('moving a card in a view gives it the value of where it lands, and keeps the order', () {
    project.saveKanbanView(kanban.id, KanbanView(id: 'v1', name: 'Build', group: 'build-state', subgroup: 'status'));
    project.moveInView(kanban.id, 'v1', c.id, fromGroup: '', toGroup: 'building', before: b.id);
    expect(project.require(c.id).fields['build-state'], 'building');
    expect(titles(project.readKanban(kanban.id).view('v1')!.order['building']!), ['Gamma', 'Beta']);

    project.moveInView(kanban.id, 'v1', a.id, fromGroup: 'planned', toGroup: 'planned', fromLane: 'open', toLane: 'leaning');
    expect(project.require(a.id).status, 'leaning');

    project.moveInView(kanban.id, 'v1', a.id, fromGroup: 'planned', toGroup: '');
    expect(project.require(a.id).fields['build-state'], isNull);
    expect(
      () => project.moveInView(kanban.id, 'v1', b.id, fromGroup: 'building', toGroup: 'building', fromLane: 'open', toLane: ''),
      throwsA(isA<ProjectException>()),
    );

    // Grouped by the Kanban's columns, a move is a move between columns.
    project.moveInView(kanban.id, 'Columns', b.id, fromGroup: 'x', toGroup: project.readKanban(kanban.id).columns[1].id);
    expect(titles(project.readKanban(kanban.id).columns[1].cards), ['Beta']);
  });

  test('tags group one by one; a move swaps the tag it left for the one it joins', () {
    project.updateArtifact(a.id, tags: ['combat', 'ui']);
    project.saveKanbanView(kanban.id, KanbanView(id: 'v1', name: 'Tags', group: 'tags'));
    expect(board(project.resolveView(kanban.id, view: 'v1')), {
      '#combat': ['Alpha', 'Gamma'],
      '#ui': ['Alpha'],
      'No tags': ['Beta'],
    });
    project.moveInView(kanban.id, 'v1', a.id, fromGroup: 'ui', toGroup: '');
    expect(project.require(a.id).tags, ['combat']);
    project.moveInView(kanban.id, 'v1', b.id, fromGroup: '', toGroup: 'ui');
    expect(project.require(b.id).tags, ['ui']);
  });

  test('views survive a round trip through the file', () {
    project.saveKanbanView(
      kanban.id,
      KanbanView(
        id: 'v1',
        name: 'Table',
        layout: KanbanLayout.table,
        source: KanbanSource.scope,
        filter: 'estimate:>1',
        group: 'status',
        subgroup: 'tags',
        sort: [const KanbanSort('estimate'), const KanbanSort('updated', descending: true)],
        properties: ['estimate', 'status'],
        hidden: [''],
        hideEmpty: true,
        order: {'open': [a.id]},
      ),
    );
    final v = Project.open(project.root).readKanban(kanban.id).view('v1')!;
    expect(v.toJson(), project.readKanban(kanban.id).view('v1')!.toJson());
    expect((v.layout, v.source), (KanbanLayout.table, KanbanSource.scope));
    expect(v.sort.map((s) => '$s'), ['estimate', '-updated']);
    project.reorderKanbanViews(kanban.id, ['v1']);
    expect(project.readKanban(kanban.id).views.first.id, 'v1');
    project.deleteKanbanView(kanban.id, 'v1');
    expect(project.readKanban(kanban.id).view('v1'), isNull);
  });

  test('a Kanban card on a whiteboard shows a view, or only its counts, sized to it', () {
    project.saveKanbanView(kanban.id, KanbanView(id: 'vb', name: 'Build', group: 'build-state', hideEmpty: true));
    final wb = project.createArtifact(title: 'Map', kind: ArtifactKind.board);
    final card = project.placeOnBoard(wb.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: kanban.id, x: 0, y: 0, w: 100, h: 100),
    ]).single;
    project.updateBoardNodes(wb.id, [{'id': card.id, 'kanban_view': 'Build'}]);
    var n = project.readBoard(wb.id).node(card.id)!;
    expect(n.kanbanView, 'vb');
    // Planned, building and none (Gamma): three columns; done is empty.
    expect(n.w, 3 * (kanbanColumnWidth + kanbanColumnGap) - kanbanColumnGap + 2 * kanbanPadding + 8);
    project.updateBoardNodes(wb.id, [{'id': card.id, 'counts': true}]);
    n = project.readBoard(wb.id).node(card.id)!;
    expect((n.compact, n.h < 200), (true, true));
    expect(n.w, 3 * (kanbanCountWidth + kanbanColumnGap) - kanbanColumnGap + 2 * kanbanPadding + 8);
    expect(BoardNode.fromJson(n.toJson()).kanbanView, 'vb');
    expect(
      () => project.updateBoardNodes(wb.id, [{'id': card.id, 'kanban_view': 'Nope'}]),
      throwsA(isA<ProjectException>()),
    );
  });
}

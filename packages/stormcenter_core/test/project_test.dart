import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late Project project;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_test');
    project = Project.create(p.join(dir.path, 'proj'), name: 'Test');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('artifacts round-trip through files, renamed with their title', () {
    final a = project.createArtifact(
      title: 'Hello: "world"',
      body: 'Body\n',
      tags: ['x'],
      type: ProjectSchema.question,
    );
    final first = project.pathOf(a.id)!;
    expect(p.basename(first), 'hello-world--${a.id}.md');

    project.updateArtifact(a.id, title: 'Renamed');
    expect(File(first).existsSync(), isFalse);

    final reopened = Project.open(project.root);
    final b = reopened.require(a.id);
    expect(File(p.join(project.root, '.gitattributes')).readAsStringSync(), contains('* -text'));
    expect(b.title, 'Renamed');
    expect(b.body, 'Body\n');
    expect(b.tags, ['x']);
    expect((b.type, b.status), (ProjectSchema.question, ProjectSchema.open));
  });

  test('refresh picks up external edits, additions and deletions', () {
    final a = project.createArtifact(title: 'A');
    final other = Project.open(project.root);
    other.updateArtifact(a.id, body: 'changed by someone else\n');
    final b = other.createArtifact(title: 'B');

    final changes = project.refresh();
    expect(changes.artifacts, containsAll([a.id, b.id]));
    expect(project.require(a.id).body, 'changed by someone else\n');

    File(other.pathOf(b.id)!).deleteSync();
    expect(project.refresh().artifacts, contains(b.id));
    expect(project.artifact(b.id), isNull);
  });

  test('opening a project renames its pre-rename .brainstorm folder', () {
    final state = Directory(p.join(project.root, Project.stateDir));
    final legacy = Directory(p.join(project.root, Project.legacyStateDir));
    state.renameSync(legacy.path);
    File(p.join(legacy.path, 'agent', 'chat.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{"session": "s1"}');

    Project.open(project.root);
    expect(legacy.existsSync(), isFalse);
    expect(File(p.join(state.path, 'agent', 'chat.json')).readAsStringSync(), '{"session": "s1"}');

    // When both exist (e.g. an old copy synced back), the new one wins.
    legacy.createSync();
    Project.open(project.root);
    expect(legacy.existsSync(), isTrue);
    expect(File(p.join(state.path, 'agent', 'chat.json')).existsSync(), isTrue);
  });

  test('only folders hold things; folders nest', () {
    final root = project.createArtifact(title: 'Root', kind: ArtifactKind.folder);
    final sub = project.createArtifact(title: 'Sub', kind: ArtifactKind.folder, parent: root.id);
    final board = project.createArtifact(title: 'Map', kind: ArtifactKind.board, parent: root.id);
    final doc = project.createArtifact(title: 'Doc', parent: sub.id);

    expect(Project.open(project.root).require(root.id).kind, ArtifactKind.folder);
    expect(project.children(root.id).map((a) => a.title), ['Sub', 'Map']);
    expect(project.folderOf(board.id)?.id, root.id);
    expect(project.folderOf(doc.id)?.id, sub.id);
    expect(project.folderOf(root.id), isNull);

    // Documents, boards and media never contain anything.
    for (final container in [doc.id, board.id]) {
      expect(
        () => project.createArtifact(title: 'Inner', parent: container),
        throwsA(isA<ProjectException>()),
      );
      expect(
        () => project.moveArtifact(sub.id, parent: container),
        throwsA(isA<ProjectException>()),
      );
    }
  });

  group('tags', () {
    test('counts, colours, renames, and undo', () {
      final a = project.createArtifact(title: 'A', tags: ['combat', 'map']);
      final b = project.createArtifact(title: 'B', tags: ['combat']);
      expect(project.tagCounts(), {'combat': 2, 'map': 1});
      expect(Project.normalizeTag('  #big idea '), 'big-idea');

      project.transaction('Colour', () => project.setTagColor('combat', '#D9534F'));
      expect(Project.open(project.root).tagColors, {'combat': '#d9534f'});
      expect(() => project.setTagColor('combat', 'red'), throwsA(isA<ProjectException>()));

      // Renaming merges into an existing tag and moves the colour.
      expect(project.renameTag('combat', 'map'), 2);
      expect(project.require(a.id).tags, ['map']);
      expect(project.require(b.id).tags, ['map']);
      expect(project.tagColors, {'map': '#d9534f'});

      final reopened = Project.open(project.root);
      reopened.transaction('Colour', () => reopened.setTagColor('map', null));
      expect(reopened.tagColors, isEmpty);
      reopened.undo();
      expect(reopened.tagColors, {'map': '#d9534f'});
    });

    test('descriptions: saved beside colours, moved by a rename', () {
      project.createArtifact(title: 'A', tags: ['combat']);
      expect(project.tagDescription('combat'), isNull);

      project.transaction('Describe', () => project.setTagDescription('combat', ' Fights and weapons. '));
      project.setTagColor('combat', '#d9534f');
      final reopened = Project.open(project.root);
      expect(reopened.tagDescription('combat'), 'Fights and weapons.');
      expect(reopened.tagColors, {'combat': '#d9534f'}, reason: 'colours kept beside descriptions');

      reopened.renameTag('combat', 'fight');
      expect(reopened.tagDescription('fight'), 'Fights and weapons.');
      expect(reopened.tagDescription('combat'), isNull);
      reopened.setTagDescription('fight', '');
      expect(reopened.tagDescriptions.containsKey('fight'), isFalse);
    });

    test('external edits to tags.json are picked up, bad ones reported', () {
      final file = File(p.join(project.root, Project.tagsFile));
      file.writeAsStringSync('{"version": 1, "colors": {"lore": "#123456", "bad": "blue"}}');
      // Make sure the timestamp moves even on coarse filesystems.
      file.setLastModifiedSync(DateTime.now().add(const Duration(seconds: 2)));
      expect(project.refresh().tags, isTrue);
      expect(project.tagColors, {'lore': '#123456'});
      expect(project.refresh().tags, isFalse);

      file.writeAsStringSync('[1, 2]');
      file.setLastModifiedSync(DateTime.now().add(const Duration(seconds: 4)));
      project.refresh();
      expect(project.tagColors, isEmpty);
      expect(project.problems.single.path, file.path);
    });

    test('tags are arranged in groups, kept through renames, undone, read back', () {
      project.createArtifact(title: 'Parry', tags: ['combat', 'stamina']);
      project.createArtifact(title: 'Forest', tags: ['forest']);
      project.groupTags('Play', ['combat', '#stamina']);
      project.groupTags('World', ['forest', 'stamina']);
      List<String> groups() => [for (final g in project.tagGroups) '${g.name}: ${g.tags.join(' ')}'];
      expect(groups(), ['Play: combat', 'World: forest stamina'], reason: 'a tag is in one group');
      expect(project.tagGroupOf('stamina')?.name, 'World');

      project.renameTag('combat', 'fighting');
      expect(groups().first, 'Play: fighting');
      project.renameTag('fighting', 'forest');
      expect(groups(), ['Play: ', 'World: forest stamina'], reason: 'merged: the target keeps its group');

      project.updateTagGroup('World', to: 'Places', index: 0);
      expect(project.tagGroups.map((g) => g.name), ['Places', 'Play']);
      expect(() => project.updateTagGroup('Play', to: 'Places'), throwsA(isA<ProjectException>()));
      project.ungroupTags(['stamina']);
      expect(project.tagGroupOf('stamina'), isNull);
      project.updateTagGroup('Places', color: '#3A7BD5');
      expect(project.tagGroups.first.color, '#3a7bd5');
      expect(project.tagSections(['stamina', 'forest']).map((s) => (s.$1?.name, s.$2.join(' '))), [
        ('Places', 'forest'),
        (null, 'stamina'),
      ]);
      expect(project.queryValues('tags').map((v) => '${v.v}:${v.detail}'), ['forest:Places', 'stamina:tag'], reason: 'by group');
      expect(() => project.updateTagGroup('Places', color: 'blue'), throwsA(isA<ProjectException>()));
      project.transaction('Remove group', () => project.removeTagGroup('Play'));
      expect(groups(), ['Places: forest']);

      expect(Project.open(project.root).tagGroups.map((g) => '${g.name} ${g.color}: ${g.tags.join(' ')}'), ['Places #3a7bd5: forest']);
      project.undo();
      expect(project.tagGroups.map((g) => g.name), ['Places', 'Play']);
    });
  });

  group('questions', () {
    test('ask links a question to a document or one of its blocks', () {
      final folder = project.createArtifact(title: 'Combat', kind: ArtifactKind.folder);
      final doc = project.createArtifact(title: 'Parry', parent: folder.id, body: 'Costs stamina. ^st01\n');
      final q = project.ask(
        'Can you parry arrows?',
        about: Endpoint(doc.id, 'st01'),
        details: '  With a shield?  ',
        parent: folder.id,
      );
      expect((q.type, q.status), (ProjectSchema.question, ProjectSchema.open));
      expect(q.body, 'With a shield?\n');
      expect(q.parent, folder.id);
      expect(project.aboutOf(q.id).single.anchor, 'st01');
      expect(project.questionsAbout(doc.id).map((a) => a.id), [q.id]);
      expect(
        () => project.ask('?', about: Endpoint(doc.id, 'nope')),
        throwsA(isA<ProjectException>()),
      );
    });

    test('answer writes the answer, links what it shaped and moves the status; reopen moves it back', () {
      final doc = project.createArtifact(title: 'Parry');
      final q = project.ask('Can you parry arrows?', about: Endpoint(doc.id), details: 'Context.');
      final ans = project.createArtifact(title: 'Ranged defence');

      project.answer(q.id, text: 'Only with a shield.', shapes: ans.id);
      var now = project.require(q.id);
      expect(now.status, ProjectSchema.answered);
      expect(now.body, 'Context.\n\n## Answer\n\nOnly with a shield.\n');
      expect(project.shapedBy(q.id).map((a) => a.id), [ans.id]);
      expect(project.shapersOf(ans.id).map((a) => a.id), [q.id]);
      final r = project.relations.singleWhere((r) => r.type == Project.shapesRelation);
      expect((r.from.artifact, r.to.artifact), (q.id, ans.id), reason: 'question shapes document');
      expect(project.questionsAbout(doc.id).map((a) => a.id), [q.id], reason: 'answered ones still listed');

      // A second answer adds to the same section and doesn't duplicate links.
      project.answer(q.id, text: 'Or a parry ring.', shapes: ans.id);
      now = project.require(q.id);
      expect(now.body, 'Context.\n\n## Answer\n\nOnly with a shield.\n\nOr a parry ring.\n');
      expect(project.relations.where((r) => r.type == Project.shapesRelation), hasLength(1));

      project.reopen(q.id);
      expect(project.require(q.id).status, ProjectSchema.open);

      // A leaning question is still open; answering it settles the leaning.
      project.setStatus(q.id, ProjectSchema.leaning);
      expect(project.require(q.id).isOpenQuestion, isTrue);
      project.answer(q.id);
      expect(project.require(q.id).status, ProjectSchema.answered);
      project.reopen(q.id);

      // Without an answer written or linked, it can't be marked answered.
      final bare = project.ask('Bare?');
      expect(() => project.answer(bare.id), throwsA(isA<ProjectException>()));
      expect(() => project.setStatus(bare.id, ProjectSchema.answered), throwsA(isA<ProjectException>()));
      expect(project.require(bare.id).status, ProjectSchema.open);
      expect(() => project.answer(doc.id, text: 'x'), throwsA(isA<ProjectException>()), reason: 'not a question');
      expect(project.shapedBy(q.id), hasLength(1));
      expect(() => project.answer(q.id, shapes: q.id), throwsA(isA<ProjectException>()));

      // Linking what it shaped is an answer too.
      final linked = project.ask('Linked?');
      project.link(Endpoint(linked.id), Endpoint(ans.id), type: Project.shapesRelation);
      expect(project.hasAnswer(project.require(linked.id)), isTrue);
    });
  });

  test('broken files are reported, not fatal', () {
    File(p.join(project.root, 'items', 'bad.md')).writeAsStringSync('nope');
    project.refresh();
    expect(project.problems.single.path, endsWith('bad.md'));
  });

  test('tree ordering and moves', () {
    final root = project.createArtifact(title: 'Root', kind: ArtifactKind.folder);
    final x = project.createArtifact(title: 'X', parent: root.id);
    final y = project.createArtifact(title: 'Y', parent: root.id);
    final z = project.createArtifact(title: 'Z', parent: root.id);
    project.moveArtifact(z.id, parent: root.id, after: x.id);
    expect(project.children(root.id).map((a) => a.title), ['X', 'Z', 'Y']);
    project.moveArtifact(y.id, parent: root.id, first: true);
    expect(project.children(root.id).map((a) => a.title), ['Y', 'X', 'Z']);
    final inner = project.createArtifact(title: 'Inner', kind: ArtifactKind.folder, parent: root.id);
    expect(
      () => project.moveArtifact(root.id, parent: inner.id),
      throwsA(isA<ProjectException>()),
      reason: 'not inside itself',
    );
  });

  test('editBody requires a unique match', () {
    final a = project.createArtifact(title: 'A', body: 'one two two\n');
    expect(
      () => project.editBody(a.id, 'two', '2'),
      throwsA(isA<ProjectException>()),
    );
    project.editBody(a.id, 'one', '1');
    expect(project.require(a.id).body, '1 two two\n');
  });

  test('a thread can quote the words it is about, in its block', () {
    final a = project.createArtifact(title: 'A', body: 'Beacons light up the hills. ^b1\n');
    final t = project.comment(
      artifactId: a.id,
      anchor: 'b1',
      quote: '  light up  ',
      author: 'user',
      body: 'how far?',
    );
    expect(t.quote, 'light up');
    expect(Project.open(project.root).thread(t.id)!.quote, 'light up');

    // Replies keep the quote; a quote without a block is refused.
    project.comment(threadId: t.id, author: 'claude', body: '10 km');
    expect(Project.open(project.root).thread(t.id)!.quote, 'light up');
    expect(
      () => project.comment(artifactId: a.id, quote: 'x', author: 'user', body: '?'),
      throwsA(isA<ProjectException>()),
    );
    // Older files have no quote.
    expect(project.comment(artifactId: a.id, author: 'user', body: 'page').quote, isNull);
  });

  group('promote', () {
    test('a heading section becomes a document beside it, with embed and retargeting', () {
      final folder = project.createArtifact(title: 'F', kind: ArtifactKind.folder);
      final src = project.createArtifact(
        title: 'Doc',
        parent: folder.id,
        body: '''
Intro

## Beacons ^head01
Text about beacons.

### Fire chains
- **Beacon fires** in sequence ^item01

## Other
Rest
''',
      );
      final elsewhere = project.createArtifact(
        title: 'Elsewhere',
        body: 'See [[${src.id}#^item01|fires]] and [[${src.id}#^head01]].\n',
      );
      final rel = project.link(
        Endpoint(elsewhere.id),
        Endpoint(src.id, 'item01'),
        type: 'depends-on',
      );
      final thread = project.comment(
        artifactId: src.id,
        anchor: 'head01',
        author: 'user',
        body: 'expand?',
      );

      final child = project.promote(src.id, heading: 'Beacons');

      expect(child.title, 'Beacons');
      expect(child.parent, folder.id, reason: 'in the source\'s folder');
      expect(child.body, '''
Text about beacons.

## Fire chains
- **Beacon fires** in sequence ^item01
''');
      expect(
        project.require(src.id).body,
        'Intro\n\n![[${child.id}|Beacons]]\n\n## Other\nRest\n',
      );
      expect(project.relation(rel.id)!.to.artifact, child.id);
      expect(project.relation(rel.id)!.to.anchor, 'item01');
      expect(project.thread(thread.id)!.artifact, child.id);
      expect(project.thread(thread.id)!.anchor, isNull);
      expect(
        project.require(elsewhere.id).body,
        'See [[${child.id}#^item01|fires]] and [[${child.id}]].\n',
      );
    });

    test('a list item becomes a document and leaves a link in the list', () {
      final src = project.createArtifact(
        title: 'Doc',
        body: '- first\n- **Big idea**: details\n  more\n- last\n',
      );
      final child = project.promote(src.id, snippet: 'Big idea');
      expect(child.title, 'Big idea');
      expect(child.body, '**Big idea**: details\nmore\n');
      expect(
        project.require(src.id).body,
        '- first\n- [[${child.id}|Big idea]]\n- last\n',
      );
    });

    test('a promoted document goes right after its source; asLink leaves a link', () {
      final src = project.createArtifact(title: 'Doc', body: 'Plain words\n\n## A\na\n');
      project.createArtifact(title: 'Next');
      final a = project.promote(src.id, heading: 'A', tags: ['question']);
      expect(project.children(null).map((x) => x.title), ['Doc', 'A', 'Next']);
      expect(a.tags, ['question']);

      final b = project.promote(src.id, snippet: 'Plain', asLink: true);
      expect(b.title, 'Plain words');
      expect(project.require(src.id).body, '[[${b.id}|Plain words]]\n\n![[${a.id}|A]]\n');
    });
  });

  test('anchorBlock is idempotent', () {
    final a = project.createArtifact(
      title: 'A',
      body: 'para one\n\npara two\n',
    );
    final anchor = project.anchorBlock(a.id, snippet: 'two');
    expect(project.anchorBlock(a.id, snippet: 'two'), anchor);
    expect(project.require(a.id).body, 'para one\n\npara two ^$anchor\n');
  });

  test('links validate their endpoints', () {
    final a = project.createArtifact(title: 'A');
    expect(
      () => project.link(Endpoint(a.id), Endpoint('missing0')),
      throwsA(isA<ProjectException>()),
    );
    expect(
      () => project.link(Endpoint(a.id, 'nope'), Endpoint(a.id)),
      throwsA(isA<ProjectException>()),
    );
  });

  test('delete moves the subtree and everything attached to trash', () {
    final root = project.createArtifact(title: 'Root', kind: ArtifactKind.folder);
    final child = project.createArtifact(title: 'Child', parent: root.id);
    final keep = project.createArtifact(
      title: 'Keep',
      body: 'mentions [[${child.id}]]\n',
    );
    project.link(Endpoint(keep.id), Endpoint(child.id));
    project.comment(artifactId: child.id, author: 'user', body: 'hi');
    final board = project.createArtifact(
      title: 'Board',
      kind: ArtifactKind.board,
    );
    final nodes = project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: child.id),
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: keep.id),
    ]);
    project.connectOnBoard(board.id, nodes[0].id, nodes[1].id);

    expect(
      () => project.deleteArtifact(root.id),
      throwsA(isA<ProjectException>()),
    );
    final result = project.deleteArtifact(root.id, recursive: true);

    expect(result.removed, unorderedEquals([root.id, child.id]));
    expect(result.danglingIn, [keep.id]);
    expect(project.relations, isEmpty);
    expect(project.threads, isEmpty);
    expect(project.readBoard(board.id).nodes.single.artifact, keep.id);
    expect(project.readBoard(board.id).edges, isEmpty);
    final trash = Directory(p.join(project.root, '.stormcenter', 'trash'));
    expect(
      trash.listSync(recursive: true).whereType<File>().length,
      greaterThanOrEqualTo(4),
    );
    expect(Project.open(project.root).artifacts.length, 2);
  });

  group('boards', () {
    test('connectors between artifacts own a relation', () {
      final board = project.createArtifact(
        title: 'Board',
        kind: ArtifactKind.board,
      );
      final a = project.createArtifact(title: 'A');
      final b = project.createArtifact(title: 'B');
      final nodes = project.placeOnBoard(board.id, [
        BoardNode(
          id: '',
          type: BoardNodeType.artifact,
          artifact: a.id,
          x: double.nan,
          y: double.nan,
        ),
        BoardNode(
          id: '',
          type: BoardNodeType.artifact,
          artifact: b.id,
          x: double.nan,
          y: double.nan,
        ),
        BoardNode(
          id: '',
          type: BoardNodeType.sticky,
          text: 'note',
          x: 10,
          y: 500,
        ),
      ]);
      expect(nodes[1].x, greaterThan(nodes[0].x));
      expect(nodes[2].y, 500);

      final edge = project.connectOnBoard(
        board.id,
        nodes[0].id,
        nodes[1].id,
        relationType: 'expands',
      );
      final drawing = project.connectOnBoard(
        board.id,
        nodes[0].id,
        nodes[2].id,
      );
      expect(project.relation(edge.relation!)!.type, 'expands');
      expect(drawing.relation, isNull);

      // Taking a card off the board keeps its relations; deleting the
      // connector itself deletes the relation.
      final again = project.connectOnBoard(board.id, nodes[0].id, nodes[1].id, relationType: 'expands');
      expect(again.id, edge.id);
      project.removeFromBoard(board.id, [nodes[1].id]);
      expect(project.relations, hasLength(1));
      final b2 = project.placeOnBoard(board.id, [BoardNode(id: '', type: BoardNodeType.artifact, artifact: b.id)]).single;
      final redrawn = project.connectOnBoard(board.id, nodes[0].id, b2.id);
      expect(redrawn.relation, edge.relation);
      project.removeFromBoard(board.id, [redrawn.id]);
      expect(project.relations, isEmpty);
      project.removeFromBoard(board.id, [b2.id]);
      final data = project.readBoard(board.id);
      expect(data.nodes.length, 2);
      expect(data.edges.single.id, drawing.id);

      final json = jsonDecode(
        File(p.join(project.root, project.require(board.id).file!))
            .readAsStringSync(),
      ) as Map;
      expect(json['version'], 1);
    });

    test('a board cannot contain itself', () {
      final board = project.createArtifact(
        title: 'Board',
        kind: ArtifactKind.board,
      );
      expect(
        () => project.placeOnBoard(board.id, [
          BoardNode(id: '', type: BoardNodeType.artifact, artifact: board.id),
        ]),
        throwsA(isA<ProjectException>()),
      );
    });

    test('threads pin to nodes or points; a removed node leaves its pins in place', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final placed = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.sticky, text: 'Hook', x: 100, y: 50, w: 180, h: 120),
      ]);
      final sticky = placed.single;
      final onNode = project.comment(
        artifactId: board.id,
        pin: BoardPin.node(sticky.id),
        author: 'user',
        body: 'Too vague',
      );
      final onPoint = project.comment(
        artifactId: board.id,
        pin: const BoardPin.at(-40, 300),
        author: 'user',
        body: 'Something goes here',
      );
      expect(project.thread(onNode.id)!.pin!.node, sticky.id);
      expect(project.describePin(onNode), 'sticky ${sticky.id} "Hook"');
      expect(project.thread(onPoint.id)!.pin!.x, -40);
      expect(
        () => project.comment(artifactId: board.id, pin: const BoardPin.node('nope'), author: 'user', body: 'x'),
        throwsA(isA<ProjectException>()),
      );
      final doc = project.createArtifact(title: 'Doc');
      expect(
        () => project.comment(artifactId: doc.id, pin: const BoardPin.at(0, 0), author: 'user', body: 'x'),
        throwsA(isA<ProjectException>()),
        reason: 'only boards take pins',
      );

      project.transaction('remove', () => project.removeFromBoard(board.id, [sticky.id]));
      final moved = project.thread(onNode.id)!.pin!;
      expect((moved.node, moved.x, moved.y), (null, 280, 50), reason: 'at the node\'s top-right corner');
      project.undo();
      expect(project.thread(onNode.id)!.pin!.node, sticky.id, reason: 'undo restores the pin');
    });

    test('dragging a block out of a card makes a linked document beside it', () {
      final folder = project.createArtifact(title: 'Combat', kind: ArtifactKind.folder);
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board, parent: folder.id);
      final doc = project.createArtifact(
        title: 'Parry',
        parent: folder.id,
        body: 'Intro line.\n\n## Timing\n\nA tight window.\n\nPerfect parries refund stamina. ^pp01\n',
      );
      final card = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.artifact, artifact: doc.id, x: 0, y: 0),
      ]).single;
      project.comment(artifactId: doc.id, anchor: 'pp01', author: 'user', body: 'Too generous?');

      final out = project.promoteOntoBoard(board.id, card.id, blockIndex: 1, x: 400, y: 50);
      expect(out.document.title, 'Timing');
      expect(out.document.parent, folder.id);
      expect(out.document.body, 'A tight window.\n\nPerfect parries refund stamina. ^pp01\n');
      expect(project.require(doc.id).body, 'Intro line.\n\n[[${out.document.id}|Timing]]\n');
      expect((out.node.x, out.node.y), (400, 50));

      final r = project.relations.single;
      expect((r.type, r.from.artifact, r.to.artifact), ('expands', out.document.id, doc.id));
      expect(project.readBoard(board.id).edges.single.relation, r.id);
      expect(project.threadsFor(out.document.id), hasLength(1), reason: 'threads inside the block follow it');

      final sticky = project.placeOnBoard(board.id, [BoardNode(id: '', type: BoardNodeType.sticky, text: 'x')]).single;
      expect(
        () => project.promoteOntoBoard(board.id, sticky.id, blockIndex: 0, x: 0, y: 0),
        throwsA(isA<ProjectException>()),
      );
    });

    test('a short one-line block becomes a title with an empty body', () {
      final doc = project.createArtifact(title: 'Doc', body: 'Fire spreads fast. ^fs01\n\nA longer paragraph that goes well past the eight words of a title.\n');
      final t = project.comment(artifactId: doc.id, anchor: 'fs01', author: 'user', body: 'How fast?');
      final short = project.promote(doc.id, blockIndex: 0, asLink: true);
      expect((short.title, short.body), ('Fire spreads fast.', ''));
      expect((project.thread(t.id)!.artifact, project.thread(t.id)!.anchor), (short.id, null));

      final long = project.promote(doc.id, snippet: 'A longer paragraph');
      expect(long.title, 'A longer paragraph that goes well past the');
      expect(long.body, 'A longer paragraph that goes well past the eight words of a title.\n');
    });

    test('a connector can stand for an existing relation', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final doc = project.createArtifact(title: 'Doc');
      final q = project.ask('Why?', about: Endpoint(doc.id));
      final nodes = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.artifact, artifact: doc.id),
        BoardNode(id: '', type: BoardNodeType.artifact, artifact: q.id),
      ]);
      final r = project.relations.single;
      final edge = project.connectOnBoard(board.id, nodes[1].id, nodes[0].id, relationId: r.id);
      expect(edge.relation, r.id);
      expect(project.relations, hasLength(1));
    });

    test('connecting two cards reuses the relation between them, in its direction', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final a = project.createArtifact(title: 'A');
      final b = project.createArtifact(title: 'B');
      final r = project.link(Endpoint(a.id), Endpoint(b.id), type: 'expands');
      final nodes = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.artifact, artifact: a.id),
        BoardNode(id: '', type: BoardNodeType.artifact, artifact: b.id),
      ]);
      // Drawn backwards: it still stands for A expands B, pointing A -> B.
      final edge = project.connectOnBoard(board.id, nodes[1].id, nodes[0].id);
      expect((edge.relation, edge.from, edge.to), (r.id, nodes[0].id, nodes[1].id));
      expect(project.relations, hasLength(1));
      // The same relation again: the same connector, not a second one.
      expect(project.connectOnBoard(board.id, nodes[0].id, nodes[1].id).id, edge.id);
      expect(project.readBoard(board.id).edges, hasLength(1));
      // Another type is another relation.
      project.connectOnBoard(board.id, nodes[0].id, nodes[1].id, relationType: 'contradicts');
      expect(project.relations, hasLength(2));
    });

    test('a board can fold answered questions into the decision they shaped', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final d = project.createArtifact(title: 'Decision', type: 'idea', status: 'decided');
      // An idea the answer only refined doesn't stand for it.
      final refined = project.createArtifact(title: 'Refined idea', type: 'idea');
      final own = project.ask('Answer of its own?');
      final q = project.ask('Which one?');
      final open = project.ask('Still open?');
      project.answer(q.id, shapes: d.id);
      project.placeOnBoard(board.id, [
        for (final x in [d, q, open]) BoardNode(id: '', type: BoardNodeType.artifact, artifact: x.id),
      ]);
      List<String?> shown() => [for (final n in project.readBoard(board.id).nodes) n.artifact];

      expect(project.foldAnswered(board.id, true), 1);
      expect(shown(), [d.id, open.id]);
      project.placeOnBoard(board.id, [
        for (final x in [refined, own]) BoardNode(id: '', type: BoardNodeType.artifact, artifact: x.id),
      ]);
      project.answer(own.id, text: 'Yes.', shapes: refined.id);
      expect(shown(), [d.id, open.id, refined.id, own.id], reason: 'an idea it refined is not a decision');
      project.removeFromBoard(board.id, [for (final n in project.readBoard(board.id).nodes) if (n.artifact == refined.id || n.artifact == own.id) n.id]);
      expect(Project.open(project.root).readBoard(board.id).foldAnswered, isTrue);

      // Answered later, by something on the board: it leaves too.
      project.answer(open.id, shapes: d.id);
      expect(shown(), [d.id]);

      // Unfolded, both come back under the decision, connected to it.
      expect(project.foldAnswered(board.id, false), 2);
      final b = project.readBoard(board.id);
      final dn = b.nodes.firstWhere((n) => n.artifact == d.id);
      expect(shown().toSet(), {d.id, q.id, open.id});
      for (final n in b.nodes.where((n) => n.artifact != d.id)) {
        expect(n.y, greaterThan(dn.y + dn.h - 1), reason: 'below what it shaped');
      }
      expect(b.edges, hasLength(2));
      expect(project.foldAnswered(board.id, false), 0, reason: 'already unfolded');
    });

    test('drawing relations ties plain connectors and adds the missing ones', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final a = project.createArtifact(title: 'A');
      final b = project.createArtifact(title: 'B');
      final c = project.createArtifact(title: 'C');
      final off = project.createArtifact(title: 'Not on the board');
      final ab = project.link(Endpoint(a.id), Endpoint(b.id), type: 'expands');
      final cb = project.link(Endpoint(c.id), Endpoint(b.id), type: 'contradicts');
      project.link(Endpoint(a.id), Endpoint(off.id), type: 'related');
      final nodes = project.placeOnBoard(board.id, [
        for (final x in [a, b, c]) BoardNode(id: '', type: BoardNodeType.artifact, artifact: x.id),
      ]);
      final plain = project.connectOnBoard(board.id, nodes[1].id, nodes[0].id, asRelation: false, label: 'see');
      // A label that only names a type would hide the relation's own.
      final typed = project.connectOnBoard(board.id, nodes[2].id, nodes[1].id, asRelation: false, label: 'Related');

      expect(project.drawRelations(board.id), (tied: 2, added: 0));
      final edges = project.readBoard(board.id).edges;
      expect(edges, hasLength(2));
      expect(edges.singleWhere((e) => e.id == typed.id).label, isNull);
      final tied = edges.singleWhere((e) => e.id == plain.id);
      expect((tied.relation, tied.from, tied.to, tied.label), (ab.id, nodes[0].id, nodes[1].id, 'see'));
      expect(edges.singleWhere((e) => e.id != plain.id).relation, cb.id);
      expect(project.relations, hasLength(3), reason: 'no relation created');
      expect(project.drawRelations(board.id), (tied: 0, added: 0), reason: 'nothing left to draw');
    });

    test('a frame holds what lies in it, and moving it moves them', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final placed = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.sticky, x: 0, y: 0, w: 100, h: 100),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 200, y: 50, w: 100, h: 100),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 2000, y: 0, w: 100, h: 100),
      ]);
      final frame = project.frameNodes(board.id, [placed[0].id, placed[1].id], title: 'Group');
      expect((frame.x, frame.y, frame.w, frame.h), (-40.0, -120.0, 380.0, 310.0));
      final data = project.readBoard(board.id);
      expect(data.nodes.first.id, frame.id, reason: 'drawn under the rest');
      expect(data.inside(data.node(frame.id)!).map((n) => n.id), [placed[0].id, placed[1].id]);

      project.updateBoardNodes(board.id, [
        {'id': frame.id, 'x': 960, 'y': -120},
      ]);
      final moved = project.readBoard(board.id);
      expect(moved.node(placed[0].id)!.x, 1000);
      expect(moved.node(placed[1].id)!.x, 1200);
      expect(moved.node(placed[2].id)!.x, 2000, reason: 'outside the frame');
    });

    test('arranging by connections puts a lone question under its card, links side by side, and is stable', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final docs = [for (var i = 0; i < 7; i++) project.createArtifact(title: 'D$i')];
      final nodes = project.placeOnBoard(board.id, [
        for (final (i, d) in docs.indexed)
          BoardNode(id: '', type: BoardNodeType.artifact, artifact: d.id, x: (i % 4) * 400.0, y: (i ~/ 4) * 300.0, w: 320, h: 200),
      ]);
      final frame = project.frameNodes(board.id, [for (final n in nodes) n.id], title: 'F');
      // A chain D0-D5-D1-D4 laid out apart, and D6 (a question) about D3.
      for (final (a, b) in [(0, 5), (5, 1), (1, 4), (6, 3)]) {
        project.connectOnBoard(board.id, nodes[a].id, nodes[b].id, relationType: 'related');
      }

      expect(project.arrangeByLinks(board.id, frameId: frame.id), greaterThan(0));
      final data = project.readBoard(board.id);
      BoardNode at(int i) => data.node(nodes[i].id)!;
      expect((at(6).x, at(6).y), (at(3).x, at(3).y + at(3).h + 40), reason: 'the question right below its card');
      for (final (a, b) in [(0, 5), (5, 1), (1, 4)]) {
        final d = (at(a).x - at(b).x).abs() + (at(a).y - at(b).y).abs();
        expect(d, lessThanOrEqualTo(600), reason: 'D$a and D$b side by side');
      }
      final f = data.node(frame.id)!;
      expect(f.members, hasLength(7));
      for (var i = 0; i < 7; i++) {
        expect(at(i).x >= f.x && at(i).y >= f.y && at(i).x + at(i).w <= f.x + f.w && at(i).y + at(i).h <= f.y + f.h, isTrue);
        for (var j = i + 1; j < 7; j++) {
          expect(Rect(at(i)).overlaps(Rect(at(j)), 0), isFalse, reason: '$i/$j');
        }
      }
      expect(project.arrangeByLinks(board.id), 0, reason: 'again, nothing moves');
    });

    test('arranging lays nodes out in a grid, and fits a frame around its own', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final placed = project.placeOnBoard(board.id, [
        for (var i = 0; i < 4; i++) BoardNode(id: '', type: BoardNodeType.sticky, x: i * 37.0, y: 500 - i * 3.0, w: 100, h: 100),
      ]);
      project.arrangeNodes(board.id, [for (final n in placed) n.id], gap: 20);
      final grid = project.readBoard(board.id);
      final at = [for (final n in placed) (grid.node(n.id)!.x, grid.node(n.id)!.y)];
      expect(at, [(0.0, 491.0), (120.0, 491.0), (0.0, 611.0), (120.0, 611.0)]);

      final frame = project.frameNodes(board.id, [for (final n in placed) n.id], title: 'F');
      project.arrangeNodes(board.id, [frame.id], columns: 4, gap: 10);
      final row = project.readBoard(board.id);
      expect({for (final n in placed) row.node(n.id)!.y}, {frame.y + Project.frameTitleBand + 40});
      final f = row.node(frame.id)!;
      expect((f.w, f.h), (4 * 100 + 3 * 10 + 80.0, Project.frameTitleBand + 100 + 80));
    });

    test('tidying spreads overlapping nodes apart, frames with their contents', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final placed = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.sticky, x: 0, y: 0, w: 100, h: 100),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 30, y: 10, w: 100, h: 100),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 500, y: 0, w: 100, h: 100),
      ]);
      final frame = project.frameNodes(board.id, [placed[0].id, placed[1].id], title: 'F');
      // A loose card dropped on the frame's edge, and nothing else touching.
      final stray = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.sticky, x: frame.x + frame.w - 20, y: 300, w: 100, h: 100),
      ]).single;
      expect(project.tidyBoard(board.id), greaterThan(0));
      final b = project.readBoard(board.id);
      Rect r(String id) => Rect(b.node(id)!);
      expect(r(placed[0].id).overlaps(r(placed[1].id), 40), isFalse);
      final f = b.node(frame.id)!;
      expect(b.inside(f).map((n) => n.id).toSet(), {placed[0].id, placed[1].id});
      expect(r(frame.id).overlaps(r(stray.id), 80), isFalse);
      expect(r(frame.id).overlaps(r(placed[2].id), 80), isFalse);
      expect(project.tidyBoard(board.id), 0, reason: 'already tidy');
    });

    test('tidying a grid of frames after cards grew keeps the layout and stays compact', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final frames = <BoardNode>[];
      final cards = <String, List<String>>{};
      for (var fy = 0; fy < 2; fy++) {
        for (var fx = 0; fx < 2; fx++) {
          final ox = fx * 1320.0, oy = fy * 1000.0;
          final placed = project.placeOnBoard(board.id, [
            for (var i = 0; i < 6; i++)
              BoardNode(id: '', type: BoardNodeType.sticky, x: ox + 20 + (i % 3) * 360, y: oy + 90 + (i ~/ 3) * 280, w: 320, h: 220),
          ]);
          final f = project.frameNodes(board.id, [for (final n in placed) n.id], title: 'F$fx$fy');
          frames.add(f);
          cards[f.id] = [for (final n in placed) n.id];
        }
      }
      // Every card grows to three times its height, past its frame.
      project.updateBoardNodes(board.id, [
        for (final ids in cards.values)
          for (final id in ids) {'id': id, 'h': 660},
      ]);
      project.tidyBoard(board.id);
      final b = project.readBoard(board.id);
      final all = [for (final ids in cards.values) ...ids];
      for (var i = 0; i < all.length; i++) {
        for (var j = i + 1; j < all.length; j++) {
          expect(Rect(b.node(all[i])!).overlaps(Rect(b.node(all[j])!), 39), isFalse, reason: '${all[i]} ${all[j]}');
        }
      }
      for (final f in frames) {
        final fr = b.node(f.id)!;
        for (final id in cards[f.id]!) {
          final n = b.node(id)!;
          expect(n.x >= fr.x && n.y >= fr.y && n.x + n.w <= fr.x + fr.w && n.y + n.h <= fr.y + fr.h, isTrue,
              reason: 'card $id stays in its frame');
        }
        for (final g in frames) {
          if (g != f) expect(Rect(fr).overlaps(Rect(b.node(g.id)!), 79), isFalse);
        }
        // Still a 2x2 grid of frames, about where it was.
        expect(fr.x, lessThan(3000));
      }
      expect(b.node(frames[1].id)!.x, greaterThan(b.node(frames[0].id)!.x));
      expect(b.node(frames[2].id)!.y, greaterThan(b.node(frames[0].id)!.y));
      expect(project.tidyBoard(board.id), 0, reason: 'already tidy');
    });

    test('a frame wraps its members: it follows them, takes in what is dropped on it, lets go of what leaves', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final placed = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.sticky, x: 0, y: 0, w: 100, h: 100),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 200, y: 0, w: 100, h: 100),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 2000, y: 0, w: 100, h: 100),
      ]);
      final [a, b, c] = [for (final n in placed) n.id];
      final frame = project.frameNodes(board.id, [a, b], title: 'Group');
      (double, double, double, double) box() {
        final f = project.readBoard(board.id).node(frame.id)!;
        return (f.x, f.y, f.w, f.h);
      }

      // A member moved within the frame, further out: the frame grows to
      // keep wrapping it.
      project.updateBoardNodes(board.id, [
        {'id': b, 'x': 220, 'y': 60},
      ]);
      expect(box(), (-40.0, -120.0, 400.0, 320.0));
      expect(project.readBoard(board.id).node(frame.id)!.members, [a, b]);

      // Dropped on the frame, c joins it; the frame fits around it.
      project.updateBoardNodes(board.id, [
        {'id': c, 'x': 150, 'y': 150},
      ]);
      expect(project.readBoard(board.id).node(frame.id)!.members, [a, b, c]);

      // Moved out of the frame's area, b leaves, and the frame shrinks.
      project.updateBoardNodes(board.id, [
        {'id': b, 'x': 3000, 'y': 0},
      ]);
      expect(project.readBoard(board.id).node(frame.id)!.members, [a, c]);
      expect(box(), (-40.0, -120.0, 330.0, 410.0));

      // Or set outright, wherever the node is.
      project.updateBoardNodes(board.id, [
        {'id': b, 'frame': frame.id},
      ]);
      expect(project.readBoard(board.id).node(frame.id)!.members, [a, c, b]);
      project.updateBoardNodes(board.id, [
        {'id': b, 'frame': null},
      ]);
      expect(project.readBoard(board.id).node(frame.id)!.members, [a, c]);

      // Removing the frame keeps what it held.
      project.removeFromBoard(board.id, [frame.id]);
      expect(project.readBoard(board.id).nodes.map((n) => n.id).toSet(), {a, b, c});
    });

    test('nested frames: the inner one is a member of the outer one, both fit', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final placed = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.sticky, x: 0, y: 0, w: 100, h: 100),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 400, y: 0, w: 100, h: 100),
      ]);
      final outer = project.frameNodes(board.id, [for (final n in placed) n.id], title: 'Outer');
      final inner = project.frameNodes(board.id, [placed[0].id], title: 'Inner');
      var b = project.readBoard(board.id);
      expect(b.node(outer.id)!.members, [placed[1].id, inner.id]);
      expect(b.framesOf(b.node(placed[0].id)!).map((f) => f.id), [inner.id, outer.id]);
      final o = b.node(outer.id)!, i = b.node(inner.id)!;
      expect(o.x <= i.x - 40 && o.y <= i.y - 120, isTrue, reason: 'outer wraps inner, title band included');

      // Removing the inner frame hands its card to the outer one.
      project.removeFromBoard(board.id, [inner.id]);
      b = project.readBoard(board.id);
      expect(b.node(outer.id)!.members!.toSet(), {placed[0].id, placed[1].id});
    });

    test('frames saved before they recorded members hold what lies in them', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final placed = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.sticky, x: 0, y: 0, w: 100, h: 100),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 900, y: 0, w: 100, h: 100),
      ]);
      final file = File(p.join(project.root, project.require(board.id).file!));
      final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      (json['nodes'] as List).insert(0, {'id': 'old', 'type': 'frame', 'text': 'Old', 'x': -50, 'y': -100, 'w': 400, 'h': 400});
      file.writeAsStringSync(jsonEncode(json));
      expect(project.readBoard(board.id).node('old')!.members, [placed[0].id]);
    });

    test('rectangles become frames that hold what lies in them, titled by their label', () {
      final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final placed = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.shape, shape: 'rect', color: '#f4f4f4', x: 0, y: 0, w: 800, h: 500),
        BoardNode(id: '', type: BoardNodeType.text, text: '## Cultures', x: 20, y: 15, w: 700, h: 60),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 40, y: 100, w: 100, h: 100),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 1000, y: 100, w: 100, h: 100),
      ]);
      final frames = project.shapesToFrames(board.id, [placed[0].id]);
      final b = project.readBoard(board.id);
      final f = b.node(frames.single.id)!;
      expect((f.type, f.text, f.color), (BoardNodeType.frame, 'Cultures', null));
      expect(f.members, [placed[2].id]);
      expect(b.node(placed[1].id), isNull, reason: 'the label became the title');
      expect(b.nodes.first.id, f.id, reason: 'drawn under the rest');
    });

    test('tags are added to and removed from many artifacts at once', () {
      final a = project.createArtifact(title: 'A', tags: ['lore', 'old']);
      final b = project.createArtifact(title: 'B', tags: ['map']);
      final c = project.createArtifact(title: 'C', tags: ['world-shape']);
      expect(project.tagArtifacts([a.id, b.id, c.id], add: ['world shape'], remove: ['old']), 2);
      expect(project.require(a.id).tags, ['lore', 'world-shape']);
      expect(project.require(b.id).tags, ['map', 'world-shape']);
      expect(project.require(c.id).tags, ['world-shape'], reason: 'already had it');
      expect(() => project.tagArtifacts(['nope'], add: ['x']), throwsA(isA<ProjectException>()));
    });
  });

  test('comments open threads, reply, resolve and reopen', () {
    final a = project.createArtifact(title: 'A', body: 'para\n');
    final anchor = project.anchorBlock(a.id, snippet: 'para');
    final t = project.comment(
      artifactId: a.id,
      anchor: anchor,
      author: 'user',
      body: '@claude thoughts?',
    );
    project.comment(threadId: t.id, author: 'claude', body: 'Some.');
    project.resolveThread(t.id);
    expect(project.threadsFor(a.id), isEmpty);
    project.comment(threadId: t.id, author: 'user', body: 'more');
    final reopened = Project.open(project.root).thread(t.id)!;
    expect(reopened.resolved, isFalse);
    expect(reopened.comments.map((c) => c.author), ['user', 'claude', 'user']);
  });

  test('an artifact whose file is held open is not deleted, and nothing else moves', () {
    final src = File(p.join(dir.path, 'clip.mp4'))..writeAsBytesSync([0, 0, 0, 24]);
    final clip = project.importFile(src.path);
    final file = File(p.join(project.root, clip.file!));
    final open = file.openSync();
    var closed = false;
    addTearDown(() {
      if (!closed) open.closeSync();
    });
    expect(
      () => project.transaction('Delete', () => project.deleteArtifact(clip.id)),
      throwsA(isA<ProjectException>().having((e) => e.message, 'message', contains('open in another program'))),
    );
    expect(project.artifact(clip.id), isNotNull);
    expect(file.existsSync(), isTrue);
    expect(Project.open(project.root).artifact(clip.id), isNotNull);
    // Let go of, it deletes.
    open.closeSync();
    closed = true;
    project.transaction('Delete', () => project.deleteArtifact(clip.id));
    expect(file.existsSync(), isFalse);
    project.undo();
    expect(file.existsSync(), isTrue);
  }, skip: Platform.isWindows ? false : 'only Windows refuses to move an open file');

  test('comments and whole threads are deleted, and undone', () {
    final a = project.createArtifact(title: 'A', body: 'para\n');
    final t = project.comment(artifactId: a.id, author: 'user', body: 'one');
    final second = project.comment(threadId: t.id, author: 'claude', body: 'two').comments.last;
    project.transaction('Delete comment', () => project.deleteComment(t.id, second.id));
    expect(project.thread(t.id)!.comments.map((c) => c.body), ['one']);
    expect(() => project.deleteComment(t.id, 'nope'), throwsA(isA<ProjectException>()));
    // The last comment takes the thread with it.
    project.transaction('Delete comment', () => project.deleteComment(t.id, t.comments.single.id));
    expect(project.thread(t.id), isNull);
    project.undo();
    expect(project.thread(t.id)!.comments.map((c) => c.body), ['one']);

    project.transaction('Delete thread', () => project.deleteThread(t.id));
    expect(project.thread(t.id), isNull);
    expect(Project.open(project.root).thread(t.id), isNull);
    project.undo();
    expect(Project.open(project.root).thread(t.id), isNotNull);
    expect(() => project.deleteThread('nope'), throwsA(isA<ProjectException>()));
  });

  test('search ranks title hits and filters by tag, type, status and field', () {
    project.createArtifact(title: 'Dragons', body: 'big\n');
    project.createArtifact(
      title: 'Caves',
      body: 'a dragon sleeps here\n',
      tags: ['lore'],
      type: ProjectSchema.question,
    );
    final hits = project.search('dragon');
    expect(hits.map((h) => h.artifact.title), ['Dragons', 'Caves']);
    expect(hits[1].snippet, 'a dragon sleeps here');
    expect(
      project
          .search('', tag: 'lore')
          .map((h) => h.artifact.title),
      ['Caves'],
    );
    expect(project.search('', filters: [('status', 'open')]).map((h) => h.artifact.title), ['Caves']);
    expect(project.search('', filters: [('type', 'idea')]), isEmpty);

    final q = project.parseQuery('kind:document dragon #Lore status:OPEN tag:x nope:y "quoted"');
    expect(q.words, 'dragon nope:y');
    expect(q.phrases, ['quoted']);
    expect(q.kind, ArtifactKind.document);
    expect(q.filters, [('tags', 'lore'), ('status', 'open'), ('tags', 'x')]);
  });

  test('search finds a document by its id, as a link, or a block of it', () {
    final a = project.createArtifact(title: 'Pricing', body: 'Plans.\n');
    project.createArtifact(title: 'Other', body: 'Mentions ${a.id} in passing.\n');
    for (final text in [a.id, '[${a.id}]', '[[${a.id}|Pricing]]', a.id.toUpperCase()]) {
      expect(project.find(project.parseQuery(text)).hits.first.artifact.id, a.id, reason: text);
    }
    final block = project.find(project.parseQuery('${a.id}#b3k9')).hits.first;
    expect((block.artifact.id, block.anchor), (a.id, 'b3k9'));
    expect(
      project.find(project.parseQuery('${a.id} type:idea')).hits.map((h) => h.artifact.id),
      isNot(contains(a.id)),
      reason: 'filters still apply',
    );
  });

  test('search by title, phrase, folder, missing value and exclusion, sorted', () {
    project.defineField(
      const FieldDef(key: 'priority', kind: FieldKind.choice, options: [FieldOption('now'), FieldOption('later')]),
    );
    final story = project.createArtifact(title: 'Story', kind: ArtifactKind.folder);
    final sub = project.createArtifact(title: 'Seals', kind: ArtifactKind.folder, parent: story.id);
    final a = project.createArtifact(
      title: 'The corruption front',
      body: 'It spreads like fire.\n',
      parent: sub.id,
      type: 'idea',
      fields: {'priority': 'now'},
    );
    final b = project.createArtifact(title: 'Fire spirits', body: 'Born where the front passed.\n', type: 'idea');
    final c = project.createArtifact(title: 'Old corruption notes', body: 'like fire spreads\n', parent: story.id);
    List<String> titles(String text, {String sort = 'relevance'}) =>
        [for (final h in project.find(project.parseQuery(text), sort: sort).hits) h.artifact.title];

    expect(titles('title:fire'), ['Fire spirits']);
    expect(titles('"spreads like fire"'), ['The corruption front']);
    expect(titles('fire in:Story'), unorderedEquals(['The corruption front', 'Old corruption notes']));
    expect(titles('fire in:${sub.id}'), ['The corruption front']);
    expect(titles('in:nowhere'), isEmpty);
    expect(titles('type:idea priority:none'), ['Fire spirits']);
    expect(titles('type:none kind:document'), ['Old corruption notes']);
    expect(titles('fire -corruption'), ['Fire spirits']);
    expect(titles('fire -priority:now -"old corruption"'), ['Fire spirits']);
    expect(titles('kind:document', sort: 'title'), ['Fire spirits', 'Old corruption notes', 'The corruption front']);
    project.editBody(a.id, 'fire', 'flame');
    expect(titles('kind:document', sort: 'updated').first, 'The corruption front');
    final some = project.find(project.parseQuery('kind:document'), limit: 1);
    expect((some.hits.length, some.total), (1, 3));
    final all = project.find(project.parseQuery('kind:document'), limit: 0);
    expect((all.hits.length, all.total), (3, 3));
    expect(b.id, isNotEmpty);
    expect(c.id, isNotEmpty);
  });

  test('grep finds lines with their numbers, as text or a pattern', () {
    final folder = project.createArtifact(title: 'F', kind: ArtifactKind.folder);
    final a = project.createArtifact(title: 'A', body: 'one\nTwo seals\nthree\nseal four\n', parent: folder.id);
    project.createArtifact(title: 'B', body: 'a seal here\n');
    final all = project.grepLines('seal');
    expect([for (final l in all.lines) '${l.artifact.title}:${l.line}'], unorderedEquals(['A:2', 'A:4', 'B:1']));
    expect(project.grepLines('seal', within: folder.id).total, 2);
    expect(project.grepLines('^seal', regex: true, only: a.id).lines.single.line, 4);
    expect(project.grepLines('Two', caseSensitive: true).total, 1);
    expect(project.grepLines('two', caseSensitive: true).total, 0);
    expect(project.grepLines('a.c').total, 0, reason: 'plain text: the dot is a dot');
    expect(() => project.grepLines('(', regex: true), throwsA(isA<ProjectException>()));
    final few = project.grepLines('seal', limit: 1);
    expect((few.lines.length, few.total), (1, 3));
  });

  test('edits: several at once, replace all, by lines, appended, and refused when stale', () {
    final a = project.createArtifact(title: 'Doc', body: 'alpha\nbeta\ngamma\nbeta\n');
    project.editBodyMany(a.id, [('alpha', 'ALPHA', false), ('beta', 'BETA', true)]);
    expect(project.require(a.id).body, 'ALPHA\nBETA\ngamma\nBETA\n');
    // All or nothing: the second edit fails, so the first is not kept.
    expect(
      () => project.editBodyMany(a.id, [('gamma', 'G', false), ('missing', 'x', false)]),
      throwsA(isA<ProjectException>().having((e) => e.message, 'message', contains('Edit 2'))),
    );
    expect(project.require(a.id).body, contains('gamma'));
    expect(() => project.editBody(a.id, 'BETA', 'b'), throwsA(isA<ProjectException>()));

    project.replaceLines(a.id, 2, 3, 'two\nthree\nmore');
    expect(project.require(a.id).body, 'ALPHA\ntwo\nthree\nmore\nBETA\n');
    project.replaceLines(a.id, 1, 0, 'first');
    expect(project.require(a.id).body.split('\n').take(2), ['first', 'ALPHA']);
    project.replaceLines(a.id, 2, 2, '');
    expect(project.require(a.id).body.split('\n').take(2), ['first', 'two']);
    expect(() => project.replaceLines(a.id, 40, 40, 'x'), throwsA(isA<ProjectException>()));

    project.appendBody(a.id, 'The end.');
    expect(project.require(a.id).body, endsWith('BETA\n\nThe end.\n'));
    project.appendBody(a.id, '\n\n\n## More\n\nText.\n\n');
    expect(project.require(a.id).body, endsWith('The end.\n\n## More\n\nText.\n'), reason: 'one blank line, however it starts');

    final stamp = project.require(a.id).updated;
    project.editBodyMany(a.id, [('first', '1st', false)], ifUpdated: stamp);
    expect(
      () => project.replaceLines(a.id, 1, 1, 'x', ifUpdated: stamp),
      throwsA(isA<ProjectException>().having((e) => e.message, 'message', contains('read it again'))),
    );
  });

  test('find_problems reports broken links, lone documents, stray questions, twins, empties', () {
    final a = project.createArtifact(title: 'Seals', body: 'See [[nothere1|gone]] and [[x]].\n', type: 'idea');
    final b = project.createArtifact(title: 'Seals', body: 'Twin.\n', type: 'idea');
    final c = project.createArtifact(title: 'Linked', body: 'Points at [[${b.id}#^nope|a block]].\n', type: 'idea');
    project.createArtifact(title: 'Blank', type: 'idea');
    project.createArtifact(title: 'Stray?', body: 'Why?\n', type: ProjectSchema.question);
    project.link(Endpoint(a.id), Endpoint(c.id), type: 'related');
    final found = project.findProblems();
    expect([for (final f in found['broken link']!) f.artifact.title], ['Seals', 'Seals', 'Linked']);
    expect([for (final f in found['same title']!) f.artifact.id], [b.id]);
    expect([for (final f in found['alone']!) f.artifact.title], unorderedEquals(['Blank', 'Stray?']));
    expect([for (final f in found['question about nothing']!) f.artifact.title], ['Stray?']);
    expect([for (final f in found['empty']!) f.artifact.title], ['Blank']);
    expect(found['no type'], isNull);
  });

  test('find_problems names untyped documents where most are typed, and dead cards', () {
    for (final t in ['A', 'B', 'C']) {
      project.createArtifact(title: t, body: 'x\n', type: 'idea');
    }
    final plain = project.createArtifact(title: 'Plain', body: 'x\n');
    final gone = project.createArtifact(title: 'Gone', body: 'x\n', type: 'idea');
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: gone.id, x: 0, y: 0, w: 200, h: 100),
    ]);
    // Taken off disk behind the project's back, as a sync might.
    File(project.pathOf(gone.id)!).deleteSync();
    project.refresh();
    final found = project.findProblems();
    expect([for (final f in found['no type']!) f.artifact.id], [plain.id]);
    expect([for (final f in found['missing card']!) f.artifact.id], [board.id]);
  });

  test('edits say where a passage is, and keep the anchors others use', () {
    final a = project.createArtifact(title: 'Doc', body: 'Same.\nKept line. ^kept\n\nSame.\n  spaced   words\n');
    final b = project.createArtifact(title: 'Linker', body: 'See [[${a.id}#^kept|it]].\n');
    Matcher says(String part) => throwsA(isA<ProjectException>().having((e) => e.message, 'message', contains(part)));
    expect(() => project.editBody(a.id, 'Same.', 'X'), says('(lines 1, 4)'));
    expect(() => project.editBody(a.id, 'spaced words', 'X'), says('line 5'));
    expect(() => project.editBody(a.id, '2\tKept line.', 'X'), says('line numbers'));
    expect(() => project.editBody(a.id, 'Same.\nKept', 'Same.\nKept'), says('nothing to change'));
    // Linked from b: refused unless the anchor stays or is let go.
    expect(() => project.replaceLines(a.id, 2, 2, 'New line.', keepLinkedAnchors: true), says('"Linker" [${b.id}]'));
    project.replaceLines(a.id, 2, 2, 'New line. ^kept', keepLinkedAnchors: true);
    expect(project.require(a.id).body, contains('New line. ^kept'));
    expect(() => project.checkAnchorsKept(a.id, 'All new.'), says('^kept'));
    project.replaceLines(a.id, 2, 2, 'Gone.');
    expect(project.findProblems()['broken link'], hasLength(1));
  });

  test('find_problems names states kept in tags', () {
    final a = project.createArtifact(title: 'Old', body: 'x\n', tags: ['decided', 'story']);
    final b = project.createArtifact(title: 'Done', body: 'x\n', type: 'idea', status: 'decided', tags: ['decided']);
    final found = {for (final f in project.findProblems()['status in a tag']!) f.artifact.id: f.detail};
    expect(found[a.id], contains('is a status of idea'));
    expect(found[b.id], contains('repeats its status'));
    expect(found.length, 2);
  });

  test('a shape fits its text as draw_mermaid would size it', () {
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final s = project.placeOnBoard(board.id, [
      BoardNode(
        id: '',
        type: BoardNodeType.shape,
        shape: 'rect',
        text: 'Cheapest-path search on a 16 m grid',
        x: 0,
        y: 0,
        w: 120,
        h: 40,
      ),
    ]).single;
    project.updateBoardNodes(board.id, [{'id': s.id, 'fit': true}]);
    final n = project.readBoard(board.id).node(s.id)!;
    expect((n.w, n.h), estimateShapeSize('Cheapest-path search on a 16 m grid', 'rect'));
    expect(n.w, greaterThan(120));
  });

  test('tidying moves frames apart that sit edge to edge', () {
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final cards = project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.sticky, x: 0, y: 0, w: 100, h: 100),
      BoardNode(id: '', type: BoardNodeType.sticky, x: 400, y: 0, w: 100, h: 100),
    ]);
    final f1 = project.frameNodes(board.id, [cards[0].id], title: 'A');
    final f2 = project.frameNodes(board.id, [cards[1].id], title: 'B');
    project.updateBoardNodes(board.id, [{'id': f2.id, 'x': f1.x + f1.w}]);
    expect(project.tidyBoard(board.id), greaterThan(0));
    final b = project.readBoard(board.id);
    expect(b.node(f2.id)!.x - (b.node(f1.id)!.x + b.node(f1.id)!.w), greaterThanOrEqualTo(40));
  });

  test('a frame that grows pushes what lies below and beside it, and the rows under that', () {
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    BoardNode sticky(double x, double y) => BoardNode(id: '', type: BoardNodeType.sticky, x: x, y: y, w: 100, h: 100);
    // Two rows of frames: A B over C D, then E under C; a label grouped
    // with nothing, and a loose sticky far below.
    final s = project.placeOnBoard(board.id, [sticky(0, 0), sticky(400, 0), sticky(0, 400), sticky(400, 400), sticky(0, 800)]);
    final f = [
      for (final (i, n) in s.indexed) project.frameNodes(board.id, [n.id], title: 'F$i'),
    ];
    final far = project.placeOnBoard(board.id, [sticky(0, 3000)]).single;
    Box box(String id) => Board.boxOf(project.readBoard(board.id).node(id)!);
    final before = {for (final x in [...f, far]) x.id: box(x.id)};
    // A card 600 tall joins A: A grows by 500.
    final tall = project.placeOnBoard(board.id, [BoardNode(id: '', type: BoardNodeType.sticky, x: double.nan, y: double.nan, w: 100, h: 600)]).single;
    project.addToFrame(board.id, f[0].id, [tall.id], below: true);
    expect(box(f[0].id).bottom - before[f[0].id]!.bottom, greaterThan(500));
    // C under A moves down, 80 under it (they were 140 apart), E under C
    // too; B and D, beside, stay.
    expect(box(f[2].id).top - box(f[0].id).bottom, 80);
    expect(box(f[4].id).top - box(f[2].id).bottom, 80);
    expect(box(f[1].id), before[f[1].id]);
    expect(box(f[3].id), before[f[3].id]);
    // What it holds moves with it; far below, with room to spare, stays.
    final moved = box(f[2].id).top - before[f[2].id]!.top;
    expect(project.readBoard(board.id).node(s[2].id)!.y, 400 + moved);
    expect(box(far.id), before[far.id]);
    // Moving a frame (not growing) pushes nothing.
    final c = box(f[2].id);
    project.updateBoardNodes(board.id, [{'id': f[0].id, 'y': box(f[0].id).top + 20}]);
    expect(box(f[2].id), c);
  });

  test('a board hides the cards its hide query matches, and brings them back to their frame', () {
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final ideas = [for (var i = 0; i < 3; i++) project.createArtifact(title: 'Idea $i', type: ProjectSchema.idea)];
    final cards = project.placeOnBoard(board.id, [
      for (final (i, a) in ideas.indexed)
        BoardNode(id: '', type: BoardNodeType.artifact, artifact: a.id, x: i * 240.0, y: 0, w: 200, h: 200),
    ]);
    final frame = project.frameNodes(board.id, [for (final c in cards) c.id], title: 'Section');
    final r = project.link(Endpoint(ideas[1].id), Endpoint(ideas[0].id), type: 'expands');
    project.connectOnBoard(board.id, cards[1].id, cards[0].id, relationId: r.id);
    expect(project.setBoardHide(board.id, 'status:dropped,parked'), (hidden: 0, shown: 0));

    project.setStatus(ideas[1].id, ProjectSchema.dropped);
    var b = project.readBoard(board.id);
    expect(b.node(cards[1].id), isNull, reason: 'dropped: off the board');
    expect(b.edges, isEmpty);
    expect(b.node(cards[2].id)!.x, 240, reason: 'its gap closed');
    expect(b.hidden.single['frame'], frame.id);
    expect(project.relation(r.id), isNotNull, reason: 'the relation stays');

    project.setStatus(ideas[1].id, ProjectSchema.proposal);
    b = project.readBoard(board.id);
    final back = b.node(cards[1].id)!;
    expect(b.frameOf(back.id)?.id, frame.id, reason: 'back in its frame');
    expect(back.y, greaterThan(b.node(cards[0].id)!.y + 199), reason: 'under what the frame holds');
    expect(b.edges.single.relation, r.id, reason: 'with its connector');
    expect(b.hidden, isEmpty);

    // Clearing the query brings back what it hid; tags count too.
    project.setBoardHide(board.id, '#old');
    project.updateArtifact(ideas[2].id, tags: ['old']);
    expect(project.readBoard(board.id).node(cards[2].id), isNull);
    expect(project.setBoardHide(board.id, null), (hidden: 0, shown: 1));
    expect(project.readBoard(board.id).node(cards[2].id), isNotNull);
  });

  test('a card taken out of a frame closes its row, and an empty row closes up', () {
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final docs = [for (var i = 0; i < 5; i++) project.createArtifact(title: 'Doc $i')];
    // Row one: 0 1 2; row two: 3; row three: 4.
    final at = [(0.0, 0.0), (240.0, 0.0), (480.0, 0.0), (0.0, 240.0), (0.0, 480.0)];
    final cards = project.placeOnBoard(board.id, [
      for (final (i, d) in docs.indexed)
        BoardNode(id: '', type: BoardNodeType.artifact, artifact: d.id, x: at[i].$1, y: at[i].$2, w: 200, h: 200),
    ]);
    project.frameNodes(board.id, [for (final c in cards) c.id], title: 'Section');
    (double, double) pos(int i) => (project.readBoard(board.id).node(cards[i].id)!.x, project.readBoard(board.id).node(cards[i].id)!.y);
    project.removeFromBoard(board.id, [cards[1].id, cards[3].id], closeGaps: true);
    expect(pos(0), (0, 0));
    expect(pos(2), (240, 0), reason: 'moved left into the hole');
    expect(pos(4), (0, 240), reason: 'row two emptied: row three moved up');
    // Without closeGaps, nothing moves.
    project.removeFromBoard(board.id, [cards[0].id]);
    expect(pos(2), (240, 0));
  });

  test('a card put in a frame lands inside its padding; fill makes it as wide as the inside', () {
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final frame = project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.frame, text: 'Section', x: 0, y: 0, w: 1000, h: 600),
    ]).single;
    final doc = project.createArtifact(title: 'Tracker', body: 'Short.\n');
    final card = project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: doc.id, x: 3000, y: 3000, w: 1526, h: 400),
    ]).single;
    project.updateBoardNodes(board.id, [{'id': card.id, 'frame': frame.id, 'fill': true}]);
    final b = project.readBoard(board.id);
    final n = b.node(card.id)!;
    expect((n.x, n.w), (Board.framePadding, 1000 - 2 * Board.framePadding));
    expect(n.y, Board.frameTitleBand + Board.framePadding);
    expect(b.frameOf(card.id)?.id, frame.id);
    expect(b.node(frame.id)!.w, 1000, reason: 'the frame keeps its width');
  });

  test('a card hiding its text is reported cut; fit shows it all, fit with lead its opening', () {
    final long = List.filled(6, 'More text that a card on a map need not show at first.').join(' ');
    final a = project.createArtifact(
      title: 'A structure is Program × Layout × Parts × Style × Age × History, with typed sockets on every part',
      body: 'The program lists the rooms a building needs.\n\n$long\n\n$long\n',
    );
    final lead = estimateLeadHeight(a);
    expect(lead, lessThan(estimateCardHeight(a)));
    expect(lead, greaterThan(estimateLeadHeight(project.createArtifact(title: 'Short', body: 'One line.\n'))));
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final card = project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: a.id, x: 0, y: 0, w: 320, h: 120),
    ]).single;
    expect(project.findProblems()['cut card']?.single.detail, contains(card.id));
    project.updateBoardNodes(board.id, [{'id': card.id, 'fit': true, 'lead': true}]);
    final compact = project.readBoard(board.id).node(card.id)!;
    expect((compact.w, compact.h), (320, lead));
    expect(project.findProblems()['cut card'], isNull, reason: 'compact on purpose (lead): not cut');
    project.updateBoardNodes(board.id, [{'id': card.id, 'fit': true}]);
    final whole = project.readBoard(board.id).node(card.id)!;
    expect((whole.w, whole.h), (320, estimateCardHeight(project.require(a.id), width: 320, max: documentCardMaxHeight)));
    expect(project.findProblems()['cut card'], isNull);
  });

  test('the trash lists deletions and restores them with their cards; only the app deletes for good', () {
    final folder = project.createArtifact(title: 'Section', kind: ArtifactKind.folder);
    final doc = project.createArtifact(title: 'Idea', parent: folder.id);
    final other = project.createArtifact(title: 'Other');
    project.link(Endpoint(doc.id), Endpoint(other.id));
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final frame = project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.frame, text: 'Frame', x: 0, y: 0, w: 800, h: 600),
    ]).single;
    final nodes = project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: doc.id, x: 40, y: 80, w: 300, h: 200),
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: other.id, x: 1200, y: 80),
    ]);
    project.connectOnBoard(board.id, nodes[0].id, nodes[1].id);
    final kanban = project.createArtifact(title: 'Plan', kind: ArtifactKind.kanban);
    project.placeOnKanban(kanban.id, other.id);
    project.placeOnKanban(kanban.id, doc.id, index: 0);

    project.deleteArtifact(folder.id, recursive: true);
    final trash = project.listTrash();
    expect(trash.single.title, 'Section');
    expect(trash.single.count, 2);
    expect(project.readKanban(kanban.id).columns.first.cards, [other.id]);

    final back = project.restoreFromTrash(folder.id);
    expect(back.map((a) => a.title), unorderedEquals(['Section', 'Idea']));
    expect(project.require(doc.id).parent, folder.id);
    expect(project.relations.single.from.artifact, doc.id);
    final b = project.readBoard(board.id);
    expect(b.node(nodes[0].id)?.artifact, doc.id);
    expect(b.frameOf(nodes[0].id)?.id, frame.id, reason: 'back in its frame');
    expect(b.edges.single.from, nodes[0].id);
    expect(project.readKanban(kanban.id).columns.first.cards, [doc.id, other.id], reason: 'at its place');
    expect(project.listTrash(), isEmpty);

    // Undone and redone like any change.
    project.transaction('Delete', () => project.deleteArtifact(other.id));
    project.transaction('Restore', () => project.restoreFromTrash(other.id));
    expect(project.artifact(other.id), isNotNull);
    project.undo();
    expect(project.artifact(other.id), isNull);
    expect(project.listTrash().single.id, other.id);

    project.deleteArtifact(doc.id);
    expect(project.listTrash(), hasLength(2));
    project.deleteFromTrash(doc.id);
    expect(project.listTrash().single.id, other.id);
    project.emptyTrash();
    expect(project.listTrash(), isEmpty);
    expect(() => project.restoreFromTrash(other.id), throwsA(isA<ProjectException>()));
  });

  test('find_problems reports layout faults on a board', () {
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final docs = [for (var i = 0; i < 5; i++) project.createArtifact(title: 'Doc $i', body: 'Text.\n')];
    BoardNode card(int i, double x, double y) =>
        BoardNode(id: '', type: BoardNodeType.artifact, artifact: docs[i].id, x: x, y: y, w: 200, h: 120);
    final n = project.placeOnBoard(board.id, [
      card(0, 0, 0), card(1, 100, 60), // overlapping
      card(2, 0, 600), card(3, 1400, 600), card(4, 700, 600),
    ]);
    final left = project.frameNodes(board.id, [n[2].id], title: 'Left');
    final right = project.frameNodes(board.id, [n[3].id], title: 'Right');
    project.frameNodes(board.id, [n[4].id], title: 'Middle');
    // Left touches the middle frame; a card of its own lies on Right.
    project.updateBoardNodes(board.id, [
      {'id': left.id, 'x': 700 - left.w - 10},
      {'id': n[1].id, 'x': right.x + 10, 'y': right.y + right.h - 30},
    ]);
    project.connectOnBoard(board.id, n[2].id, n[3].id, asRelation: false);
    final problems = project.findProblems();
    expect(problems['overlap'], isNull, reason: 'the overlapping card moved away');
    expect(problems['off frame']?.single.detail, contains(n[1].id));
    expect(problems['frames touching']?.single.detail, contains('"Left"'));
    expect(problems['connector across frame']?.single.detail, contains('across "Middle"'));
    project.updateBoardNodes(board.id, [{'id': n[1].id, 'x': 50, 'y': 30}]);
    expect(project.findProblems()['overlap']?.single.detail, contains('1 pair'));
  });

  test('a Kanban card is sized to show all its columns at board scale', () {
    final k = project.createArtifact(title: 'K', kind: ArtifactKind.kanban);
    final columns = project.readKanban(k.id).columns.length;
    final (w, h) = estimateKanbanCardSize(project.readKanban(k.id));
    expect(w, columns * (kanbanColumnWidth + kanbanColumnGap) - kanbanColumnGap + 2 * kanbanPadding + 8);
    expect(h, greaterThanOrEqualTo(320));
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final card = project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.artifact, artifact: k.id, x: 0, y: 0, w: 320, h: 220),
    ]).single;
    project.updateBoardNodes(board.id, [{'id': card.id, 'fit': true}]);
    final fitted = project.readBoard(board.id).node(card.id)!;
    expect((fitted.w, fitted.h), (w, h));
  });

  test('scaling a frame keeps its layout and proportions, and makes room', () {
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final cards = project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.sticky, x: 0, y: 0, w: 320, h: 200),
      BoardNode(id: '', type: BoardNodeType.sticky, x: 360, y: 0, w: 320, h: 200),
      BoardNode(id: '', type: BoardNodeType.sticky, x: 0, y: 240, w: 320, h: 200),
    ]);
    final frame = project.frameNodes(board.id, [for (final c in cards) c.id], title: 'A');
    final right = project.placeOnBoard(board.id, [
      BoardNode(id: '', type: BoardNodeType.sticky, x: frame.x + frame.w + 40, y: frame.y, w: 100, h: 100),
    ]).single;
    final first = project.readBoard(board.id).node(cards[0].id)!;
    expect(project.scaleNodes(board.id, [frame.id], 1.5), 3);
    final b = project.readBoard(board.id);
    final (a, c, d) = (b.node(cards[0].id)!, b.node(cards[1].id)!, b.node(cards[2].id)!);
    expect((a.x, a.y, a.w, a.h), (first.x, first.y, 480, 300), reason: 'the corner stays');
    expect((c.x - a.x, d.y - a.y), (540, 360), reason: 'the gaps scale with the cards');
    final f = b.node(frame.id)!;
    expect(f.x + f.w, greaterThanOrEqualTo(c.x + c.w));
    expect(b.node(right.id)!.x, greaterThanOrEqualTo(f.x + f.w + 40), reason: 'moved out of the way');
    expect(b.node(right.id)!.y, right.y, reason: 'in the same row');
    expect(() => project.scaleNodes(board.id, [frame.id], 10), throwsA(isA<ProjectException>()));
  });

  test('tag_artifacts can put tags first, moving them there', () {
    final a = project.createArtifact(title: 'A', tags: ['story', 'magic']);
    expect(project.tagArtifacts([a.id], add: ['magic'], first: true), 1);
    expect(project.require(a.id).tags, ['magic', 'story']);
    expect(project.tagArtifacts([a.id], add: ['seal'], first: true), 1);
    expect(project.require(a.id).tags, ['seal', 'magic', 'story']);
    expect(project.tagArtifacts([a.id], add: ['seal'], first: true), 0, reason: 'already first');
    expect(project.tagArtifacts([a.id], add: ['late']), 1);
    expect(project.require(a.id).tags.last, 'late');
  });

  test('nodes placed without a position sit side by side by their widths', () {
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final placed = project.placeOnBoard(board.id, [
      for (var i = 0; i < 3; i++)
        BoardNode(id: '', type: BoardNodeType.sticky, x: double.nan, y: double.nan, w: 800, h: 100),
    ]);
    expect([for (final n in placed) n.x], [0, 840, 1680]);
  });

  test('tidying leaves a staggered layout that does not overlap as it is', () {
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final placed = project.placeOnBoard(board.id, [
      for (var i = 0; i < 5; i++)
        BoardNode(id: '', type: BoardNodeType.shape, shape: 'rect', x: i * 120.0, y: i * 140.0, w: 300, h: 100),
    ]);
    project.frameNodes(board.id, [for (final n in placed) n.id], title: 'Diagram');
    expect(project.tidyBoard(board.id), 0);
  });

  test('arranging in the given order ignores where the nodes stand', () {
    final board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
    final placed = project.placeOnBoard(board.id, [
      for (var i = 0; i < 3; i++) BoardNode(id: '', type: BoardNodeType.sticky, x: i * 200.0, y: 0, w: 100, h: 100),
    ]);
    final ids = [for (final n in placed.reversed) n.id];
    project.arrangeNodes(board.id, ids, columns: 3, keepOrder: true);
    final b = project.readBoard(board.id);
    final xs = [for (final id in ids) b.node(id)!.x];
    expect(xs, orderedEquals([...xs]..sort()));
  });

  test('importFile copies media into files/', () {
    final png = File(p.join(dir.path, 'pic.png'))
      ..writeAsBytesSync([137, 80, 78, 71]);
    final a = project.importFile(png.path);
    expect(a.kind, ArtifactKind.image);
    expect(File(p.join(project.root, a.file!)).existsSync(), isTrue);
  });

  test('a template renamed moves to a new key, keeping the rest', () {
    project.defineTemplate(const DocTemplate(key: 'template', name: 'Untitled', tags: ['combat'], body: '## Why\n'));
    expect(project.freshTemplateKey('Untitled'), 'untitled');
    expect(project.freshTemplateKey(''), 'template-2');
    expect(project.freshTemplateKey('Boss fight!'), 'boss-fight');
    final moved = project.renameTemplate('template', 'boss-fight');
    expect((moved.key, moved.body), ('boss-fight', '## Why\n'));
    expect(moved.tags, ['combat']);
    expect(project.template('template'), isNull);
    project.defineTemplate(const DocTemplate(key: 'other'));
    expect(() => project.renameTemplate('other', 'boss-fight'), throwsA(isA<ProjectException>()));
  });

  test('importBytes stores a pasted picture as an image, and is undone', () {
    final folder = project.createArtifact(title: 'Shots', kind: ArtifactKind.folder);
    final a = project.transaction(
      'Paste',
      () => project.importBytes([137, 80, 78, 71], extension: 'png', title: 'Pasted image', parent: folder.id),
    );
    expect((a.kind, a.parent, a.title), (ArtifactKind.image, folder.id, 'Pasted image'));
    final stored = File(p.join(project.root, a.file!));
    expect(stored.readAsBytesSync(), [137, 80, 78, 71]);
    expect(() => project.importBytes([1], extension: '.md', title: 'x'), throwsA(isA<ProjectException>()));
    project.undo();
    expect(project.artifact(a.id), isNull);
    expect(stored.existsSync(), isFalse);
  });

  test('importer makes a folder of documents per file and links favourites', () {
    final src = File(p.join(dir.path, '1-Test.md'))
      ..writeAsStringSync('''
# Stormcenter 1: test

Raw notes.

## 1. Places
Intro to places.

### Lakes
- **Lake That Drains**: a glacial lake fails in a warm year.

### Hills
- **Rolling hills**: green.

## The designer's 10 favourites
1. **Lake that drains**: rare spectacle.
2. **Something unknown**: nowhere.
''');
    final report = importMarkdownFiles(project, [src.path]);
    final titles = report.created.map((a) => a.title).toList();
    expect(titles, [
      'Stormcenter 1: test',
      'Stormcenter 1: test',
      'Places',
      'Lakes',
      'Hills',
      "The designer's 10 favourites",
    ]);
    final folder = report.created[0];
    final root = report.created[1];
    final places = report.created[2];
    expect(folder.kind, ArtifactKind.folder);
    // Everything sits flat in the folder, in reading order.
    expect(project.children(folder.id).map((a) => a.title), titles.skip(1));
    expect(
      project.require(root.id).body,
      'Raw notes.\n\n![[${places.id}|Places]]\n\n![[${report.created[5].id}|The designer\'s 10 favourites]]\n',
    );
    expect(
      project.require(places.id).body,
      'Intro to places.\n\n'
      '![[${report.created[3].id}|Lakes]]\n\n'
      '![[${report.created[4].id}|Hills]]\n',
    );
    expect(report.relations.single.to.artifact, report.created[3].id);
    expect(report.unmatched, [
      "The designer's 10 favourites: Something unknown",
    ]);
  });

  test('watch fires for atomic writes from another process', () async {
    final events = <void>[];
    final sub = project
        .watch(debounce: const Duration(milliseconds: 50))
        .listen(events.add);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    Project.open(project.root).createArtifact(title: 'From elsewhere');
    for (var i = 0; i < 40 && events.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await sub.cancel();
    expect(events, isNotEmpty);
    expect(project.refresh().artifacts, hasLength(1));
  });

  group('undo', () {
    test('undoes and redoes edits, promotion and deletion', () {
      final a = project.transaction(
        'create',
        () =>
            project.createArtifact(title: 'Doc', body: '## A\na\n\n## B\nb\n'),
      );
      project.transaction(
        'edit',
        () => project.updateArtifact(a.id, title: 'Renamed'),
      );
      final child = project.transaction(
        'promote',
        () => project.promote(a.id, heading: 'A'),
      );
      project.transaction('delete', () => project.deleteArtifact(child.id));
      expect(project.artifact(child.id), isNull);

      expect(project.undo(), 'delete');
      expect(project.require(child.id).title, 'A');
      expect(project.undo(), 'promote');
      expect(project.artifact(child.id), isNull);
      expect(project.require(a.id).body, contains('## A'));
      expect(project.undo(), 'edit');
      expect(project.require(a.id).title, 'Doc');
      expect(
        Directory(p.join(project.root, 'items')).listSync(),
        hasLength(1),
        reason: 'the renamed file is gone and the original is back',
      );

      expect(project.redo(), 'edit');
      expect(project.redo(), 'promote');
      expect(project.require(child.id).body, 'a\n');
      expect(project.undoLabel, 'promote');

      // A new change drops the redo history.
      project.transaction(
        'again',
        () => project.updateArtifact(a.id, tags: ['later']),
      );
      expect(project.redoLabel, isNull);
    });

    test('changes outside a transaction are not recorded', () {
      project.createArtifact(title: 'Untracked');
      expect(project.undoLabel, isNull);
      expect(project.undo(), isNull);
    });

    test('undoing an import removes the copied file', () {
      final png = File(p.join(dir.path, 'x.png'))..writeAsBytesSync([1, 2, 3]);
      final a = project.transaction(
        'import',
        () => project.importFile(png.path),
      );
      final copied = File(p.join(project.root, a.file!));
      expect(copied.existsSync(), isTrue);
      project.undo();
      expect(copied.existsSync(), isFalse);
      expect(project.artifact(a.id), isNull);
    });

    test('refuses to undo over changes made elsewhere', () {
      final a = project.transaction(
        'create',
        () => project.createArtifact(title: 'Doc'),
      );
      project.transaction(
        'edit',
        () => project.updateArtifact(a.id, body: 'mine\n'),
      );
      Project.open(project.root)
          .updateArtifact(a.id, body: 'the agent wrote this\n');
      project.refresh();
      expect(() => project.undo(), throwsA(isA<ProjectException>()));
      expect(project.require(a.id).body, 'the agent wrote this\n');
      expect(project.undoLabel, isNull);
    });

    test('records another process\'s changes as one step', () {
      final a = project.createArtifact(title: 'Doc', body: 'v1\n');
      final before = project.snapshot();
      final agent = Project.open(project.root);
      agent.updateArtifact(a.id, body: 'v2\n');
      final q = agent.createArtifact(title: 'A question', type: ProjectSchema.question);
      project.refresh();
      expect(project.recordSince('Claude: tidy up', before), 2);
      expect(project.undoLabel, 'Claude: tidy up');

      project.undo();
      expect(project.require(a.id).body, 'v1\n');
      expect(project.artifact(q.id), isNull);
      project.redo();
      expect(project.require(q.id).title, 'A question');
    });

    test('an agent step leaves out files the app changed meanwhile', () {
      final a = project.createArtifact(title: 'A', body: 'a1\n');
      final b = project.createArtifact(title: 'B', body: 'b1\n');
      final before = project.snapshot();
      final mark = project.undoMark;
      project.transaction(
        'user edit',
        () => project.updateArtifact(a.id, body: 'a2\n'),
      );
      Project.open(project.root).updateArtifact(b.id, body: 'b2\n');
      project.refresh();
      expect(project.recordSince('Claude', before, mark: mark), 1);
      project.undo();
      expect(project.require(b.id).body, 'b1\n');
      expect(
        project.require(a.id).body,
        'a2\n',
        reason: 'the user edit survives',
      );
      project.undo();
      expect(project.require(a.id).body, 'a1\n');
    });

    test(
      'deleting media is journalled as a move, and undo/redo moves it back',
      () {
        final big = File(p.join(dir.path, 'big.mp4'))
          ..writeAsBytesSync(List.filled(2 << 20, 7));
        final a = project.transaction(
          'import',
          () => project.importFile(big.path),
        );
        final media = File(p.join(project.root, a.file!));
        project.transaction('delete', () => project.deleteArtifact(a.id));
        expect(media.existsSync(), isFalse);
        project.undo();
        expect(media.lengthSync(), 2 << 20);
        project.undo();
        expect(
          media.existsSync(),
          isFalse,
          reason: 'undoing the import parks the file',
        );
        project.redo();
        expect(media.lengthSync(), 2 << 20);
        project.redo();
        expect(media.existsSync(), isFalse);
        expect(project.artifact(a.id), isNull);
      },
    );
  });

  test('a promoted block keeps its embed separate from its neighbours', () {
    final a = project.createArtifact(
      title: 'A',
      body: 'Example:\n```\ncode\n```\nAfter\n',
    );
    final child = project.promote(a.id, snippet: 'code');
    final doc = MarkdownDoc(project.require(a.id).body);
    expect(doc.blocks.map((b) => b.type), [
      BlockType.paragraph,
      BlockType.embed,
      BlockType.paragraph,
    ]);
    expect(extractLinks(project.require(a.id).body).single.target, child.id);
  });

  test('a section after a list promotes to a separate embed', () {
    final a = project.createArtifact(
      title: 'A',
      body: '- item\n## Section\ntext\n',
    );
    project.promote(a.id, heading: 'Section');
    final types = MarkdownDoc(project.require(a.id).body).blocks
        .map((b) => b.type);
    expect(types, [BlockType.listItem, BlockType.embed]);
  });

  test(
    'anchoring a rule is refused, and an unclosed fence is closed first',
    () {
      final a = project.createArtifact(
        title: 'A',
        body: 'x\n\n---\n\n```\nopen code\n',
      );
      expect(
        () => project.anchorBlock(a.id, blockIndex: 1),
        throwsA(isA<ProjectException>()),
      );
      final anchor = project.anchorBlock(a.id, snippet: 'open code');
      expect(
        MarkdownDoc(project.require(a.id).body).blockByAnchor(anchor)?.type,
        BlockType.code,
      );
    },
  );

  group('kanban', () {
    test('cards move between columns and keep priority order', () {
      final k = project.createArtifact(
        title: 'Priorities',
        kind: ArtifactKind.kanban,
      );
      expect(project.readKanban(k.id).columns.map((c) => c.title), [
        'Now',
        'Next',
        'Later',
      ]);
      final a = project.createArtifact(title: 'A');
      final b = project.createArtifact(title: 'B');
      final c = project.createArtifact(title: 'C');
      project.placeOnKanban(k.id, a.id);
      project.placeOnKanban(k.id, b.id);
      project.placeOnKanban(k.id, c.id, column: 'next');
      project.placeOnKanban(k.id, b.id, index: 0);
      expect(project.readKanban(k.id).column('Now')!.cards, [b.id, a.id]);
      project.placeOnKanban(k.id, a.id, column: 'Next', index: 0);
      final kb = project.readKanban(k.id);
      expect(kb.column('Now')!.cards, [b.id]);
      expect(kb.column('Next')!.cards, [a.id, c.id]);
    });

    test('moving down within a column lands where asked', () {
      final k = project.createArtifact(title: 'K', kind: ArtifactKind.kanban);
      final ids = [
        for (final t in ['1', '2', '3']) project.createArtifact(title: t).id,
      ];
      for (final id in ids) {
        project.placeOnKanban(k.id, id);
      }
      project.placeOnKanban(k.id, ids[0], index: 2);
      expect(project.readKanban(k.id).columns.first.cards, [
        ids[1],
        ids[0],
        ids[2],
      ]);
    });

    test(
      'columns can be renamed, reordered and dropped without losing cards',
      () {
        final k = project.createArtifact(title: 'K', kind: ArtifactKind.kanban);
        final a = project.createArtifact(title: 'A');
        project.placeOnKanban(k.id, a.id, column: 'Later');
        project.setKanbanColumns(k.id, [
          (id: null, title: 'Next', tag: null),
          (id: null, title: 'Maybe', tag: null),
        ]);
        final kb = project.readKanban(k.id);
        expect(kb.columns.map((c) => c.title), ['Next', 'Maybe']);
        expect(kb.columns.first.cards, [
          a.id,
        ], reason: 'cards of dropped columns move to the first');
      },
    );

    test('deleting an artifact removes its card', () {
      final k = project.createArtifact(title: 'K', kind: ArtifactKind.kanban);
      final a = project.createArtifact(title: 'A');
      project.placeOnKanban(k.id, a.id);
      project.deleteArtifact(a.id);
      expect(project.readKanban(k.id).columns.first.cards, isEmpty);
    });

    test('the questions template shows the folder\'s questions by status', () {
      final combat = project.createArtifact(title: 'Combat', kind: ArtifactKind.folder);
      final inner = project.createArtifact(title: 'Weapons', kind: ArtifactKind.folder, parent: combat.id);
      final lore = project.createArtifact(title: 'Lore', kind: ArtifactKind.folder);
      final k = project.createArtifact(
        title: 'Questions',
        kind: ArtifactKind.kanban,
        parent: combat.id,
        kanbanTemplate: KanbanTemplate.questions,
      );
      final q1 = project.ask('Parry arrows?', parent: combat.id, details: 'Context.');
      final q2 = project.ask('Two-handed parry?', parent: inner.id);
      project.ask('Who drowned the coast?', parent: lore.id);
      project.createArtifact(title: 'Stamina cost', parent: combat.id, type: ProjectSchema.idea);

      var kb = project.readKanban(k.id);
      expect((kb.scope.folder, kb.scope.type), (combat.id, ProjectSchema.question));
      expect(kb.columns.map((c) => (c.title, c.tie)), [
        ('Open', 'status:open'),
        ('Leaning', 'status:leaning'),
        ('Answered', 'status:answered'),
      ]);
      expect(kb.column('Open')!.cards, [q1.id, q2.id], reason: 'any depth; other folders and ideas left out');

      // Answering elsewhere moves the card.
      project.answer(q1.id, text: 'Yes.');
      kb = project.readKanban(k.id);
      expect(kb.column('Open')!.cards, [q2.id]);
      expect(kb.column('Answered')!.cards, [q1.id]);

      // Moving a card follows the transitions: leaning is fine, answered
      // needs the answer first.
      project.placeOnKanban(k.id, q2.id, column: 'Leaning');
      expect(project.require(q2.id).status, ProjectSchema.leaning);
      expect(() => project.placeOnKanban(k.id, q2.id, column: 'Answered'), throwsA(isA<ProjectException>()));
      project.updateArtifact(q2.id, body: '## Answer\n\nNo.\n');
      project.placeOnKanban(k.id, q2.id, column: 'Answered', index: 0);
      expect(project.readKanban(k.id).column('Answered')!.cards, [q2.id, q1.id]);

      // Out of scope is refused; a status card can't just leave.
      final outside = project.createArtifact(title: 'Outside', parent: lore.id);
      expect(() => project.placeOnKanban(k.id, outside.id, column: 'Open'), throwsA(isA<ProjectException>()));
      expect(() => project.removeFromKanban(k.id, q1.id), throwsA(isA<ProjectException>()));
    });

    test('columns tied to a field give and take its value', () {
      project.defineField(
        const FieldDef(key: 'priority', kind: FieldKind.choice, options: [FieldOption('P1'), FieldOption('P2')]),
      );
      final k = project.createArtifact(title: 'K', kind: ArtifactKind.kanban);
      final a = project.createArtifact(title: 'A', type: 'idea', fields: {'priority': 'P1'});
      final b = project.createArtifact(title: 'B', type: 'idea');
      project.setKanbanColumns(k.id, [
        (id: null, title: 'P1', tag: 'priority:P1'),
        (id: null, title: 'P2', tag: 'priority:P2'),
      ]);
      expect(project.readKanban(k.id).column('P1')!.cards, [a.id]);
      project.placeOnKanban(k.id, b.id, column: 'P2');
      project.placeOnKanban(k.id, a.id, column: 'P2');
      expect(project.require(a.id).fields['priority'], 'P2');
      expect(project.readKanban(k.id).column('P2')!.cards, [b.id, a.id]);
      project.removeFromKanban(k.id, b.id);
      expect(project.require(b.id).fields.containsKey('priority'), isFalse);
      expect(
        () => project.setKanbanColumns(k.id, [(id: null, title: 'X', tag: 'priority:')]),
        throwsA(isA<ProjectException>()),
      );
    });

    test('hand-placed cards win; tying and untying keep the cards', () {
      final k = project.createArtifact(title: 'K', kind: ArtifactKind.kanban);
      final a = project.createArtifact(title: 'A', tags: ['question']);
      final b = project.createArtifact(title: 'B');
      project.setKanbanColumns(k.id, [
        (id: 'Now', title: 'Now', tag: null),
        (id: null, title: 'Open', tag: '#question'),
      ]);
      expect(project.readKanban(k.id).column('Open')!.cards, [a.id]);

      project.placeOnKanban(k.id, a.id, column: 'Now');
      var kb = project.readKanban(k.id);
      expect(kb.column('Now')!.cards, [a.id], reason: 'placed by hand');
      expect(kb.column('Open')!.cards, isEmpty);
      expect(project.require(a.id).tags, ['question'], reason: 'a plain column leaves tags alone');

      project.placeOnKanban(k.id, b.id, column: 'Now');
      project.setKanbanColumns(k.id, [(id: 'Now', title: 'Now', tag: 'urgent'), (id: 'Open', title: 'Open', tag: 'question')]);
      expect(project.require(b.id).tags, ['urgent'], reason: 'tying tags the cards');
      expect(project.readKanban(k.id).column('Now')!.cards, [a.id, b.id]);

      project.setKanbanColumns(k.id, [(id: 'Now', title: 'Now', tag: null)]);
      expect(project.readKanban(k.id).column('Now')!.cards, [a.id, b.id], reason: 'untying keeps them by hand');
      expect(
        () => project.setKanbanColumns(k.id, [(id: null, title: 'X', tag: 'q'), (id: null, title: 'Y', tag: 'q')]),
        throwsA(isA<ProjectException>()),
      );

      // Renaming a tag follows into the columns.
      project.setKanbanColumns(k.id, [(id: 'Now', title: 'Now', tag: 'urgent')]);
      project.renameTag('urgent', 'hot');
      expect(project.readKanban(k.id).columns.single.tag, 'hot');
      expect(project.readKanban(k.id).columns.single.cards, [a.id, b.id]);
    });
  });

  group('types, statuses and fields', () {
    test('a type sets the first status; moves follow its transitions', () {
      final idea = project.createArtifact(title: 'Parry', type: ProjectSchema.idea);
      expect(idea.status, ProjectSchema.proposal);
      // Ideas allow any move.
      project.setStatus(idea.id, ProjectSchema.decided);
      project.setStatus(idea.id, ProjectSchema.dropped);
      expect(() => project.setStatus(idea.id, 'answered'), throwsA(isA<ProjectException>()));

      final q = project.ask('Why?');
      expect(() => project.setStatus(q.id, ProjectSchema.answered), throwsA(isA<ProjectException>()), reason: 'no answer');
      project.setStatus(q.id, ProjectSchema.leaning);
      expect(
        ProjectSchema.builtInTypes[ProjectSchema.question]!.movesFrom(ProjectSchema.leaning).map((m) => m.to),
        [ProjectSchema.open, ProjectSchema.answered],
      );

      // Changing type starts over in the new type's first status.
      project.setFields(q.id, type: ProjectSchema.idea);
      expect((project.require(q.id).type, project.require(q.id).status), (ProjectSchema.idea, ProjectSchema.proposal));
      project.setFields(q.id, clearType: true);
      expect((project.require(q.id).type, project.require(q.id).status), (null, null));
      expect(() => project.createArtifact(title: 'X', type: 'nope'), throwsA(isA<ProjectException>()));
      expect(project.artifacts.where((a) => a.title == 'X'), isEmpty, reason: 'nothing written');
    });

    test('field rules: a range, whole numbers, and statuses that need a value', () {
      project.defineField(const FieldDef(key: 'cost', kind: FieldKind.number, min: 0, max: 10, whole: true));
      project.defineField(
        const FieldDef(key: 'milestone', kind: FieldKind.text, types: ['idea'], requiredIn: ['decided']),
      );
      final a = project.createArtifact(title: 'Parry', type: 'idea');
      project.setFields(a.id, values: {'cost': 3});
      for (final bad in [11, -1, 2.5]) {
        expect(() => project.setFields(a.id, values: {'cost': bad}), throwsA(isA<ProjectException>()), reason: '$bad');
      }
      expect(
        () => project.setFields(a.id, status: 'decided'),
        throwsA(isA<ProjectException>().having((e) => e.message, 'message', 'Milestone needs a value for idea to be decided')),
      );
      project.setFields(a.id, status: 'decided', values: {'milestone': 'Vertical slice'});
      expect(() => project.setFields(a.id, values: {'milestone': null}), throwsA(isA<ProjectException>()));
      project.setFields(a.id, values: {'cost': null}, status: 'decided');
      expect(() => project.createArtifact(title: 'Block', type: 'idea', status: 'decided'), throwsA(isA<ProjectException>()));
      project.createArtifact(title: 'Dodge', type: 'idea');

      expect(
        () => project.defineField(const FieldDef(key: 'size', kind: FieldKind.text, min: 1)),
        throwsA(isA<ProjectException>()),
      );
      expect(
        () => project.defineField(const FieldDef(key: 'milestone', kind: FieldKind.text, types: ['idea'], requiredIn: ['answered'])),
        throwsA(isA<ProjectException>()),
        reason: 'answered is a question status',
      );
      final f = Project.open(project.root).schema.fieldOf('idea', 'cost')!;
      expect((f.min, f.max, f.whole, f.rules.join('; ')), (0, 10, true, '0 to 10; whole numbers'));
    });

    test('a choice field with moves changes value by them; a first value or none is free', () {
      const build = FieldDef(
        key: 'build',
        kind: FieldKind.choice,
        options: [FieldOption('not-built'), FieldOption('in-progress'), FieldOption('built'), FieldOption('removed')],
        transitions: [
          Transition(from: ['not-built'], to: 'in-progress', label: 'Start'),
          Transition(from: ['in-progress'], to: 'built', label: 'Finish'),
          Transition(to: 'removed', label: 'Remove'),
        ],
      );
      project.defineField(build);
      final a = project.createArtifact(title: 'Rivers', type: 'idea', fields: {'build': 'in-progress'});
      expect(() => project.setFields(a.id, values: {'build': 'not-built'}), throwsA(predicate((e) => '$e'.contains('can become built, removed'))));
      final b = project.createArtifact(title: 'Lakes', type: 'idea', fields: {'build': 'not-built'});
      project.setFields(b.id, values: {'build': 'built'});
      expect(project.require(b.id).fields['build'], 'built', reason: 'through in-progress, in one go');
      project.setFields(b.id, values: {'build': null});
      project.setFields(b.id, values: {'build': 'removed'});
      expect(project.require(b.id).fields['build'], 'removed', reason: 'none to any value is free');

      expect(
        () => project.defineField(const FieldDef(
          key: 'build',
          kind: FieldKind.choice,
          options: [FieldOption('a')],
          transitions: [Transition(to: 'b', label: 'B')],
        )),
        throwsA(predicate((e) => '$e'.contains('no value "b"'))),
      );
      expect(
        () => project.defineField(const FieldDef(
          key: 'areas',
          kind: FieldKind.choices,
          options: [FieldOption('a'), FieldOption('b')],
          transitions: [Transition(to: 'b', label: 'B')],
        )),
        throwsA(isA<ProjectException>()),
      );
      expect(Project.open(project.root).schema.fieldOf('idea', 'build')!.transitions!.length, 3, reason: 'kept in the schema file');
    });

    test('a status further on is reached through the statuses between, requirements met', () {
      project.defineType(
        const TypeDef(
          key: 'task',
          statuses: [FieldOption('todo'), FieldOption('doing'), FieldOption('review'), FieldOption('done')],
          transitions: [
            Transition(from: ['todo'], to: 'doing', label: 'Start'),
            Transition(from: ['doing'], to: 'review', label: 'Submit'),
            Transition(from: ['review'], to: 'done', label: 'Close', requires: 'answer'),
            Transition(from: ['done'], to: 'todo', label: 'Reopen'),
          ],
        ),
      );
      final t = project.createArtifact(title: 'Draw the map', type: 'task');
      expect(
        project.schema.type('task')!.reachableFrom('todo').map((r) => '${r.to}:${r.path.length}'),
        ['doing:1', 'review:2', 'done:3'],
      );
      project.setStatus(t.id, 'review');
      expect(project.require(t.id).status, 'review', reason: 'todo to review through doing, in one go');
      expect(() => project.setStatus(t.id, 'done'), throwsA(predicate((e) => '$e'.contains('no answer'))));
      expect(() => project.setStatus(t.id, 'todo'), throwsA(isA<ProjectException>()), reason: 'only through done, unmet');
      final fresh = project.createArtifact(title: 'Name the regions', type: 'task');
      expect(() => project.setStatus(fresh.id, 'done'), throwsA(isA<ProjectException>()), reason: 'the chain has an unmet requirement');
      expect(project.require(fresh.id).status, 'todo');
      project.appendBody(t.id, '## Answer\n\nDrawn.');
      project.setStatus(t.id, 'done');
      expect(project.require(t.id).status, 'done');
    });

    test('fields are defined, checked, saved and read back', () {
      project.transaction('Schema', () {
        project.defineField(
          const FieldDef(
            key: 'priority',
            kind: FieldKind.choice,
            options: [FieldOption('P1', description: 'Now'), FieldOption('P2')],
            onCards: true,
          ),
        );
        project.defineField(const FieldDef(key: 'due', kind: FieldKind.date, types: [ProjectSchema.idea]));
        project.defineField(const FieldDef(key: 'areas', kind: FieldKind.choices, open: true));
      });
      final a = project.createArtifact(title: 'A', type: ProjectSchema.idea, fields: {'priority': 'P1', 'areas': ['combat', 'ui']});
      project.setFields(a.id, values: {'due': '2027-01-31'});
      expect(() => project.setFields(a.id, values: {'priority': 'P7'}), throwsA(isA<ProjectException>()));
      expect(() => project.setFields(a.id, values: {'due': 'soon'}), throwsA(isA<ProjectException>()));
      expect(() => project.setFields(a.id, values: {'size': 3}), throwsA(isA<ProjectException>()));
      final q = project.ask('Q?');
      expect(() => project.setFields(q.id, values: {'due': '2027-01-31'}), throwsA(isA<ProjectException>()), reason: 'ideas only');
      expect(() => project.defineField(const FieldDef(key: 'title', kind: FieldKind.text)), throwsA(isA<ProjectException>()));

      final reopened = Project.open(project.root);
      final b = reopened.require(a.id);
      expect(b.fields, {'priority': 'P1', 'areas': ['combat', 'ui'], 'due': '2027-01-31'});
      expect(reopened.schema.fields['priority']!.option('P1')!.description, 'Now');
      expect(reopened.schema.fields['priority']!.onCards, isTrue);
      expect(reopened.search('', filters: [('areas', 'ui')]).single.artifact.id, a.id);
      expect(reopened.parseQuery('priority:p1').filters, [('priority', 'P1')], reason: 'spelled as defined');
      reopened.defineField(const FieldDef(key: 'milestone', kind: FieldKind.choice, open: true));
      expect(reopened.parseQuery('milestone:"Vertical slice" x').filters, [('milestone', 'Vertical slice')]);
      reopened.setFields(a.id, values: {'areas': null});
      expect(reopened.require(a.id).fields.containsKey('areas'), isFalse);

      // A project's own type, and changing a built-in one.
      reopened.defineType(
        const TypeDef(
          key: 'lore-page',
          statuses: [FieldOption('draft'), FieldOption('final')],
          transitions: [Transition(from: ['draft'], to: 'final', label: 'Publish')],
        ),
      );
      final lore = reopened.createArtifact(title: 'The coast', type: 'lore-page');
      reopened.setStatus(lore.id, 'final');
      expect(() => reopened.setStatus(lore.id, 'draft'), throwsA(isA<ProjectException>()));
      expect(
        () => reopened.defineType(const TypeDef(key: 'bad', statuses: [FieldOption('a')], initial: 'b')),
        throwsA(isA<ProjectException>()),
      );
      expect(Project.open(project.root).schema.types.keys, containsAll(['idea', 'question', 'lore-page']));
      reopened.transaction('Type', () => reopened.defineType(const TypeDef(key: 'source', statuses: [])));
      expect(Project.open(project.root).schema.types.containsKey('source'), isTrue);
      reopened.undo();
      expect(Project.open(project.root).schema.types.containsKey('source'), isFalse, reason: 'schema edits undo');
      expect(Project.open(project.root).schema.types.containsKey('lore-page'), isTrue);
    });
  });

  group('fields of a document\'s own', () {
    const mood = FieldDef(key: 'mood', kind: FieldKind.choice, options: [FieldOption('calm'), FieldOption('tense')]);

    test('a plain document gets a field of its own, checked, and it is in the file', () {
      final a = project.createArtifact(title: 'Loose note');
      expect(() => project.setFields(a.id, values: {'mood': 'calm'}), throwsA(isA<ProjectException>()), reason: 'no field yet');
      project.setFields(a.id, ownFields: {'mood': mood}, values: {'mood': 'calm'});
      expect(() => project.setFields(a.id, values: {'mood': 'angry'}), throwsA(isA<ProjectException>()));
      final back = Project.open(project.root).require(a.id);
      expect((back.ownFields.single.key, back.fields['mood']), ('mood', 'calm'));
      expect(project.schema.fields['mood']?.kind, FieldKind.choice, reason: 'views and search see it');
      expect(project.find(project.parseQuery('mood:calm')).hits.map((x) => x.artifact.id), [a.id]);
    });

    test('a document of a template has its own beside the template\'s; rules stay off them', () {
      final a = project.createArtifact(title: 'Parry', type: 'idea', ownFields: [const FieldDef(key: 'cost', kind: FieldKind.number, min: 0, max: 3)]);
      expect(a.ownFields.single.max, isNull, reason: 'no rules on a field of its own');
      project.setFields(a.id, values: {'cost': 99});
      expect(project.schema.fieldsOf(a).map((f) => f.key), ['cost']);
      // A key its template has can't be its own.
      project.defineTemplate(project.template('idea')!.copyWith(fields: [...project.template('idea')!.fields, mood]));
      expect(() => project.setFields(a.id, ownFields: {'mood': mood}), throwsA(isA<ProjectException>()));
    });

    test('the same key is the same field: another kind is refused', () {
      final a = project.createArtifact(title: 'A', ownFields: [mood]);
      final b = project.createArtifact(title: 'B');
      expect(
        () => project.setFields(b.id, ownFields: {'mood': const FieldDef(key: 'mood', kind: FieldKind.number)}),
        throwsA(isA<ProjectException>().having((e) => e.message, 'message', contains('"A"'))),
      );
      project.setFields(a.id, ownFields: {'mood': const FieldDef(key: 'mood', kind: FieldKind.number)});
      expect(project.require(a.id).ownFields.single.kind, FieldKind.number, reason: 'its only holder can change it');
    });

    test('removed, its value goes with it; undo brings both back', () {
      final a = project.createArtifact(title: 'A', ownFields: [mood], fields: {'mood': 'tense'});
      project.transaction('Remove field', () => project.setFields(a.id, ownFields: {'mood': null}));
      expect(project.require(a.id).ownFields, isEmpty);
      expect(project.require(a.id).fields, isEmpty);
      expect(project.schema.fields.containsKey('mood'), isFalse);
      project.undo();
      expect(project.require(a.id).fields['mood'], 'tense');
    });
  });

  test('a Kanban scope takes several types and tags, any of them; one is written as before', () {
    final k = project.createArtifact(title: 'Board', kind: ArtifactKind.kanban);
    final idea = project.createArtifact(title: 'Parry', type: 'idea', tags: ['combat']);
    final question = project.createArtifact(title: 'Arrows?', type: 'question', tags: ['ui']);
    project.createArtifact(title: 'Lore', tags: ['combat']);
    project.setKanbanScope(k.id, types: ['idea', 'question'], tags: ['combat', '#ui']);
    final kb = project.readKanban(k.id);
    expect(kb.scope.types.join(','), 'idea,question');
    expect(kb.scope.tags.join(','), 'combat,ui');
    expect(kb.scope.type, isNull, reason: 'no single type');
    expect([idea, question].every((a) => kb.scope.fits(a)), isTrue);
    expect(project.artifacts.where(kb.scope.fits).map((a) => a.title).toSet(), {'Parry', 'Arrows?'});
    expect(() => project.setKanbanScope(k.id, types: ['nope']), throwsA(isA<ProjectException>()));
    // One value is a plain string in the file, as older projects have it.
    expect(KanbanScope(types: const ['idea']).toJson(), {'type': 'idea'});
    expect(KanbanScope.fromJson({'type': 'idea', 'tag': 'combat'}).type, 'idea');
    // A tag renamed keeps the type.
    project.renameTag('combat', 'fights');
    expect(project.readKanban(k.id).scope.types.join(','), 'idea,question');
    expect(project.readKanban(k.id).scope.tags.join(','), 'fights,ui');
  });

  test('a value left from another template can be cleared, in the same call as the retype', () {
    project.defineField(
      const FieldDef(key: 'build', kind: FieldKind.choice, types: ['idea'], options: [FieldOption('no'), FieldOption('built')]),
    );
    final a = project.createArtifact(title: 'Rules act on properties', type: 'idea', fields: {'build': 'built'});
    project.setFields(a.id, type: 'question', status: 'open', values: {'build': null});
    expect(project.require(a.id).fields.containsKey('build'), isFalse);
    // Or later: retyped first, cleared after.
    final b = project.createArtifact(title: 'Second', type: 'idea', fields: {'build': 'built'});
    project.setFields(b.id, type: 'question', status: 'open');
    expect(project.require(b.id).fields['build'], 'built', reason: 'kept until cleared');
    project.setFields(b.id, values: {'build': null});
    expect(project.require(b.id).fields.containsKey('build'), isFalse);
    expect(() => project.setFields(b.id, values: {'build': 'built'}), throwsA(isA<ProjectException>()), reason: 'only clearing');
  });

  test('a Kanban of several types: a card moved into a status column takes it in its own type', () {
    final k = project.createArtifact(title: 'Board', kind: ArtifactKind.kanban);
    project.setKanbanScope(k.id, types: ['idea', 'question']);
    project.setKanbanColumns(k.id, [
      (id: null, title: 'Open', tag: 'status:open'),
      (id: null, title: 'Decided', tag: 'status:decided'),
    ]);
    final q = project.createArtifact(title: 'Why?', type: 'question');
    final idea = project.createArtifact(title: 'Parry', type: 'idea');
    final plain = project.createArtifact(title: 'Loose note');
    expect(project.readKanban(k.id).column('Open')!.cards, [q.id]);
    project.placeOnKanban(k.id, plain.id, column: 'Open');
    expect((project.require(plain.id).type, project.require(plain.id).status), ('question', 'open'), reason: 'the one type with it');
    expect(() => project.placeOnKanban(k.id, idea.id, column: 'Open'), throwsA(isA<ProjectException>()), reason: 'ideas have no open');
    project.placeOnKanban(k.id, idea.id, column: 'Decided');
    expect(project.require(idea.id).status, 'decided');
  });

  group('required fields and needed values', () {
    const build = FieldDef(
      key: 'build',
      kind: FieldKind.choice,
      required: true,
      options: [FieldOption('not-built'), FieldOption('in-progress'), FieldOption('built')],
    );
    DocTemplate bug({bool withStart = true, List<FieldRule> rules = const []}) => DocTemplate.ofType(
      const TypeDef(key: 'bug', statuses: [FieldOption('reported'), FieldOption('fixed')]),
      key: 'bug',
      fields: const [build],
      values: {if (withStart) 'build': 'not-built'},
      rules: rules,
    );

    test('a required field needs a starting value; documents start with it, even blank, and cannot clear it', () {
      expect(() => project.defineTemplate(bug(withStart: false)), throwsA(isA<ProjectException>()));
      project.defineTemplate(bug(rules: const [
        FieldRule(kind: RuleKind.moves, field: 'build', moves: [Transition(from: ['not-built'], to: 'in-progress', label: 'Start'), Transition(from: ['in-progress'], to: 'built', label: 'Finish')]),
      ]));
      expect(Project.open(project.root).template('bug')!.field('build')!.required, isTrue, reason: 'kept in the file');
      final a = project.createArtifact(title: 'Falls through', type: 'bug', blank: true);
      expect(a.fields['build'], 'not-built');
      expect(() => project.setFields(a.id, values: {'build': null}), throwsA(isA<ProjectException>()));
      // No way round its moves: it can't be emptied, then set anywhere.
      project.setFields(a.id, values: {'build': 'built'});
      expect(() => project.setFields(a.id, values: {'build': 'not-built'}), throwsA(isA<ProjectException>()));
      expect(() => project.setFields(a.id, values: {'build': null}), throwsA(isA<ProjectException>()));
      // A document made one of the template gets the starting value.
      final b = project.createArtifact(title: 'Loose');
      project.setFields(b.id, type: 'bug');
      expect(project.require(b.id).fields['build'], 'not-built');
    });

    test('a needed rule can ask for given values', () {
      project.defineTemplate(bug(rules: const [FieldRule(kind: RuleKind.needed, field: 'build', when: ['fixed'], values: ['built'])]));
      final a = project.createArtifact(title: 'Falls through', type: 'bug');
      expect(
        () => project.setFields(a.id, status: 'fixed'),
        throwsA(isA<ProjectException>().having((e) => e.message, 'message', contains('must be Built'))),
      );
      project.setFields(a.id, status: 'fixed', values: {'build': 'built'});
      expect(() => project.setFields(a.id, values: {'build': 'in-progress'}), throwsA(isA<ProjectException>()), reason: 'not while fixed');
      expect(
        () => project.defineTemplate(bug(rules: const [FieldRule(kind: RuleKind.needed, field: 'build', when: ['fixed'], values: ['shipped'])])),
        throwsA(isA<ProjectException>()),
      );
      expect(project.template('bug')!.rules.single.describe('Build'), 'Build must be built when fixed');
    });
  });

  group('templates', () {
    const priority = FieldDef(key: 'priority', kind: FieldKind.choice, options: [FieldOption('P1'), FieldOption('P2')]);
    DocTemplate mechanic({List<String> tags = const ['mechanic'], String body = '## What the player does\n'}) => DocTemplate.ofType(
      ProjectSchema.builtInTypes['idea']!,
      key: 'mechanic',
      name: ' Mechanic ',
      description: 'Something the player does.',
      fields: const [priority],
      values: const {'priority': 'P2'},
      tags: tags,
      body: body,
    );

    test('a project starts with the built-in templates, each a type', () {
      expect(project.templates.map((t) => t.key), containsAll(['idea', 'question']));
      final idea = project.template('idea')!;
      expect(idea.statusField!.options.map((o) => o.value), ['proposal', 'favoured', 'decided', 'parked', 'dropped']);
      expect(project.template('question')!.rule(RuleKind.moves, 'status'), isNotNull);
      expect(project.schema.types['question']!.statuses.length, 3);
      expect(File(p.join(project.root, 'templates', 'idea.md')).existsSync(), isTrue);
    });

    test('are saved as markdown, read back, and checked whole', () {
      project.transaction('Template', () => project.defineTemplate(mechanic(tags: ['Core loop'], body: '## What the player does\n\n## Why it is fun')));
      final file = File(p.join(project.root, 'templates', 'mechanic.md'));
      expect(file.readAsStringSync(), startsWith('---\nname: "Mechanic"\n'));
      final reopened = Project.open(project.root);
      final t = reopened.template('mechanic')!;
      expect((t.title, t.values['priority'], t.legacy), ('Mechanic', 'P2', null));
      expect(t.fields.map((f) => f.key), ['status', 'priority']);
      expect(t.tags, ['Core-loop']);
      expect(t.sections, ['What the player does', 'Why it is fun']);
      expect(reopened.schema.types['mechanic']!.start, 'proposal');
      expect(reopened.schema.fieldOf('mechanic', 'priority')?.kind, FieldKind.choice);

      ProjectException? why(DocTemplate t) {
        try {
          project.defineTemplate(t);
          return null;
        } on ProjectException catch (e) {
          return e;
        }
      }

      expect(why(const DocTemplate(key: 'Bad Key')), isNotNull);
      expect(why(DocTemplate(key: 'x', fields: const [FieldDef(key: 'title', kind: FieldKind.text)])), isNotNull, reason: 'reserved');
      expect(why(DocTemplate(key: 'x', fields: const [FieldDef(key: 'status', kind: FieldKind.text)])), isNotNull);
      expect(why(DocTemplate(key: 'x', fields: const [priority], values: const {'priority': 'P9'})), isNotNull);
      expect(why(DocTemplate(key: 'x', fields: const [FieldDef(key: 'priority', kind: FieldKind.number)])), isNotNull,
          reason: 'priority is a choice in mechanic: one key, one kind');
      expect(why(DocTemplate(key: 'x', fields: const [priority], rules: const [FieldRule(kind: RuleKind.range, field: 'priority', min: 1)])), isNotNull);
      expect(why(DocTemplate(key: 'x', fields: const [priority], rules: const [FieldRule(kind: RuleKind.needed, field: 'priority', when: ['decided'])])), isNotNull,
          reason: 'no status to be needed in');
      expect(why(mechanic().copyWith(key: 'y', values: const {'status': 'open'})), isNotNull);
      expect(why(mechanic().copyWith(key: 'y', rules: const [FieldRule(kind: RuleKind.moves, field: 'status', moves: [Transition(to: 'nowhere', label: 'Go')])])), isNotNull);

      project.transaction('Remove', () => project.removeTemplate('mechanic'));
      expect(file.existsSync(), isFalse);
      project.undo();
      expect(project.template('mechanic'), isNotNull);
    });

    test('new documents start from their template, given values winning', () {
      project.defineTemplate(mechanic().copyWith(values: const {'priority': 'P2', 'status': 'favoured'}));
      final a = project.createArtifact(title: 'Parry', type: 'mechanic', tags: ['combat'], fields: {'priority': 'P1'});
      expect((a.type, a.status, a.body), ('mechanic', 'favoured', '## What the player does\n'));
      expect(a.tags, ['mechanic', 'combat']);
      expect(a.fields, {'priority': 'P1'});
      final b = project.createArtifact(title: 'Dodge', template: 'mechanic', body: 'Written.\n', status: 'proposal');
      expect((b.type, b.status, b.body), ('mechanic', 'proposal', 'Written.\n'));
      final c = project.createArtifact(title: 'Roll', type: 'mechanic', blank: true);
      expect((c.status, c.body, c.tags.length, c.fields.length), ('favoured', '', 0, 0));
      expect(() => project.createArtifact(title: 'Q', template: 'mechanic', type: 'question'), throwsA(isA<ProjectException>()));
      expect(() => project.createArtifact(title: 'K', template: 'mechanic', kind: ArtifactKind.kanban), throwsA(isA<ProjectException>()));
      expect(() => project.createArtifact(title: 'N', template: 'nope'), throwsA(isA<ProjectException>()));
      expect(() => project.createArtifact(title: 'P', fields: {'priority': 'P1'}), throwsA(isA<ProjectException>()),
          reason: 'a plain document has no fields');

      // Questions too.
      project.defineTemplate(project.template('question')!.copyWith(body: '## Options\n\n## Answer\n'));
      final q = project.ask('Parry arrows?');
      expect(q.body, '## Options\n\n## Answer\n');
      expect(project.hasAnswer(q), isFalse, reason: 'an empty Answer section is no answer');
      expect(() => project.setStatus(q.id, 'answered'), throwsA(isA<ProjectException>()));
      project.answer(q.id, text: 'Only with a shield.');
      expect(project.require(q.id).status, 'answered');
      expect(project.createArtifact(title: 'Plain').body, '', reason: 'no type, no template');
    });

    test('applying a template adds what a document lacks, and only that', () {
      project.defineTemplate(mechanic(body: 'Intro, not a section.\n\n## What the player does\n\n_The action, in a sentence._\n\n## Why it is fun\n'));
      final a = project.createArtifact(title: 'Parry', body: 'Block at the right time.\n\n## Why it is FUN\n\nTension.\n');
      final r = project.transaction('Apply', () => project.applyTemplate(a.id, 'mechanic'));
      expect(r.added, ['type mechanic', 'tag mechanic', 'field Priority', 'section "What the player does"']);
      final now = project.require(a.id);
      expect((now.type, now.status, now.fields['priority']), ('mechanic', 'proposal', 'P2'));
      expect(now.tags, ['mechanic']);
      expect(
        now.body,
        'Block at the right time.\n\n## Why it is FUN\n\nTension.\n\n## What the player does\n\n_The action, in a sentence._\n',
      );
      expect(project.applyTemplate(a.id, 'mechanic').added, isEmpty, reason: 'nothing left to add');
      project.undo();
      expect(project.require(a.id).type, isNull, reason: 'one undo step');

      final q = project.ask('Why?');
      expect(() => project.applyTemplate(q.id, 'mechanic'), throwsA(isA<ProjectException>()));
    });

    test('rules check their template\'s fields: moves, range, needed', () {
      project.defineTemplate(
        mechanic().copyWith(
          fields: [...mechanic().fields, const FieldDef(key: 'estimate', kind: FieldKind.number)],
          rules: [
            ...mechanic().rules,
            const FieldRule(kind: RuleKind.range, field: 'estimate', min: 1, max: 5, whole: true),
            const FieldRule(kind: RuleKind.needed, field: 'estimate', when: ['decided']),
            const FieldRule(kind: RuleKind.moves, field: 'priority', moves: [Transition(from: ['P2'], to: 'P1', label: 'Raise')]),
          ],
        ),
      );
      final a = project.createArtifact(title: 'Parry', type: 'mechanic');
      expect(() => project.setFields(a.id, values: {'estimate': 7}), throwsA(isA<ProjectException>()));
      expect(() => project.setFields(a.id, values: {'estimate': 2.5}), throwsA(isA<ProjectException>()));
      expect(() => project.setStatus(a.id, 'decided'), throwsA(isA<ProjectException>()), reason: 'estimate is needed');
      project.setFields(a.id, values: {'estimate': 3, 'priority': 'P1'});
      expect(() => project.setFields(a.id, values: {'priority': 'P2'}), throwsA(isA<ProjectException>()), reason: 'no move back');
      project.setStatus(a.id, 'decided');
      expect(() => project.setFields(a.id, values: {'estimate': null}), throwsA(isA<ProjectException>()));
      // The same key in another template is the same field for views, with
      // its own rules.
      final idea = project.template('idea')!;
      project.defineTemplate(idea.copyWith(fields: [...idea.fields, const FieldDef(key: 'estimate', kind: FieldKind.number)]));
      final b = project.createArtifact(title: 'Swim', type: 'idea', fields: {'estimate': 40});
      expect(b.fields['estimate'], 40);
      expect(project.schema.fields['estimate']!.types, unorderedEquals(['mechanic', 'idea']));
    });

    test('renaming a template retypes its documents', () {
      project.defineTemplate(mechanic());
      final a = project.createArtifact(title: 'Parry', type: 'mechanic');
      project.transaction('Rename', () => project.renameTemplate('mechanic', 'move'));
      expect(project.require(a.id).type, 'move');
      expect(project.template('mechanic'), isNull);
      expect(project.schema.types['move'], isNotNull);
    });

    test('an older project is converted on open, its files kept aside', () {
      final root = project.root;
      Directory(p.join(root, 'templates')).deleteSync(recursive: true);
      File(p.join(root, 'fields.json')).writeAsStringSync(
        jsonEncode({
          'version': 1,
          'types': {
            'source': {
              'label': 'Source',
              'statuses': [
                {'value': 'to-process'},
                {'value': 'processed'},
              ],
            },
          },
          'fields': {
            'priority': {'type': 'choice', 'options': ['P1', 'P2'], 'types': ['idea', 'question'], 'onCards': true},
            'estimate': {'type': 'number', 'types': ['idea'], 'min': 1, 'max': 5, 'requiredIn': ['decided', 'answered']},
            'build': {
              'type': 'choice',
              'options': ['todo', 'done'],
              'types': ['idea'],
              'transitions': [
                {'from': ['todo'], 'to': 'done', 'label': 'Finish'},
              ],
            },
          },
        }),
      );
      Directory(p.join(root, 'templates')).createSync();
      File(p.join(root, 'templates', 'idea.md')).writeAsStringSync('---\nname: "Idea"\ntype: "idea"\ndefault: true\n---\n## Why\n');
      File(p.join(root, 'templates', 'bug.md')).writeAsStringSync(
        '---\nname: "Bug"\ntype: "idea"\nstatus: "favoured"\ntags: ["bug"]\nfields: {"priority": "P1"}\n---\n## Reported\n',
      );
      File(p.join(root, 'templates', 'source.md')).writeAsStringSync('---\nname: "Paper"\ntype: "source"\n---\n## Notes\n');
      final doc = project.createArtifact(title: 'Kept');

      final opened = Project.open(root);
      expect(File(p.join(root, 'fields.json')).existsSync(), isFalse);
      final backups = Directory(p.join(root, '.stormcenter')).listSync().where((e) => p.basename(e.path).startsWith('before-templates-'));
      expect(backups, hasLength(1));
      expect(File(p.join(backups.single.path, 'fields.json')).existsSync(), isTrue);
      expect(File(p.join(backups.single.path, 'templates', 'bug.md')).existsSync(), isTrue);

      final idea = opened.template('idea')!;
      expect(idea.fields.map((f) => f.key), ['status', 'priority', 'estimate', 'build']);
      expect(idea.body, '## Why\n', reason: 'its own template\'s text');
      expect(idea.rule(RuleKind.range, 'estimate')!.max, 5);
      expect(idea.rule(RuleKind.needed, 'estimate')!.when, ['decided'], reason: 'only its own statuses');
      expect(idea.rule(RuleKind.moves, 'build')!.moves.single.label, 'Finish');
      expect(opened.template('question')!.rule(RuleKind.moves, 'status'), isNotNull);
      expect(opened.template('question')!.fields.map((f) => f.key), ['status', 'priority']);

      final bug = opened.template('bug')!;
      expect(bug.fields.map((f) => f.key), ['status', 'priority', 'estimate', 'build'], reason: 'a copy of idea');
      expect((bug.values['status'], bug.values['priority'], bug.tags.join(), bug.body), ('favoured', 'P1', 'bug', '## Reported\n'));

      expect(opened.template('source')!.statusField!.options.length, 2);
      expect(opened.template('source')!.title, 'Paper');
      expect(opened.require(doc.id).title, 'Kept');
      expect(Project.open(root).templates.length, opened.templates.length, reason: 'converted once');
    });
  });

  group('connectors', () {
    late Artifact board;
    late List<String> ids;
    late String edge;
    setUp(() {
      board = project.createArtifact(title: 'Board', kind: ArtifactKind.board);
      final a = project.createArtifact(title: 'A', body: 'a\n');
      final b = project.createArtifact(title: 'B', body: 'b\n');
      ids = [
        for (final n in project.placeOnBoard(board.id, [
          BoardNode(id: '', type: BoardNodeType.artifact, artifact: a.id, x: 0, y: 0, w: 200, h: 100),
          BoardNode(id: '', type: BoardNodeType.artifact, artifact: b.id, x: 600, y: 0, w: 200, h: 100),
        ]))
          n.id,
      ];
      edge = project.connectOnBoard(board.id, ids[0], ids[1], relationType: 'expands').id;
    });

    test('unlinking a relation takes away the connectors that drew it', () {
      final r = project.readBoard(board.id).edges.where((x) => x.id == edge).firstOrNull!.relation!;
      project.unlink(r);
      expect(project.readBoard(board.id).edges.where((x) => x.id == edge).firstOrNull, isNull);
      expect(project.findProblems()['stale connector'], isNull);
    });

    test('a relation turned round turns its connectors too', () {
      final r = project.readBoard(board.id).edges.where((x) => x.id == edge).firstOrNull!.relation!;
      final before = project.relation(r)!;
      final (from, to) = (before.from.artifact, before.to.artifact);
      project.updateRelation(r, reverse: true);
      expect((project.relation(r)!.from.artifact, project.relation(r)!.to.artifact), (to, from));
      final e = project.readBoard(board.id).edges.where((x) => x.id == edge).firstOrNull!;
      expect((e.from, e.to), (ids[1], ids[0]));
    });

    test('a drawn line joins nodes or free points, and means nothing', () {
      final shape = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.shape, shape: 'ellipse', x: 0, y: 400, w: 200, h: 100),
      ]).single;
      final before = project.relations.length;
      // Between two cards, it is still only a drawing.
      final cards = project.drawLine(board.id, from: ids[0], to: ids[1]);
      expect((cards.isLine, cards.relation, cards.arrowheads), (true, null, (false, true)));
      expect(project.relations, hasLength(before));
      final free = project.drawLine(board.id, fromAt: (900, 900), to: shape.id, heads: 'both');
      final route = project.readBoard(board.id).routeOf(free)!;
      expect(route.first, (900.0, 900.0));
      expect(route.length, 2, reason: 'a drawn line is straight unless styled');

      expect(() => project.drawLine(board.id, from: ids[0]), throwsA(isA<ProjectException>()));
      expect(() => project.drawLine(board.id, from: 'nope', to: ids[0]), throwsA(isA<ProjectException>()));

      // Its ends move, its look changes; a connector's ends do not move.
      project.updateBoardEdges(board.id, [
        {'id': free.id, 'from': ids[0], 'heads': 'none', 'dash': 'dotted', 'width': 4},
        {'id': cards.id, 'toAt': [300, 300]},
      ]);
      final b = project.readBoard(board.id);
      final moved = b.edges.firstWhere((e) => e.id == free.id);
      expect((moved.from, moved.fromAt, moved.heads, moved.dash, moved.width), (ids[0], null, 'none', 'dotted', 4.0));
      expect(b.edges.firstWhere((e) => e.id == cards.id).toAt, (300.0, 300.0));
      expect(
        () => project.updateBoardEdges(board.id, [
          {'id': edge, 'to': shape.id},
        ]),
        throwsA(isA<ProjectException>()),
      );
      expect(
        () => project.updateBoardEdges(board.id, [
          {'id': free.id, 'heads': 'sideways'},
        ]),
        throwsA(isA<ProjectException>()),
      );
    });

    test('removing a node leaves the lines drawn to it, ending where it was', () {
      final shape = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.shape, x: 0, y: 400, w: 200, h: 100),
      ]).single;
      final line = project.drawLine(board.id, from: ids[0], to: shape.id);
      project.removeFromBoard(board.id, [shape.id, ids[0]]);
      final b = project.readBoard(board.id);
      final left = b.edges.singleWhere((e) => e.id == line.id);
      expect((left.from, left.to), ('', ''));
      // Card A runs 0..200 x 0..100, the shape 0..200 x 400..500: the line
      // ran straight down between them.
      expect((left.fromAt, left.toAt), ((100.0, 100.0), (100.0, 400.0)));
      expect(b.edges.where((e) => e.id == edge), isEmpty, reason: 'a connector goes with its card');
    });

    test('a line between two cards becomes a relation, and back', () {
      final line = project.drawLine(board.id, from: ids[1], to: ids[0], label: 'because');
      project.removeFromBoard(board.id, [edge]);
      final before = project.relations.length;
      final tied = project.lineToRelation(board.id, line.id, type: 'depends-on');
      final r = project.relation(tied.relation!)!;
      expect((r.type, r.note, tied.isLine), ('depends-on', 'because', false));
      expect(project.relations, hasLength(before + 1));

      final back = project.connectorToLine(board.id, line.id);
      expect((back.isLine, back.relation, back.label), (true, null, 'because'));
      expect(project.relation(r.id), isNull, reason: 'its relation goes, as when deleted');
      final shape = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.shape, x: 0, y: 400, w: 200, h: 100),
      ]).single;
      final toShape = project.drawLine(board.id, from: ids[0], to: shape.id);
      expect(() => project.lineToRelation(board.id, toShape.id), throwsA(isA<ProjectException>()));
    });

    test('shapes take a fill, an outline and a size of words, checked', () {
      final shape = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.shape, x: 0, y: 400, w: 200, h: 100),
      ]).single;
      project.updateBoardNodes(board.id, [
        {'id': shape.id, 'color': 'none', 'stroke': 'blue', 'fontSize': 24, 'strokeWidth': 3},
      ]);
      var n = project.readBoard(board.id).node(shape.id)!;
      expect((n.color, n.stroke, n.fontSize, n.strokeWidth), ('none', 'blue', 24.0, 3.0));
      project.updateBoardNodes(board.id, [
        {'id': shape.id, 'stroke': null, 'fontSize': null},
      ]);
      n = project.readBoard(board.id).node(shape.id)!;
      expect((n.stroke, n.fontSize), (null, null));
      for (final bad in [
        {'id': shape.id, 'stroke': 'plaid'},
        {'id': shape.id, 'fontSize': 2},
        {'id': ids[0], 'color': 'none'},
      ]) {
        expect(() => project.updateBoardNodes(board.id, [bad]), throwsA(isA<ProjectException>()), reason: '$bad');
      }
    });

    test('a copied part of a board pastes onto another, with new ids', () {
      final shape = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.shape, shape: 'ellipse', stroke: 'blue', x: 0, y: 400, w: 200, h: 100),
      ]).single;
      final line = project.drawLine(board.id, from: shape.id, toAt: (500, 600));
      final frame = project.frameNodes(board.id, [ids[0], shape.id], title: 'Pair');
      final b = project.readBoard(board.id);
      // The frame brings what it holds and the connectors among them.
      final clip = BoardClip.decode(BoardClip.of(b, [frame.id]).encode())!;
      expect({for (final n in clip.nodes) n.id}, {frame.id, ids[0], shape.id});
      expect({for (final e in clip.edges) e.id}, {line.id}, reason: 'the A-B connector leaves the clip');
      expect(clip.bounds, isNotNull);

      final other = project.createArtifact(title: 'Other', kind: ArtifactKind.board);
      final pasted = project.pasteOnBoard(other.id, clip.nodes, clip.edges, dx: 1000, dy: 0);
      final o = project.readBoard(other.id);
      expect(o.nodes, hasLength(3));
      final f = o.nodes.firstWhere((n) => n.type == BoardNodeType.frame);
      expect(f.members!.toSet(), {for (final n in pasted.nodes) if (n.type != BoardNodeType.frame) n.id});
      expect(o.nodes.firstWhere((n) => n.type == BoardNodeType.shape).stroke, 'blue');
      final l = o.edges.single;
      expect(l.isLine, isTrue);
      expect(l.toAt, (1500.0, 600.0));
      expect(o.nodes.map((n) => n.id).toSet().intersection(b.nodes.map((n) => n.id).toSet()), isEmpty);
    });

    test('a pasted connector keeps its relation once per board', () {
      final b = project.readBoard(board.id);
      final clip = BoardClip.of(b, ids);
      expect(clip.edges.single.relation, isNotNull);
      // On another board, the relation is drawn there.
      final other = project.createArtifact(title: 'Other', kind: ArtifactKind.board);
      final there = project.pasteOnBoard(other.id, clip.nodes, clip.edges);
      expect(there.edges.single.relation, clip.edges.single.relation);
      // On the same board it already is: the copy is a plain connector.
      final here = project.pasteOnBoard(board.id, clip.nodes, clip.edges, dx: 0, dy: 400);
      expect(here.edges.single.relation, isNull);
      // A card whose document this project lacks is left out, with its connectors.
      final stray = BoardNode(id: 'x', type: BoardNodeType.artifact, artifact: 'nope0000', x: 0, y: 0);
      final none = project.pasteOnBoard(other.id, [stray], [BoardEdge(id: 'y', from: 'x', to: clip.nodes.first.id)]);
      expect(none.nodes, isEmpty);
      expect(none.edges, isEmpty);
      expect(BoardClip.decode('just some text'), isNull);
    });

    test('take a colour, a style and bends, checked', () {
      project.updateBoardEdges(board.id, [
        {
          'id': edge,
          'color': 'green',
          'style': 'straight',
          'points': [
            [400, 300],
          ],
        },
      ], edgeStyle: 'straight');
      final e = project.readBoard(board.id).edges.single;
      expect((e.color, e.style), ('green', 'straight'));
      expect(e.points, [(400.0, 300.0)]);
      expect(project.readBoard(board.id).edgeStyle, 'straight');
      expect(() => project.updateBoardEdges(board.id, [{'id': edge, 'color': 'mauve'}]), throwsA(isA<ProjectException>()));
      expect(() => project.updateBoardEdges(board.id, [{'id': edge, 'style': 'wiggly'}]), throwsA(isA<ProjectException>()));
      project.updateBoardEdges(board.id, [{'id': edge, 'color': '', 'points': []}]);
      expect(project.readBoard(board.id).edges.single.color, isNull);
      expect(project.readBoard(board.id).edges.single.points, isEmpty);
    });

    test('bends move with both ends, and go when one end moves alone', () {
      project.updateBoardEdges(board.id, [
        {
          'id': edge,
          'points': [
            [400, 300],
          ],
        },
      ]);
      project.updateBoardNodes(board.id, [
        {'id': ids[0], 'x': 100, 'y': 50},
        {'id': ids[1], 'x': 700, 'y': 50},
      ]);
      expect(project.readBoard(board.id).edges.single.points, [(500.0, 350.0)]);
      project.updateBoardNodes(board.id, [
        {'id': ids[1], 'x': 900},
      ]);
      expect(project.readBoard(board.id).edges.single.points, isEmpty);
    });

    test('routes leave and reach the boxes\' borders, through the bends', () {
      const a = (left: 0.0, top: 0.0, right: 200.0, bottom: 100.0);
      const b = (left: 600.0, top: 0.0, right: 800.0, bottom: 100.0);
      final straight = connectorRoute(a, b, curved: false);
      expect(straight, [(200.0, 50.0), (600.0, 50.0)]);
      final curved = connectorRoute(a, b, points: [(400.0, 300.0)]);
      // Towards a bend below, they leave and arrive through the bottoms.
      expect(curved.first, (160.0, 100.0));
      expect(curved.last, (640.0, 100.0));
      expect(curved, contains((400.0, 300.0)), reason: 'through its bend');
    });

    test('a polygon has its sides, a corner at the top; diamond and triangle are polygons', () {
      const box = (left: 0.0, top: 0.0, right: 200.0, bottom: 100.0);
      expect(polygonCorners(box, 4), [(100.0, 0.0), (200.0, 50.0), (100.0, 100.0), (0.0, 50.0)]);
      expect(polygonCorners(box, 3), [(100.0, 0.0), (200.0, 100.0), (0.0, 100.0)]);
      final hexagon = polygonCorners(box, 6);
      expect(hexagon, hasLength(6));
      expect(hexagon.first, (100.0, 0.0));
      expect(hexagon[3], (100.0, 100.0));
      expect(polygonCorners(box, 40), hasLength(BoardNode.maxSides));
      expect(clipToOutline(box, (100.0, -300.0), 'polygon:5'), (100.0, 0.0));

      final old = BoardNode.fromJson({'id': 'n', 'type': 'shape', 'shape': 'diamond'});
      expect((old.shape, old.sides), ('polygon', 4));
      expect(old.toJson()['sides'], 4);
      final made = BoardNode(id: 'm', type: BoardNodeType.shape, shape: 'polygon');
      expect(made.sides, BoardNode.defaultSides);
      expect(BoardNode(id: 'r', type: BoardNodeType.shape, shape: 'rect', sides: 5).sides, isNull);
      expect(Board.outlineOf(old), 'polygon:4');

      final board = project.createArtifact(title: 'Shapes', kind: ArtifactKind.board);
      final shape = project.placeOnBoard(board.id, [BoardNode(id: '', type: BoardNodeType.shape, shape: 'triangle')]).single;
      project.updateBoardNodes(board.id, [
        {'id': shape.id, 'sides': 8},
      ]);
      expect(project.readBoard(board.id).node(shape.id)!.sides, 8);
      project.updateBoardNodes(board.id, [
        {'id': shape.id, 'shape': 'ellipse'},
      ]);
      final round = project.readBoard(board.id).node(shape.id)!;
      expect((round.shape, round.sides), ('ellipse', null));

      // Its outline can be dashed or dotted.
      project.updateBoardNodes(board.id, [
        {'id': shape.id, 'dash': 'dotted'},
      ]);
      expect(project.readBoard(board.id).node(shape.id)!.dash, 'dotted');
      expect(() => project.updateBoardNodes(board.id, [
        {'id': shape.id, 'dash': 'wavy'},
      ]), throwsA(isA<ProjectException>()));
      expect(
        () => project.placeOnBoard(board.id, [BoardNode(id: '', type: BoardNodeType.shape, dash: 'wavy')]),
        throwsA(isA<ProjectException>()),
      );
    });

    test('groups keep things together, pasted as groups of their own, and end at one thing', () {
      final board = project.createArtifact(title: 'Groups', kind: ArtifactKind.board);
      final placed = project.placeOnBoard(board.id, [
        BoardNode(id: '', type: BoardNodeType.shape, x: 0, y: 0),
        BoardNode(id: '', type: BoardNodeType.text, text: 'label', x: 0, y: 200),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 600, y: 0),
      ]);
      final line = project.connectOnBoard(board.id, placed[0].id, placed[1].id);
      expect(() => project.groupOnBoard(board.id, [placed[0].id]), throwsA(isA<ProjectException>()));
      final g = project.groupOnBoard(board.id, [placed[0].id, placed[1].id], edgeIds: [line.id]);
      var b = project.readBoard(board.id);
      expect([for (final n in b.nodes) n.group], [g, g, null]);
      expect(b.edges.single.group, g);

      // A copy is a group of its own.
      final pasted = project.pasteOnBoard(board.id, [b.nodes[0], b.nodes[1]], b.edges, dx: 0, dy: 600);
      final copyGroup = pasted.nodes.first.group;
      expect(copyGroup, isNot(anyOf(isNull, g)));
      expect({for (final n in pasted.nodes) n.group, for (final e in pasted.edges) e.group}, {copyGroup});

      // Ungrouping one member breaks up the whole group.
      expect(project.ungroupOnBoard(board.id, [placed[1].id]), 1);
      b = project.readBoard(board.id);
      expect([for (final n in b.nodes.take(3)) n.group], [null, null, null]);
      expect(b.edges.first.group, isNull);

      // Through update_board_nodes, and a group left with one node ends.
      project.updateBoardNodes(board.id, [
        {'id': placed[0].id, 'group': 'g1'},
        {'id': placed[2].id, 'group': 'g1'},
      ]);
      expect(project.readBoard(board.id).node(placed[2].id)!.group, 'g1');
      project.updateBoardEdges(board.id, [
        {'id': line.id, 'group': 'g1'},
      ]);
      expect(project.readBoard(board.id).edges.firstWhere((e) => e.id == line.id).group, 'g1');
      project.removeFromBoard(board.id, [placed[0].id]);
      expect(project.readBoard(board.id).node(placed[2].id)!.group, isNull);
    });

    test('copying nodes onto a board brings their frame contents and lines along', () {
      final from = project.createArtifact(title: 'Diagram', kind: ArtifactKind.board);
      final to = project.createArtifact(title: 'Other', kind: ArtifactKind.board);
      final placed = project.placeOnBoard(from.id, [
        BoardNode(id: '', type: BoardNodeType.shape, x: 100, y: 100, w: 160, h: 100),
        BoardNode(id: '', type: BoardNodeType.shape, x: 400, y: 100, w: 160, h: 100),
        BoardNode(id: '', type: BoardNodeType.sticky, x: 2000, y: 2000),
      ]);
      project.connectOnBoard(from.id, placed[0].id, placed[1].id);
      final frame = project.frameNodes(from.id, [placed[0].id, placed[1].id], title: 'Loop');

      // Onto the same board: below the original, frame and line included.
      final below = project.copyOnBoard(from.id, [frame.id]);
      expect(below.nodes, hasLength(3));
      expect(below.edges, hasLength(1));
      final copiedFrame = below.nodes.firstWhere((n) => n.type == BoardNodeType.frame);
      expect(copiedFrame.members, hasLength(2));
      expect(copiedFrame.y, greaterThan(frame.y + frame.h));

      // Onto another board, at a given place.
      final there = project.copyOnBoard(from.id, [placed[0].id, placed[1].id], toBoard: to.id, x: 0, y: 0);
      expect([for (final n in there.nodes) (n.x, n.y)], [(0.0, 0.0), (300.0, 0.0)]);
      expect(project.readBoard(to.id).edges, hasLength(1));
      expect(() => project.copyOnBoard(from.id, ['nope']), throwsA(isA<ProjectException>()));
    });

    test('a tree grows from its root, each parent centred on its children', () {
      final board = project.createArtifact(title: 'Tree', kind: ArtifactKind.board);
      BoardNode box(double x, double y) => BoardNode(id: '', type: BoardNodeType.shape, x: x, y: y, w: 100, h: 50);
      // root -> a, b; a -> a1, a2; scattered, and one node not connected.
      final n = project.placeOnBoard(board.id, [
        box(0, 0),
        box(900, 900),
        box(500, 1500),
        box(-700, 300),
        box(40, -800),
        box(3000, 3000),
        box(200, 60),
      ]);
      final [root, a, b, a1, a2, alone, inTheWay] = n;
      for (final (f, t) in [(root, a), (root, b), (a, a1), (a, a2)]) {
        project.connectOnBoard(board.id, f.id, t.id);
      }
      final laid = project.arrangeTree(board.id, root.id, gap: 40);
      expect(laid.map((x) => x.id), [root.id, a.id, b.id, a2.id, a1.id], reason: 'siblings keep their order');
      final out = project.readBoard(board.id);
      (double, double) at(BoardNode x) => (out.node(x.id)!.x, out.node(x.id)!.y);
      expect(at(root), (0.0, 0.0), reason: 'the root stays put');
      // Levels 180 apart (100 wide, twice the gap between).
      expect(at(a).$1, 180);
      expect(at(a1).$1, 360);
      // a's children: 50 + 40 + 50 tall, a centred on them; b below.
      expect(at(a2).$2 + 140, at(a1).$2 + 50);
      expect(at(a).$2 + 25, (at(a2).$2 + at(a1).$2 + 50) / 2);
      expect(at(b).$2, at(a1).$2 + 50 + 40);
      // The root centred on its children's whole span.
      expect(at(root).$2 + 25, closeTo((at(a2).$2 + at(b).$2 + 50) / 2, 1e-9));
      expect(at(alone), (3000.0, 3000.0));
      // What hangs from nothing but lay where the tree went is put below it.
      final bottom = [for (final x in [root, a, b, a1, a2]) out.node(x.id)!.y + 50].reduce(math.max);
      expect(at(inTheWay), (at(a2).$1 - 360, bottom + 80));

      project.arrangeTree(board.id, root.id, down: true);
      final down = project.readBoard(board.id);
      expect((down.node(root.id)!.x, down.node(root.id)!.y), (0.0, 0.0));
      expect(down.node(a.id)!.y, 50 + 80);
    });

    test('a nested board card shows the region asked for', () {
      final outer = project.createArtifact(title: 'Outer', kind: ArtifactKind.board);
      final inner = project.createArtifact(title: 'Inner', kind: ArtifactKind.board);
      final card = project.placeOnBoard(outer.id, [
        BoardNode(id: '', type: BoardNodeType.artifact, artifact: inner.id, x: 0, y: 0, w: 400, h: 344),
      ]).single;
      project.updateBoardNodes(outer.id, [
        {
          'id': card.id,
          'show': [1000, 1000, 800, 600],
        },
      ]);
      final view = project.readBoard(outer.id).node(card.id)!.view!;
      // 400 wide and 300 tall below the header: half size, centred.
      expect(view.zoom, 0.5);
      expect((view.x, view.y), (400 / 2 - 1400 * 0.5, 300 / 2 - 1300 * 0.5));
      project.updateBoardNodes(outer.id, [
        {'id': card.id, 'show': null},
      ]);
      expect(project.readBoard(outer.id).node(card.id)!.view, isNull);
      final sticky = project.placeOnBoard(outer.id, [BoardNode(id: '', type: BoardNodeType.sticky)]).single;
      expect(
        () => project.updateBoardNodes(outer.id, [
          {
            'id': sticky.id,
            'show': [0, 0, 10, 10],
          },
        ]),
        throwsA(isA<ProjectException>()),
      );
    });

    test('routes stop at the outline of a shape, not the box around it', () {
      const box = (left: 0.0, top: 0.0, right: 200.0, bottom: 100.0);
      // Towards a corner of the box: the ellipse and the diamond are well inside it.
      const corner = (400.0, 300.0);
      final (ex, ey) = clipToOutline(box, corner, 'ellipse');
      expect(((ex - 100) / 100) * ((ex - 100) / 100) + ((ey - 50) / 50) * ((ey - 50) / 50), closeTo(1, 1e-9));
      final (dx, dy) = clipToOutline(box, corner, 'diamond');
      expect((dx - 100).abs() / 100 + (dy - 50).abs() / 50, closeTo(1, 1e-9));
      expect(clipToOutline(box, corner, 'rect'), clipToBox(box, corner));
      // A triangle's apex is the top middle; straight up meets it there.
      expect(clipToOutline(box, (100.0, -300.0), 'triangle'), (100.0, 0.0));
      // Straight down meets its base.
      expect(clipToOutline(box, (100.0, 400.0), 'triangle'), (100.0, 100.0));
      // Sideways at mid-height, a side halfway between apex and base corner.
      final (tx, ty) = clipToOutline(box, (900.0, 50.0), 'triangle');
      expect((tx, ty), (150.0, 50.0));
      // A point inside the outline is its own end.
      expect(clipToOutline(box, (110.0, 55.0), 'ellipse'), (110.0, 55.0));
      // Routes use them, at both ends.
      const far = (left: 600.0, top: 400.0, right: 800.0, bottom: 500.0);
      final route = connectorRoute(box, far, fromShape: 'ellipse', toShape: 'diamond');
      final (sx, sy) = route.first;
      final (fx, fy) = route.last;
      expect(((sx - 100) / 100) * ((sx - 100) / 100) + ((sy - 50) / 50) * ((sy - 50) / 50), closeTo(1, 1e-9));
      expect((fx - 700).abs() / 100 + (fy - 450).abs() / 50, closeTo(1, 1e-9));
    });

    test('a card can be fitted to its text, keeping its width', () {
      final w = project.readBoard(board.id).node(ids[0])!.w;
      project.updateBoardNodes(board.id, [
        {'id': ids[0], 'fit': true},
      ]);
      final n = project.readBoard(board.id).node(ids[0])!;
      expect((n.w, n.h), (w, estimateCardHeight(project.artifact(n.artifact!)!, width: w, max: documentCardMaxHeight)));
    });

    test('a snapshot draws the board as a PNG, around the nodes asked for', () {
      final all = renderBoardSnapshot(project, board.id, width: 800);
      expect(all.png.sublist(1, 4), 'PNG'.codeUnits);
      expect(all.width, 800);
      expect(all.left, lessThan(0));
      expect(all.right, greaterThan(800));
      final one = renderBoardSnapshot(project, board.id, around: [ids[1]], width: 400);
      expect(one.left, greaterThan(400), reason: 'only the part around B');
      project.frameNodes(board.id, [ids[0]], title: 'A frame');
      final far = renderBoardSnapshot(project, board.id, width: 200);
      expect(far.scale, lessThan(overviewScale), reason: 'drawn as an overview');
      expect(far.png.sublist(1, 4), 'PNG'.codeUnits);
    });

    test('a snapshot shows the pictures on the board', () {
      final red = img.Image(width: 40, height: 30)..clear(img.ColorRgb8(220, 20, 20));
      final picture = project.importBytes(img.encodePng(red), extension: 'png', title: 'Red');
      final b = project.createArtifact(title: 'Pictures', kind: ArtifactKind.board);
      project.placeOnBoard(b.id, [
        BoardNode(id: '', type: BoardNodeType.artifact, artifact: picture.id, x: 0, y: 0, w: 400, h: 300),
      ]);
      final shot = renderBoardSnapshot(project, b.id, width: 400, ids: false);
      final decoded = img.decodePng(shot.png)!;
      // The middle of the card, well below its title.
      final px = decoded.getPixel(
        ((200 - shot.left) * shot.scale).round(),
        ((220 - shot.top) * shot.scale).round(),
      );
      expect((px.r, px.g, px.b), (220, 20, 20));
    });
  });
}

/// A node's rectangle, for overlap checks.
class Rect {
  Rect(BoardNode n) : left = n.x, top = n.y, right = n.x + n.w, bottom = n.y + n.h;
  final double left, top, right, bottom;

  /// Closer than [gap] on both axes.
  bool overlaps(Rect o, double gap) =>
      left < o.right + gap - 0.5 && o.left < right + gap - 0.5 && top < o.bottom + gap - 0.5 && o.top < bottom + gap - 0.5;
}

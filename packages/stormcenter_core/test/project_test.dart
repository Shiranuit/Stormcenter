import 'dart:convert';
import 'dart:io';

import 'package:stormcenter_core/stormcenter_core.dart';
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
      tags: ['x', BuiltInTag.question],
    );
    final first = project.pathOf(a.id)!;
    expect(p.basename(first), 'hello-world--${a.id}.md');

    project.updateArtifact(a.id, title: 'Renamed');
    expect(File(first).existsSync(), isFalse);

    final reopened = Project.open(project.root);
    final b = reopened.require(a.id);
    expect(b.title, 'Renamed');
    expect(b.body, 'Body\n');
    expect(b.tags, ['x', 'question']);
    expect(b.hasTag(BuiltInTag.question), isTrue);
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
      expect(q.tags, [BuiltInTag.question]);
      expect(q.body, 'With a shield?\n');
      expect(q.parent, folder.id);
      expect(project.aboutOf(q.id).single.anchor, 'st01');
      expect(project.questionsAbout(doc.id).map((a) => a.id), [q.id]);
      expect(
        () => project.ask('?', about: Endpoint(doc.id, 'nope')),
        throwsA(isA<ProjectException>()),
      );
    });

    test('answer writes or links the answer, swaps the tag; reopen swaps back', () {
      final doc = project.createArtifact(title: 'Parry');
      final q = project.ask('Can you parry arrows?', about: Endpoint(doc.id), details: 'Context.');
      final ans = project.createArtifact(title: 'Ranged defence');

      project.answer(q.id, text: 'Only with a shield.', by: ans.id);
      var now = project.require(q.id);
      expect(now.tags, [BuiltInTag.answered]);
      expect(now.body, 'Context.\n\n## Answer\n\nOnly with a shield.\n');
      expect(project.answersTo(q.id).map((a) => a.id), [ans.id]);
      expect(project.questionsAbout(doc.id).map((a) => a.id), [q.id], reason: 'answered ones still listed');

      // A second answer adds to the same section and doesn't duplicate links.
      project.answer(q.id, text: 'Or a parry ring.', by: ans.id);
      now = project.require(q.id);
      expect(now.body, 'Context.\n\n## Answer\n\nOnly with a shield.\n\nOr a parry ring.\n');
      expect(project.relations.where((r) => r.type == Project.answersRelation), hasLength(1));

      project.reopen(q.id);
      expect(project.require(q.id).tags, [BuiltInTag.question]);
      expect(project.answersTo(q.id), hasLength(1));
      expect(() => project.answer(q.id, by: q.id), throwsA(isA<ProjectException>()));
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

      project.removeFromBoard(board.id, [nodes[1].id]);
      expect(project.relations, isEmpty);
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

  test('search ranks title hits and filters by status', () {
    project.createArtifact(title: 'Dragons', body: 'big\n');
    project.createArtifact(
      title: 'Caves',
      body: 'a dragon sleeps here\n',
      tags: [BuiltInTag.question],
    );
    final hits = project.search('dragon');
    expect(hits.map((h) => h.artifact.title), ['Dragons', 'Caves']);
    expect(hits[1].snippet, 'a dragon sleeps here');
    expect(
      project
          .search('', tag: BuiltInTag.question)
          .map((h) => h.artifact.title),
      ['Caves'],
    );
  });

  test('importFile copies media into files/', () {
    final png = File(p.join(dir.path, 'pic.png'))
      ..writeAsBytesSync([137, 80, 78, 71]);
    final a = project.importFile(png.path);
    expect(a.kind, ArtifactKind.image);
    expect(File(p.join(project.root, a.file!)).existsSync(), isTrue);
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
        () => project.updateArtifact(a.id, tags: [BuiltInTag.parked]),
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
      final q = agent.createArtifact(title: 'A question', tags: [BuiltInTag.question]);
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

    test('tied columns show tagged documents, within the scope', () {
      final combat = project.createArtifact(title: 'Combat', kind: ArtifactKind.folder);
      final inner = project.createArtifact(title: 'Weapons', kind: ArtifactKind.folder, parent: combat.id);
      final lore = project.createArtifact(title: 'Lore', kind: ArtifactKind.folder);
      final k = project.createArtifact(
        title: 'Questions',
        kind: ArtifactKind.kanban,
        parent: combat.id,
        kanbanTemplate: KanbanTemplate.questions,
      );
      final q1 = project.ask('Parry arrows?', parent: combat.id);
      final q2 = project.ask('Two-handed parry?', parent: inner.id);
      project.ask('Who drowned the coast?', parent: lore.id);
      final done = project.createArtifact(title: 'Stamina cost', parent: combat.id, tags: ['decided']);

      var kb = project.readKanban(k.id);
      expect(kb.scope.folder, combat.id);
      expect(kb.columns.map((c) => (c.title, c.tag)), [
        ('Open', 'question'),
        ('Answered', 'answered'),
        ('Decided', 'decided'),
      ]);
      expect(kb.column('Open')!.cards, [q1.id, q2.id], reason: 'any depth, other folders left out');
      expect(kb.column('Decided')!.cards, [done.id]);

      // Answering elsewhere moves the card.
      project.answer(q1.id);
      kb = project.readKanban(k.id);
      expect(kb.column('Open')!.cards, [q2.id]);
      expect(kb.column('Answered')!.cards, [q1.id]);

      // Dropping swaps the board's column tags and keeps the order.
      project.placeOnKanban(k.id, q2.id, column: 'Answered', index: 0);
      expect(project.require(q2.id).tags, ['answered']);
      expect(project.readKanban(k.id).column('Answered')!.cards, [q2.id, q1.id]);

      // Out of scope is refused; removing a tied card removes its tag.
      final outside = project.createArtifact(title: 'Outside', parent: lore.id);
      expect(
        () => project.placeOnKanban(k.id, outside.id, column: 'Open'),
        throwsA(isA<ProjectException>()),
      );
      project.removeFromKanban(k.id, done.id);
      expect(project.require(done.id).tags, isEmpty);
      expect(project.readKanban(k.id).column('Decided')!.cards, isEmpty);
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
}

import 'dart:io';

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('reading', () {
    test('shapes, words and links of every kind', () {
      final c = MermaidChart.parse('''
---
title: "Checkout"
---
flowchart LR
  %% a comment
  A[Start] --> B{Paid?}
  B -- yes --> C((Ship))
  B -->|no| D(["Ask again<br/>later"])
  C -.-> E[/Archive/]
  D ==> A
  E --- F>Flag] & G[[Sub]]
  A <--> G; G ~~~ F
''');
      expect(c.title, 'Checkout');
      expect(c.direction, 'LR');
      expect(c.skipped, isEmpty);
      expect({for (final n in c.nodes.values) n.id: n.shape}, {
        'A': 'rect',
        'B': 'diamond',
        'C': 'ellipse',
        'D': 'ellipse',
        'E': 'rect',
        'F': 'rect',
        'G': 'rect',
      });
      expect(c.nodes['D']!.round, isFalse, reason: 'a stadium is an oval, not a circle');
      final hex = MermaidChart.parse('graph TD\n  H{{Hub}} --> I@{ shape: hex, label: "Store" }');
      expect([for (final n in hex.nodes.values) n.shape], ['hexagon', 'hexagon']);
      final drawn = hex.toBoard().nodes.where((n) => n.type == BoardNodeType.shape);
      expect([for (final n in drawn) (n.shape, n.sides)], [('polygon', 6), ('polygon', 6)]);
      expect(c.nodes['C']!.round, isTrue);
      expect(c.nodes['D']!.text, 'Ask again\nlater');
      expect(c.nodes['E']!.text, 'Archive');
      final links = [for (final e in c.edges) '${e.from}>${e.to}:${e.label ?? ''}:${e.heads}:${e.dash}${e.thick ? ':thick' : ''}${e.hidden ? ':hidden' : ''}'];
      expect(links, [
        'A>B::end:solid',
        'B>C:yes:end:solid',
        'B>D:no:end:solid',
        'C>E::end:dotted',
        'D>A::end:solid:thick',
        'E>F::none:solid',
        'E>G::none:solid',
        'A>G::both:solid',
        'G>F::none:solid:hidden',
      ]);
    });

    test('subgraphs, directions, styles and classes', () {
      final c = MermaidChart.parse('''
graph TD
  subgraph one [The first]
    direction LR
    a1 --> a2
  end
  subgraph Two words
    b1
    subgraph inner
      b2
    end
  end
  a2 --> b2
  b1 --> one
  style a1 fill:#f9f,stroke:#333
  classDef warm fill:orange
  class b1 warm
  b2:::warm
  linkStyle 1 stroke:#ff0000
  click a1 "https://example.com"
  this is not mermaid
''');
      expect([for (final s in c.subgraphs.values) '${s.id}|${s.title}|${s.parent}'], [
        'one|The first|null',
        'Two words|Two words|null',
        'inner|inner|Two words',
      ]);
      expect(c.subgraphs['one']!.direction, 'LR');
      expect(c.nodes['a1']!.parent, 'one');
      expect(c.nodes['b2']!.parent, 'inner');
      expect(c.nodes.containsKey('one'), isFalse, reason: 'a link to a subgraph joins its frame');
      expect((c.nodes['a1']!.fill, c.nodes['a1']!.stroke), ('#ff99ff', '#333333'));
      expect((c.nodes['b1']!.fill, c.nodes['b2']!.fill), ('orange', 'orange'));
      expect(c.edges[1].color, '#ff0000');
      expect(c.skipped, ['this is not mermaid']);
    });

    test('only flowcharts', () {
      expect(() => MermaidChart.parse('sequenceDiagram\n  A->>B: hi'), throwsFormatException);
      expect(MermaidChart.looksLike('flowchart TD\nA-->B'), isTrue);
      expect(MermaidChart.looksLike('%% note\ngraph LR; A-->B'), isTrue);
      expect(MermaidChart.looksLike('graphs are nice'), isFalse);
    });
  });

  group('layout', () {
    Map<String, BoardNode> laid(String source) => {
      for (final n in MermaidChart.parse(source).toBoard().nodes) n.id: n,
    };

    bool overlap(BoardNode a, BoardNode b) =>
        a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;

    test('layers run along the direction, nothing overlaps', () {
      final td = laid('flowchart TD\n A --> B & C\n B --> D\n C --> D\n D --> A');
      expect(td['n:B']!.y, greaterThan(td['n:A']!.y + td['n:A']!.h));
      expect(td['n:D']!.y, greaterThan(td['n:B']!.y + td['n:B']!.h), reason: 'the cycle back to A is turned round');
      expect(td['n:B']!.y, td['n:C']!.y);
      final lr = laid('flowchart LR\n A --> B');
      expect(lr['n:B']!.x, greaterThan(lr['n:A']!.x + lr['n:A']!.w));
      final bt = laid('flowchart BT\n A --> B');
      expect(bt['n:B']!.y + bt['n:B']!.h, lessThan(bt['n:A']!.y));
      for (final nodes in [td, lr, bt]) {
        final list = nodes.values.toList();
        for (var i = 0; i < list.length; i++) {
          for (var j = i + 1; j < list.length; j++) {
            expect(overlap(list[i], list[j]), isFalse, reason: '${list[i].id} and ${list[j].id}');
          }
        }
      }
    });

    test('a subgraph is a frame around what it holds, apart from the rest', () {
      final c = MermaidChart.parse('flowchart TD\n x --> y\n subgraph s [Group]\n y --> z\n subgraph t\n w\n end\n end\n z --> w');
      final clip = c.toBoard();
      final nodes = {for (final n in clip.nodes) n.id: n};
      final s = nodes['s:s']!, t = nodes['s:t']!;
      expect(s.type, BoardNodeType.frame);
      expect(s.text, 'Group');
      expect(s.members, ['n:y', 'n:z', 's:t']);
      expect(t.members, ['n:w']);
      bool inside(BoardNode n, BoardNode f) => n.x >= f.x && n.y >= f.y && n.x + n.w <= f.x + f.w && n.y + n.h <= f.y + f.h;
      for (final id in ['n:y', 'n:z', 's:t', 'n:w']) {
        expect(inside(nodes[id]!, s), isTrue, reason: id);
      }
      expect(overlap(nodes['n:x']!, s), isFalse);
      expect(clip.edges.map((e) => '${e.from}>${e.to}'), ['n:x>n:y', 'n:y>n:z', 'n:z>n:w']);
      expect(clip.edges.every((e) => e.isLine), isTrue);
    });
  });

  group('in a project', () {
    late Directory dir;
    late Project project;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('stormcenter_mermaid');
      project = Project.create(p.join(dir.path, 'proj'), name: 'Test');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    const source = 'flowchart TD\n  A[Idea] --> B{Good?}\n  subgraph Keep\n    B -->|yes| C[Build it]\n  end\n  oops ->';

    test('a flowchart becomes a whiteboard keeping its source', () {
      final made = project.importMermaid(source, title: 'Pipeline');
      expect(made.board.kind, ArtifactKind.board);
      expect(made.board.title, 'Pipeline');
      expect(made.skipped, ['oops ->']);
      expect(mermaidIn(made.board.body), source.trim());
      final board = project.readBoard(made.board.id);
      expect(board.nodes.map((n) => n.type.name).toList()..sort(), ['frame', 'shape', 'shape', 'shape']);
      final frame = board.nodes.firstWhere((n) => n.type == BoardNodeType.frame);
      expect(frame.text, 'Keep');
      expect(frame.members!.map((id) => board.node(id)!.text).toSet(), {'Good?', 'Build it'});
      expect(board.edges.map((e) => e.label), [null, 'yes']);
      expect(() => project.importMermaid('pie\n "a": 1'), throwsA(isA<ProjectException>()));
    });

    test('.mmd files import as whiteboards; a chart draws on a board', () {
      final file = File(p.join(dir.path, 'flow.mmd'))..writeAsStringSync('graph LR\n a --> b');
      final a = project.importFile(file.path);
      expect((a.kind, a.title), (ArtifactKind.board, 'flow'));
      expect(project.readBoard(a.id).nodes, hasLength(2));
      final drawn = project.drawMermaid(a.id, 'graph LR\n c --> d', x: 1000, y: 500);
      expect(drawn.nodes.map((n) => (n.x, n.text)).first, (1000.0, 'c'));
      expect(project.readBoard(a.id).nodes, hasLength(4));
    });
  });
}

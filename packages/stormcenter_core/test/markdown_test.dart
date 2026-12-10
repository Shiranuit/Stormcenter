import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:test/test.dart';

void main() {
  group('MarkdownDoc blocks', () {
    test('splits headings, paragraphs, list items, code, quotes, tables', () {
      final doc = MarkdownDoc('''
# Title
Intro line one
intro line two

- item one
  continued
  - nested
- item two ^abc123

```
# not a heading
```

> quote
> more

| a | b |
|---|---|
^tbl001
''');
      expect(doc.blocks.map((b) => b.type), [
        BlockType.heading,
        BlockType.paragraph,
        BlockType.listItem,
        BlockType.listItem,
        BlockType.code,
        BlockType.quote,
        BlockType.table,
      ]);
      final first = doc.blocks[2];
      expect(doc.blockText(first), '- item one\n  continued\n  - nested');
      expect(doc.blocks[3].anchor, 'abc123');
      expect(doc.blocks[6].anchor, 'tbl001');
    });

    test(
      'a heading section runs to the next heading of same or higher level',
      () {
        final doc = MarkdownDoc('## A\ntext\n### A.1\nmore\n\n## B\n');
        final a = doc.headingNamed('A')!;
        final (start, end) = doc.sectionRange(a);
        expect(doc.lines.sublist(start, end), [
          '## A',
          'text',
          '### A.1',
          'more',
        ]);
      },
    );

    test('ensureAnchor appends to the last line, or after code and tables', () {
      final doc = MarkdownDoc('para\n\n```\ncode\n```\n');
      final anchor = doc.ensureAnchor(doc.blocks[0]);
      expect(doc.lines[0], 'para ^$anchor');
      expect(doc.blocks[0].anchor, anchor);
      final codeAnchor = doc.ensureAnchor(doc.blocks[1]);
      expect(doc.lines[5], '^$codeAnchor');
      expect(doc.blocks[1].anchor, codeAnchor);
    });

    test('heading titles drop markers and anchors', () {
      final doc = MarkdownDoc('## Beacons: far away ^b7k2q9\n');
      expect(doc.headingTitle(doc.blocks.single), 'Beacons: far away');
      expect(doc.blocks.single.anchor, 'b7k2q9');
    });
  });

  test('extractLinks finds links, anchors, labels and embeds', () {
    final links = extractLinks(
      'see [[abc12345]] and [[def67890#^x1y2z3|that bit]]\n![[ghj23456|Child]]',
    );
    expect(links.map((l) => l.target), ['abc12345', 'def67890', 'ghj23456']);
    expect(links[1].anchor, 'x1y2z3');
    expect(links[1].label, 'that bit');
    expect(links[2].embed, isTrue);
  });

  test('shiftHeadings skips code fences', () {
    expect(shiftHeadings(['### a', '```', '### code', '```', '#### b'], 3, 2), [
      '## a',
      '```',
      '### code',
      '```',
      '### b',
    ]);
  });
}

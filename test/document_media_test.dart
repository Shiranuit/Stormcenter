import 'package:flutter_test/flutter_test.dart';
import 'package:stormcenter/ui/document/document_body.dart';

void main() {
  const body = '# Caves\n\nFirst paragraph.\n\n```\na\n\n\nb\n```\n\nLast one.\n';

  test('embeds go in after the block they were dropped on', () {
    expect(
      withBlocks(body, ['![[x1|Map]]'], afterIndex: 1),
      '# Caves\n\nFirst paragraph.\n\n![[x1|Map]]\n\n```\na\n\n\nb\n```\n\nLast one.\n',
    );
  });

  test('at the top, at the end, and in an empty document', () {
    expect(withBlocks(body, ['![[x1|Map]]'], afterIndex: -1), startsWith('![[x1|Map]]\n\n# Caves\n'));
    expect(withBlocks(body, ['![[x1|Map]]', '![[x2|Clip]]'], afterIndex: 1 << 30), endsWith('Last one.\n\n![[x1|Map]]\n\n![[x2|Clip]]\n'));
    expect(withBlocks('', ['![[x1|Map]]'], afterIndex: 0), '![[x1|Map]]\n');
  });

  test('blank lines elsewhere (in a code block) stay as they are', () {
    expect(withBlocks(body, ['![[x1|Map]]'], afterIndex: 0), contains('a\n\n\nb'));
  });
}

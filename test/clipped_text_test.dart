import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stormcenter/ui/clipped_text.dart';

void main() {
  Widget boxed(String text, {int lines = 1}) => MaterialApp(
    home: Scaffold(
      body: Center(child: SizedBox(width: 120, child: ClippedText(text, maxLines: lines))),
    ),
  );

  testWidgets('a cut title has its whole text as a tooltip; a whole one has none', (tester) async {
    await tester.pumpWidget(boxed('Short'));
    expect(find.byType(Tooltip), findsNothing);

    const long = 'A title far too long to show whole in a hundred and twenty pixels';
    await tester.pumpWidget(boxed(long));
    expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, long);

    await tester.pumpWidget(boxed('Two lines', lines: 2));
    expect(find.byType(Tooltip), findsNothing);
  });
}

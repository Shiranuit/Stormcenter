import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stormcenter/ui/clipped_text.dart';

void main() {
  Widget boxed(String text, {int lines = 1}) => MaterialApp(
    home: Scaffold(
      body: Center(child: SizedBox(width: 120, child: ClippedText(text, maxLines: lines))),
    ),
  );

  Future<void> hover(WidgetTester tester, TestGesture mouse) async {
    await mouse.moveTo(const Offset(1, 1));
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.byType(ClippedText)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('a cut title shows its whole text on hover; a whole one shows none', (tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);

    await tester.pumpWidget(boxed('Short'));
    await hover(tester, mouse);
    expect(find.byType(Tooltip), findsNothing);

    const long = 'A title far too long to show whole in a hundred and twenty pixels';
    await tester.pumpWidget(boxed(long));
    await hover(tester, mouse);
    expect(tester.widget<Tooltip>(find.byType(Tooltip)).message, long);
    expect(find.text(long), findsNWidgets(2), reason: 'the text, and its tooltip shown');

    await tester.pumpWidget(boxed('Two lines', lines: 2));
    await hover(tester, mouse);
    expect(find.byType(Tooltip), findsNothing);
  });

  testWidgets('fits in a dialog, which measures its content', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AlertDialog(title: ClippedText('A title'), content: ClippedText('Some content'))),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Some content'), findsOneWidget);
  });
}

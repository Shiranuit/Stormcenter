import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:stormcenter/ui/dialogs.dart';
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<Future<String?>> openPrompt(WidgetTester tester) async {
    late Future<String?> result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => result = promptText(context, title: 'Rename', initial: 'Old'),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'New title');
    return result;
  }

  // The dialog keeps rebuilding its TextField while it animates out, so its
  // controller must outlive the future that showDialog returns.
  testWidgets('promptText survives its exit animation (OK)', (tester) async {
    final result = await openPrompt(tester);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(await result, 'New title');
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('promptText survives its exit animation (Enter)', (tester) async {
    final result = await openPrompt(tester);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(await result, 'New title');
  });

  testWidgets('promptText returns null on Cancel', (tester) async {
    final result = await openPrompt(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  test('a search hit reads its links as their labels', () {
    final dir = Directory.systemTemp.createTempSync('stormcenter_snippet');
    addTearDown(() => dir.deleteSync(recursive: true));
    final project = Project.create(p.join(dir.path, 'proj'), name: 'Snippets');
    final tide = project.createArtifact(title: 'Spring tides');
    expect(
      plainSnippet(project, 'Never hungry during a [[${tide.id}|spring tide]], see [[${tide.id}]] and **[[nope]]**.'),
      'Never hungry during a spring tide, see Spring tides and nope.',
    );
  });
}

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:stormcenter/ui/query_field.dart';
import 'package:stormcenter_core/stormcenter_core.dart';

void main() {
  // Suggestions appearing under the field must not take its focus: typing
  // went on after the first letter only with a click back in the field.
  testWidgets('the search field keeps the focus as suggestions come and go', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('stormcenter_query_field');
    addTearDown(() => dir.deleteSync(recursive: true));
    final project = Project.create(p.join(dir.path, 'proj'), name: 'Test');
    project.createArtifact(title: 'Sky islands', tags: ['sky']);
    final controller = QueryController(() => project);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QueryField(controller: controller, autofocus: true),
        ),
      ),
    );
    await tester.pump();
    final editable = find.byType(EditableText);
    for (final text in ['s', 'st', 'sta', 'status:', 'status:o']) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        ),
      );
      await tester.pump();
      expect(
        tester.state<EditableTextState>(editable).widget.focusNode.hasFocus,
        isTrue,
        reason: 'after "$text"',
      );
    }
    expect(controller.text, 'status:o');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a click on a suggestion takes it', (tester) async {
    final dir = Directory.systemTemp.createTempSync('stormcenter_query_field');
    addTearDown(() => dir.deleteSync(recursive: true));
    final project = Project.create(p.join(dir.path, 'proj'), name: 'Test');
    project.createArtifact(title: 'Sky islands', tags: ['sky']);
    final controller = QueryController(() => project);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QueryField(controller: controller, autofocus: true),
        ),
      ),
    );
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'status:',
        selection: TextSelection.collapsed(offset: 7),
      ),
    );
    await tester.pump();
    // A real click: a frame passes between the press and the release.
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Proposal').first),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(controller.text, startsWith('status:proposal'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}

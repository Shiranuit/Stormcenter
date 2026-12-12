import 'dart:async';
import 'dart:io';

import 'package:stormcenter/app/app_state.dart';
import 'package:stormcenter/app/settings.dart';
import 'package:stormcenter/app/theme.dart';
import 'package:stormcenter/state/workspace.dart';
import 'package:stormcenter/ui/dialogs.dart';
import 'package:stormcenter/ui/sidebar.dart';
import 'package:stormcenter/ui/style.dart';
import 'package:stormcenter/ui/template_page.dart';
import 'package:stormcenter/ui/templates.dart';
import 'package:stormcenter/ui/type_page.dart';
import 'package:stormcenter/ui/web_page.dart';
import 'package:stormcenter/ui/document/outline.dart';
import 'package:stormcenter/ui/workspace_screen.dart';
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart';

/// re_editor reads defaultTargetPlatform once to pick desktop or mobile
/// key handling, and flutter_test defaults to Android.
final _linux = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  late Directory dir;
  late Project project;
  late Workspace ws;
  final errors = <String>[];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_ui');
    project = Project.create(p.join(dir.path, 'proj'), name: 'UI test');
    errors.clear();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ws = Workspace(project, onError: errors.add);
    addTearDown(ws.dispose);
    await tester.pumpWidget(
      AppScope(
        app: AppState(Settings.load()),
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: WorkspaceScope(workspace: ws, child: const WorkspaceScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Lets snackbars and tooltips time out so no timers are left pending.
  Future<void> drain(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  testWidgets('clicking a block edits it and keeps its anchor', variant: _linux, (tester) async {
    final a = project.createArtifact(
      title: 'Doc',
      body: 'First paragraph ^keep01\n\nSecond paragraph\n',
    );
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    await tester.tap(find.text('First paragraph'));
    await tester.pumpAndSettle();
    final editor = tester.widget<CodeEditor>(find.byType(CodeEditor));
    expect(editor.controller!.text, 'First paragraph', reason: 'editor shows the source without its anchor');

    editor.controller!.text = 'First paragraph, **edited**';
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(
      project.require(a.id).body,
      'First paragraph, **edited** ^keep01\n\nSecond paragraph\n',
    );
    expect(find.text('First paragraph, edited', findRichText: true), findsOneWidget);
    expect(errors, isEmpty);
  });

  testWidgets('a document with headings shows its contents, and a click jumps there', variant: _linux, (tester) async {
    final filler = List.filled(12, 'A paragraph long enough to take some room on the page, so the document scrolls.').join('\n\n');
    final a = project.createArtifact(
      title: 'Doc',
      body: 'Intro.\n\n## Why it matters\n\n$filler\n\n### A detail of [[x|Something]]\n\n$filler\n\n## **Costs**\n\n$filler\n',
    );
    await pumpApp(tester);
    tester.view.physicalSize = const Size(2200, 1000);
    ws.open(a.id);
    await tester.pumpAndSettle();

    final outline = find.byType(DocumentOutline);
    expect(outline, findsOneWidget);
    expect(find.descendant(of: outline, matching: find.text('CONTENTS')), findsOneWidget);
    expect(find.descendant(of: outline, matching: find.text('A detail of Something')), findsOneWidget);
    // The heading in the text, not its entry in the outline.
    double headingTop(String text) => find
        .byWidgetPredicate((w) => w is RichText && w.text.toPlainText().trim() == text)
        .evaluate()
        .where((e) => e.findAncestorWidgetOfExactType<DocumentOutline>() == null)
        .map((e) => (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy)
        .first;
    expect(headingTop('Costs'), greaterThan(1000), reason: 'below the fold at first');
    await tester.tap(find.descendant(of: outline, matching: find.text('Costs')));
    await tester.pumpAndSettle();
    expect(headingTop('Costs'), lessThan(300));
    expect(errors, isEmpty);
  });

  test('outline titles drop their Markdown', () {
    expect(plainHeading('**Why** it [[a1|matters]] and `how`'), 'Why it matters and how');
    final doc = MarkdownDoc('# Top\n\ntext\n\n## Part ^a1\n\n#### Too deep\n');
    expect([for (final e in outlineOf(doc)) (e.level, e.title)], [(1, 'Top'), (2, 'Part')]);
  });

  testWidgets('Add text appends a block', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'Only one\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add text'));
    await tester.pumpAndSettle();
    tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!.text = '- a new idea';
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(project.require(a.id).body, 'Only one\n\n- a new idea\n');
  });

  testWidgets('promoting a section from the block menu', variant: _linux, (tester) async {
    final a = project.createArtifact(
      title: 'Doc',
      body: 'Intro\n\n## Beacons\nVisible from afar.\n\n## Other\nRest\n',
    );
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    // Block menus are invisible until hovered but still hit-testable; the
    // second block is the "Beacons" heading.
    await tester.tap(find.byIcon(Icons.drag_indicator_rounded).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Promote section to document'));
    await tester.pumpAndSettle();

    final child = project.artifacts.singleWhere((x) => x.id != a.id);
    expect(child.title, 'Beacons');
    expect(child.parent, a.parent, reason: 'beside its source');
    expect(child.body, 'Visible from afar.\n');
    expect(project.require(a.id).body, contains('![[${child.id}|Beacons]]'));
    // The embed renders the child's content inline.
    expect(find.text('Visible from afar.', findRichText: true), findsOneWidget);
    await drain(tester);
  });

  testWidgets('a mermaid block turns into a whiteboard embedded in its place', variant: _linux, (tester) async {
    final a = project.createArtifact(
      title: 'Doc',
      body: 'Intro\n\n```mermaid\nflowchart LR\n  A[Ask] --> B[Answer]\n```\n\nAfter\n',
    );
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.drag_indicator_rounded).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn into a whiteboard'));
    await tester.pumpAndSettle();

    final board = project.artifacts.singleWhere((x) => x.kind == ArtifactKind.board);
    expect(board.title, 'Doc: flowchart');
    expect(board.parent, a.parent);
    expect(mermaidIn(board.body), 'flowchart LR\n  A[Ask] --> B[Answer]');
    expect(project.readBoard(board.id).nodes.map((n) => n.text), ['Ask', 'Answer']);
    expect(project.require(a.id).body, 'Intro\n\n![[${board.id}|Doc: flowchart]]\n\nAfter\n');
    expect(ws.undoLabel, 'Turn into a whiteboard');
    await drain(tester);
  });

  testWidgets('a tree row dropped on a page embeds it where it lands', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'First\n\nSecond\n');
    final b = project.createArtifact(title: 'Dragged one', body: 'its text\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    final row = find.descendant(of: find.byType(ArtifactTree), matching: find.text('Dragged one'));
    final below = tester.getBottomLeft(find.text('First', findRichText: true).first) + const Offset(40, 2);
    final g = await tester.startGesture(tester.getCenter(row));
    await g.moveBy(const Offset(30, 0));
    await tester.pump();
    await g.moveTo(below);
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(project.require(a.id).body, 'First\n\n![[${b.id}|Dragged one]]\n\nSecond\n');
    expect(ws.undoLabel, 'Embed');
    await drain(tester);
  });

  testWidgets('the Templates tab lists templates; one unfolds to its rules, its page has its fields', variant: _linux, (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Templates'));
    await tester.pumpAndSettle();
    expect(find.text('TEMPLATES'), findsOneWidget);
    Finder inTree(Finder f) => find.descendant(of: find.byType(TemplateTree), matching: f);
    await tester.tap(inTree(find.text('Question')));
    await tester.pumpAndSettle();
    expect(ws.openedTemplate, ProjectSchema.question);
    expect(find.byType(TemplatePage), findsOneWidget);
    expect(inTree(find.text('New rule')), findsOneWidget, reason: 'unfolded');
    expect(inTree(find.text('Status')), findsNothing, reason: 'fields are on its page');
    final page = find.byType(TemplatePage);
    expect(find.descendant(of: page, matching: find.text('FIELDS')), findsOneWidget);
    expect(find.descendant(of: page, matching: find.text('RULES')), findsNothing, reason: 'rules are in the tree');

    await tester.tap(find.descendant(of: page, matching: find.text('Status')));
    await tester.pumpAndSettle();
    expect(ws.openedField, (template: ProjectSchema.question, field: 'status'));
    expect(find.byType(FieldPanel), findsOneWidget);
    expect(find.byType(TemplatePage), findsOneWidget, reason: 'the template stays in the middle');
    expect(find.text('STATUSES'), findsOneWidget);

    final moves = project.template(ProjectSchema.question)!.rule(RuleKind.moves, 'status')!;
    await tester.tap(inTree(find.text('Status: only the ${moves.moves.length} moves drawn')));
    await tester.pumpAndSettle();
    expect(find.byType(RulePage), findsOneWidget);
    expect(find.byType(StatusMachine), findsOneWidget);
    expect(errors, isEmpty);
    await drain(tester);
  });

  testWidgets("a template's starting value is cleared, and Ctrl+Z brings it back", variant: _linux, (tester) async {
    project.defineTemplate(
      const DocTemplate(
        key: 'idea-t',
        name: 'Idea sheet',
        fields: [
          FieldDef(key: 'priority', kind: FieldKind.choice, options: [FieldOption('now', label: 'Now'), FieldOption('later', label: 'Later')]),
        ],
        values: {'priority': 'now'},
      ),
    );
    await pumpApp(tester);
    ws.openTemplate('idea-t');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Clear').last);
    await tester.pumpAndSettle();
    expect(project.requireTemplate('idea-t').values, isEmpty);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(project.requireTemplate('idea-t').values, {'priority': 'now'});
    expect(find.text('Now'), findsWidgets);

    // A value picked from its menu: the menu takes the focus, and gives it
    // back above the page's shortcuts; Ctrl+Z must still undo.
    await tester.tap(find.text('Now').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Later').last);
    await tester.pumpAndSettle();
    expect(project.requireTemplate('idea-t').values, {'priority': 'later'});
    // The focus given back to the page as a whole, above the screen.
    final scope = FocusScope.of(tester.element(find.byType(WorkspaceScreen)));
    scope.requestFocus();
    await tester.pump();
    scope.focusedChild?.unfocus(disposition: UnfocusDisposition.scope);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, scope);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(project.requireTemplate('idea-t').values, {'priority': 'now'});
    await drain(tester);
  });

  testWidgets("a field opens in the side panel beside its template: its values a list to edit and drag; its moves a rule", variant: _linux, (tester) async {
    project.defineField(
      const FieldDef(
        key: 'build',
        kind: FieldKind.choice,
        types: ['idea'],
        options: [FieldOption('not-built'), FieldOption('in-progress'), FieldOption('built')],
      ),
    );
    await pumpApp(tester);
    ws.openTemplate('idea');
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(TemplatePage), matching: find.text('Build')));
    await tester.pumpAndSettle();
    final panel = find.byType(FieldPanel);
    expect(panel, findsOneWidget, reason: 'in the side panel, not a dialog');
    expect(find.byType(TemplatePage), findsOneWidget, reason: 'the template stays in the middle');
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('VALUES'), findsOneWidget);
    expect(find.byType(ValueList), findsOneWidget);

    // A value added from the page.
    await tester.tap(find.text('Add a value'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)), 'To review');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    DocTemplate idea() => project.template('idea')!;
    expect(idea().field('build')!.options.map((o) => o.value), ['not-built', 'in-progress', 'built', 'to-review']);

    // A value renamed and described in its row.
    await tester.enterText(find.widgetWithText(TextField, 'To review'), 'Review');
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(idea().field('build')!.option('to-review')!.name, 'Review');
    final meaning = find.descendant(of: find.byType(ValueList), matching: find.widgetWithText(TextField, 'What it means')).first;
    await tester.enterText(meaning, 'Not started');
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(idea().field('build')!.options.first.description, 'Not started');

    // Dragged by its handle to the top.
    final handle = find.descendant(of: find.byType(ValueList), matching: find.byIcon(Icons.drag_indicator_rounded)).last;
    await tester.timedDrag(handle, const Offset(0, -400), const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(idea().field('build')!.options.map((o) => o.value), ['to-review', 'not-built', 'in-progress', 'built']);
    expect(ws.undoLabel, 'Reorder values');

    // Removed from its row.
    await tester.tap(find.descendant(of: find.byType(ValueList), matching: find.byTooltip('Remove')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(idea().field('build')!.options.map((o) => o.value), ['not-built', 'in-progress', 'built']);

    // Its moves: a rule, any move drawn to start with.
    await tester.ensureVisible(find.text('Add a rule'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a rule'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Moves between values'));
    await tester.pumpAndSettle();
    expect(find.byType(RulePage), findsOneWidget);
    expect(idea().rule(RuleKind.moves, 'build')!.moves.map((m) => m.to), ['not-built', 'in-progress', 'built']);
    expect(errors, isEmpty);
    await drain(tester);
  });

  testWidgets("rules on a field: a number's range, whole numbers, statuses that need it", variant: _linux, (tester) async {
    project.defineField(const FieldDef(key: 'cost', kind: FieldKind.number, types: ['idea']));
    await pumpApp(tester);
    ws.openField('idea', 'cost');
    await tester.pumpAndSettle();
    expect(find.text('RULES ON IT'), findsOneWidget);
    await tester.tap(find.text('Add a rule'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Number range'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'no lowest'), '0');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'no highest'), '10');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byType(FieldPanel), findsOneWidget, reason: "the rule's field, beside it");
    await tester.tap(find.descendant(of: find.byType(RulePage), matching: find.byType(Switch)).last);
    await tester.pumpAndSettle();

    ws.openField('idea', 'cost');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a rule'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Needed in statuses'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Decided'));
    await tester.pumpAndSettle();
    final f = project.schema.fieldOf('idea', 'cost')!;
    expect((f.min, f.max, f.whole, f.requiredIn.join()), (0, 10, true, 'decided'));

    ws.tab = SidebarTab.templates;
    ws.schemaOpen.add('template:idea');
    await tester.pumpAndSettle();
    expect(find.text('Cost from 0 to 10, whole'), findsWidgets, reason: 'the tree says its rules');
    final a = project.createArtifact(title: 'Parry', type: 'idea');
    expect(() => project.setFields(a.id, status: 'decided'), throwsA(isA<ProjectException>()));
    expect(errors, isEmpty);
    await drain(tester);
  });

  testWidgets('a new field is set up whole in one form: values, range, starting value, required', variant: _linux, (tester) async {
    await pumpApp(tester);
    final context = tester.element(find.byType(WorkspaceScreen));
    Finder box(String label) => find.descendant(of: find.byType(Dialog), matching: find.widgetWithText(TextField, label));

    // A choice: its values written in the form, one required with a start.
    unawaited(newFieldFlow(context, 'idea'));
    await tester.pumpAndSettle();
    await tester.enterText(box('Name'), 'Stage');
    await tester.enterText(box('What it records'), 'How far along it is');
    await tester.enterText(find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)).at(2), 'Sketch');
    await tester.enterText(find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)).at(4), 'Built');
    await tester.pump();
    await tester.tap(find.byType(Switch).last); // Required
    await tester.pump();
    expect(find.text('Required: give it a starting value'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('Empty')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sketch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    final t = project.template('idea')!;
    final f = t.field('stage')!;
    expect((f.kind, f.description, f.required), (FieldKind.choice, 'How far along it is', true));
    expect(f.options.map((o) => o.name).join(', '), 'Sketch, Built');
    expect(t.values['stage'], 'sketch');
    expect(find.byType(Dialog), findsNothing, reason: 'no page to finish it on');

    // A number: its range in the same form.
    unawaited(newFieldFlow(context, 'idea'));
    await tester.pumpAndSettle();
    await tester.enterText(box('Name'), 'Cost');
    await tester.pump();
    await tester.tap(find.text('Number'));
    await tester.pumpAndSettle();
    await tester.enterText(box('Lowest'), '1');
    await tester.enterText(box('Highest'), '5');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    final range = project.template('idea')!.rule(RuleKind.range, 'cost')!;
    expect((range.min, range.max), (1, 5));

    // The same name elsewhere is the same field: its kind and values come.
    unawaited(newFieldFlow(context, 'question'));
    await tester.pumpAndSettle();
    await tester.enterText(box('Name'), 'Stage');
    await tester.pump();
    expect(find.textContaining('the same field everywhere'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    expect(project.template('question')!.field('stage')!.options.length, 2);
    expect(project.schema.fields['stage']!.types, ['idea', 'question']);
    expect(errors, isEmpty);
    await drain(tester);
  });

  testWidgets('creating a relation from the header', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Dragons');
    project.createArtifact(title: 'Caves', body: 'Where dragons sleep.\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'Link'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'caves');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Caves').last);
    await tester.pumpAndSettle();
    final typeField = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'Type',
    );
    await tester.enterText(typeField, 'depends-on');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    final r = project.relations.single;
    expect(r.type, 'depends-on');
    expect(r.from.artifact, a.id);
    expect(project.require(r.to.artifact).title, 'Caves');
    // The relations panel shows it.
    expect(find.text('depends-on'), findsOneWidget);
  });

  testWidgets('the questions tab lists questions', variant: _linux, (tester) async {
    final root = project.createArtifact(title: 'World', kind: ArtifactKind.folder);
    project.createArtifact(
      title: 'How big is a region?',
      parent: root.id,
      type: ProjectSchema.question,
    );
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Questions'));
    await tester.pumpAndSettle();
    expect(find.text('How big is a region?'), findsOneWidget);
    expect(find.text('in World'), findsOneWidget);
  });

  testWidgets('the tree leaves out questions about something', variant: _linux, (tester) async {
    final world = project.createArtifact(title: 'World');
    project.ask('How big is it?', about: Endpoint(world.id));
    final answered = project.ask('Is it round?', about: Endpoint(world.id));
    project.answer(answered.id, text: 'Yes.');
    project.ask('What genre is this?');
    final folder = project.createArtifact(title: 'Hidden only', kind: ArtifactKind.folder);
    project.ask('Who lives here?', about: Endpoint(world.id), parent: folder.id);
    await pumpApp(tester);

    final tree = find.byType(ArtifactTree);
    expect(find.descendant(of: tree, matching: find.text('World')), findsOneWidget);
    expect(find.descendant(of: tree, matching: find.text('What genre is this?')), findsOneWidget, reason: 'about nothing');
    for (final q in ['How big is it?', 'Is it round?', 'Who lives here?']) {
      expect(find.descendant(of: tree, matching: find.text(q)), findsNothing, reason: q);
    }
    expect(find.descendant(of: tree, matching: find.byIcon(Icons.chevron_right_rounded)), findsNothing,
        reason: 'a folder of hidden questions has nothing to expand');

    // They are still on the document and in the Questions tab.
    ws.open(world.id);
    await tester.pumpAndSettle();
    expect(find.text('How big is it?'), findsWidgets);
    await tester.tap(find.byTooltip('Questions'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(IdeaList), matching: find.text('Who lives here?')), findsOneWidget);
  });

  Finder inDialog(Finder f) => find.descendant(of: find.byType(Dialog), matching: f);

  testWidgets('right-clicking empty space in the tree creates at the top level', variant: _linux, (tester) async {
    final folder = project.createArtifact(title: 'Places', kind: ArtifactKind.folder);
    final note = project.createArtifact(title: 'Harbour', parent: folder.id);
    await pumpApp(tester);
    ws.open(note.id);
    await tester.pumpAndSettle();

    // Below the last row of the tree.
    final below = tester.getBottomLeft(find.text('Places').first) + const Offset(20, 200);
    final gesture = await tester.startGesture(below, kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('New Kanban'));
    await tester.pumpAndSettle();
    expect(inDialog(find.text('Top level')), findsOneWidget, reason: 'not the folder of what is open');
    await tester.enterText(inDialog(find.byType(TextField)).first, 'Priorities');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    final k = project.artifacts.singleWhere((a) => a.title == 'Priorities');
    expect((k.kind, k.parent), (ArtifactKind.kanban, null));

    // Rows keep their own menu.
    final onRow = await tester.startGesture(tester.getCenter(find.text('Places').first), kind: PointerDeviceKind.mouse, buttons: kSecondaryButton);
    await onRow.up();
    await tester.pumpAndSettle();
    expect(find.text('New Kanban inside'), findsOneWidget);
    expect(find.text('New Kanban'), findsNothing);
  });

  testWidgets('New puts things in the open folder, or anywhere you pick', variant: _linux, (tester) async {
    final folder = project.createArtifact(title: 'Places', kind: ArtifactKind.folder);
    final note = project.createArtifact(title: 'Harbour', parent: folder.id);
    await pumpApp(tester);
    ws.open(note.id);
    await tester.pumpAndSettle();

    Future<void> newBoard(String title, {String? place}) async {
      await tester.tap(find.widgetWithText(FilledButton, 'New'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Whiteboard').last);
      await tester.pumpAndSettle();
      expect(find.text('New whiteboard'), findsOneWidget);
      expect(inDialog(find.text('Places')), findsOneWidget, reason: 'defaults to the folder of what is open');
      if (place != null) {
        await tester.tap(find.byType(DropdownButtonFormField<String?>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(place).last);
        await tester.pumpAndSettle();
      }
      await tester.enterText(inDialog(find.byType(TextField)).first, title);
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();
    }

    await newBoard('Port map');
    final inFolder = project.artifacts.singleWhere((a) => a.title == 'Port map');
    expect(inFolder.kind, ArtifactKind.board);
    expect(inFolder.parent, folder.id);
    expect(ws.current?.id, inFolder.id);

    ws.open(note.id);
    await tester.pumpAndSettle();
    await newBoard('World map', place: 'Top level');
    expect(project.artifacts.singleWhere((a) => a.title == 'World map').parent, isNull);

    // A folder shows what it holds.
    ws.open(folder.id);
    await tester.pumpAndSettle();
    expect(find.text('Port map'), findsWidgets);
    expect(find.text('Whiteboard'), findsOneWidget);

    // Right-click > Move to… puts the top-level board into the folder.
    await tester.tap(find.text('World map'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to…'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text('Places')));
    await tester.pumpAndSettle();
    expect(project.artifacts.singleWhere((a) => a.title == 'World map').parent, folder.id);
    expect(errors, isEmpty);
  });

  testWidgets('Ask creates a question linked to the open document', variant: _linux, (tester) async {
    final folder = project.createArtifact(title: 'Combat', kind: ArtifactKind.folder);
    final doc = project.createArtifact(title: 'Parry rules', parent: folder.id);
    final other = project.createArtifact(title: 'Stamina');
    await pumpApp(tester);
    ws.open(doc.id);
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'Ask'));
    await tester.pumpAndSettle();
    expect(find.text('New question'), findsOneWidget);
    expect(inDialog(find.text('Parry rules')), findsOneWidget, reason: 'linked to the open document');
    await tester.enterText(inDialog(find.byType(TextField)).first, 'Can you parry arrows?');
    await tester.enterText(inDialog(find.byType(TextField)).at(1), 'Only with a shield?');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    final q = project.artifacts.singleWhere((a) => a.title == 'Can you parry arrows?');
    expect((q.type, q.status), (ProjectSchema.question, ProjectSchema.open));
    expect(q.parent, folder.id, reason: 'in the folder of the document');
    expect(q.body.trim(), 'Only with a shield?');
    final r = project.relationsOf(q.id).single;
    expect((r.from.artifact, r.to.artifact, r.type), (q.id, doc.id, 'questions'));
    expect(ws.current?.id, doc.id, reason: 'the document stays open');

    // From the Questions tab, linking to something else instead.
    await tester.tap(find.byTooltip('Questions'));
    await tester.pumpAndSettle();
    expect(find.text('↳ Parry rules'), findsOneWidget);
    await tester.tap(find.text('New question'));
    await tester.pumpAndSettle();
    await tester.tap(inDialog(find.text('Remove')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link to a document (optional)'));
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)).last, 'stamina');
    await tester.pumpAndSettle();
    await tester.tap(inDialog(find.text('Stamina')).last);
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)).first, 'Does stamina regenerate?');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    final q2 = project.artifacts.singleWhere((a) => a.title == 'Does stamina regenerate?');
    expect(project.relationsOf(q2.id).single.to.artifact, other.id);
    expect(find.text('↳ Stamina'), findsOneWidget);
    await drain(tester);
    expect(errors, isEmpty);
  });

  testWidgets('marking a question answered, linking what it shaped, and reopening it', variant: _linux, (tester) async {
    final doc = project.createArtifact(title: 'Parry rules');
    final other = project.createArtifact(title: 'Ranged defence');
    final q = project.ask('Can you parry arrows?', about: Endpoint(doc.id));
    project.updateArtifact(q.id, body: 'Context.\n');
    await pumpApp(tester);
    ws.open(q.id);
    await tester.pumpAndSettle();
    expect(find.text('Open question'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Parry rules'), findsOneWidget, reason: 'what it is about');
    expect(find.text('Write the answer under an "## Answer" heading, or mark it answered and type it.'), findsOneWidget);

    // With no answer written yet, it asks for one.
    await tester.tap(find.text('Mark answered'));
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)), 'Only with a shield.');
    await tester.tap(inDialog(find.text('Mark answered')));
    await tester.pumpAndSettle();
    expect(project.require(q.id).status, ProjectSchema.answered);
    expect(project.require(q.id).body, 'Context.\n\n## Answer\n\nOnly with a shield.\n');
    expect(find.text('Answered'), findsOneWidget);
    expect(find.text('Mark answered'), findsNothing);
    expect(ws.undoLabel, 'Mark answered');

    await tester.tap(find.text('Link what it shaped…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)), 'ranged');
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('Ranged defence')));
    await tester.pumpAndSettle();
    expect(project.shapedBy(q.id).map((a) => a.id), [other.id]);
    expect(find.text('Shaped'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Ranged defence'), findsOneWidget, reason: 'what it shaped');

    // The document it is about lists it.
    ws.open(doc.id);
    await tester.pumpAndSettle();
    expect(find.text('QUESTIONS · all answered'), findsOneWidget);
    await tester.tap(find.text('Can you parry arrows?').last);
    await tester.pumpAndSettle();
    expect(ws.current?.id, q.id);

    await tester.tap(find.text('Reopen'));
    await tester.pumpAndSettle();
    expect(project.require(q.id).status, ProjectSchema.open);
    expect(find.text('Open question'), findsOneWidget);

    // An answer already written: marking needs nothing more.
    await tester.tap(find.text('Mark answered'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(project.require(q.id).status, ProjectSchema.answered);
    expect(errors, isEmpty);
  });

  testWidgets('asking about a block links the question to that block', variant: _linux, (tester) async {
    final doc = project.createArtifact(title: 'Doc', body: 'First paragraph\n\nSecond paragraph\n');
    await pumpApp(tester);
    ws.open(doc.id);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.drag_indicator_rounded).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask a question about this block'));
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)).first, 'Why second?');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    final q = project.artifacts.singleWhere((a) => a.title == 'Why second?');
    final about = project.aboutOf(q.id).single;
    expect(about.artifact, doc.id);
    expect(project.require(doc.id).body, contains('Second paragraph ^${about.anchor}'));
    expect(find.text('QUESTIONS · 1 open'), findsOneWidget);
    await drain(tester);
    expect(errors, isEmpty);
  });

  testWidgets('tags are coloured, listed, and searchable', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Sword', tags: ['combat', 'items']);
    project.createArtifact(title: 'Shield wall', tags: ['combat']);
    project.createArtifact(title: 'Swordsmith');
    project.setTagColor('combat', '#3f6fd8');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    final chip = tester.widget<TagChip>(find.widgetWithText(TagChip, 'combat'));
    expect(chip.color, const Color(0xFF3F6FD8));

    // Adding a tag offers existing ones and normalises new ones.
    await tester.tap(find.widgetWithText(TextButton, 'Tag'));
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)), '#Old lore');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(project.require(a.id).tags, ['combat', 'items', 'Old-lore']);

    // Clicking a tag lists everything carrying it.
    await tester.tap(find.widgetWithText(TagChip, 'combat'));
    await tester.pumpAndSettle();
    expect(ws.tab, SidebarTab.tags);
    expect(find.text('Shield wall'), findsOneWidget);

    // #tag in search filters, other words still search.
    showSearchPalette(tester.element(find.byType(WorkspaceScreen)), query: '#combat');
    await tester.pumpAndSettle();
    final palette = find.byType(Dialog);
    expect(find.descendant(of: palette, matching: find.text('Swordsmith')), findsNothing);
    expect(find.descendant(of: palette, matching: find.text('Shield wall')), findsOneWidget);
    await tester.enterText(find.descendant(of: palette, matching: find.byType(TextField)), '#combat sword');
    await tester.pumpAndSettle();
    expect(find.descendant(of: palette, matching: find.text('Shield wall')), findsNothing);
    expect(find.descendant(of: palette, matching: find.text('Sword')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await drain(tester);
    expect(errors, isEmpty);
  });

  testWidgets('tags are listed under groups; a tag dragged onto one moves there', variant: _linux, (tester) async {
    project.createArtifact(title: 'Parry', tags: ['combat', 'stamina']);
    project.createArtifact(title: 'Forest', tags: ['forest']);
    project.groupTags('Play', ['combat']);
    project.groupTags('World', const []);
    await pumpApp(tester);
    ws.tab = SidebarTab.tags;
    await tester.pumpAndSettle();
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('Drag tags here.'), findsOneWidget, reason: 'World is empty');
    expect(find.text('Other tags'), findsOneWidget);

    // Dragged onto World, #forest moves there.
    final drag = await tester.startGesture(tester.getCenter(find.byWidgetPredicate((w) => w is TagChip && w.tag == 'forest')));
    await tester.pump();
    await drag.moveBy(const Offset(0, -8));
    await tester.pump();
    await drag.moveTo(tester.getCenter(find.text('World')));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(project.tagGroupOf('forest')?.name, 'World');
    expect(find.text('Drag tags here.'), findsNothing);

    // Folding a group hides its tags; undo takes #forest back out.
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is TagChip && w.tag == 'combat'), findsNothing);
    expect(errors, isEmpty);
    ws.undo();
    await tester.pumpAndSettle();
    expect(project.tagGroupOf('forest'), isNull);
    await drain(tester);
  });

  testWidgets("the Tag picker heads tags by group; a group's colour goes to its tags", variant: _linux, (tester) async {
    project.createArtifact(title: 'Parry', tags: ['combat', 'stamina']);
    final a = project.createArtifact(title: 'Forest', tags: ['forest']);
    project.groupTags('Play', ['combat', 'stamina']);
    project.updateTagGroup('Play', color: '#3f6fd8');
    project.setTagColor('stamina', '#d9534f');
    await pumpApp(tester);
    expect(tagColor(project, 'combat'), const Color(0xFF3F6FD8), reason: "the group's");
    expect(tagColor(project, 'stamina'), const Color(0xFFD9534F), reason: 'its own wins');

    ws.open(a.id);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Tag'));
    await tester.pumpAndSettle();
    final picker = find.byType(Dialog);
    expect(find.descendant(of: picker, matching: find.text('PLAY')), findsOneWidget);
    expect(find.descendant(of: picker, matching: find.text('OTHER TAGS')), findsNothing, reason: 'forest is on it already');
    expect(
      tester.getTopLeft(find.descendant(of: picker, matching: find.text('PLAY'))).dy,
      lessThan(tester.getTopLeft(find.descendant(of: picker, matching: find.byWidgetPredicate((w) => w is TagChip && w.tag == 'combat'))).dy),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(errors, isEmpty);
    await drain(tester);
  });

  testWidgets('questions with a leaning say so and come after those with no answer', variant: _linux, (tester) async {
    project.createArtifact(title: 'Leaning one?', type: ProjectSchema.question, status: ProjectSchema.leaning);
    project.createArtifact(title: 'Unanswered one?', type: ProjectSchema.question);
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Questions'));
    await tester.pumpAndSettle();
    expect(find.text('Leaning: has a tentative answer'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Unanswered one?')).dy,
      lessThan(tester.getTopLeft(find.text('Leaning one?')).dy),
    );
  });

  testWidgets('a tag shows its description on hover, and the tag menu edits it', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Sword', tags: ['combat'], type: ProjectSchema.idea, status: ProjectSchema.decided);
    project.setTagDescription('combat', 'Fights and weapons.');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();
    expect(find.byTooltip('combat: Fights and weapons.'), findsOneWidget);
    expect(
      find.byTooltip('Decided: ${ProjectSchema.builtInTypes[ProjectSchema.idea]!.status(ProjectSchema.decided)!.description}'),
      findsWidgets,
      reason: 'a status explains itself too',
    );

    ws.showTag('combat');
    await tester.pumpAndSettle();
    expect(find.text('Fights and weapons.'), findsOneWidget, reason: 'under the picked tag');
    await tester.tap(find.byTooltip('Colour, description, rename, group…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Description…'));
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)), 'Anything about fighting.');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(project.tagDescription('combat'), 'Anything about fighting.');
    await drain(tester);
    expect(errors, isEmpty);
  });

  testWidgets('tree drops move before, after and inside', variant: _linux, (tester) async {
    final x = project.createArtifact(title: 'X', kind: ArtifactKind.folder);
    final y = project.createArtifact(title: 'Y');
    final z = project.createArtifact(title: 'Z');
    await pumpApp(tester);

    ws.moveRelative(z.id, x.id, 'before');
    expect(project.children(null).map((a) => a.title), ['Z', 'X', 'Y']);
    ws.moveRelative(z.id, y.id, 'after');
    expect(project.children(null).map((a) => a.title), ['X', 'Y', 'Z']);
    ws.moveRelative(z.id, x.id, 'inside');
    expect(project.children(x.id).map((a) => a.title), ['Z']);
    ws.moveRelative(x.id, z.id, 'inside');
    expect(errors.single, contains('not a folder'), reason: 'documents hold nothing');

    await tester.pumpAndSettle();
    expect(find.text('Z'), findsOneWidget, reason: 'parent auto-expanded on drop');
  });

  testWidgets('dragging tree rows reorders and nests them', variant: _linux, (tester) async {
    project.createArtifact(title: 'Xray', kind: ArtifactKind.folder);
    project.createArtifact(title: 'Yankee');
    final z = project.createArtifact(title: 'Zulu');
    await pumpApp(tester);

    // Drags [title]'s row to a point inside [onto]'s row, [frac] of the way down.
    Future<void> drag(String title, String onto, double frac) async {
      final target = tester.getRect(find.text(onto).first);
      final gesture = await tester.startGesture(tester.getCenter(find.text(title).first));
      await tester.pump();
      final to = Offset(target.center.dx, target.top + (target.height + 12) * frac - 6);
      await gesture.moveTo(to - const Offset(0, 20));
      await tester.pump();
      await gesture.moveTo(to);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await drag('Zulu', 'Xray', 0.1);
    expect(project.children(null).map((a) => a.title), ['Zulu', 'Xray', 'Yankee']);
    await drag('Zulu', 'Yankee', 0.9);
    expect(project.children(null).map((a) => a.title), ['Xray', 'Yankee', 'Zulu']);
    // The middle of a document's row is not "inside": it lands below it.
    await drag('Zulu', 'Yankee', 0.6);
    expect(project.children(null).map((a) => a.title), ['Xray', 'Yankee', 'Zulu']);
    await drag('Zulu', 'Xray', 0.5);
    expect(project.artifact(z.id)!.parent, project.children(null).first.id);
    expect(errors, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('external changes on disk show up', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'Before\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    // Another process (an agent through MCP) edits the file.
    final before = ws.revision;
    await tester.runAsync(() async {
      Project.open(project.root).updateArtifact(a.id, body: 'After the agent\n');
      for (var i = 0; i < 40 && ws.revision == before; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    // The watcher's debounce timer may live in the test's fake time.
    for (var i = 0; i < 5 && ws.revision == before; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
    expect(find.text('After the agent', findRichText: true), findsOneWidget);
  });

  testWidgets('selecting text and commenting on just that text', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'Intro\n\nBeacon fires light up the hills\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Comment on the selected text (Ctrl+Alt+M)'), findsNothing);

    // Mouse-drag across part of the block selects it (it does not start an edit).
    final text = find.text('Beacon fires light up the hills', findRichText: true);
    final rect = tester.getRect(text);
    final gesture = await tester.startGesture(rect.centerLeft + const Offset(2, 0), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await gesture.moveTo(rect.center + const Offset(-40, 0));
    await tester.pump();
    await gesture.moveTo(rect.center);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(CodeEditor), findsNothing, reason: 'a drag selects instead of editing');

    final button = find.byTooltip('Comment on the selected text (Ctrl+Alt+M)');
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(ws.panelTab, PanelTab.comments);
    final quote = ws.commentQuote;
    expect(quote, isNotNull);
    expect('Beacon fires light up the hills', startsWith(quote!));
    expect(quote.length, greaterThan(3));

    final composer = find.byWidgetPredicate(
      (w) => w is TextField && (w.decoration?.hintText ?? '').startsWith('Comment on the selected text'),
    );
    await tester.enterText(composer, 'How far away?');
    await tester.tap(find.widgetWithText(FilledButton, 'Comment'));
    await tester.pumpAndSettle();

    final thread = project.threads.single;
    expect(thread.quote, quote);
    expect(MarkdownDoc(project.require(a.id).body).blockByAnchor(thread.anchor!)!.type, BlockType.paragraph);
    expect(find.text('“$quote”'), findsOneWidget, reason: 'the thread shows its quote');

    // The quoted words are highlighted in the document.
    final highlighted = tester.widgetList<RichText>(find.byType(RichText)).any((r) {
      var found = false;
      r.text.visitChildren((span) {
        if (span is TextSpan && span.text == quote && span.style?.backgroundColor != null) found = true;
        return !found;
      });
      return found;
    });
    expect(highlighted, isTrue);
    await drain(tester);
  });

  testWidgets('Ctrl+Alt+M comments on a selection across blocks, in the first', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'First block here\n\nSecond block there\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    final first = tester.getRect(find.text('First block here', findRichText: true));
    final second = tester.getRect(find.text('Second block there', findRichText: true));
    final gesture = await tester.startGesture(first.centerLeft + const Offset(2, 0), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await gesture.moveTo(first.center);
    await tester.pump();
    await gesture.moveTo(second.center);
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(ws.panelTab, PanelTab.comments);
    expect(ws.commentQuote, allOf(contains('First block here'), contains('Second')));
    final doc = MarkdownDoc(project.require(a.id).body);
    expect(doc.blockByAnchor(ws.commentAnchor!), same(doc.blocks.first));
    await drain(tester);
  });

  testWidgets('commenting on a block from its menu', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'Intro\n\nThe block to discuss\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.drag_indicator_rounded).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Comment on this block'));
    await tester.pumpAndSettle();
    expect(ws.panelTab, PanelTab.comments);

    final composer = find.byWidgetPredicate(
      (w) => w is TextField && (w.decoration?.hintText ?? '').startsWith('Comment on this block'),
    );
    await tester.enterText(composer, 'Is this still true?');
    await tester.tap(find.widgetWithText(FilledButton, 'Comment'));
    await tester.pumpAndSettle();

    final thread = project.threads.single;
    expect(thread.anchor, isNotNull);
    expect(MarkdownDoc(project.require(a.id).body).blockByAnchor(thread.anchor!), isNotNull);
    expect(find.text('Is this still true?', findRichText: true), findsOneWidget);

    await tester.tap(find.byTooltip('Resolve'));
    await tester.pumpAndSettle();
    expect(project.thread(thread.id)!.resolved, isTrue);
    expect(find.text('Show 1 resolved'), findsOneWidget);
    await drain(tester);
  });

  testWidgets('Ctrl+Z undoes a promotion and Ctrl+Shift+Z redoes it', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Doc', body: 'Intro\n\n## Part\nDetails\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.drag_indicator_rounded).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Promote section to document'));
    await tester.pumpAndSettle();
    expect(project.artifacts, hasLength(2));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(project.artifacts, hasLength(1));
    expect(project.require(a.id).body, 'Intro\n\n## Part\nDetails\n');
    expect(errors.last, 'Undid: Promote');

    await tester.tap(find.byTooltip('Redo Promote (Ctrl+Shift+Z)'));
    await tester.pumpAndSettle();
    expect(project.artifacts, hasLength(2));
    await drain(tester);
  });

  testWidgets('a document\'s type, status and fields edit in place', variant: _linux, (tester) async {
    project.defineField(
      const FieldDef(
        key: 'priority',
        kind: FieldKind.choice,
        options: [FieldOption('P1', description: 'This milestone'), FieldOption('P2')],
        onCards: true,
      ),
    );
    project.defineField(const FieldDef(key: 'areas', kind: FieldKind.choices, options: [FieldOption('combat'), FieldOption('ui')], types: ['idea']));
    project.defineField(const FieldDef(key: 'cost', kind: FieldKind.number));
    project.defineField(const FieldDef(key: 'boss', kind: FieldKind.checkbox, types: ['idea']));
    final a = project.createArtifact(title: 'Parry');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();

    // A plain document has no fields but its own: its template gives them.
    expect(find.text('Priority'), findsNothing);
    await tester.tap(find.text('Plain document'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Idea').last);
    await tester.pumpAndSettle();
    expect((project.require(a.id).type, project.require(a.id).status), ('idea', 'proposal'));
    expect(find.text('Areas'), findsOneWidget);
    expect(find.text('Priority'), findsOneWidget);
    expect(ws.undoLabel, 'Set type');

    // The status moves its type allows.
    await tester.tap(find.text('Proposal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as decided'));
    await tester.pumpAndSettle();
    expect(project.require(a.id).status, 'decided');

    // A choice: its options, with what they mean.
    final priorityRow = find.ancestor(of: find.text('Priority'), matching: find.byType(Row)).first;
    await tester.tap(find.descendant(of: priorityRow, matching: find.text('Empty')));
    await tester.pumpAndSettle();
    expect(find.text('This milestone'), findsOneWidget);
    await tester.tap(find.text('P1').last);
    await tester.pumpAndSettle();
    expect(project.require(a.id).fields['priority'], 'P1');
    expect(ws.undoLabel, 'Set Priority');

    // Several choices toggle one at a time.
    final areasRow = find.ancestor(of: find.text('Areas'), matching: find.byType(Row)).first;
    await tester.tap(find.descendant(of: areasRow, matching: find.text('Empty')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ui').last);
    await tester.pumpAndSettle();
    expect(project.require(a.id).fields['areas'], ['ui']);

    // A number, through a prompt; a checkbox, directly.
    final costRow = find.ancestor(of: find.text('Cost'), matching: find.byType(Row)).first;
    await tester.tap(find.descendant(of: costRow, matching: find.text('Empty')));
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)), '12');
    await tester.tap(inDialog(find.text('Set')));
    await tester.pumpAndSettle();
    expect(project.require(a.id).fields['cost'], 12);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(project.require(a.id).fields['boss'], isTrue);

    // Clearing a value removes it.
    await tester.tap(find.descendant(of: priorityRow, matching: find.byTooltip('Clear')));
    await tester.pumpAndSettle();
    expect(project.require(a.id).fields.containsKey('priority'), isFalse);
    await drain(tester);
    expect(errors, isEmpty);
  });

  testWidgets('the web page dialogs close cleanly, the page made or not', variant: _linux, (tester) async {
    await pumpApp(tester);
    final context = tester.element(find.byType(WorkspaceScreen));
    final made = newWebPageFlow(context, topLevel: true, open: false);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Address'), 'example.com');
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Example');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    // Through the dialog's exit animation, which still builds its fields.
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final page = await made;
    expect((page?.title, page?.url), ('Example', 'https://example.com'));

    final asked = askWebAddress(context);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Address'), 'example.org');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(await asked, isNull);
    expect(errors, isEmpty);
    await drain(tester);
  });

  testWidgets('a value left from another template shows as left over, and can be removed', variant: _linux, (tester) async {
    project.defineField(const FieldDef(key: 'build', kind: FieldKind.choice, types: ['idea'], options: [FieldOption('built')]));
    final a = project.createArtifact(title: 'Rules act', type: 'idea', fields: {'build': 'built'});
    project.setFields(a.id, type: 'question', status: 'open');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();
    expect(find.text('left over'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove this old value'));
    await tester.pumpAndSettle();
    expect(project.require(a.id).fields.containsKey('build'), isFalse);
    expect(find.text('left over'), findsNothing);
    expect(errors, isEmpty);
    await drain(tester);
  });

  testWidgets('a plain document picks its template, and has fields of its own', variant: _linux, (tester) async {
    final a = project.createArtifact(title: 'Loose note');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();
    expect(find.text('Status'), findsNothing);

    // A field of its own, set up in one form, its value too.
    await tester.tap(find.text('Add a field'));
    await tester.pumpAndSettle();
    final fields = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField));
    await tester.enterText(fields.first, 'Mood');
    await tester.enterText(fields.at(2), 'Calm');
    await tester.enterText(fields.at(4), 'Tense');
    await tester.enterText(fields.at(5), 'Before a fight');
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.text('Empty')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tense').last);
    await tester.pumpAndSettle();
    expect(find.text('Required: never empty. Documents start with the value above and can\'t clear it, so a value with moves changes only by them.'), findsNothing, reason: 'a template\'s');
    await tester.tap(inDialog(find.text('Add')));
    await tester.pumpAndSettle();
    final own = project.require(a.id).ownFields.single;
    expect((own.key, own.options.map((o) => o.value).join(','), own.options.last.description), ('mood', 'calm,tense', 'Before a fight'));
    expect(project.require(a.id).fields['mood'], 'tense');
    expect(ws.undoLabel, 'Add field');

    // Edited from its name: the same form.
    await tester.tap(find.text('Mood'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit field…'));
    await tester.pumpAndSettle();
    await tester.enterText(fields.at(1), 'How the session felt');
    await tester.tap(inDialog(find.text('Save')));
    await tester.pumpAndSettle();
    expect(project.require(a.id).ownFields.single.description, 'How the session felt');
    expect(project.require(a.id).fields['mood'], 'tense', reason: 'its value kept');

    // A template too: the field stays its own.
    await tester.tap(find.text('Plain document'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Idea').last);
    await tester.pumpAndSettle();
    expect(project.require(a.id).type, 'idea');
    expect(find.text('Status'), findsOneWidget);
    expect(find.text('Mood'), findsOneWidget);

    await tester.tap(find.text('Mood'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from this document'));
    await tester.pumpAndSettle();
    expect((project.require(a.id).ownFields.length, project.require(a.id).fields.containsKey('mood')), (0, false));
    expect(errors, isEmpty);
    await drain(tester);
  });

  testWidgets('search filters by status and field', variant: _linux, (tester) async {
    project.defineField(const FieldDef(key: 'priority', kind: FieldKind.choice, options: [FieldOption('P1'), FieldOption('P2')]));
    project.createArtifact(title: 'Parry', type: 'idea', fields: {'priority': 'P1'});
    project.createArtifact(title: 'Dodge', type: 'idea', status: 'dropped', fields: {'priority': 'P2'});
    await pumpApp(tester);
    showSearchPalette(tester.element(find.byType(WorkspaceScreen)), query: 'priority:p1');
    await tester.pumpAndSettle();
    final palette = find.byType(Dialog);
    expect(find.descendant(of: palette, matching: find.text('Parry')), findsOneWidget);
    expect(find.descendant(of: palette, matching: find.text('Dodge')), findsNothing);
    await tester.enterText(find.descendant(of: palette, matching: find.byType(TextField)), 'status:dropped');
    await tester.pumpAndSettle();
    expect(find.descendant(of: palette, matching: find.text('Dodge')), findsOneWidget);
    expect(find.descendant(of: palette, matching: find.text('Parry')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await drain(tester);
    expect(errors, isEmpty);
  });

  testWidgets('a template is made and edited as a page, and new documents start from it', variant: _linux, (tester) async {
    await pumpApp(tester);
    ws.tab = SidebarTab.templates;
    await tester.pumpAndSettle();
    await tester.tap(find.text('New template'));
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)), 'Mechanic');
    await tester.tap(inDialog(find.text('Add')));
    await tester.pumpAndSettle();
    expect(find.byType(TemplatePage), findsOneWidget);
    expect(ws.openedTemplate, 'mechanic');
    expect(project.template('mechanic')!.statusField!.options.map((o) => o.value), ['draft', 'done'], reason: 'a status to start with');

    // What new documents start with: tags, each field's value.
    for (final tag in ['mechanic', '#core']) {
      await tester.tap(find.byTooltip('Add a tag'));
      await tester.pumpAndSettle();
      await tester.enterText(inDialog(find.byType(TextField)), tag);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    // Its text, clicked to write.
    await tester.tap(find.textContaining('Empty. Click to write it'));
    await tester.pumpAndSettle();
    tester.widget<CodeEditor>(find.byType(CodeEditor)).controller!.text = '## What the player does\n\n## Why it is fun';
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    final t = project.template('mechanic')!;
    expect(t.tags, ['mechanic', 'core']);
    expect(t.sections, ['What the player does', 'Why it is fun']);
    expect(find.text('What the player does'), findsOneWidget, reason: 'the text shows its sections');

    // New mechanic, from its page.
    await tester.tap(find.text('New mechanic'));
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)).first, 'Parry');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    final a = project.artifacts.singleWhere((x) => x.title == 'Parry');
    expect((a.type, a.status, a.body), ('mechanic', 'draft', '## What the player does\n\n## Why it is fun\n'));
    expect(a.tags, ['mechanic', 'core']);
    expect(errors, isEmpty);
  });

  testWidgets('New offers every template, or a plain document', variant: _linux, (tester) async {
    project.defineTemplate(project.template('idea')!.copyWith(body: '## Why\n'));
    await pumpApp(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'New'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Document').last);
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)).first, 'Swim');
    await tester.tap(find.textContaining('Plain document'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Idea').last, warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    final a = project.artifacts.singleWhere((x) => x.title == 'Swim');
    expect((a.type, a.status, a.body), ('idea', 'proposal', '## Why\n'));

    await tester.tap(find.widgetWithText(FilledButton, 'New'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Document').last);
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)).first, 'Loose');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    expect(project.artifacts.singleWhere((x) => x.title == 'Loose').type, isNull);
    expect(errors, isEmpty);
    await drain(tester);
  });

  testWidgets('a template is duplicated and removed from its menu in the tree', variant: _linux, (tester) async {
    await pumpApp(tester);
    ws.tab = SidebarTab.templates;
    await tester.pumpAndSettle();
    Finder inTree(Finder f) => find.descendant(of: find.byType(TemplateTree), matching: f);
    final idea = find.ancestor(of: inTree(find.text('Idea')), matching: find.byType(SchemaRow));
    await tester.tap(find.descendant(of: idea, matching: find.byIcon(Icons.more_horiz_rounded)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate'));
    await tester.pumpAndSettle();
    final copy = project.templates.singleWhere((t) => t.title == 'Idea (copy)');
    expect(copy.fields.map((f) => f.key), project.template('idea')!.fields.map((f) => f.key));
    expect(ws.openedTemplate, copy.key);

    await tester.tap(find.widgetWithText(TextButton, 'Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(project.template(copy.key), isNull);
    expect(errors, isEmpty);
    await drain(tester);
  });

  testWidgets('a document is brought in line with its template, or saved as one', variant: _linux, (tester) async {
    project.defineTemplate(project.template('idea')!.copyWith(tags: ['mechanic'], body: '## What the player does\n\n## Why it is fun\n'));
    final a = project.createArtifact(title: 'Parry', type: 'idea', blank: true, body: 'Block in time.\n\n## Why it is fun\n\nTension.\n');
    await pumpApp(tester);
    ws.open(a.id);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bring in line with its template'));
    await tester.pumpAndSettle();
    final now = project.require(a.id);
    expect(now.body, 'Block in time.\n\n## Why it is fun\n\nTension.\n\n## What the player does\n');
    expect(now.tags, ['mechanic']);
    expect(find.text('Added tag mechanic, section "What the player does".'), findsOneWidget);
    await drain(tester);

    await tester.tap(find.text('Save as template…'));
    await tester.pumpAndSettle();
    await tester.enterText(inDialog(find.byType(TextField)), 'Combat move');
    await tester.tap(inDialog(find.text('Add')));
    await tester.pumpAndSettle();
    expect(find.byType(TemplatePage), findsOneWidget);
    final t = project.template('combat-move')!;
    expect(t.body, '## Why it is fun\n\n## What the player does\n', reason: 'its sections, emptied');
    expect(t.fields.map((f) => f.key), ['status'], reason: "its template's fields");
    expect(t.tags, ['mechanic']);
    expect(errors, isEmpty);
  });
}

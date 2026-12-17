import 'dart:io';

import 'package:stormcenter/app/app_state.dart';
import 'package:stormcenter/app/settings.dart';
import 'package:stormcenter/app/theme.dart';
import 'package:stormcenter/state/workspace.dart';
import 'package:stormcenter/ui/document/document_view.dart';
import 'package:stormcenter/ui/kanban/kanban_screen.dart';
import 'package:stormcenter/ui/side_panel.dart';
import 'package:stormcenter/ui/workspace_screen.dart';
import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late Project project;
  late Workspace ws;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_kanban');
    project = Project.create(p.join(dir.path, 'proj'), name: 'Kanban test');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pumpApp(WidgetTester tester, String open) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ws = Workspace(project, onError: (m) => fail(m));
    addTearDown(ws.dispose);
    ws.open(open);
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

  testWidgets('dragging a card to another column moves it there', (tester) async {
    final k = project.createArtifact(title: 'Priorities', kind: ArtifactKind.kanban);
    final a = project.createArtifact(title: 'Alpha idea');
    final b = project.createArtifact(title: 'Beta idea');
    project.placeOnKanban(k.id, a.id);
    project.placeOnKanban(k.id, b.id, column: 'Next');
    await pumpApp(tester, k.id);

    final from = tester.getCenter(find.text('Alpha idea').last);
    final to = tester.getCenter(find.text('Beta idea').last);
    final gesture = await tester.startGesture(from);
    await gesture.moveBy(const Offset(10, 0));
    await tester.pump();
    await gesture.moveTo(to - const Offset(0, 12));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final kanban = project.readKanban(k.id);
    expect(kanban.column('Now')!.cards, isEmpty);
    expect(kanban.column('Next')!.cards, [a.id, b.id], reason: 'dropped above Beta');
    expect(ws.undoLabel, 'Move card');
  });

  testWidgets('cards show their status and open in a window on tap', variant: TargetPlatformVariant.only(TargetPlatform.linux), (
    tester,
  ) async {
    final k = project.createArtifact(title: 'Priorities', kind: ArtifactKind.kanban);
    final rules = project.createArtifact(title: 'Parry rules');
    final riposte = project.createArtifact(title: 'Riposte');
    final q = project.createArtifact(
      title: 'Open question',
      type: ProjectSchema.question,
      body: 'Why though? See [[${rules.id}]] and [[${riposte.id}|the riposte]].\n',
    );
    project.placeOnKanban(k.id, q.id);
    await pumpApp(tester, k.id);

    expect(find.text('Why though? See Parry rules and the riposte.'), findsOneWidget, reason: 'links read as label or title');
    expect(find.byIcon(Icons.help_outline_rounded), findsWidgets);
    await tester.tap(find.text('Open question').last);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget, reason: 'a window over the Kanban, as on a whiteboard');
    expect(find.descendant(of: find.byType(Dialog), matching: find.byType(DocumentView)), findsOneWidget);
    expect(ws.selected, k.id, reason: 'the Kanban stays the page');

    await tester.tap(find.byTooltip('Open as the page'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(ws.selected, q.id);
  });

  testWidgets('hovering the scrollbar of the columns does not throw', variant: TargetPlatformVariant.only(TargetPlatform.linux), (
    tester,
  ) async {
    final k = project.createArtifact(title: 'Priorities', kind: ArtifactKind.kanban);
    await pumpApp(tester, k.id);
    // The sideways list's own controller drives its scrollbar.
    final list = find.descendant(of: find.byType(KanbanScreen), matching: find.byType(ListView)).first;
    final bottom = tester.getBottomLeft(list) + const Offset(200, -4);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: bottom - const Offset(0, 200));
    await mouse.moveTo(bottom);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('dragging into a status column moves the status', (tester) async {
    final k = project.createArtifact(
      title: 'Questions',
      kind: ArtifactKind.kanban,
      kanbanTemplate: KanbanTemplate.questions,
    );
    final q = project.ask('Parry arrows?', details: '## Answer\n\nOnly with a shield.');
    final other = project.ask('Two-handed parry?');
    project.answer(other.id, text: 'No.');
    await pumpApp(tester, k.id);
    // A Kanban opens with its view settings in the side panel.
    expect(find.byType(KanbanViewPanel), findsOneWidget);

    final from = tester.getCenter(find.text('Parry arrows?').last);
    final to = tester.getCenter(find.text('Two-handed parry?').last);
    final gesture = await tester.startGesture(from);
    await gesture.moveBy(const Offset(10, 0));
    await tester.pump();
    await gesture.moveTo(to - const Offset(0, 12));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(project.require(q.id).status, ProjectSchema.answered);
    expect(project.readKanban(k.id).column('Answered')!.cards, [q.id, other.id]);
    expect(project.readKanban(k.id).column('Open')!.cards, isEmpty);

    // Tie a new column from its menu.
    await tester.tap(find.byTooltip('Column').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Untie from Open'));
    await tester.pumpAndSettle();
    expect(project.readKanban(k.id).column('Open')!.isTied, isFalse);
    expect(project.readKanban(k.id).column('Leaning')!.tie, 'status:leaning', reason: 'the other ties stay');
  });

  testWidgets('a new Kanban can start from the questions template', (tester) async {
    final folder = project.createArtifact(title: 'Combat', kind: ArtifactKind.folder);
    await pumpApp(tester, folder.id);
    await tester.tap(find.text('New'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kanban').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)).first, 'Combat questions');
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Questions')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    final k = project.artifacts.singleWhere((a) => a.title == 'Combat questions');
    final kb = project.readKanban(k.id);
    expect(kb.scope.folder, folder.id);
    expect([for (final c in kb.columns) c.tie], ['status:open', 'status:leaning', 'status:answered']);
    expect(find.descendant(of: find.byType(KanbanViewPanel), matching: find.text('Combat')), findsOneWidget);
  });

  testWidgets('a Kanban preview shows only the cards that fit', (tester) async {
    final k = project.createArtifact(title: 'Questions', kind: ArtifactKind.kanban, kanbanTemplate: KanbanTemplate.questions);
    for (var i = 0; i < 9; i++) {
      project.ask('Question number $i?');
    }
    ws = Workspace(project, onError: (m) => fail(m));
    addTearDown(ws.dispose);
    Future<void> pumpPreview(double height) => tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: WorkspaceScope(
          workspace: ws,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 260, height: height, child: KanbanPreview(kanbanId: k.id)),
          ),
        ),
      ),
    );

    RenderFitColumn open() => tester.renderObject<RenderFitColumn>(find.byType(FitColumn).first);

    // As small as a card inside a board inside a board (the columns scale
    // down with the width, to about a fifth here).
    await pumpPreview(60);
    expect(tester.takeException(), isNull, reason: 'no overflow');
    expect(open().shown, inInclusiveRange(1, 8));
    expect(open().moreLabel, '+${9 - open().shown} more');

    // Given room, the column shows what fits, whatever maxCards says.
    await pumpPreview(2000);
    expect(tester.takeException(), isNull);
    expect((open().shown, open().moreLabel), (9, null));

    // Without a height (in a document), at most maxCards.
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: WorkspaceScope(
          workspace: ws,
          child: SingleChildScrollView(child: SizedBox(width: 900, child: KanbanPreview(kanbanId: k.id))),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(open().shown, 5);
    expect(open().moreLabel, '+4 more');
  });

  testWidgets('columns come from a field, cards show its badges, and dragging sets it', (tester) async {
    project.defineField(
      const FieldDef(key: 'priority', kind: FieldKind.choice, options: [FieldOption('P1'), FieldOption('P2')], onCards: true),
    );
    project.defineField(const FieldDef(key: 'size', kind: FieldKind.choice, options: [FieldOption('S'), FieldOption('L')], onCards: true));
    final k = project.createArtifact(title: 'Plan', kind: ArtifactKind.kanban);
    final a = project.createArtifact(title: 'Parry', type: 'idea', fields: {'priority': 'P1', 'size': 'L'});
    final b = project.createArtifact(title: 'Dodge', type: 'idea', fields: {'priority': 'P2'});
    project.placeOnKanban(k.id, a.id);
    await pumpApp(tester, k.id);

    await tester.tap(find.text('Columns from…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Priority').last);
    await tester.pumpAndSettle();
    final kb = project.readKanban(k.id);
    expect([for (final c in kb.columns) (c.title, c.tie)], [
      ('P1', 'priority:P1'),
      ('P2', 'priority:P2'),
      ('Now', null),
      ('Next', null),
      ('Later', null),
    ]);
    expect(kb.column('Now')!.cards, [a.id], reason: 'placed by hand, it stays');
    expect(kb.column('P2')!.cards, [b.id]);
    expect(ws.undoLabel, 'Columns from Priority');

    // A card shows its other fields; its column says the priority.
    expect(find.text('L'), findsOneWidget);
    expect(find.text('P2'), findsOneWidget, reason: 'the column header only, not repeated on Dodge');

    // Dragging Dodge into P1 sets its priority.
    final from = tester.getCenter(find.text('Dodge').last);
    final to = tester.getCenter(find.text('P1').first) + const Offset(0, 60);
    final gesture = await tester.startGesture(from);
    await gesture.moveBy(const Offset(10, 0));
    await tester.pump();
    await gesture.moveTo(to);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(project.require(b.id).fields['priority'], 'P1');
  });

  testWidgets('a column ties to a status, a field or a tag from its menu', (tester) async {
    project.defineField(const FieldDef(key: 'priority', kind: FieldKind.choice, options: [FieldOption('P1')]));
    final k = project.createArtifact(title: 'Plan', kind: ArtifactKind.kanban, kanbanTemplate: KanbanTemplate.empty);
    final q = project.ask('Why parry?');
    await pumpApp(tester, k.id);
    await tester.tap(find.byTooltip('Column').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tie to…'));
    await tester.pumpAndSettle();
    expect(find.text('QUESTION STATUS'), findsOneWidget);
    expect(find.text('PRIORITY'), findsOneWidget);
    await tester.tap(find.text('Not answered yet.'));
    await tester.pumpAndSettle();
    final kb = project.readKanban(k.id);
    expect(kb.columns.first.tie, 'status:open');
    expect(kb.columns.first.cards, [q.id]);
    expect(find.text('Open'), findsWidgets, reason: 'the header shows the status');
  });

  testWidgets('the view settings group a view and pick a folder', variant: TargetPlatformVariant.only(TargetPlatform.linux), (
    tester,
  ) async {
    final folder = project.createArtifact(title: 'Combat', kind: ArtifactKind.folder);
    final k = project.createArtifact(title: 'Questions', kind: ArtifactKind.kanban, kanbanTemplate: KanbanTemplate.questions);
    await pumpApp(tester, k.id);
    final panel = find.byType(KanbanViewPanel);

    await tester.tap(find.descendant(of: panel, matching: find.text('Group by')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: panel, matching: find.text('Status')).first);
    await tester.pumpAndSettle();
    expect(project.readKanban(k.id).views.single.group, 'status');
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(of: panel, matching: find.text('Folder')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: panel, matching: find.text('Combat')));
    await tester.pumpAndSettle();
    expect(project.readKanban(k.id).scope.folder, folder.id);

    // The links stay one tab away, and Kanbans then open on them.
    await tester.tap(find.descendant(of: find.byType(SidePanel), matching: find.text('Links')));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the view settings follow the view tab picked', variant: TargetPlatformVariant.only(TargetPlatform.linux), (
    tester,
  ) async {
    final k = project.createArtifact(title: 'Questions', kind: ArtifactKind.kanban, kanbanTemplate: KanbanTemplate.questions);
    project.saveKanbanView(k.id, KanbanView(id: 'va', name: 'Plain'), keepColumns: false);
    project.saveKanbanView(k.id, KanbanView(id: 'vb', name: 'By type')..group = 'type', keepColumns: false);
    await pumpApp(tester, k.id);
    final panel = find.byType(KanbanViewPanel);
    expect(find.descendant(of: panel, matching: find.text('Kanban columns')), findsOneWidget);
    await tester.tap(find.text('By type'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: panel, matching: find.text('Kanban columns')), findsNothing);
    expect(find.descendant(of: panel, matching: find.text('Type')), findsWidgets);
  });

  testWidgets('swimlanes are header bars, folded until opened', variant: TargetPlatformVariant.only(TargetPlatform.linux), (
    tester,
  ) async {
    final k = project.createArtifact(title: 'Plan', kind: ArtifactKind.kanban);
    final a = project.createArtifact(title: 'Parry', tags: ['combat']);
    final b = project.createArtifact(title: 'Map screen', tags: ['ui']);
    project.placeOnKanban(k.id, a.id);
    project.placeOnKanban(k.id, b.id);
    project.saveKanbanView(k.id, KanbanView(id: 'va', name: 'Lanes')..subgroup = 'tags', keepColumns: false);
    await pumpApp(tester, k.id);
    Finder onBoard(String text) => find.descendant(of: find.byType(KanbanScreen), matching: find.text(text));

    expect(onBoard('combat'), findsOneWidget);
    expect(onBoard('Parry'), findsNothing, reason: 'a lane starts folded');
    await tester.tap(onBoard('combat'));
    await tester.pumpAndSettle();
    expect(onBoard('Parry'), findsOneWidget);
    expect(onBoard('Map screen'), findsNothing, reason: 'the other lane stays folded');
    await tester.tap(onBoard('combat'));
    await tester.pumpAndSettle();
    expect(onBoard('Parry'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

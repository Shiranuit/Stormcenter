import 'dart:async';
import 'dart:io';

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late Project project;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_watch');
    project = Project.create(p.join(dir.path, 'proj'), name: 'Watch test');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  // A burst of writes can overflow the OS watcher (on Windows the stream then
  // errors with "Directory watcher closed unexpectedly"). watch() must not
  // surface that error, and it must keep reporting changes afterwards.
  test('watch survives a burst of changes and keeps reporting', () async {
    final errors = <Object>[];
    var events = 0;
    final sub = project
        .watch(debounce: const Duration(milliseconds: 50))
        .listen((_) => events++, onError: errors.add);
    addTearDown(sub.cancel);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    final items = Directory(p.join(project.root, 'items'));
    for (var round = 0; round < 3; round++) {
      for (var i = 0; i < 3000; i++) {
        File(p.join(items.path, 'burst-$round-$i--x.md')).writeAsStringSync('x' * 200);
      }
      for (var i = 0; i < 3000; i++) {
        File(p.join(items.path, 'burst-$round-$i--x.md')).deleteSync();
      }
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(errors, isEmpty);
    expect(events, greaterThan(0));

    events = 0;
    File(p.join(items.path, 'after--y.md')).writeAsStringSync('after');
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(events, greaterThan(0), reason: 'still watching after the burst');
  });

  test('watch reports tag colour changes but not other root files', () async {
    var events = 0;
    final sub = project
        .watch(debounce: const Duration(milliseconds: 50))
        .listen((_) => events++);
    addTearDown(sub.cancel);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    File(p.join(project.root, 'notes.txt')).writeAsStringSync('unrelated');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(events, 0);

    // Another process (the MCP server) sets a colour.
    Project.open(project.root).setTagColor('lore', '#123456');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(events, greaterThan(0));
    expect(project.refresh().tags, isTrue);
    expect(project.tagColors, {'lore': '#123456'});
  });
}

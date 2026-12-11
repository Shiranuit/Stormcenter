import 'dart:io';

import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late Project project;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stormcenter_web');
    project = Project.create(p.join(dir.path, 'proj'), name: 'Test');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a web page keeps its address, titled by its site unless named', () {
    final a = project.createArtifact(title: '', kind: ArtifactKind.web, url: 'example.com/rules');
    expect((a.title, a.url), ('example.com', 'https://example.com/rules'));
    expect(File(project.pathOf(a.id)!).readAsStringSync(), contains('url: "https://example.com/rules"'));
    project.updateArtifact(a.id, url: 'http://wiki.local:8080/x');
    final again = Project.open(project.root).require(a.id);
    expect((again.kind, again.url), (ArtifactKind.web, 'http://wiki.local:8080/x'));
    expect(() => project.createArtifact(title: 'x', kind: ArtifactKind.web), throwsA(isA<ProjectException>()));
    expect(() => project.updateArtifact(a.id, url: 'ftp://nope'), throwsA(isA<ProjectException>()));
    final doc = project.createArtifact(title: 'doc');
    expect(() => project.updateArtifact(doc.id, url: 'https://x.org'), throwsA(isA<ProjectException>()));
  });

  test('web addresses', () {
    expect(webAddress(' https://a.org/b?c=d '), 'https://a.org/b?c=d');
    expect(webAddress('a.org'), 'https://a.org');
    expect(webAddress('localhost'), isNull);
    expect(webAddress('not a url'), isNull);
    expect(webAddress('mailto:x@y.z'), isNull);
  });
}

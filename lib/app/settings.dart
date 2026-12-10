import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// App preferences in `$XDG_CONFIG_HOME/stormcenter/settings.json`.
class Settings {
  Settings._(this._file, this.recentProjects);

  final File _file;
  final List<String> recentProjects;

  static Settings load() {
    final env = Platform.environment;
    final base = env['XDG_CONFIG_HOME'] ??
        p.join(env['HOME'] ?? Directory.systemTemp.path, '.config');
    final file = File(p.join(base, 'stormcenter', 'settings.json'));
    // Settings saved before the rename (Brainstorm → Stormcenter) carry over.
    final legacy = File(p.join(base, 'brainstorm', 'settings.json'));
    final source = !file.existsSync() && legacy.existsSync() ? legacy : file;
    var recent = <String>[];
    try {
      final json = jsonDecode(source.readAsStringSync()) as Map;
      recent = [for (final r in json['recentProjects'] as List? ?? []) '$r'];
    } catch (_) {
      // Missing or unreadable settings: start fresh.
    }
    return Settings._(file, recent);
  }

  void addRecent(String path) {
    recentProjects
      ..remove(path)
      ..insert(0, path);
    if (recentProjects.length > 10) recentProjects.removeRange(10, recentProjects.length);
    _save();
  }

  void removeRecent(String path) {
    recentProjects.remove(path);
    _save();
  }

  void _save() {
    try {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({'recentProjects': recentProjects}),
      );
    } on FileSystemException {
      // Preferences are a convenience; never fail the app over them.
    }
  }
}

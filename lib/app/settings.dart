import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// App preferences in `$XDG_CONFIG_HOME/stormcenter/settings.json`.
class Settings {
  Settings._(this._file, this.recentProjects, {this.propertiesInPanel = false, this.fullWidth = false});

  final File _file;
  final List<String> recentProjects;

  /// A document's type, status and fields shown in the side panel rather
  /// than at the top of the page.
  bool propertiesInPanel;

  /// Documents use the page's whole width rather than a reading column.
  bool fullWidth;

  /// The settings in [configDir] (tests give their own), else in the
  /// user's config folder.
  static Settings load({String? configDir}) {
    final env = Platform.environment;
    final base = configDir ?? env['XDG_CONFIG_HOME'] ??
        p.join(env['HOME'] ?? Directory.systemTemp.path, '.config');
    final file = File(p.join(base, 'stormcenter', 'settings.json'));
    // Settings saved before the rename (Brainstorm → Stormcenter) carry over.
    final legacy = File(p.join(base, 'brainstorm', 'settings.json'));
    final source = !file.existsSync() && legacy.existsSync() ? legacy : file;
    var recent = <String>[];
    var panel = false, full = false;
    try {
      final json = jsonDecode(source.readAsStringSync()) as Map;
      recent = [for (final r in json['recentProjects'] as List? ?? []) '$r'];
      panel = json['propertiesInPanel'] == true;
      full = json['fullWidth'] == true;
    } catch (_) {
      // Missing or unreadable settings: start fresh.
    }
    return Settings._(file, recent, propertiesInPanel: panel, fullWidth: full);
  }

  void addRecent(String path) {
    recentProjects
      ..remove(path)
      ..insert(0, path);
    if (recentProjects.length > 10) recentProjects.removeRange(10, recentProjects.length);
    _save();
  }

  /// Sets [propertiesInPanel] and [fullWidth] when given, and saves.
  void setLayout({bool? propertiesInPanel, bool? fullWidth}) {
    if (propertiesInPanel != null) this.propertiesInPanel = propertiesInPanel;
    if (fullWidth != null) this.fullWidth = fullWidth;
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
        const JsonEncoder.withIndent('  ').convert({
          'recentProjects': recentProjects,
          if (propertiesInPanel) 'propertiesInPanel': true,
          if (fullWidth) 'fullWidth': true,
        }),
      );
    } on FileSystemException {
      // Preferences are a convenience; never fail the app over them.
    }
  }
}

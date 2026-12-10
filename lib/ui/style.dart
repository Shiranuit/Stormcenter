import 'package:stormcenter_core/stormcenter_core.dart';
import 'package:material_ui/material_ui.dart';

IconData kindIcon(ArtifactKind kind) => switch (kind) {
  ArtifactKind.note => Icons.notes_rounded,
  ArtifactKind.board => Icons.dashboard_outlined,
  ArtifactKind.kanban => Icons.view_kanban_outlined,
  ArtifactKind.image => Icons.image_outlined,
  ArtifactKind.pdf => Icons.picture_as_pdf_outlined,
  ArtifactKind.video => Icons.movie_outlined,
  ArtifactKind.audio => Icons.graphic_eq_rounded,
  ArtifactKind.file => Icons.insert_drive_file_outlined,
};

IconData statusIcon(ArtifactStatus status) => switch (status) {
  ArtifactStatus.open => Icons.circle_outlined,
  ArtifactStatus.question => Icons.help_outline_rounded,
  ArtifactStatus.parked => Icons.pause_circle_outline_rounded,
  ArtifactStatus.decided => Icons.check_circle_outline_rounded,
  ArtifactStatus.dropped => Icons.remove_circle_outline_rounded,
};

Color statusColor(ArtifactStatus status, ColorScheme scheme) => switch (status) {
  ArtifactStatus.open => scheme.outline,
  ArtifactStatus.question => const Color(0xFFD08700),
  ArtifactStatus.parked => const Color(0xFF6B7FA8),
  ArtifactStatus.decided => const Color(0xFF2E9A5C),
  ArtifactStatus.dropped => const Color(0xFFC0504D),
};

String statusLabel(ArtifactStatus status) => switch (status) {
  ArtifactStatus.open => 'Open',
  ArtifactStatus.question => 'Question',
  ArtifactStatus.parked => 'Parked',
  ArtifactStatus.decided => 'Decided',
  ArtifactStatus.dropped => 'Dropped',
};

/// Icon for an artifact in lists: its status when it says something, its
/// kind otherwise.
Widget artifactIcon(Artifact a, ColorScheme scheme, {double size = 16}) {
  if (a.status == ArtifactStatus.open) {
    return Icon(kindIcon(a.kind), size: size, color: scheme.onSurfaceVariant);
  }
  return Icon(statusIcon(a.status), size: size, color: statusColor(a.status, scheme));
}

TextStyle? titleStyleFor(Artifact a, TextStyle? base, ColorScheme scheme) =>
    a.status == ArtifactStatus.dropped
        ? base?.copyWith(
            decoration: TextDecoration.lineThrough,
            color: scheme.onSurfaceVariant,
          )
        : base;

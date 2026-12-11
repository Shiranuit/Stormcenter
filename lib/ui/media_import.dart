import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;
import 'package:stormcenter_core/stormcenter_core.dart';

/// A file coming into the project: one on disk (dropped, picked or copied
/// in a file manager), or a picture from the clipboard.
class IncomingMedia {
  IncomingMedia.file(String this.path) : bytes = null, extension = p.extension(path).toLowerCase(), title = p.basenameWithoutExtension(path);

  IncomingMedia.bytes(Uint8List this.bytes, {required this.extension, required this.title}) : path = null;

  final String? path;
  final Uint8List? bytes;

  /// With its dot: `.png`.
  final String extension;
  final String title;

  ArtifactKind get kind => ArtifactKind.fromExtension(extension);

  /// Stores it in [project] as a new artifact in folder [parent].
  Artifact importInto(Project project, {String? parent}) => path != null
      ? project.importFile(path!, parent: parent)
      : project.importBytes(bytes!, extension: extension, title: title, parent: parent);

  /// A picture's size in pixels, read from its header; null for anything
  /// else, or a picture Flutter can't read (an SVG).
  Future<ui.Size?> pixelSize() async {
    if (kind != ArtifactKind.image) return null;
    try {
      final data = bytes ?? await File(path!).readAsBytes();
      final buffer = await ui.ImmutableBuffer.fromUint8List(data);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final size = ui.Size(descriptor.width.toDouble(), descriptor.height.toDouble());
      descriptor.dispose();
      buffer.dispose();
      return size.isEmpty ? null : size;
    } on Object {
      return null;
    }
  }
}

/// The undo label for bringing [items] in.
String mediaLabel(List<IncomingMedia> items) => items.length > 1
    ? 'Add files'
    : switch (items.single.kind) {
        ArtifactKind.image => 'Add picture',
        ArtifactKind.video => 'Add video',
        _ => 'Add file',
      };

/// The files copied in a file manager, else the picture on the clipboard
/// (a screenshot, an image copied in a browser); empty when it holds
/// neither.
Future<List<IncomingMedia>> clipboardMedia() async {
  try {
    final files = [
      for (final f in await Pasteboard.files())
        if (f.isNotEmpty && FileSystemEntity.typeSync(f) == FileSystemEntityType.file) f,
    ];
    if (files.isNotEmpty) return [for (final f in files) IncomingMedia.file(f)];
    var image = await Pasteboard.image;
    if (image != null && image.isNotEmpty) {
      var ext = pictureExtension(image);
      // Windows hands over a bitmap: kept as a PNG, a fraction of its size.
      if (ext == '.bmp') {
        final png = await asPng(image);
        if (png != null) (image, ext) = (png, '.png');
      }
      return [IncomingMedia.bytes(image, extension: ext, title: 'Pasted image ${_stamp()}')];
    }
  } on Object {
    // No clipboard plugin (tests) or nothing readable on it.
  }
  return const [];
}

/// [picture] re-encoded as a PNG, or null when it can't be read.
Future<Uint8List?> asPng(Uint8List picture) async {
  try {
    final codec = await ui.instantiateImageCodec(picture);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    codec.dispose();
    return data?.buffer.asUint8List();
  } on Object {
    return null;
  }
}

/// The extension that fits a picture's first bytes (PNG when unknown).
String pictureExtension(Uint8List b) {
  bool starts(List<int> magic) => b.length >= magic.length && [for (var i = 0; i < magic.length; i++) b[i]].join(',') == magic.join(',');
  if (starts([0xFF, 0xD8, 0xFF])) return '.jpg';
  if (starts([0x47, 0x49, 0x46])) return '.gif';
  if (starts([0x42, 0x4D])) return '.bmp';
  if (starts([0x52, 0x49, 0x46, 0x46]) && b.length > 12 && String.fromCharCodes(b.sublist(8, 12)) == 'WEBP') return '.webp';
  return '.png';
}

String _stamp() {
  final now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}.${two(now.minute)}.${two(now.second)}';
}

/// Asks for files to bring in: pictures and videos first, any file allowed.
Future<List<IncomingMedia>> pickMedia() async {
  final files = await openFiles(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Pictures and video',
        extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'svg', 'mp4', 'webm', 'mov', 'mkv', 'avi'],
      ),
      XTypeGroup(label: 'Sound', extensions: ['mp3', 'wav', 'ogg', 'flac', 'm4a', 'opus']),
      XTypeGroup(label: 'PDF', extensions: ['pdf']),
      XTypeGroup(label: 'Any file'),
    ],
  );
  return [for (final f in files) IncomingMedia.file(f.path)];
}

/// The size of a whiteboard card showing [kind], for a picture of [pixels]:
/// the picture's shape under the card's title.
(double, double) mediaCardSize(ArtifactKind kind, ui.Size? pixels) {
  const header = 44.0;
  switch (kind) {
    case ArtifactKind.image when pixels != null:
      final w = pixels.width.clamp(160.0, 480.0);
      final h = (w * pixels.height / pixels.width).clamp(60.0, 640.0);
      return (w.roundToDouble(), (h + header).roundToDouble());
    case ArtifactKind.image:
      return (320, 260);
    case ArtifactKind.video:
      return (400, 225 + header);
    case ArtifactKind.pdf:
      return (300, 400);
    default:
      return (300, 140);
  }
}

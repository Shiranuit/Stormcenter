import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:video_player/video_player.dart';

/// Media files about to be moved (an artifact being deleted): the players
/// and PDF views showing one close it, since Windows will not move a file
/// that is open.
final _lettingGo = ValueNotifier<Set<String>>(const {});

String _mediaKey(String path) => p.normalize(path).toLowerCase();

/// Closes the players and PDF views showing any of [paths], runs [op] once
/// they have let go of the files, then lets them open again (those still
/// there, if [op] failed).
Future<T> withMediaClosed<T>(Iterable<String> paths, T Function() op) async {
  final keys = {for (final path in paths) _mediaKey(path)};
  if (keys.isEmpty) return op();
  _lettingGo.value = {..._lettingGo.value, ...keys};
  try {
    await WidgetsBinding.instance.endOfFrame;
    // Players close their files a moment after they go.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    return op();
  } finally {
    _lettingGo.value = _lettingGo.value.difference(keys);
  }
}

/// [child] while [path] is not being let go of; nothing while it is.
class _HoldsFile extends StatelessWidget {
  const _HoldsFile({required this.path, required this.child});
  final String path;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _lettingGo,
    builder: (context, going, _) => going.contains(_mediaKey(path)) ? const SizedBox.shrink() : child,
  );
}

/// Full PDF viewer (scrolls and zooms on its own).
class PdfFullView extends StatelessWidget {
  const PdfFullView({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: _HoldsFile(
      path: path,
      child: PdfViewer.file(
        path,
        params: PdfViewerParams(
          backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
        ),
      ),
    ),
  );
}

/// [v] rounded up to a power of two (at least 1/64, at most 8): a scale
/// that changes in steps, so that zooming re-decodes a picture only when
/// it has doubled or halved on screen.
double pixelStep(double v) =>
    math.pow(2, (math.log(math.max(v, 1 / 64)) / math.ln2).ceil()).toDouble().clamp(1 / 64, 8);

/// The picture in [file], decoded no bigger than it is shown: as many
/// pixels across as its box takes on screen (the box's width, or for
/// [BoxFit.cover] its longer side, times the device pixel ratio), rounded
/// up to a power of two. A picture shown small (a card on a zoomed-out
/// whiteboard, a Kanban card) does not hold its full size in memory. A
/// whiteboard sets the pixel ratio of its cards to what one board unit
/// takes on screen. An SVG is drawn as vectors, sharp at any size.
class ScreenImage extends StatelessWidget {
  const ScreenImage(
    this.file, {
    super.key,
    this.fit = BoxFit.contain,
    this.width,
    this.height,
    this.alignment = Alignment.center,
  });
  final File file;
  final BoxFit fit;
  final double? width;
  final double? height;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    if (p.extension(file.path).toLowerCase() == '.svg') {
      return SvgPicture.file(
        file,
        fit: fit,
        width: width,
        height: height,
        alignment: alignment,
        placeholderBuilder: (_) => const SizedBox.shrink(),
        errorBuilder: (context, error, stack) => const Center(child: Icon(Icons.broken_image_outlined)),
      );
    }
    return _raster();
  }

  Widget _raster() => LayoutBuilder(
    builder: (context, constraints) {
      final w = width != null && width!.isFinite ? width! : constraints.maxWidth;
      final h = height != null && height!.isFinite ? height! : constraints.maxHeight;
      var across = w.isFinite ? w : null;
      if (fit == BoxFit.cover && h.isFinite) across = math.max(across ?? 0, h);
      final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
      final pixels = across == null || across <= 0
          ? null
          : (pixelStep(across * ratio / 256) * 256).clamp(16, 8192).round();
      return Image.file(
        file,
        fit: fit,
        width: width,
        height: height,
        alignment: alignment,
        cacheWidth: pixels,
        // The picture already shown stays while a sharper one decodes.
        gaplessPlayback: true,
      );
    },
  );
}

/// [child] drawn as if each logical pixel took [pixels] device pixels:
/// what a whiteboard card shows takes that many screen pixels per board
/// unit, so pictures, PDF pages and nested boards in it are drawn as sharp
/// as they are seen and no sharper.
class AtPixelRatio extends StatelessWidget {
  const AtPixelRatio({super.key, required this.pixels, required this.child});
  final double pixels;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      MediaQuery(data: MediaQuery.of(context).copyWith(devicePixelRatio: pixels), child: child);
}

/// First page of a PDF, for cards and embeds.
class PdfThumbnail extends StatelessWidget {
  const PdfThumbnail({super.key, required this.path, this.page = 1});
  final String path;
  final int page;

  @override
  Widget build(BuildContext context) => _HoldsFile(path: path, child: _pdf(context));

  Widget _pdf(BuildContext context) => PdfDocumentViewBuilder.file(
    path,
    builder: (context, document) => document == null
        ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
        : PdfPageView(
            document: document,
            pageNumber: page.clamp(1, document.pages.length),
            maximumDpi: 110,
            backgroundColor: Colors.white,
          ),
    errorBuilder: (context, error, stack) => Center(
      child: Icon(Icons.picture_as_pdf_outlined, color: Theme.of(context).colorScheme.error),
    ),
  );
}

/// Video or audio player with play/pause, seek, time and volume. Audio
/// files show just the controls.
class MediaPlayer extends StatelessWidget {
  const MediaPlayer({
    super.key,
    required this.path,
    required this.audioOnly,
    this.controls = true,
    this.fill = false,
    this.wrapBar,
  });

  final String path;
  final bool audioOnly;

  /// The control bar under the picture; without, a play button over it
  /// and a thin bar for how far it has played.
  final bool controls;

  /// Fills the box it is given (a whiteboard card): the picture takes what
  /// the control bar leaves.
  final bool fill;

  /// Wraps the control bar (a whiteboard lets presses through to it).
  final Widget Function(Widget bar)? wrapBar;

  @override
  Widget build(BuildContext context) => _HoldsFile(path: path, child: _Player(player: this));
}

/// The player itself: it holds the file open while it is there.
class _Player extends StatefulWidget {
  const _Player({required this.player});
  final MediaPlayer player;

  @override
  State<_Player> createState() => _MediaPlayerState();
}

class _MediaPlayerState extends State<_Player> {
  MediaPlayer get player => widget.player;
  late final VideoPlayerController _controller = VideoPlayerController.file(File(player.path));
  Object? _error;

  /// The volume set (0 to 1), and whether it is muted.
  double _volume = 1;
  bool _muted = false;

  void _setVolume(double volume, {required bool muted}) {
    setState(() {
      _volume = volume;
      _muted = muted;
    });
    _controller.setVolume(muted ? 0 : volume);
  }

  @override
  void initState() {
    super.initState();
    _controller.initialize().then((_) {
      // Decode a first frame so a paused video is not a black box.
      _controller.seekTo(const Duration(milliseconds: 1));
      if (mounted) setState(() {});
    }, onError: (Object e) {
      if (mounted) setState(() => _error = e);
    });
    _controller.addListener(_tick);
  }

  void _toggle() {
    final value = _controller.value;
    if (!value.isInitialized) return;
    if (value.isPlaying) {
      _controller.pause();
    } else {
      if (value.position >= value.duration) _controller.seekTo(Duration.zero);
      _controller.play();
    }
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_tick);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text('Cannot play this file: $_error', style: TextStyle(color: scheme.error, fontSize: 12.5)),
      );
    }
    final value = _controller.value;
    final ready = value.isInitialized;

    final toggle = _toggle;

    final silent = _muted || _volume == 0;
    final mute = IconButton(
      tooltip: silent ? 'Unmute' : 'Mute',
      onPressed: () => _setVolume(_volume == 0 ? 1 : _volume, muted: !silent),
      icon: Icon(
        silent
            ? Icons.volume_off_rounded
            : _volume < 0.5
            ? Icons.volume_down_rounded
            : Icons.volume_up_rounded,
      ),
    );
    final Widget controls = LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          IconButton(
            tooltip: value.isPlaying ? 'Pause' : 'Play',
            onPressed: !ready ? null : toggle,
            icon: Icon(value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
          ),
          Text(_fmt(value.position), style: const TextStyle(fontSize: 12, fontFeatures: [FontFeature.tabularFigures()])),
          Expanded(
            child: Slider(
              value: ready && value.duration.inMilliseconds > 0
                  ? (value.position.inMilliseconds / value.duration.inMilliseconds).clamp(0.0, 1.0)
                  : 0,
              onChanged: !ready
                  ? null
                  : (v) => _controller.seekTo(
                      Duration(milliseconds: (v * value.duration.inMilliseconds).round()),
                    ),
            ),
          ),
          Text(_fmt(value.duration), style: const TextStyle(fontSize: 12, fontFeatures: [FontFeature.tabularFigures()])),
          const SizedBox(width: 4),
          mute,
          // The volume, when there is room for it.
          if (box.maxWidth >= 380)
            SizedBox(
              width: 90,
              child: Tooltip(
                message: 'Volume',
                child: Slider(
                  value: silent ? 0 : _volume,
                  onChanged: (v) => _setVolume(v, muted: false),
                ),
              ),
            ),
          const SizedBox(width: 4),
        ],
      ),
    );
    final bar = player.wrapBar?.call(controls) ?? controls;

    if (player.audioOnly) {
      return Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          children: [
            const SizedBox(width: 12),
            Icon(Icons.graphic_eq_rounded, color: scheme.primary),
            Expanded(child: bar),
          ],
        ),
      );
    }

    final video = ready
        ? AspectRatio(aspectRatio: value.aspectRatio, child: VideoPlayer(_controller))
        : const AspectRatio(
            aspectRatio: 16 / 9,
            child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
          );
    if (!player.controls) {
      // Small (a card): the picture, a play/pause button over it, and a thin
      // bar for how far it has played.
      final played = ready && value.duration.inMilliseconds > 0
          ? (value.position.inMilliseconds / value.duration.inMilliseconds).clamp(0.0, 1.0)
          : 0.0;
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(child: video),
            Center(
              child: IconButton(
                tooltip: value.isPlaying ? 'Pause' : 'Play',
                iconSize: 48,
                color: Colors.white.withValues(alpha: value.isPlaying ? 0.3 : 0.85),
                onPressed: ready ? toggle : null,
                icon: Icon(value.isPlaying ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded),
              ),
            ),
            if (played > 0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(value: played, minHeight: 3, color: scheme.primary, backgroundColor: Colors.white24),
              ),
          ],
        ),
      );
    }
    if (player.fill) {
      return ColoredBox(
        color: scheme.surfaceContainerLow,
        child: Column(
          children: [
            Expanded(
              child: ColoredBox(color: Colors.black, child: Center(child: video)),
            ),
            bar,
          ],
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ColoredBox(
        color: scheme.surfaceContainerLow,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ColoredBox(color: Colors.black, child: Center(child: video)),
            bar,
          ],
        ),
      ),
    );
  }

  static String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:video_player/video_player.dart';

/// Full PDF viewer (scrolls and zooms on its own).
class PdfFullView extends StatelessWidget {
  const PdfFullView({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: PdfViewer.file(
      path,
      params: PdfViewerParams(
        backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      ),
    ),
  );
}

/// First page of a PDF, for cards and embeds.
class PdfThumbnail extends StatelessWidget {
  const PdfThumbnail({super.key, required this.path, this.page = 1});
  final String path;
  final int page;

  @override
  Widget build(BuildContext context) => PdfDocumentViewBuilder.file(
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

/// Video or audio player with play/pause, seek and time. Audio files show
/// just the controls.
class MediaPlayer extends StatefulWidget {
  const MediaPlayer({super.key, required this.path, required this.audioOnly, this.controls = true, this.playKey});

  final String path;
  final bool audioOnly;
  final bool controls;

  /// Played and paused from outside through [toggle] (a whiteboard, which
  /// takes the clicks on its cards itself); its button then only shows.
  final String? playKey;

  static final _byKey = <String, _MediaPlayerState>{};

  /// Plays or pauses the player with [playKey] [key]; false when there is none.
  static bool toggle(String key) {
    final s = _byKey[key];
    if (s == null || !s.mounted) return false;
    s._toggle();
    return true;
  }

  @override
  State<MediaPlayer> createState() => _MediaPlayerState();
}

class _MediaPlayerState extends State<MediaPlayer> {
  late final VideoPlayerController _controller = VideoPlayerController.file(File(widget.path));
  Object? _error;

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
    if (widget.playKey case final key?) MediaPlayer._byKey[key] = this;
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
    if (widget.playKey case final key? when identical(MediaPlayer._byKey[key], this)) MediaPlayer._byKey.remove(key);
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

    final controls = Row(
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
        const SizedBox(width: 8),
      ],
    );

    if (widget.audioOnly) {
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
            Expanded(child: controls),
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
    if (!widget.controls) {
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
              child: IgnorePointer(
                ignoring: widget.playKey != null,
                child: IconButton(
                  tooltip: value.isPlaying ? 'Pause' : 'Play',
                  iconSize: 48,
                  color: Colors.white.withValues(alpha: value.isPlaying ? 0.3 : 0.85),
                  onPressed: ready ? toggle : null,
                  icon: Icon(value.isPlaying ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded),
                ),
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
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ColoredBox(
        color: scheme.surfaceContainerLow,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ColoredBox(color: Colors.black, child: Center(child: video)),
            controls,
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

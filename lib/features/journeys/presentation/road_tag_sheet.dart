import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/journeys/data/journey_repository.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';
import 'package:travla_customer_app/features/journeys/presentation/journey_action_sheet.dart';
import 'package:video_player/video_player.dart';

/// View a road tag's details + media, and confirm it's there or counter it
/// ("it's been repaired / not there") with photo/video evidence. On the
/// viewer's own pin it offers Delete instead, then calls [onDeleted].
Future<void> showRoadTagSheet(
  BuildContext context, {
  required NearbyRoadReport report,
  VoidCallback? onVoted,
  ValueChanged<String>? onDeleted,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) =>
        _RoadTagSheet(report: report, onVoted: onVoted, onDeleted: onDeleted),
  );
}

class _RoadTagSheet extends ConsumerStatefulWidget {
  const _RoadTagSheet({required this.report, this.onVoted, this.onDeleted});

  final NearbyRoadReport report;
  final VoidCallback? onVoted;
  final ValueChanged<String>? onDeleted;

  @override
  ConsumerState<_RoadTagSheet> createState() => _RoadTagSheetState();
}

class _RoadTagSheetState extends ConsumerState<_RoadTagSheet> {
  bool _busy = false;
  String? _busyAction;
  String? _error;

  Future<void> _delete() async {
    if (_busy) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this pin?'),
        content: const Text(
          'It will be removed from your trip and from the map for everyone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(c).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(c).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() {
      _busy = true;
      _busyAction = 'Deleting pin…';
      _error = null;
    });
    try {
      await ref
          .read(journeyRepositoryProvider)
          .deleteRoadReport(widget.report.id);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      widget.onDeleted?.call(widget.report.id);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Pin deleted.')));
    } on ApiFailure catch (f) {
      if (mounted) setState(() => _error = f.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    if (_busy) return;
    await _vote('CONFIRM');
  }

  Future<void> _counter() async {
    if (_busy) return;
    // Disputing demands visual proof — capture a photo or a short video.
    final source = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.white,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 8, 24, 4),
                child: Text(
                  'Show what’s changed',
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 4, 24, 16),
                child: Text(
                  'Add a new photo or a short video to show this condition is no longer there.',
                  style: TextStyle(color: AppColors.muted, height: 1.5),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Take a photo'),
                onTap: () => Navigator.of(c).pop('photo'),
              ),
              ListTile(
                leading: const Icon(Icons.videocam_outlined),
                title: const Text('Record a video'),
                onTap: () => Navigator.of(c).pop('video'),
              ),
            ],
          ),
        ),
      ),
    );
    if (source == null || !mounted) return;
    setState(() {
      _busy = true;
      _busyAction = 'Adding evidence…';
      _error = null;
    });
    try {
      final XFile? file = source == 'photo'
          ? await ImagePicker().pickImage(
              source: ImageSource.camera,
              imageQuality: 70,
              maxWidth: 1600,
            )
          : await ImagePicker().pickVideo(
              source: ImageSource.camera,
              maxDuration: const Duration(seconds: 30),
            );
      if (file == null || !mounted) return;
      await _vote('DISPUTE', evidencePath: file.path);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Couldn’t capture evidence. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _vote(String vote, {String? evidencePath}) async {
    setState(() {
      _busy = true;
      _busyAction = vote == 'CONFIRM' ? 'Confirming pin…' : 'Sending update…';
      _error = null;
    });
    try {
      await ref
          .read(journeyRepositoryProvider)
          .voteRoadReport(
            widget.report.id,
            vote: vote,
            evidencePath: evidencePath,
          );
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        widget.onVoted?.call();
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                vote == 'CONFIRM'
                    ? 'Thanks — confirmed.'
                    : 'Thanks — countered.',
              ),
            ),
          );
      }
    } on ApiFailure catch (f) {
      if (mounted) setState(() => _error = f.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.report;
    final tint = r.isDirectional ? AppColors.forest700 : AppColors.orangeDark;
    return JourneyActionSheet(
      icon: r.isDirectional
          ? Icons.signpost_rounded
          : Icons.add_location_alt_rounded,
      tint: tint,
      title: r.typeLabel,
      description: r.isDirectional
          ? 'A navigation advisory along this journey.'
          : 'A place or road update shared along this journey.',
      onClose: _busy ? null : () => Navigator.of(context).pop(),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (r.isMine)
                _badge(
                  'Your pin',
                  Icons.person_outline_rounded,
                  AppColors.orangeDark,
                ),
              if (r.verificationLabel?.trim().isNotEmpty == true)
                _badge(
                  r.verificationLabel!,
                  Icons.verified_outlined,
                  AppColors.forest700,
                ),
              if (r.isDirectional)
                _badge(
                  'Navigation advisory',
                  Icons.signpost_outlined,
                  AppColors.forest700,
                ),
            ],
          ),
          if (r.isMine ||
              r.isDirectional ||
              r.verificationLabel?.trim().isNotEmpty == true)
            const SizedBox(height: 20),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.canvas,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.notes_rounded, size: 18, color: AppColors.muted),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'About this pin',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  r.description?.trim().isNotEmpty == true
                      ? r.description!.trim()
                      : 'No extra details were added to this pin.',
                  style: TextStyle(
                    color: r.description?.trim().isNotEmpty == true
                        ? AppColors.ink
                        : AppColors.muted,
                    fontSize: 14,
                    height: 1.6,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Attached evidence',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
              if (r.hasMedia)
                Text(
                  '${r.media.length}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.muted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (r.hasMedia)
            RoadReportMediaStrip(media: r.media)
          else
            const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.perm_media_outlined,
                  size: 20,
                  color: AppColors.muted,
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'No photos, voice notes or videos attached.',
                    style: TextStyle(
                      color: AppColors.muted,
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
      actions: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: .06),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: AppColors.danger,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_busy)
            Semantics(
              liveRegion: true,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      _busyAction ?? 'Updating pin…',
                      style: const TextStyle(
                        color: AppColors.forest700,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (r.isMine) ...[
            const Text(
              'You added this pin. You can remove it if it’s no longer needed.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 12,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              label: const Text('Delete pin'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                foregroundColor: AppColors.danger,
                side: BorderSide(
                  color: AppColors.danger.withValues(alpha: .35),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ] else ...[
            const Text(
              'Still there? Help keep this route up to date.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 12,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _confirm,
              icon: const Icon(Icons.check_circle_outline_rounded, size: 20),
              label: const Text("It's here"),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: AppColors.forest700,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _counter,
              icon: const Icon(Icons.outlined_flag_rounded, size: 20),
              label: const Text('Not there'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                foregroundColor: AppColors.ink,
                side: const BorderSide(color: AppColors.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _badge(String label, IconData icon, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}

class RoadReportMediaStrip extends StatelessWidget {
  const RoadReportMediaStrip({super.key, required this.media});
  final List<ReportMedia> media;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final item in media)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: item.isPhoto
              ? _PhotoThumb(url: item.url)
              : item.isAudio
              ? _AudioChip(url: item.url)
              : item.isVideo
              ? _VideoThumb(url: item.url)
              : const SizedBox.shrink(),
        ),
    ],
  );
}

class _PhotoThumb extends StatelessWidget {
  const _PhotoThumb({required this.url});
  final String url;

  Widget _image({bool preview = false}) => Image.network(
    url,
    height: preview ? 190 : null,
    width: preview ? double.infinity : null,
    fit: preview ? BoxFit.cover : BoxFit.contain,
    loadingBuilder: (_, child, progress) => progress == null
        ? child
        : const SizedBox(
            height: 190,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
    errorBuilder: (_, _, _) => Container(
      height: 190,
      width: double.infinity,
      color: AppColors.canvas,
      child: const Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.broken_image_outlined, size: 28, color: AppColors.muted),
          SizedBox(height: 8),
          Text('Photo unavailable', style: TextStyle(color: AppColors.muted)),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'View attached photo',
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          backgroundColor: Colors.black,
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _mediaClose(context, 'Close photo'),
              Flexible(child: InteractiveViewer(child: _image())),
            ],
          ),
        ),
      ),
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: _image(preview: true),
          ),
          Positioned(
            right: 10,
            bottom: 10,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: .6),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.open_in_full_rounded,
                size: 18,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _mediaClose(BuildContext context, String label) => Align(
  alignment: Alignment.centerRight,
  child: IconButton(
    tooltip: label,
    onPressed: () => Navigator.of(context).pop(),
    icon: const Icon(Icons.close_rounded, color: Colors.white),
  ),
);

class _AudioChip extends StatefulWidget {
  const _AudioChip({required this.url});
  final String url;
  @override
  State<_AudioChip> createState() => _AudioChipState();
}

class _AudioChipState extends State<_AudioChip> {
  final _player = AudioPlayer();
  StreamSubscription<void>? _completion;
  bool _playing = false;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _completion = _player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _playing = false);
    });
  }

  @override
  void dispose() {
    _completion?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      if (_playing) {
        await _player.pause();
        if (mounted) setState(() => _playing = false);
      } else {
        await _player.play(UrlSource(widget.url));
        if (mounted) setState(() => _playing = true);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _playing = false;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => _MediaTile(
    label: 'Voice note',
    subtitle: _failed
        ? 'Couldn’t play audio. Tap to retry.'
        : (_playing ? 'Playing · tap to pause' : 'Tap to listen'),
    icon: _playing
        ? Icons.pause_circle_rounded
        : Icons.play_circle_outline_rounded,
    loading: _loading,
    failed: _failed,
    onTap: _loading ? null : _toggle,
    semanticsLabel: _playing ? 'Pause voice note' : 'Play voice note',
  );
}

class _VideoThumb extends StatelessWidget {
  const _VideoThumb({required this.url});
  final String url;
  @override
  Widget build(BuildContext context) => _MediaTile(
    label: 'Video clip',
    subtitle: 'Tap to watch',
    icon: Icons.smart_display_outlined,
    semanticsLabel: 'Play attached video',
    onTap: () => showDialog<void>(
      context: context,
      builder: (_) => _VideoDialog(url: url),
    ),
  );
}

class _MediaTile extends StatelessWidget {
  const _MediaTile({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    required this.semanticsLabel,
    this.loading = false,
    this.failed = false,
  });
  final String label;
  final String subtitle;
  final IconData icon;
  final VoidCallback? onTap;
  final String semanticsLabel;
  final bool loading;
  final bool failed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: semanticsLabel,
    child: Material(
      color: AppColors.forest50,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              if (loading)
                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(icon, color: AppColors.forest700, size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: failed ? AppColors.danger : AppColors.muted,
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _VideoDialog extends StatefulWidget {
  const _VideoDialog({required this.url});
  final String url;
  @override
  State<_VideoDialog> createState() => _VideoDialogState();
}

class _VideoDialogState extends State<_VideoDialog> {
  late final VideoPlayerController _controller;
  bool _ready = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _load();
  }

  Future<void> _load() async {
    try {
      await _controller.initialize();
      if (!mounted) return;
      setState(() => _ready = true);
      await _controller.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _toggle() async {
    try {
      if (_controller.value.isPlaying) {
        await _controller.pause();
      } else {
        await _controller.play();
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.black,
    clipBehavior: Clip.antiAlias,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .8,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _mediaClose(context, 'Close video'),
            if (_failed)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Video unavailable. Please try again later.',
                  style: TextStyle(color: Colors.white),
                  textAlign: TextAlign.center,
                ),
              )
            else if (_ready) ...[
              AspectRatio(
                aspectRatio: _controller.value.aspectRatio,
                child: VideoPlayer(_controller),
              ),
              ValueListenableBuilder(
                valueListenable: _controller,
                builder: (_, value, _) => IconButton(
                  tooltip: value.isPlaying ? 'Pause video' : 'Play video',
                  onPressed: _toggle,
                  icon: Icon(
                    value.isPlaying
                        ? Icons.pause_circle_rounded
                        : Icons.play_circle_rounded,
                    color: Colors.white,
                    size: 36,
                  ),
                ),
              ),
            ] else
              const SizedBox(
                height: 190,
                child: Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

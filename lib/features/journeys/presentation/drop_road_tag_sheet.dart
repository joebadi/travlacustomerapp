import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/journeys/data/journey_repository.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';
import 'package:travla_customer_app/features/journeys/presentation/journey_action_sheet.dart';

/// Bottom sheet to drop a road-report tag at [position] while recording or
/// following — pick a type, add a note, and optionally attach a photo, a voice
/// note, or a short video. Calls [onDone] after a successful submit, and
/// [onDropped] with the created pin so the map can show it straight away.
/// Pass [journeyId] while recording so the pin is saved with that journey.
Future<void> showDropRoadTagSheet(
  BuildContext context, {
  required LatLng position,
  String? journeyId,
  VoidCallback? onDone,
  ValueChanged<NearbyRoadReport>? onDropped,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => _DropRoadTagSheet(
      position: position,
      journeyId: journeyId,
      onDone: onDone,
      onDropped: onDropped,
    ),
  );
}

class _DropRoadTagSheet extends ConsumerStatefulWidget {
  const _DropRoadTagSheet({
    required this.position,
    this.journeyId,
    this.onDone,
    this.onDropped,
  });

  final LatLng position;
  final String? journeyId;
  final VoidCallback? onDone;
  final ValueChanged<NearbyRoadReport>? onDropped;

  @override
  ConsumerState<_DropRoadTagSheet> createState() => _DropRoadTagSheetState();
}

class _DropRoadTagSheetState extends ConsumerState<_DropRoadTagSheet> {
  final _noteCtrl = TextEditingController();
  final _recorder = AudioRecorder();

  String? _type;
  String? _photoPath;
  String? _audioPath;
  String? _videoPath;
  bool _recordingAudio = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _noteCtrl.dispose();
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final x = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 70,
      maxWidth: 1600,
    );
    if (mounted && x != null) setState(() => _photoPath = x.path);
  }

  Future<void> _pickVideo() async {
    final x = await ImagePicker().pickVideo(
      source: ImageSource.camera,
      maxDuration: const Duration(seconds: 30),
    );
    if (mounted && x != null) setState(() => _videoPath = x.path);
  }

  Future<void> _toggleAudio() async {
    if (_recordingAudio) {
      final path = await _recorder.stop();
      setState(() {
        _recordingAudio = false;
        _audioPath = path;
      });
      return;
    }
    if (!await _recorder.hasPermission()) {
      setState(
        () => _error = 'Microphone permission is needed to record audio.',
      );
      return;
    }
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/tag_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: path,
    );
    setState(() {
      _recordingAudio = true;
      _error = null;
    });
  }

  Future<void> _submit() async {
    final type = _type;
    if (type == null) {
      setState(() => _error = 'Choose what you are reporting.');
      return;
    }
    if (_recordingAudio) await _toggleAudio(); // stop a running recording first
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final pin = await ref
          .read(journeyRepositoryProvider)
          .createRoadReport(
            type: type,
            journeyId: widget.journeyId,
            latitude: widget.position.latitude,
            longitude: widget.position.longitude,
            description: _noteCtrl.text.trim(),
            photoPath: _photoPath,
            audioPath: _audioPath,
            videoPath: _videoPath,
          );
      if (mounted) {
        // Grab the messenger before popping — this sheet's context is gone
        // once it closes.
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        if (pin != null) widget.onDropped?.call(pin);
        widget.onDone?.call();
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Tag dropped. Thank you!')),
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
    final catalogue = ref.watch(roadReportCatalogueProvider);

    return PopScope(
      canPop: !_busy,
      child: JourneyActionSheet(
        icon: Icons.add_location_alt_rounded,
        tint: AppColors.orangeDark,
        title: 'Drop a pin',
        description:
            'Share what’s on the road to help others along this route.',
        onClose: _busy ? null : () => Navigator.of(context).pop(),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.forest50,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.my_location_rounded,
                    size: 20,
                    color: AppColors.forest700,
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Pinned at your current location',
                      style: TextStyle(
                        color: AppColors.forest700,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _sectionLabel('What’s happening?'),
            const SizedBox(height: 10),
            catalogue.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (_, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Couldn’t load report types.',
                    style: TextStyle(color: AppColors.danger),
                  ),
                  TextButton.icon(
                    onPressed: () =>
                        ref.invalidate(roadReportCatalogueProvider),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Try again'),
                  ),
                ],
              ),
              data: (types) => Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final RoadReportType t in types)
                    ChoiceChip(
                      label: Text(t.label),
                      selected: _type == t.value,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() {
                              _type = t.value;
                              _error = null;
                            }),
                      selectedColor: AppColors.orangeSoft,
                      backgroundColor: AppColors.white,
                      checkmarkColor: AppColors.orangeDark,
                      labelStyle: TextStyle(
                        color: _type == t.value
                            ? AppColors.orangeDark
                            : AppColors.ink,
                        fontWeight: FontWeight.w600,
                      ),
                      side: BorderSide(
                        color: _type == t.value
                            ? AppColors.orangeDark
                            : AppColors.border,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _sectionLabel('Add a note', optional: true),
            const SizedBox(height: 10),
            TextField(
              controller: _noteCtrl,
              enabled: !_busy,
              minLines: 2,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                hintText: 'e.g. Deep pothole in the right lane',
                fillColor: AppColors.canvas,
              ),
            ),
            const SizedBox(height: 24),
            _sectionLabel('Add evidence', optional: true),
            const SizedBox(height: 10),
            Row(
              children: [
                _mediaButton(
                  icon: _photoPath != null
                      ? Icons.check_circle_rounded
                      : Icons.photo_camera_outlined,
                  label: _photoPath != null ? 'Photo added' : 'Photo',
                  active: _photoPath != null,
                  onTap: _busy ? null : _pickPhoto,
                ),
                const SizedBox(width: 8),
                _mediaButton(
                  icon: _recordingAudio
                      ? Icons.stop_circle_rounded
                      : (_audioPath != null
                            ? Icons.check_circle_rounded
                            : Icons.mic_none_rounded),
                  label: _recordingAudio
                      ? 'Stop'
                      : (_audioPath != null ? 'Audio added' : 'Audio'),
                  active: _audioPath != null || _recordingAudio,
                  onTap: _busy ? null : _toggleAudio,
                ),
                const SizedBox(width: 8),
                _mediaButton(
                  icon: _videoPath != null
                      ? Icons.check_circle_rounded
                      : Icons.videocam_outlined,
                  label: _videoPath != null ? 'Video added' : 'Video',
                  active: _videoPath != null,
                  onTap: _busy ? null : _pickVideo,
                ),
              ],
            ),
            if (_recordingAudio) ...[
              const SizedBox(height: 10),
              const Text(
                'Recording audio… Tap Stop when you’re done.',
                style: TextStyle(color: AppColors.danger),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: AppColors.danger,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: FilledButton.icon(
          onPressed: _busy || _type == null ? null : _submit,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            backgroundColor: AppColors.orangeDark,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.white,
                  ),
                )
              : const Icon(Icons.add_location_alt_rounded, size: 20),
          label: Text(_busy ? 'Dropping pin…' : 'Drop pin'),
        ),
      ),
    );
  }

  Widget _sectionLabel(String label, {bool optional = false}) => Wrap(
    spacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(
        label,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: AppColors.ink,
        ),
      ),
      if (optional)
        const Text(
          'Optional',
          style: TextStyle(fontSize: 12, color: AppColors.muted),
        ),
    ],
  );

  Widget _mediaButton({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback? onTap,
  }) {
    return Expanded(
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(80),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
          backgroundColor: active ? AppColors.forest50 : AppColors.canvas,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          foregroundColor: active ? AppColors.forest700 : AppColors.ink,
          side: BorderSide(
            color: active ? AppColors.forest700 : AppColors.border,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 24),
            const SizedBox(height: 8),
            Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

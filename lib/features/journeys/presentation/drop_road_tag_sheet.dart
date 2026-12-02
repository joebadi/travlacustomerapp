import 'dart:math' as math;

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

/// Drop a pin at [position], one question at a time so it works on the move:
///
/// 1. **What are you pinning?** A bad road, something happening now, a road
///    sign, a landmark, or a map mistake.
/// 2. **Which one?** The options in that group. One tap moves on.
/// 3. **Add proof or a name**, then save. Photo, voice note, video or a note.
///    A landmark needs a name, typed or said.
///
/// The location is fixed when the sheet opens, so answering steps 1 and 2
/// first loses nothing. Media comes last because the right prompt depends on
/// the answer: a pothole wants a photo, a landmark wants its name.
///
/// Calls [onDropped] with the saved pin so the map can show it straight
/// away, then [onDone]. The "Pin saved" snackbar offers Undo, which deletes
/// the pin and calls [onRemoved]. Pass [journeyId] while recording so the
/// pin is saved with that journey.
Future<void> showDropRoadTagSheet(
  BuildContext context, {
  required LatLng position,
  String? journeyId,
  VoidCallback? onDone,
  ValueChanged<NearbyRoadReport>? onDropped,
  ValueChanged<String>? onRemoved,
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
      onRemoved: onRemoved,
    ),
  );
}

/// A step-1 choice. Codes match the server's `group` on each report type.
class PinGroup {
  const PinGroup({
    required this.code,
    required this.title,
    required this.hint,
    required this.question,
    required this.icon,
    required this.color,
  });

  final String code;
  final String title;
  final String hint;
  final String question;
  final IconData icon;
  final Color color;
}

const pinGroups = <PinGroup>[
  PinGroup(
    code: 'ROAD_PROBLEM',
    title: 'Bad road',
    hint: 'Pothole, flooding, damaged or narrow road',
    question: 'What’s wrong with the road?',
    icon: Icons.warning_amber_rounded,
    color: AppColors.orangeDark,
  ),
  PinGroup(
    code: 'HAPPENING_NOW',
    title: 'Happening now',
    hint: 'Accident, heavy traffic, closure, roadblock',
    question: 'What’s happening?',
    icon: Icons.car_crash_outlined,
    color: AppColors.danger,
  ),
  PinGroup(
    code: 'TRAFFIC_RULE',
    title: 'Road sign or rule',
    hint: 'One-way, no entry, no U-turn, height limit',
    question: 'Which sign or rule?',
    icon: Icons.do_not_disturb_on_outlined,
    color: Color(0xFF3F5F8A),
  ),
  PinGroup(
    code: 'LANDMARK',
    title: 'Landmark',
    hint: 'A place that helps people find their way',
    question: 'What kind of place?',
    icon: Icons.place_outlined,
    color: AppColors.forest700,
  ),
  PinGroup(
    code: 'MAP_FIX',
    title: 'Map is wrong',
    hint: 'Missing road or wrong street name',
    question: 'What’s wrong on the map?',
    icon: Icons.edit_location_alt_outlined,
    color: Color(0xFF6B4FA0),
  ),
];

PinGroup pinGroupFor(String code) =>
    pinGroups.firstWhere((g) => g.code == code, orElse: () => pinGroups[1]);

/// Types whose pin is useless without a name: the name is the point.
const _nameTypes = {
  'LANDMARK',
  'ESTATE_GATE',
  'WRONG_MAP_NAME',
  'MISSING_STREET_NAME',
};

class _DropRoadTagSheet extends ConsumerStatefulWidget {
  const _DropRoadTagSheet({
    required this.position,
    this.journeyId,
    this.onDone,
    this.onDropped,
    this.onRemoved,
  });

  final LatLng position;
  final String? journeyId;
  final VoidCallback? onDone;
  final ValueChanged<NearbyRoadReport>? onDropped;
  final ValueChanged<String>? onRemoved;

  @override
  ConsumerState<_DropRoadTagSheet> createState() => _DropRoadTagSheetState();
}

class _DropRoadTagSheetState extends ConsumerState<_DropRoadTagSheet> {
  final _pages = PageController();
  final _noteCtrl = TextEditingController();
  final _recorder = AudioRecorder();

  int _step = 0;
  PinGroup? _group;
  RoadReportType? _type;
  bool _skippedTypeStep = false;
  String? _photoPath;
  String? _audioPath;
  String? _videoPath;
  bool _recordingAudio = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pages.dispose();
    _noteCtrl.dispose();
    _recorder.dispose();
    super.dispose();
  }

  bool get _needsName => _type != null && _nameTypes.contains(_type!.value);

  bool get _canSave =>
      !_busy &&
      _type != null &&
      (!_needsName ||
          _noteCtrl.text.trim().isNotEmpty ||
          _audioPath != null ||
          _recordingAudio);

  void _goTo(int step) {
    FocusScope.of(context).unfocus();
    setState(() {
      _step = step;
      _error = null;
    });
    _pages.animateToPage(
      step,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _back() {
    if (_busy) return;
    if (_step == 2 && _skippedTypeStep) {
      _goTo(0);
    } else if (_step > 0) {
      _goTo(_step - 1);
    }
  }

  List<RoadReportType> _typesIn(List<RoadReportType> all, String group) {
    final list = all.where((t) => t.group == group).toList();
    // The plain "Landmark" type is what most people mean; put it first.
    list.sort(
      (a, b) =>
          (a.value == 'LANDMARK' ? 0 : 1) - (b.value == 'LANDMARK' ? 0 : 1),
    );
    return list;
  }

  void _pickGroup(PinGroup group, List<RoadReportType> all) {
    final types = _typesIn(all, group.code);
    setState(() {
      if (_group?.code != group.code) _type = null;
      _group = group;
      _skippedTypeStep = types.length == 1;
      if (types.length == 1) _type = types.first;
    });
    _goTo(types.length == 1 ? 2 : 1);
  }

  void _pickType(RoadReportType type) {
    setState(() => _type = type);
    _goTo(2);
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
      if (!mounted) return;
      setState(() {
        _recordingAudio = false;
        _audioPath = path;
      });
      return;
    }
    if (!await _recorder.hasPermission()) {
      if (mounted) {
        setState(
          () => _error = 'Microphone permission is needed to record audio.',
        );
      }
      return;
    }
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/tag_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: path,
    );
    if (mounted) {
      setState(() {
        _recordingAudio = true;
        _error = null;
      });
    }
  }

  Future<void> _save() async {
    final type = _type;
    if (type == null || !_canSave) return;
    if (_recordingAudio) await _toggleAudio(); // keep what was said so far
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(journeyRepositoryProvider);
    try {
      final pin = await repo.createRoadReport(
        type: type.value,
        journeyId: widget.journeyId,
        latitude: widget.position.latitude,
        longitude: widget.position.longitude,
        description: _noteCtrl.text.trim(),
        photoPath: _photoPath,
        audioPath: _audioPath,
        videoPath: _videoPath,
      );
      if (!mounted) return;
      // Grab the messenger before popping: this sheet's context is gone once
      // it closes.
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      if (pin != null) widget.onDropped?.call(pin);
      widget.onDone?.call();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('${type.label} pinned. Thank you!'),
            action: pin == null
                ? null
                : SnackBarAction(
                    label: 'Undo',
                    onPressed: () async {
                      try {
                        await repo.deleteRoadReport(pin.id);
                        widget.onRemoved?.call(pin.id);
                        widget.onDone?.call();
                      } on ApiFailure catch (f) {
                        messenger.showSnackBar(
                          SnackBar(content: Text(f.message)),
                        );
                      }
                    },
                  ),
          ),
        );
    } on ApiFailure catch (f) {
      if (mounted) setState(() => _error = f.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalogue = ref.watch(roadReportCatalogueProvider);
    final media = MediaQuery.of(context);
    final height = math.max(
      320.0,
      math.min(660.0, media.size.height * .86) - media.viewInsets.bottom,
    );

    return PopScope(
      canPop: !_busy && _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: height,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                _header(),
                Expanded(
                  child: catalogue.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (_, _) => _catalogueError(),
                    data: (types) => PageView(
                      controller: _pages,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        _groupStep(types),
                        _typeStep(types),
                        _detailsStep(),
                      ],
                    ),
                  ),
                ),
                if (_step == 2) _footer(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          SizedBox(
            width: 48,
            child: _step > 0
                ? IconButton(
                    tooltip: 'Back',
                    onPressed: _busy ? null : _back,
                    icon: const Icon(Icons.arrow_back_rounded),
                  )
                : null,
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 3; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _step ? 22 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: i <= _step
                          ? AppColors.orangeDark
                          : AppColors.border,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            width: 48,
            child: IconButton(
              tooltip: 'Close',
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ),
        ],
      ),
    );
  }

  Widget _title(String title, String subtitle) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 23,
            fontWeight: FontWeight.w800,
            letterSpacing: -.6,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: const TextStyle(
            fontSize: 13.5,
            height: 1.45,
            color: AppColors.muted,
          ),
        ),
      ],
    ),
  );

  Widget _catalogueError() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Couldn’t load the pin options.',
          style: TextStyle(color: AppColors.danger),
        ),
        TextButton.icon(
          onPressed: () => ref.invalidate(roadReportCatalogueProvider),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try again'),
        ),
      ],
    ),
  );

  // ---- Step 1: what are you pinning? ----
  Widget _groupStep(List<RoadReportType> types) {
    final groups = pinGroups
        .where((g) => types.any((t) => t.group == g.code))
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      children: [
        _title(
          'What are you pinning?',
          'The pin is fixed where you are now, so there’s no rush.',
        ),
        for (final g in groups) ...[
          _ChoiceTile(
            icon: g.icon,
            color: g.color,
            title: g.title,
            subtitle: g.hint,
            selected: _group?.code == g.code,
            onTap: () => _pickGroup(g, types),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  // ---- Step 2: which one? ----
  Widget _typeStep(List<RoadReportType> all) {
    final group = _group;
    if (group == null) return const SizedBox.shrink();
    final types = _typesIn(all, group.code);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      children: [
        _title(group.question, group.title),
        for (final t in types) ...[
          _ChoiceTile(
            icon: group.icon,
            color: group.color,
            title: t.label,
            selected: _type?.value == t.value,
            compact: true,
            onTap: () => _pickType(t),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  // ---- Step 3: proof or a name, then save ----
  Widget _detailsStep() {
    final type = _type;
    final group = _group;
    if (type == null || group == null) return const SizedBox.shrink();
    final isMapName =
        type.value == 'WRONG_MAP_NAME' || type.value == 'MISSING_STREET_NAME';

    final noteField = TextField(
      controller: _noteCtrl,
      enabled: !_busy,
      minLines: _needsName ? 1 : 2,
      maxLines: 4,
      textCapitalization: _needsName
          ? TextCapitalization.words
          : TextCapitalization.sentences,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        hintText: _needsName
            ? (isMapName
                  ? 'e.g. Admiralty Way'
                  : 'e.g. Shoprite, First Bank roundabout')
            : 'e.g. Deep pothole in the right lane',
        fillColor: AppColors.canvas,
      ),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      children: [
        _title(
          _needsName
              ? (isMapName ? 'What’s the right name?' : 'What’s it called?')
              : 'Add a photo or voice note',
          _needsName
              ? 'Type it, or say it in a voice note if you’re driving.'
              : 'Optional, but it helps others trust the pin. '
                    'Driving? Use a voice note, or just save.',
        ),
        _ChoiceTile(
          icon: group.icon,
          color: group.color,
          title: type.label,
          subtitle: group.title,
          compact: true,
          trailing: TextButton(
            onPressed: _busy ? null : _back,
            child: const Text('Change'),
          ),
        ),
        const SizedBox(height: 18),
        if (_needsName) ...[noteField, const SizedBox(height: 16)],
        Row(
          children: [
            _mediaButton(
              icon: _recordingAudio
                  ? Icons.stop_circle_rounded
                  : (_audioPath != null
                        ? Icons.check_circle_rounded
                        : Icons.mic_none_rounded),
              label: _recordingAudio
                  ? 'Stop'
                  : (_audioPath != null ? 'Voice added' : 'Voice note'),
              active: _audioPath != null || _recordingAudio,
              onTap: _busy ? null : _toggleAudio,
            ),
            const SizedBox(width: 8),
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
            'Recording… Tap Stop when you’re done.',
            style: TextStyle(color: AppColors.danger),
          ),
        ],
        if (!_needsName) ...[const SizedBox(height: 16), noteField],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: const TextStyle(color: AppColors.danger, fontSize: 12.5),
            ),
          ),
        ],
      ],
    );
  }

  Widget _footer() {
    final hasMedia =
        _photoPath != null || _audioPath != null || _videoPath != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: FilledButton.icon(
        onPressed: _canSave ? _save : null,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(54),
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
        label: Text(
          _busy
              ? 'Saving pin…'
              : (_needsName || hasMedia || _noteCtrl.text.trim().isNotEmpty
                    ? 'Save pin'
                    : 'Save without media'),
        ),
      ),
    );
  }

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
              textAlign: TextAlign.center,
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

/// A big, single-tap choice row, sized for use on the move.
class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    this.selected = false,
    this.compact = false,
    this.onTap,
    this.trailing,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final bool selected;
  final bool compact;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? color.withValues(alpha: .07) : AppColors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          constraints: BoxConstraints(minHeight: compact ? 58 : 74),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? color : AppColors.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: compact ? 38 : 46,
                height: compact ? 38 : 46,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: color, size: compact ? 20 : 24),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: compact ? 15 : 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              trailing ??
                  (onTap != null
                      ? Icon(
                          selected
                              ? Icons.check_circle_rounded
                              : Icons.chevron_right_rounded,
                          color: selected ? color : AppColors.muted,
                        )
                      : const SizedBox.shrink()),
            ],
          ),
        ),
      ),
    );
  }
}

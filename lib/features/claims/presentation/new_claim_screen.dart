import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/claims/data/claim_repository.dart';
import 'package:travla_customer_app/features/claims/domain/claim_models.dart';
import 'package:travla_customer_app/features/claims/presentation/claim_widgets.dart';
import 'package:travla_customer_app/features/journeys/presentation/journey_vector_map.dart';
import 'package:travla_customer_app/features/vehicles/data/garage_repository.dart';
import 'package:travla_customer_app/features/vehicles/domain/garage_snapshot.dart';
import 'package:travla_customer_app/shared/widgets/travla_app_bar.dart';

/// A locally-captured piece of scene evidence, held on-device until the draft
/// exists and it can be uploaded.
class _Media {
  const _Media(this.path, this.type); // type: PHOTO | VIDEO

  final String path;
  final String type;
}

/// The kinds of incident, asked first because the type decides the rest of the
/// flow: theft, fire and vandalism have no "other driver" to ask about, and
/// the eligibility verdict depends on it (theft and fire need wider cover).
const _incidentTypes =
    <({String value, String label, String hint, IconData icon})>[
      (
        value: 'ACCIDENT',
        label: 'Accident',
        hint: 'Crash or collision',
        icon: Icons.car_crash_rounded,
      ),
      (
        value: 'THEFT',
        label: 'Theft',
        hint: 'Vehicle or parts stolen',
        icon: Icons.key_off_rounded,
      ),
      (
        value: 'FIRE',
        label: 'Fire',
        hint: 'Burnt or fire-damaged',
        icon: Icons.local_fire_department_rounded,
      ),
      (
        value: 'DAMAGE',
        label: 'Vandalism or damage',
        hint: 'Damaged while parked, flood, falling object',
        icon: Icons.broken_image_rounded,
      ),
      (
        value: 'OTHER',
        label: 'Something else',
        hint: 'Anything not listed',
        icon: Icons.help_outline_rounded,
      ),
    ];

/// Who else was involved. A wall, gate or a person counts as a third party
/// too: third-party cover pays for damage to their property or injury to them.
const _involvement = <({String value, String label, IconData icon})>[
  (
    value: 'VEHICLE',
    label: 'Another vehicle',
    icon: Icons.directions_car_filled_rounded,
  ),
  (
    value: 'PROPERTY',
    label: 'Someone\'s property or a person',
    icon: Icons.fence_rounded,
  ),
  (value: 'NONE', label: 'No one else', icon: Icons.person_off_rounded),
];

const _noticeWindowDays = 30;

/// Guided claim filing. Built for the heat of the moment: say what happened,
/// capture the scene, then (for collisions) who else was involved with their
/// cover auto-checked on NIID, an eligibility verdict, the details, and a
/// review. Evidence is held locally and uploaded when the draft is created on
/// the final step.
class NewClaimScreen extends ConsumerStatefulWidget {
  const NewClaimScreen({super.key, this.vehicleId});

  final String? vehicleId;

  @override
  ConsumerState<NewClaimScreen> createState() => _NewClaimScreenState();
}

class _NewClaimScreenState extends ConsumerState<NewClaimScreen> {
  static const _titles = {
    'what': 'What happened',
    'scene': 'Scene',
    'others': 'Who else',
    'eligibility': 'Eligibility',
    'details': 'Details',
    'review': 'Review',
  };

  int _step = 0;

  // What happened
  String? _claimType;
  String? _vehicleId;
  DateTime _incidentDate = DateTime.now();
  final _lateReasonCtrl = TextEditingController();

  // Scene
  String? _coords;
  final List<_Media> _media = [];
  bool _capturing = false;

  // Who else
  String? _involved; // VEHICLE | PROPERTY | NONE
  String? _fault;
  final _otherPlateCtrl = TextEditingController();
  final _otherPolicyCtrl = TextEditingController();
  PlateCheckResult? _plateResult;
  bool _plateChecking = false;

  // Eligibility
  ClaimEligibility? _eligibility;
  bool _assessing = false;
  String? _assessError;
  bool _liabilityAccepted = false;

  // Details
  String? _severity;
  final _locationCtrl = TextEditingController();
  final _descriptionCtrl = TextEditingController();
  final _damageCtrl = TextEditingController();
  final _policeCtrl = TextEditingController();
  final _estimateCtrl = TextEditingController();
  final _witnessCtrl = TextEditingController();

  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _vehicleId = (widget.vehicleId?.isNotEmpty ?? false)
        ? widget.vehicleId
        : null;
  }

  @override
  void dispose() {
    _lateReasonCtrl.dispose();
    _otherPlateCtrl.dispose();
    _otherPolicyCtrl.dispose();
    _locationCtrl.dispose();
    _descriptionCtrl.dispose();
    _damageCtrl.dispose();
    _policeCtrl.dispose();
    _estimateCtrl.dispose();
    _witnessCtrl.dispose();
    super.dispose();
  }

  /// Collisions ask who else was involved; theft, fire and vandalism don't.
  bool get _asksOthers =>
      _claimType == null || _claimType == 'ACCIDENT' || _claimType == 'OTHER';

  List<String> get _flow => [
    'what',
    'scene',
    if (_asksOthers) 'others',
    'eligibility',
    'details',
    'review',
  ];

  String get _key => _flow[_step];

  bool get _thirdParty =>
      _asksOthers && (_involved == 'VEHICLE' || _involved == 'PROPERTY');

  bool get _otherVehicle => _thirdParty && _involved == 'VEHICLE';

  /// Proof the other driver is insured: active cover on NIID, or the policy
  /// number from their certificate (asked only when NIID can't answer). The
  /// server re-checks both when the claim is filed.
  bool get _otherPartyInsured =>
      _otherVehicle &&
      ((_plateResult?.found ?? false) ||
          _otherPolicyCtrl.text.trim().isNotEmpty);

  bool get _isLate =>
      DateTime.now().difference(_incidentDate).inDays > _noticeWindowDays;

  String get _typeLabel =>
      _incidentTypes
          .where((t) => t.value == _claimType)
          .map((t) => t.label)
          .firstOrNull ??
      '—';

  // ---- Scene ---------------------------------------------------------------

  Future<void> _capturePhoto() => _capture(() async {
    final x = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 70,
    );
    return x == null ? null : _Media(x.path, 'PHOTO');
  });

  Future<void> _captureVideo() => _capture(() async {
    final x = await ImagePicker().pickVideo(
      source: ImageSource.camera,
      maxDuration: const Duration(seconds: 60),
    );
    return x == null ? null : _Media(x.path, 'VIDEO');
  });

  Future<void> _pickFromGallery() async {
    if (_capturing) return;
    setState(() => _capturing = true);
    try {
      final images = await ImagePicker().pickMultiImage(imageQuality: 70);
      if (images.isNotEmpty) {
        setState(
          () => _media.addAll(images.map((x) => _Media(x.path, 'PHOTO'))),
        );
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _capture(Future<_Media?> Function() pick) async {
    if (_capturing) return;
    setState(() => _capturing = true);
    try {
      final media = await pick();
      if (media != null) setState(() => _media.add(media));
    } catch (_) {
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _incidentDate,
      firstDate: DateTime(now.year - 3),
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_incidentDate),
    );
    setState(() {
      _incidentDate = DateTime(
        picked.year,
        picked.month,
        picked.day,
        time?.hour ?? _incidentDate.hour,
        time?.minute ?? _incidentDate.minute,
      );
    });
  }

  // ---- Other vehicle -------------------------------------------------------

  Future<void> _checkPlate() async {
    final plate = _otherPlateCtrl.text.trim();
    if (plate.isEmpty || _plateChecking) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _plateChecking = true;
      _plateResult = null;
    });
    try {
      final result = await ref.read(claimRepositoryProvider).plateCheck(plate);
      if (mounted) setState(() => _plateResult = result);
    } on ApiFailure catch (f) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(f.message)));
      }
    } finally {
      if (mounted) setState(() => _plateChecking = false);
    }
  }

  // ---- Eligibility ---------------------------------------------------------

  Future<void> _assess() async {
    if (_vehicleId == null) return;
    setState(() {
      _assessing = true;
      _assessError = null;
    });
    try {
      final verdict = await ref
          .read(claimRepositoryProvider)
          .eligibility(
            vehicleId: _vehicleId!,
            thirdPartyInvolved: _thirdParty,
            fault: _thirdParty ? _fault : null,
            otherPartyInsured: _otherPartyInsured,
            claimType: _claimType,
            otherVehiclePlate:
                _otherVehicle && _otherPlateCtrl.text.trim().isNotEmpty
                ? _otherPlateCtrl.text.trim()
                : null,
          );
      if (mounted) setState(() => _eligibility = verdict);
    } on ApiFailure catch (f) {
      if (mounted) setState(() => _assessError = f.message);
    } finally {
      if (mounted) setState(() => _assessing = false);
    }
  }

  // ---- Submit --------------------------------------------------------------

  Future<void> _submit() async {
    if (_vehicleId == null || _claimType == null) return;
    setState(() {
      _submitting = true;
      _error = null;
    });

    final payload = <String, dynamic>{
      'claim_type': _claimType,
      // Full time in UTC: the server stores a timestamp, and the 30-day notice
      // window is measured from it.
      'incident_date': _incidentDate.toUtc().toIso8601String(),
      if (_isLate) 'late_notice_reason': _lateReasonCtrl.text.trim(),
      'location': _locationCtrl.text.trim().isNotEmpty
          ? _locationCtrl.text.trim()
          : (_coords ?? ''),
      if (_coords != null) 'location_coordinates': _coords,
      'description': _descriptionCtrl.text.trim(),
      if (_severity != null) 'severity': _severity,
      if (_damageCtrl.text.trim().isNotEmpty)
        'damage_description': _damageCtrl.text.trim(),
      if (_policeCtrl.text.trim().isNotEmpty)
        'police_report_number': _policeCtrl.text.trim(),
      'third_party_involved': _thirdParty,
      if (_thirdParty && _fault != null) 'fault': _fault,
      if (_otherVehicle && _otherPlateCtrl.text.trim().isNotEmpty)
        'other_vehicle_plate': _otherPlateCtrl.text.trim(),
      if (_otherVehicle && _otherPolicyCtrl.text.trim().isNotEmpty)
        'other_vehicle_details': {
          'policy_number': _otherPolicyCtrl.text.trim(),
        },
      if (_liabilityAccepted) 'liability_accepted': true,
      if (_witnessCtrl.text.trim().isNotEmpty)
        'witness_info': _witnessCtrl.text.trim(),
      if (_kobo(_estimateCtrl.text) != null)
        'estimated_cost_kobo': _kobo(_estimateCtrl.text),
    };

    try {
      final repo = ref.read(claimRepositoryProvider);
      final claim = await repo.createDraft(
        vehicleId: _vehicleId!,
        payload: payload,
      );
      // Upload the scene media captured earlier. Tagged as the claim's photos so
      // they tick that checklist item. One bad file never blocks the draft, but
      // the user is told so they can add it again on the claim page.
      var failed = 0;
      for (final m in _media) {
        try {
          await repo.uploadEvidencePath(
            claimId: claim.id,
            path: m.path,
            filename: m.path.split('/').last,
            fileType: m.type,
            docSlug: 'photos',
          );
        } catch (_) {
          failed++;
        }
      }
      ref.invalidate(claimsListProvider);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      context.pushReplacement('/more/claims/${claim.id}');
      if (failed > 0) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '$failed of ${_media.length} scene file${_media.length == 1 ? '' : 's'} didn\'t upload. '
              'Add ${failed == 1 ? 'it' : 'them'} again under Evidence & documents.',
            ),
          ),
        );
      }
    } on ClaimsUnavailable {
      if (mounted) {
        setState(() {
          _error = 'The claims feature is not available for your account yet.';
          _submitting = false;
        });
      }
    } on ApiFailure catch (f) {
      if (mounted) {
        setState(() {
          _error = f.message;
          _submitting = false;
        });
      }
    }
  }

  // ---- Navigation ----------------------------------------------------------

  bool get _canContinue {
    switch (_key) {
      case 'what':
        return _claimType != null &&
            _vehicleId != null &&
            (!_isLate || _lateReasonCtrl.text.trim().isNotEmpty);
      case 'others':
        return _involved != null && (_involved == 'NONE' || _fault != null);
      case 'eligibility':
        if (_eligibility?.requiresLiability ?? false) return _liabilityAccepted;
        return _eligibility != null && !_assessing;
      case 'details':
        return _descriptionCtrl.text.trim().isNotEmpty &&
            (_coords != null || _locationCtrl.text.trim().isNotEmpty);
      default:
        return true;
    }
  }

  void _next() {
    setState(() => _error = null);
    if (_step == _flow.length - 1) {
      _submit();
      return;
    }
    setState(() => _step++);
    if (_key == 'eligibility') _assess();
  }

  /// Anything that feeds the verdict invalidates it.
  void _changed(VoidCallback update) => setState(() {
    update();
    _eligibility = null;
    _liabilityAccepted = false;
  });

  void _back() {
    if (_step == 0) {
      context.pop();
      return;
    }
    setState(() {
      _error = null;
      _step--;
    });
  }

  // ---- Build ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final metaAsync = ref.watch(claimMetaProvider);
    // Only the staged-rollout gate blocks the whole page. Otherwise the wizard
    // opens immediately — the first steps need no reference data, so the form
    // never waits on the /claims/meta round-trip to appear.
    if (metaAsync.hasError && metaAsync.error is ClaimsUnavailable) {
      return const Scaffold(
        backgroundColor: AppColors.canvas,
        appBar: TravlaAppBar(),
        body: ClaimsComingSoon(),
      );
    }
    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: const TravlaAppBar(),
      body: Column(
        children: [
          _StepHeader(
            steps: _flow.map((k) => _titles[k]!).toList(),
            current: _step,
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                if (_error != null) ...[
                  _Banner(_error!),
                  const SizedBox(height: 14),
                ],
                ..._stepBody(metaAsync),
              ],
            ),
          ),
          _BottomBar(
            step: _step,
            total: _flow.length,
            busy: _submitting,
            canContinue: _canContinue,
            onBack: _submitting ? null : _back,
            onNext: (_submitting || !_canContinue) ? null : _next,
          ),
        ],
      ),
    );
  }

  List<Widget> _stepBody(AsyncValue<ClaimMeta> metaAsync) {
    switch (_key) {
      case 'what':
        return _whatStep();
      case 'scene':
        return _sceneStep();
      case 'others':
        return _othersStep();
      case 'eligibility':
        return _eligibilityStep();
      case 'details':
        return _detailsStep();
      default:
        return _metaGated(metaAsync, _reviewStep);
    }
  }

  /// Only the last two steps need the reference data; if it's still loading (or
  /// failed), show that inline instead of blocking the whole wizard.
  List<Widget> _metaGated(
    AsyncValue<ClaimMeta> meta,
    List<Widget> Function(ClaimMeta) body,
  ) {
    return meta.when(
      loading: () => const [
        Padding(
          padding: EdgeInsets.only(top: 40),
          child: Center(child: CircularProgressIndicator()),
        ),
      ],
      error: (error, _) => [
        ClaimErrorState(
          message: error is ApiFailure
              ? error.message
              : 'The claim form could not be loaded.',
          onRetry: () => ref.invalidate(claimMetaProvider),
        ),
      ],
      data: body,
    );
  }

  // ---- What happened -------------------------------------------------------

  List<Widget> _whatStep() {
    final garage = ref.watch(garageProvider);
    return [
      const _Label('What happened?'),
      ..._incidentTypes.map(
        (t) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _ChoiceTile(
            icon: t.icon,
            label: t.label,
            hint: t.hint,
            selected: _claimType == t.value,
            onTap: () => _changed(() => _claimType = t.value),
          ),
        ),
      ),
      const SizedBox(height: 12),
      const _Label('Vehicle involved'),
      garage.when(
        loading: () => const LinearProgressIndicator(),
        error: (_, _) => const Text(
          'Vehicles could not be loaded.',
          style: TextStyle(color: AppColors.muted),
        ),
        data: (snapshot) => _VehiclePicker(
          vehicles: snapshot.vehicles,
          value: _vehicleId,
          onChanged: (v) => _changed(() => _vehicleId = v),
        ),
      ),
      const SizedBox(height: 18),
      const _Label('When did it happen?'),
      _DateTile(
        value: _incidentDate,
        onTap: _pickDate,
        onNow: () => setState(() => _incidentDate = DateTime.now()),
      ),
      if (_isLate) ...[
        const SizedBox(height: 12),
        const Text(
          'This was more than 30 days ago. Insurers expect notice within 30 days, '
          'so say why it\'s being reported now.',
          style: TextStyle(
            color: AppColors.orangeDark,
            fontSize: 12,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _lateReasonCtrl,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Reason for the late report',
            alignLabelWithHint: true,
          ),
          onChanged: (_) => setState(() {}),
        ),
      ],
    ];
  }

  // ---- Scene ---------------------------------------------------------------

  List<Widget> _sceneStep() {
    final theft = _claimType == 'THEFT';
    return [
      _Label(theft ? 'Photos (optional)' : 'Capture the scene'),
      Text(
        theft
            ? 'There\'s no damage to show, but photos of where it was parked or older photos of the vehicle help. '
                  'You can skip this.'
            : 'Take photos and a short video now: the damage, both plates, the road and any signs. '
                  'The insurer needs photos before the claim can be submitted, and you can add more later.',
        style: const TextStyle(
          color: AppColors.muted,
          fontSize: 12.5,
          height: 1.4,
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: _CaptureButton(
              icon: Icons.photo_camera_rounded,
              label: 'Photo',
              onTap: _capturing ? null : _capturePhoto,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _CaptureButton(
              icon: Icons.videocam_rounded,
              label: 'Video',
              onTap: _capturing ? null : _captureVideo,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _CaptureButton(
              icon: Icons.photo_library_outlined,
              label: 'Gallery',
              onTap: _capturing ? null : _pickFromGallery,
            ),
          ),
        ],
      ),
      if (_media.isNotEmpty) ...[
        const SizedBox(height: 14),
        _MediaGrid(
          media: _media,
          onRemove: (i) => setState(() => _media.removeAt(i)),
        ),
      ],
    ];
  }

  // ---- Who else ------------------------------------------------------------

  List<Widget> _othersStep() {
    return [
      const _Label('Who else was involved?'),
      ..._involvement.map(
        (o) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _ChoiceTile(
            icon: o.icon,
            label: o.label,
            selected: _involved == o.value,
            onTap: () => _changed(() {
              _involved = o.value;
              if (o.value == 'NONE') _fault = null;
            }),
          ),
        ),
      ),
      if (_otherVehicle) ...[
        const SizedBox(height: 10),
        const _Label('Their plate number'),
        TextField(
          controller: _otherPlateCtrl,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _checkPlate(),
          decoration: InputDecoration(
            hintText: 'e.g. ABC123XY',
            prefixIcon: const Icon(Icons.pin_outlined),
            suffixIcon: TextButton(
              onPressed: _plateChecking ? null : _checkPlate,
              child: _plateChecking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Check cover'),
            ),
          ),
          onChanged: (_) => _changed(() => _plateResult = null),
        ),
        if (_plateResult != null) ...[
          const SizedBox(height: 12),
          _NiidCard(result: _plateResult!),
        ],
        // NIID didn't confirm cover. Let them fix a typo and re-run the check.
        if (_plateResult != null && !_plateResult!.found) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _plateChecking ? null : _checkPlate,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(46),
              foregroundColor: AppColors.forest700,
              side: const BorderSide(color: AppColors.forest700),
            ),
            icon: _plateChecking
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            label: const Text('Check again'),
          ),
          const SizedBox(height: 6),
          const Text(
            'Fix the plate above if it was mistyped, then check again.',
            style: TextStyle(color: AppColors.muted, fontSize: 11.5),
          ),
        ],
        // NIID itself is down: the policy number on their certificate (or the
        // police report) proves cover instead, and the insurer confirms it.
        if (_plateResult?.inconclusive ?? false) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _otherPolicyCtrl,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Their policy number (optional)',
              helperText:
                  'From their insurance certificate or the police report.',
              prefixIcon: Icon(Icons.description_outlined),
            ),
            onChanged: (_) => _changed(() {}),
          ),
        ],
      ],
      if (_thirdParty) ...[
        const SizedBox(height: 18),
        const _Label('Who was at fault?'),
        DropdownButtonFormField<String>(
          initialValue: _fault,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Fault',
            prefixIcon: Icon(Icons.balance_outlined),
          ),
          items: [
            DropdownMenuItem(
              value: 'OTHER',
              child: Text(
                _otherVehicle ? 'The other driver' : 'The other party',
              ),
            ),
            const DropdownMenuItem(
              value: 'SELF',
              child: Text('I was at fault'),
            ),
            const DropdownMenuItem(
              value: 'SHARED',
              child: Text('Shared fault'),
            ),
            const DropdownMenuItem(
              value: 'UNSURE',
              child: Text('Not sure yet'),
            ),
          ],
          onChanged: (v) => _changed(() => _fault = v),
        ),
        const SizedBox(height: 6),
        const Text(
          'Your answer is a statement, not the final say. The police report and the insurer decide fault.',
          style: TextStyle(
            color: AppColors.muted,
            fontSize: 11.5,
            height: 1.35,
          ),
        ),
      ],
    ];
  }

  // ---- Step 2: Eligibility -------------------------------------------------

  List<Widget> _eligibilityStep() {
    if (_assessing) {
      return const [
        Padding(
          padding: EdgeInsets.only(top: 40),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_assessError != null) {
      return [ClaimErrorState(message: _assessError!, onRetry: _assess)];
    }
    final e = _eligibility;
    if (e == null) {
      return [
        const SizedBox(height: 20),
        Center(
          child: FilledButton(
            onPressed: _assess,
            style: FilledButton.styleFrom(backgroundColor: AppColors.forest700),
            child: const Text('Check eligibility'),
          ),
        ),
      ];
    }
    return [
      _VerdictCard(eligibility: e),
      const SizedBox(height: 14),
      _CoverageRow(eligibility: e),
      if (e.requiresLiability) ...[
        const SizedBox(height: 16),
        _LiabilityCheck(
          value: _liabilityAccepted,
          onChanged: (v) => setState(() => _liabilityAccepted = v),
        ),
      ],
      if (e.isDeadEnd) ...[
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => context.go('/more'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            foregroundColor: AppColors.forest700,
            side: const BorderSide(color: AppColors.forest700),
          ),
          icon: const Icon(Icons.support_agent_rounded),
          label: const Text('Get help from support'),
        ),
        const SizedBox(height: 8),
        const Text(
          'You can still continue to keep a record of the incident.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      ],
    ];
  }

  // ---- Step 3: Details -----------------------------------------------------

  List<Widget> _detailsStep() {
    return [
      const _Label('Where did it happen?'),
      const Text(
        'Drag the map so the pin sits on the exact spot — handy when you\'re filing later. '
        'Tap the button to jump to where you are now.',
        style: TextStyle(color: AppColors.muted, fontSize: 12.5, height: 1.4),
      ),
      const SizedBox(height: 10),
      _LocationPicker(
        onChanged: (c) {
          if (c != _coords) setState(() => _coords = c);
        },
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _locationCtrl,
        decoration: InputDecoration(
          labelText: _coords == null
              ? 'Landmark or address'
              : 'Landmark or address (optional)',
          prefixIcon: const Icon(Icons.location_on_outlined),
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: _descriptionCtrl,
        maxLines: 4,
        decoration: const InputDecoration(
          labelText: 'What happened?',
          alignLabelWithHint: true,
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 14),
      DropdownButtonFormField<String>(
        initialValue: _severity,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Severity (optional)'),
        items: _severities
            .map((s) => DropdownMenuItem(value: s, child: Text(_titleCase(s))))
            .toList(),
        onChanged: (v) => setState(() => _severity = v),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: _damageCtrl,
        maxLines: 3,
        decoration: const InputDecoration(
          labelText: 'Damage description (optional)',
          alignLabelWithHint: true,
        ),
      ),
      const SizedBox(height: 18),
      const _Label('More (optional)'),
      TextField(
        controller: _policeCtrl,
        decoration: const InputDecoration(
          labelText: 'Police report number',
          helperText: 'No report yet? We can get one for you when you submit.',
        ),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: _estimateCtrl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
        ],
        decoration: const InputDecoration(labelText: 'Estimated repair cost ₦'),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: _witnessCtrl,
        maxLines: 2,
        decoration: const InputDecoration(
          labelText: 'Witness details',
          alignLabelWithHint: true,
        ),
      ),
    ];
  }

  // ---- Review --------------------------------------------------------------

  List<Widget> _reviewStep(ClaimMeta meta) {
    final hasPoliceNo = _policeCtrl.text.trim().isNotEmpty;
    return [
      _ReviewTile(label: 'Claim type', value: _typeLabel),
      _ReviewTile(label: 'When', value: _prettyDateTime(_incidentDate)),
      _ReviewTile(
        label: 'Where',
        value: _locationCtrl.text.trim().isNotEmpty
            ? _locationCtrl.text.trim()
            : (_coords ?? '—'),
      ),
      _ReviewTile(
        label: 'Scene evidence',
        value: '${_media.length} file${_media.length == 1 ? '' : 's'}',
      ),
      if (_asksOthers)
        _ReviewTile(
          label: 'Others involved',
          value: switch (_involved) {
            'VEHICLE' =>
              '${_otherPlateCtrl.text.trim().isEmpty ? 'Unknown plate' : _otherPlateCtrl.text.trim()} · '
                  '${_otherPartyInsured ? 'insured' : 'cover not confirmed'}',
            'PROPERTY' => 'Someone\'s property or a person',
            _ => 'No one else',
          },
        ),
      if (_thirdParty) _ReviewTile(label: 'Fault', value: _faultLabel(_fault)),
      if (_eligibility != null)
        _ReviewTile(label: 'Verdict', value: _eligibility!.title),
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: AppColors.forest50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.forest100),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.info_outline_rounded,
              size: 18,
              color: AppColors.forest700,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Filing saves a draft${_media.isEmpty ? '' : ' and uploads your ${_media.length} scene file${_media.length == 1 ? '' : 's'}'}. '
                'On the next screen, upload your police report${hasPoliceNo ? '' : ' if you have one'} and submit free, '
                'or submit without one and we get it for ₦${meta.policeReportFeeNaira} from your wallet.',
                style: const TextStyle(
                  color: AppColors.forest800,
                  fontSize: 11.5,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ),
    ];
  }

  int? _kobo(String raw) {
    final value = double.tryParse(raw.trim().replaceAll(',', ''));
    return value == null ? null : (value * 100).round();
  }
}

const _severities = ['minor', 'moderate', 'severe', 'critical'];

String _titleCase(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

String _faultLabel(String? f) => switch (f) {
  'SELF' => 'I was at fault',
  'OTHER' => 'The other party',
  'SHARED' => 'Shared fault',
  'UNSURE' => 'Not sure yet',
  _ => '—',
};

String _prettyDateTime(DateTime d) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  final ap = d.hour < 12 ? 'AM' : 'PM';
  return '${d.day} ${months[d.month - 1]} ${d.year}, $h:$m $ap';
}

// ===========================================================================
//  Presentational widgets
// ===========================================================================

class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.steps, required this.current});

  final List<String> steps;
  final int current;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      color: AppColors.white,
      child: Column(
        children: [
          Row(
            children: List.generate(steps.length, (i) {
              final done = i < current;
              final active = i == current;
              return Expanded(
                child: Container(
                  height: 4,
                  margin: EdgeInsets.only(right: i == steps.length - 1 ? 0 : 6),
                  decoration: BoxDecoration(
                    color: done || active
                        ? AppColors.forest700
                        : AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Step ${current + 1} of ${steps.length}',
                style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                steps[current],
                style: const TextStyle(
                  color: AppColors.ink,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.step,
    required this.total,
    required this.busy,
    required this.canContinue,
    required this.onBack,
    required this.onNext,
  });

  final int step;
  final int total;
  final bool busy;
  final bool canContinue;
  final VoidCallback? onBack;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final isLast = step == total - 1;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: const BoxDecoration(
          color: AppColors.white,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          children: [
            OutlinedButton(
              onPressed: onBack,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(96, 52),
                side: const BorderSide(color: AppColors.border),
                foregroundColor: AppColors.ink,
              ),
              child: Text(step == 0 ? 'Cancel' : 'Back'),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: onNext,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  backgroundColor: AppColors.orange,
                  disabledBackgroundColor: AppColors.orange.withValues(
                    alpha: .4,
                  ),
                ),
                child: Text(
                  busy ? 'Filing…' : (isLast ? 'File claim' : 'Continue'),
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.hint,
  });

  final IconData icon;
  final String label;
  final String? hint;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? AppColors.forest50 : AppColors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppColors.forest700 : AppColors.border,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: selected ? AppColors.forest700 : AppColors.muted,
              size: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: AppColors.ink,
                    ),
                  ),
                  if (hint != null)
                    Text(
                      hint!,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 11.5,
                      ),
                    ),
                ],
              ),
            ),
            if (selected)
              const Icon(
                Icons.check_circle_rounded,
                color: AppColors.forest700,
                size: 20,
              ),
          ],
        ),
      ),
    );
  }
}

class _CaptureButton extends StatelessWidget {
  const _CaptureButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          color: AppColors.forest50,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.forest100),
        ),
        child: Column(
          children: [
            Icon(icon, color: AppColors.forest700, size: 24),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(
                color: AppColors.forest800,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MediaGrid extends StatelessWidget {
  const _MediaGrid({required this.media, required this.onRemove});

  final List<_Media> media;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: List.generate(media.length, (i) {
        final m = media[i];
        return Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 84,
                height: 84,
                child: m.type == 'PHOTO'
                    ? Image.file(File(m.path), fit: BoxFit.cover)
                    : Container(
                        color: AppColors.forest700,
                        child: const Icon(
                          Icons.play_circle_fill_rounded,
                          color: AppColors.white,
                          size: 30,
                        ),
                      ),
              ),
            ),
            Positioned(
              top: 2,
              right: 2,
              child: GestureDetector(
                onTap: () => onRemove(i),
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        );
      }),
    );
  }
}

class _NiidCard extends StatelessWidget {
  const _NiidCard({required this.result});

  final PlateCheckResult result;

  @override
  Widget build(BuildContext context) {
    final found = result.found;
    final inconclusive = result.inconclusive;
    final Color bg;
    final Color fg;
    final IconData icon;
    final String title;
    final String subtitle;

    if (found) {
      bg = AppColors.forest50;
      fg = AppColors.forest700;
      icon = Icons.verified_user_rounded;
      final cover = result.policies.firstOrNull?.coverageLabel;
      title = 'Insured on NIID';
      subtitle = cover != null
          ? 'Cover: $cover. Your claim can be filed against their insurer.'
          : 'Active cover found. Your claim can be filed against their insurer.';
    } else if (inconclusive) {
      bg = const Color(0xFFFFF3EC);
      fg = AppColors.orangeDark;
      icon = Icons.help_outline_rounded;
      title = 'Couldn\'t confirm on NIID';
      subtitle =
          'NIID isn\'t answering right now. Try again, or add their policy number below.';
    } else if (result.expired) {
      bg = const Color(0xFFFFE3E1);
      fg = AppColors.danger;
      icon = Icons.gpp_bad_rounded;
      title = 'Their cover has expired';
      subtitle =
          'NIID has a policy for this plate, but it\'s no longer active.';
    } else {
      bg = const Color(0xFFFFE3E1);
      fg = AppColors.danger;
      icon = Icons.gpp_bad_rounded;
      title = 'No cover found on NIID';
      subtitle =
          'NIID has no active policy for this plate. Double-check the plate and try again.';
    }

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: fg, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: fg.withValues(alpha: .85),
                    fontSize: 11.5,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VerdictCard extends StatelessWidget {
  const _VerdictCard({required this.eligibility});

  final ClaimEligibility eligibility;

  @override
  Widget build(BuildContext context) {
    final ok = eligibility.canBenefit;
    final block = eligibility.isDeadEnd;
    final Color bg = block
        ? const Color(0xFFFFE3E1)
        : (ok ? AppColors.forest50 : const Color(0xFFFFF3EC));
    final Color fg = block
        ? AppColors.danger
        : (ok ? AppColors.forest700 : AppColors.orangeDark);
    final IconData icon = block
        ? Icons.report_gmailerrorred_rounded
        : (ok ? Icons.check_circle_rounded : Icons.info_outline_rounded);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: fg, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  eligibility.title,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w900,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            eligibility.message,
            style: TextStyle(
              color: fg.withValues(alpha: .9),
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverageRow extends StatelessWidget {
  const _CoverageRow({required this.eligibility});

  final ClaimEligibility eligibility;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.shield_outlined, size: 18, color: AppColors.muted),
          const SizedBox(width: 10),
          const Text(
            'Your cover',
            style: TextStyle(color: AppColors.muted, fontSize: 12.5),
          ),
          const Spacer(),
          Text(
            eligibility.hasActivePolicy
                ? eligibility.coverageLabel
                : 'No active cover',
            style: const TextStyle(
              color: AppColors.ink,
              fontWeight: FontWeight.w800,
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _LiabilityCheck extends StatelessWidget {
  const _LiabilityCheck({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: value ? AppColors.forest50 : AppColors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: value ? AppColors.forest700 : AppColors.border,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              value
                  ? Icons.check_box_rounded
                  : Icons.check_box_outline_blank_rounded,
              color: value ? AppColors.forest700 : AppColors.muted,
              size: 22,
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'I accept I was at fault. My insurer will compensate the other party — my own vehicle isn\'t covered.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: AppColors.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              label,
              style: const TextStyle(color: AppColors.muted, fontSize: 12.5),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: AppColors.ink,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Map-based location picker: a fixed centre pin with the map panning beneath
/// it, so the user drags the map to place the pin exactly — including for an
/// incident that happened earlier, elsewhere. Reports the pin as "lat,lng".
class _LocationPicker extends StatefulWidget {
  const _LocationPicker({required this.onChanged});

  final ValueChanged<String> onChanged;

  @override
  State<_LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends State<_LocationPicker> {
  static const _nigeria = LatLng(9.0820, 8.6753);
  final MapController _map = MapController();
  LatLng _center = _nigeria;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    _report(_center); // ensure a value even if location is never granted
    WidgetsBinding.instance.addPostFrameCallback((_) => _locate());
  }

  void _report(LatLng c) => widget.onChanged(
    '${c.latitude.toStringAsFixed(6)},${c.longitude.toStringAsFixed(6)}',
  );

  Future<void> _locate() async {
    setState(() => _locating = true);
    try {
      if (await Geolocator.isLocationServiceEnabled()) {
        var p = await Geolocator.checkPermission();
        if (p == LocationPermission.denied) {
          p = await Geolocator.requestPermission();
        }
        if (p == LocationPermission.always ||
            p == LocationPermission.whileInUse) {
          final pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 10),
            ),
          );
          final here = LatLng(pos.latitude, pos.longitude);
          _center = here;
          _map.move(here, 16);
          _report(here);
        }
      }
    } catch (_) {
      // Location is a convenience; the user can always drag to the spot.
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 210,
        child: Stack(
          children: [
            FlutterMap(
              mapController: _map,
              options: MapOptions(
                initialCenter: _center,
                initialZoom: 5.7,
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                ),
                onPositionChanged: (camera, hasGesture) {
                  _center = camera.center;
                  _report(_center);
                },
              ),
              children: [travlaVectorTileLayer()],
            ),
            // The pin stays fixed at the centre; the map moves under it. The
            // bottom padding lifts the tip to the exact centre point.
            const IgnorePointer(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.only(bottom: 34),
                  child: Icon(
                    Icons.location_on,
                    size: 42,
                    color: AppColors.orange,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 10,
              bottom: 10,
              child: Material(
                color: AppColors.white,
                shape: const CircleBorder(),
                elevation: 2,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _locating ? null : _locate,
                  child: Padding(
                    padding: const EdgeInsets.all(9),
                    child: _locating
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(
                            Icons.my_location_rounded,
                            size: 18,
                            color: AppColors.forest700,
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VehiclePicker extends StatelessWidget {
  const _VehiclePicker({
    required this.vehicles,
    required this.value,
    required this.onChanged,
  });

  final List<VehicleSummary> vehicles;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    if (vehicles.isEmpty) {
      return const Text(
        'Add an insured vehicle before filing a claim.',
        style: TextStyle(color: AppColors.muted),
      );
    }
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Vehicle involved',
        prefixIcon: Icon(Icons.directions_car_outlined),
      ),
      items: vehicles
          .map(
            (v) => DropdownMenuItem(
              value: v.id,
              child: Text(
                v.plateNumber?.isNotEmpty == true
                    ? '${v.displayName} · ${v.plateNumber}'
                    : v.displayName,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
      onChanged: onChanged,
    );
  }
}

class _DateTile extends StatelessWidget {
  const _DateTile({
    required this.value,
    required this.onTap,
    required this.onNow,
  });

  final DateTime value;
  final VoidCallback onTap;
  final VoidCallback onNow;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: 'Incident date & time',
          prefixIcon: const Icon(Icons.event_outlined),
          // A one-tap shortcut for "it just happened" — avoids picking the
          // date and time by hand in the heat of the moment.
          suffixIcon: TextButton.icon(
            onPressed: onNow,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.forest700,
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            icon: const Icon(Icons.bolt_rounded, size: 16),
            label: const Text(
              'Now',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 84,
            minHeight: 44,
          ),
        ),
        child: Text(
          _prettyDateTime(value),
          style: const TextStyle(
            color: AppColors.ink,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          color: AppColors.muted,
          fontSize: 10,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.1,
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: const Color(0xFFFFE3E1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: AppColors.danger),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: AppColors.danger, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

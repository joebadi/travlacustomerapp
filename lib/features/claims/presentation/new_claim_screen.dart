import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:travla_customer_app/features/claims/presentation/claim_flow_style.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/claims/data/claim_repository.dart';
import 'package:travla_customer_app/features/claims/domain/claim_models.dart';
import 'package:travla_customer_app/features/insurance/domain/insurance_models.dart';
import 'package:travla_customer_app/features/insurance/data/insurance_repository.dart';
import 'package:travla_customer_app/features/claims/presentation/claim_widgets.dart';
import 'package:travla_customer_app/features/journeys/presentation/journey_vector_map.dart';
import 'package:travla_customer_app/features/vehicles/data/garage_repository.dart';
import 'package:travla_customer_app/features/vehicles/domain/garage_snapshot.dart';

/// A locally-captured piece of scene evidence, held on-device until the draft
/// exists and it can be uploaded.
class _Media {
  const _Media(this.path, this.type); // type: PHOTO | VIDEO

  final String path;
  final String type;
}

/// Three-part incident reporting: optional plate lookup, incident capture,
/// and review with the server's coverage guidance. Evidence stays local until
/// the user explicitly saves the draft.
class NewClaimScreen extends ConsumerStatefulWidget {
  const NewClaimScreen({super.key, this.vehicleId});

  final String? vehicleId;

  @override
  ConsumerState<NewClaimScreen> createState() => _NewClaimScreenState();
}

class _NewClaimScreenState extends ConsumerState<NewClaimScreen> {
  static const _steps = ['Check cover', 'Incident', 'Review'];

  int _step = 0;
  bool _forward = true;
  int _plateVersion = 0;
  int _assessmentVersion = 0;
  String? _plateError;

  // Scene
  String? _vehicleId;
  DateTime _incidentDate = DateTime.now();
  String? _coords;
  final List<_Media> _media = [];
  bool _capturing = false;

  // Other vehicle
  bool _thirdParty = true;
  String? _fault;
  final _otherPlateCtrl = TextEditingController();
  PlateInsuranceVerification? _plateResult;
  bool _plateChecking = false;

  // Eligibility
  ClaimEligibility? _eligibility;
  bool _assessing = false;
  String? _assessError;
  bool _liabilityAccepted = false;

  // Details
  String? _claimType;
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
    _otherPlateCtrl.dispose();
    _locationCtrl.dispose();
    _descriptionCtrl.dispose();
    _damageCtrl.dispose();
    _policeCtrl.dispose();
    _estimateCtrl.dispose();
    _witnessCtrl.dispose();
    super.dispose();
  }

  bool get _otherPartyInsured => _plateResult?.found ?? false;
  bool get _plateCheckComplete =>
      _plateResult != null && !_plateResult!.inconclusive;
  String get _plate =>
      _otherPlateCtrl.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  void _invalidateAssessment() {
    _assessmentVersion++;
    _eligibility = null;
    _assessing = false;
    _assessError = null;
    _liabilityAccepted = false;
  }

  void _changeParty(bool involved) {
    if (involved == _thirdParty) return;
    setState(() {
      _thirdParty = involved;
      _plateVersion++;
      _plateChecking = false;
      _plateError = null;
      _plateResult = null;
      if (!involved) _otherPlateCtrl.clear();
      _invalidateAssessment();
    });
  }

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
      if (mounted && images.isNotEmpty) {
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
      if (mounted && media != null) setState(() => _media.add(media));
    } catch (_) {
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      builder: (context, child) =>
          Theme(data: claimFlowTheme(context), child: child!),
      initialDate: _incidentDate,
      firstDate: DateTime(now.year - 3),
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      builder: (context, child) =>
          Theme(data: claimFlowTheme(context), child: child!),
      initialTime: TimeOfDay.fromDateTime(_incidentDate),
    );
    if (!mounted) return;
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

  Future<bool> _checkPlate() async {
    final plate = _plate;
    if (plate.isEmpty || _plateChecking || !_thirdParty) return false;
    FocusScope.of(context).unfocus();
    final version = ++_plateVersion;
    setState(() {
      _plateChecking = true;
      _plateResult = null;
      _plateError = null;
      _invalidateAssessment();
    });
    try {
      final result = await ref
          .read(insuranceRepositoryProvider)
          .verifyPlate(plate);
      if (mounted &&
          version == _plateVersion &&
          plate == _plate &&
          _thirdParty) {
        setState(() => _plateResult = result);
        return !result.inconclusive;
      }
    } on ClaimsUnavailable {
      if (mounted && version == _plateVersion) {
        setState(
          () => _plateError =
              'Insurance checks are not available for your account yet. Please try again later.',
        );
      }
    } on ApiFailure catch (failure) {
      if (mounted && version == _plateVersion) {
        setState(() => _plateError = failure.message);
      }
    } finally {
      if (mounted && version == _plateVersion) {
        setState(() => _plateChecking = false);
      }
    }
    return false;
  }

  // ---- Eligibility ---------------------------------------------------------

  Future<void> _assess() async {
    if (_vehicleId == null || _claimType == null || _assessing) return;
    final version = ++_assessmentVersion;
    setState(() {
      _assessing = true;
      _assessError = null;
      _eligibility = null;
      _liabilityAccepted = false;
    });
    try {
      final verdict = await ref
          .read(claimRepositoryProvider)
          .eligibility(
            vehicleId: _vehicleId!,
            thirdPartyInvolved: _thirdParty,
            fault: _thirdParty ? _fault : null,
            otherPartyInsured: _thirdParty && _otherPartyInsured,
            claimType: _claimType,
          );
      if (mounted && version == _assessmentVersion) {
        setState(() => _eligibility = verdict);
      }
    } on ClaimsUnavailable {
      if (mounted && version == _assessmentVersion) {
        setState(
          () => _assessError = 'Claims are not available for your account yet.',
        );
      }
    } on ApiFailure catch (failure) {
      if (mounted && version == _assessmentVersion) {
        setState(() => _assessError = failure.message);
      }
    } finally {
      if (mounted && version == _assessmentVersion) {
        setState(() => _assessing = false);
      }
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
      'incident_date': _ymd(_incidentDate),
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
      if (_thirdParty && _otherPlateCtrl.text.trim().isNotEmpty)
        'other_vehicle_plate': _plate,
      if (_thirdParty) 'other_vehicle_details': _otherVehicleDetails(),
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
      // Upload the scene media captured earlier — best effort, so one bad file
      // never blocks the draft the user has already committed.
      for (final m in _media) {
        try {
          await repo.uploadEvidencePath(
            claimId: claim.id,
            path: m.path,
            filename: m.path.split('/').last,
            fileType: m.type,
          );
        } catch (_) {}
      }
      ref.invalidate(claimsListProvider);
      if (!mounted) return;
      context.pushReplacement('/more/claims/${claim.id}');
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

  Map<String, dynamic>? _otherVehicleDetails() {
    final insured = _plateResult?.found ?? false;
    final details = <String, dynamic>{
      if (insured)
        'coverage_label': _plateResult!.policies.firstOrNull?.coverageLabel,
      if (_plateResult != null) 'niid_status': _plateResult!.outcome,
    };
    return details.isEmpty ? null : details;
  }

  // ---- Navigation ----------------------------------------------------------

  bool get _canContinue {
    if (_submitting || _capturing || _plateChecking || _assessing) return false;
    if (_step == 0) return !_thirdParty || _plate.isNotEmpty;
    if (_step == 1) {
      final vehicles = ref.read(garageProvider).asData?.value.vehicles;
      return (vehicles?.any((vehicle) => vehicle.id == _vehicleId) ?? false) &&
          _claimType != null &&
          _descriptionCtrl.text.trim().isNotEmpty;
    }
    return _eligibility != null &&
        (!(_eligibility?.requiresLiability ?? false) || _liabilityAccepted);
  }

  void _goTo(int step) {
    FocusScope.of(context).unfocus();
    setState(() {
      _forward = step > _step;
      _step = step;
      _error = null;
      if (step < 2) _invalidateAssessment();
    });
  }

  Future<void> _next() async {
    if (!_canContinue) return;
    if (_step == 0 && _thirdParty && !_plateCheckComplete) {
      final checked = await _checkPlate();
      if (!mounted || !checked || _step != 0) return;
    }
    if (_step == 2) {
      _submit();
    } else {
      _goTo(_step + 1);
      if (_step == 2) _assess();
    }
  }

  void _back() {
    if (_submitting) return;
    if (_step == 0) {
      context.pop();
    } else {
      _goTo(_step - 1);
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: claimFlowTheme(context),
    child: Builder(builder: _buildFlow),
  );

  Widget _buildFlow(BuildContext context) {
    final metaAsync = ref.watch(claimMetaProvider);
    final unavailable =
        metaAsync.hasError && metaAsync.error is ClaimsUnavailable;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return PopScope(
      canPop: _step == 0 && !_submitting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_submitting) _back();
      },
      child: Scaffold(
        backgroundColor: ClaimFlowColors.canvas,
        appBar: AppBar(
          leading: IconButton(
            tooltip: _step == 0 ? 'Close claim form' : 'Previous step',
            onPressed: _submitting ? null : _back,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          title: const Text('File a claim'),
          actions: const [
            Padding(
              padding: EdgeInsets.only(right: 20),
              child: Icon(Icons.shield_outlined, size: 21),
            ),
          ],
        ),
        body: unavailable
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: _InfoCard(
                  icon: Icons.shield_outlined,
                  text:
                      'Claims are not available for your account yet. Please check back later.',
                ),
              )
            : Column(
                children: [
                  _StepHeader(steps: _steps, current: _step),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 260),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: Offset(_forward ? .04 : -.04, .015),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      ),
                      child: ListView(
                        key: ValueKey('claim-step-$_step'),
                        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        children: [
                          _FlowHeading(step: _step),
                          if (_error != null) ...[
                            _Banner(_error!),
                            const SizedBox(height: 16),
                          ],
                          ..._stepBody(metaAsync),
                        ],
                      ),
                    ),
                  ),
                  _BottomBar(
                    step: _step,
                    total: _steps.length,
                    busy:
                        _submitting ||
                        _plateChecking ||
                        (_step == 2 && _assessing),
                    busyLabel: _plateChecking
                        ? 'Checking insurance…'
                        : 'Please wait…',
                    canContinue: _canContinue,
                    onBack: _submitting ? null : _back,
                    onNext: _canContinue ? _next : null,
                  ),
                ],
              ),
      ),
    );
  }

  List<Widget> _stepBody(AsyncValue<ClaimMeta> metaAsync) => switch (_step) {
    0 => _otherVehicleStep(),
    1 => _metaGated(metaAsync, _incidentStep),
    _ => _metaGated(metaAsync, _reviewStep),
  };

  /// Only incident and review need reference data; if it's still loading (or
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

  List<Widget> _incidentStep(ClaimMeta meta) {
    final garage = ref.watch(garageProvider);
    return [
      if (_thirdParty && _plateCheckComplete) ...[
        _InfoCard(
          icon: Icons.fact_check_outlined,
          text: 'Other vehicle: $_plate · $_coverSummary',
        ),
        const SizedBox(height: 20),
      ],
      const _Label('Your vehicle'),
      garage.when(
        loading: () => const LinearProgressIndicator(),
        error: (_, _) => ClaimErrorState(
          message: 'Your vehicles could not be loaded.',
          onRetry: () => ref.invalidate(garageProvider),
        ),
        data: (snapshot) => _VehiclePicker(
          vehicles: snapshot.vehicles,
          value: _vehicleId,
          onChanged: (value) => setState(() {
            _vehicleId = value;
            _invalidateAssessment();
          }),
        ),
      ),
      const SizedBox(height: 20),
      ..._detailsStep(meta),
    ];
  }

  // ---- Step 1: Other vehicle ----------------------------------------------

  List<Widget> _otherVehicleStep() => [
    const _Label('Was another vehicle involved?'),
    Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        ChoiceChip(
          label: const Text('Another vehicle'),
          selected: _thirdParty,
          onSelected: (_) => _changeParty(true),
        ),
        ChoiceChip(
          label: const Text('Just my vehicle'),
          selected: !_thirdParty,
          onSelected: (_) => _changeParty(false),
        ),
      ],
    ),
    const SizedBox(height: 20),
    if (_thirdParty) ...[
      TextField(
        key: const ValueKey('other-plate'),
        controller: _otherPlateCtrl,
        textCapitalization: TextCapitalization.characters,
        textInputAction: TextInputAction.search,
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9 -]')),
          LengthLimitingTextInputFormatter(16),
        ],
        onSubmitted: (_) => _checkPlate(),
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: 2,
        ),
        decoration: const InputDecoration(
          labelText: 'Other vehicle’s plate',
          hintText: 'ABC 123 XY',
          prefixIcon: Icon(Icons.directions_car_outlined),
        ),
        onChanged: (_) => setState(() {
          _plateVersion++;
          _plateChecking = false;
          _plateResult = null;
          _plateError = null;
          _invalidateAssessment();
        }),
      ),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        onPressed: _plateChecking || _plate.isEmpty ? null : _checkPlate,
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        icon: _plateChecking
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.manage_search_rounded, size: 22),
        label: Text(_plateChecking ? 'Checking insurance…' : 'Check insurance'),
      ),
      if (_plateError != null) ...[
        const SizedBox(height: 12),
        _Banner(_plateError!),
      ],
      if (_plateResult != null) ...[
        const SizedBox(height: 14),
        Semantics(liveRegion: true, child: _NiidCard(result: _plateResult!)),
      ],
      const SizedBox(height: 14),
      const Text(
        'Enter their plate to continue. Add incident details will check insurance automatically if you haven’t checked it yet.',
        style: TextStyle(
          color: ClaimFlowColors.muted,
          fontSize: 12,
          height: 1.5,
        ),
      ),
    ] else
      const _InfoCard(
        icon: Icons.directions_car_outlined,
        text: 'No other vehicle to check. Continue to record what happened.',
      ),
  ];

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
            style: FilledButton.styleFrom(
              backgroundColor: ClaimFlowColors.primary,
            ),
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
            foregroundColor: ClaimFlowColors.primary,
            side: const BorderSide(color: ClaimFlowColors.primary),
          ),
          icon: const Icon(Icons.support_agent_rounded),
          label: const Text('Get help from support'),
        ),
        const SizedBox(height: 8),
        const Text(
          'You can still continue to keep a record of the incident.',
          textAlign: TextAlign.center,
          style: TextStyle(color: ClaimFlowColors.muted, fontSize: 12),
        ),
      ],
    ];
  }

  // ---- Step 3: Details -----------------------------------------------------

  List<Widget> _detailsStep(ClaimMeta meta) => [
    const _Label('What happened?'),
    DropdownButtonFormField<String>(
      key: const ValueKey('claim-type'),
      initialValue: _claimType,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Incident type'),
      items: meta.types
          .map(
            (type) =>
                DropdownMenuItem(value: type.value, child: Text(type.label)),
          )
          .toList(),
      onChanged: (value) => setState(() {
        _claimType = value;
        _invalidateAssessment();
      }),
    ),
    const SizedBox(height: 16),
    const _Label('Photos & evidence'),
    const Text(
      'Add what you have now. More evidence can be added to your draft later.',
      style: TextStyle(color: ClaimFlowColors.muted, fontSize: 12, height: 1.5),
    ),
    const SizedBox(height: 12),
    Row(
      children: [
        Expanded(
          child: _CaptureButton(
            icon: Icons.photo_camera_outlined,
            label: 'Photo',
            onTap: _capturing ? null : _capturePhoto,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _CaptureButton(
            icon: Icons.videocam_outlined,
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
        onRemove: (index) => setState(() => _media.removeAt(index)),
      ),
    ],
    const SizedBox(height: 20),
    TextField(
      key: const ValueKey('incident-description'),
      controller: _descriptionCtrl,
      minLines: 3,
      maxLines: 6,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(
        labelText: 'Tell us what happened',
        alignLabelWithHint: true,
        hintText: 'A short account of the incident and the damage.',
      ),
      onChanged: (_) => setState(() {}),
    ),
    const SizedBox(height: 16),
    _DateTile(
      value: _incidentDate,
      onTap: _pickDate,
      onNow: () => setState(() => _incidentDate = DateTime.now()),
    ),
    const SizedBox(height: 16),
    TextField(
      controller: _locationCtrl,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(
        labelText: 'Location or landmark (optional)',
        prefixIcon: Icon(Icons.location_on_outlined),
      ),
    ),
    ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 4),
      title: const Text(
        'Pin the location on a map',
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      children: [
        _LocationPicker(
          initialCoordinates: _coords,
          onChanged: (value) => _coords = value,
        ),
        const SizedBox(height: 16),
      ],
    ),
    const SizedBox(height: 18),
    ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 4),
      title: const Text(
        'Additional details',
        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
      ),
      subtitle: const Text(
        'Damage, witnesses, repair estimate and more',
        style: TextStyle(color: ClaimFlowColors.muted, fontSize: 12),
      ),
      childrenPadding: const EdgeInsets.only(bottom: 12),
      children: [
        if (_thirdParty) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _fault,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Your understanding of fault (optional)',
            ),
            items: const [
              DropdownMenuItem(value: 'OTHER', child: Text('The other party')),
              DropdownMenuItem(value: 'SELF', child: Text('I was at fault')),
              DropdownMenuItem(value: 'SHARED', child: Text('Shared fault')),
              DropdownMenuItem(value: 'UNSURE', child: Text('Not sure yet')),
            ],
            onChanged: (value) => setState(() {
              _fault = value;
              _invalidateAssessment();
            }),
          ),
        ],
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          initialValue: _severity,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Severity (optional)'),
          items: meta.severities
              .map(
                (s) => DropdownMenuItem(value: s, child: Text(_titleCase(s))),
              )
              .toList(),
          onChanged: (value) => setState(() => _severity = value),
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
        const SizedBox(height: 14),
        TextField(
          controller: _policeCtrl,
          decoration: const InputDecoration(
            labelText: 'Police report number (optional)',
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _estimateCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
          ],
          decoration: const InputDecoration(
            labelText: 'Estimated repair cost ₦ (optional)',
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _witnessCtrl,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Witness details (optional)',
            alignLabelWithHint: true,
          ),
        ),
      ],
    ),
  ];

  // ---- Step 4: Review ------------------------------------------------------

  List<Widget> _reviewStep(ClaimMeta meta) {
    final vehicle = ref
        .watch(garageProvider)
        .asData
        ?.value
        .vehicles
        .where((vehicle) => vehicle.id == _vehicleId)
        .firstOrNull;
    final typeLabel =
        meta.types
            .where((t) => t.value == _claimType)
            .map((t) => t.label)
            .firstOrNull ??
        '—';
    return [
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () => _goTo(1),
          icon: const Icon(Icons.edit_outlined, size: 16),
          label: const Text('Edit incident'),
        ),
      ),
      _ReviewTile(
        label: 'Your vehicle',
        value: vehicle == null
            ? 'Selected vehicle'
            : [vehicle.displayName, vehicle.plateNumber]
                  .whereType<String>()
                  .where((value) => value.isNotEmpty)
                  .join(' · '),
      ),
      _ReviewTile(label: 'Claim type', value: typeLabel),
      _ReviewTile(label: 'What happened', value: _descriptionCtrl.text.trim()),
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
      _ReviewTile(
        label: 'Other vehicle',
        value: !_thirdParty
            ? 'None (single vehicle)'
            : '${_otherPlateCtrl.text.trim().isEmpty ? 'Unknown plate' : _otherPlateCtrl.text.trim()} · '
                  '$_coverSummary',
      ),
      if (_thirdParty) _ReviewTile(label: 'Fault', value: _faultLabel(_fault)),
      if (_severity != null)
        _ReviewTile(label: 'Severity', value: _titleCase(_severity!)),
      if (_damageCtrl.text.trim().isNotEmpty)
        _ReviewTile(label: 'Damage', value: _damageCtrl.text.trim()),
      if (_policeCtrl.text.trim().isNotEmpty)
        _ReviewTile(label: 'Police report', value: _policeCtrl.text.trim()),
      if (_estimateCtrl.text.trim().isNotEmpty)
        _ReviewTile(
          label: 'Repair estimate',
          value: '₦${_estimateCtrl.text.trim()}',
        ),
      if (_witnessCtrl.text.trim().isNotEmpty)
        _ReviewTile(label: 'Witnesses', value: _witnessCtrl.text.trim()),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: () => _goTo(0),
          child: const Text('Edit vehicle check'),
        ),
      ),
      const SizedBox(height: 16),
      const _Label('Coverage guidance'),
      ..._eligibilityStep(),
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: ClaimFlowColors.primarySoft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: ClaimFlowColors.border),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.info_outline_rounded,
              size: 18,
              color: ClaimFlowColors.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'This saves a draft and uploads your ${_media.length} scene file${_media.length == 1 ? '' : 's'}. '
                'You pay the police-report fee (₦${meta.policeReportFeeNaira}) to submit on the next screen.',
                style: const TextStyle(
                  color: ClaimFlowColors.primaryDark,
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

  String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  int? _kobo(String raw) {
    final value = double.tryParse(raw.trim().replaceAll(',', ''));
    return value == null ? null : (value * 100).round();
  }

  String get _coverSummary {
    if (_plateResult == null) return 'Not checked';
    if (_plateResult!.found) return 'Insurance record found';
    if (_plateResult!.inconclusive) return 'Check inconclusive';
    return 'No record found';
  }
}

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

class _FlowHeading extends StatelessWidget {
  const _FlowHeading({required this.step});
  final int step;
  @override
  Widget build(BuildContext context) {
    const headings = [
      'Start with the other plate.',
      'A clear picture of the incident.',
      'Check it. Then save it.',
    ];
    const descriptions = [
      'A quick insurance lookup, before the paperwork.',
      'Just the essentials now. Add more detail when you’re ready.',
      'Review your information and coverage guidance before creating a draft.',
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            headings[step],
            style: const TextStyle(
              fontSize: 29,
              height: 1.15,
              letterSpacing: -.8,
              fontWeight: FontWeight.w800,
              color: ClaimFlowColors.ink,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            descriptions[step],
            style: const TextStyle(
              fontSize: 14,
              height: 1.6,
              color: ClaimFlowColors.muted,
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: ClaimFlowColors.primarySoft,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 22, color: ClaimFlowColors.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: ClaimFlowColors.ink,
              height: 1.5,
              fontSize: 13,
            ),
          ),
        ),
      ],
    ),
  );
}

class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.steps, required this.current});
  final List<String> steps;
  final int current;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Step ${current + 1} of ${steps.length}: ${steps[current]}',
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < steps.length; i++) ...[
            if (i != 0) const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 240),
                    height: 4,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: i <= current
                          ? ClaimFlowColors.primary
                          : ClaimFlowColors.border,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '${i + 1}  ${steps[i]}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: i == current
                          ? FontWeight.w800
                          : FontWeight.w500,
                      color: i == current
                          ? ClaimFlowColors.primary
                          : ClaimFlowColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.step,
    required this.total,
    required this.busy,
    required this.canContinue,
    required this.onBack,
    required this.onNext,
    this.busyLabel = 'Please wait…',
  });
  final int step;
  final int total;
  final bool busy;
  final String busyLabel;
  final bool canContinue;
  final VoidCallback? onBack;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final last = step == total - 1;
    return Container(
      decoration: const BoxDecoration(
        color: ClaimFlowColors.white,
        border: Border(top: BorderSide(color: ClaimFlowColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (step > 0) ...[
                    IconButton(
                      tooltip: 'Back',
                      onPressed: onBack,
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 54),
                        side: const BorderSide(color: ClaimFlowColors.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      icon: const Icon(Icons.arrow_back_rounded, size: 21),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: FilledButton(
                      onPressed: canContinue ? onNext : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (busy) ...[
                              const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Flexible(
                              child: Text(
                                busy
                                    ? busyLabel
                                    : last
                                    ? 'Save claim draft'
                                    : step == 0
                                    ? 'Add incident details'
                                    : 'Review claim',
                                textAlign: TextAlign.center,
                              ),
                            ),
                            if (!busy) ...[
                              const SizedBox(width: 10),
                              Icon(
                                last
                                    ? Icons.check_rounded
                                    : Icons.arrow_forward_rounded,
                                size: 18,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (last)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text(
                    'Draft only · submission and fee come next',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: ClaimFlowColors.muted,
                      fontSize: 11,
                      height: 1.4,
                    ),
                  ),
                ),
            ],
          ),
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
          color: ClaimFlowColors.primarySoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: ClaimFlowColors.border),
        ),
        child: Column(
          children: [
            Icon(icon, color: ClaimFlowColors.primary, size: 24),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(
                color: ClaimFlowColors.primaryDark,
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
                        color: ClaimFlowColors.primary,
                        child: const Icon(
                          Icons.play_circle_fill_rounded,
                          color: ClaimFlowColors.white,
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

  final PlateInsuranceVerification result;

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
      bg = ClaimFlowColors.primarySoft;
      fg = ClaimFlowColors.primary;
      icon = Icons.verified_user_rounded;
      final cover = result.policies.firstOrNull?.coverageLabel;
      title = 'Insurance record found';
      subtitle = cover != null
          ? 'NIID returned $cover. Eligibility will be checked separately when you review your claim.'
          : 'NIID returned an insurance record. Eligibility will be checked separately when you review your claim.';
    } else if (result.isPending) {
      bg = ClaimFlowColors.primarySoft;
      fg = ClaimFlowColors.primary;
      icon = Icons.schedule_rounded;
      title = 'Verification in progress';
      subtitle =
          'The insurance service is still checking this plate. Check again shortly for the result.';
    } else if (inconclusive) {
      bg = const Color(0xFFFFF3EC);
      fg = ClaimFlowColors.warning;
      icon = Icons.help_outline_rounded;
      title = 'Couldn\'t confirm on NIID';
      subtitle = 'The check didn\'t complete. Try again in a moment.';
    } else {
      bg = const Color(0xFFFFE3E1);
      fg = ClaimFlowColors.danger;
      icon = Icons.gpp_bad_rounded;
      title = 'No matching record found';
      subtitle =
          'Check the plate and try again. This lookup alone does not determine claim eligibility.';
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
        : (ok ? ClaimFlowColors.primarySoft : const Color(0xFFFFF3EC));
    final Color fg = block
        ? ClaimFlowColors.danger
        : (ok ? ClaimFlowColors.primary : ClaimFlowColors.warning);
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
        color: ClaimFlowColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ClaimFlowColors.border),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.shield_outlined,
            size: 18,
            color: ClaimFlowColors.muted,
          ),
          const SizedBox(width: 10),
          const Text(
            'Your cover',
            style: TextStyle(color: ClaimFlowColors.muted, fontSize: 12.5),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              eligibility.hasActivePolicy
                  ? eligibility.coverageLabel
                  : 'No active cover',
              textAlign: TextAlign.end,
              style: const TextStyle(
                color: ClaimFlowColors.ink,
                fontWeight: FontWeight.w800,
                fontSize: 12.5,
              ),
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
          color: value ? ClaimFlowColors.primarySoft : ClaimFlowColors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: value ? ClaimFlowColors.primary : ClaimFlowColors.border,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              value
                  ? Icons.check_box_rounded
                  : Icons.check_box_outline_blank_rounded,
              color: value ? ClaimFlowColors.primary : ClaimFlowColors.muted,
              size: 22,
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'I accept I was at fault. My insurer will compensate the other party — my own vehicle isn\'t covered.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: ClaimFlowColors.ink,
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
              style: const TextStyle(
                color: ClaimFlowColors.muted,
                fontSize: 12.5,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: ClaimFlowColors.ink,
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
  const _LocationPicker({required this.onChanged, this.initialCoordinates});

  final String? initialCoordinates;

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
    final values = widget.initialCoordinates?.split(',');
    if (values?.length == 2) {
      final lat = double.tryParse(values![0]);
      final lng = double.tryParse(values[1]);
      if (lat != null && lng != null) _center = LatLng(lat, lng);
    }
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
          if (!mounted) return;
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
                initialZoom: widget.initialCoordinates == null ? 5.7 : 16,
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                ),
                onPositionChanged: (camera, hasGesture) {
                  if (hasGesture) {
                    _center = camera.center;
                    _report(_center);
                  }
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
                    color: ClaimFlowColors.primary,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 10,
              bottom: 10,
              child: Material(
                color: ClaimFlowColors.white,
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
                            color: ClaimFlowColors.primary,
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
        style: TextStyle(color: ClaimFlowColors.muted),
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
              foregroundColor: ClaimFlowColors.primary,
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
            color: ClaimFlowColors.ink,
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
          color: ClaimFlowColors.muted,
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
          const Icon(
            Icons.error_outline_rounded,
            color: ClaimFlowColors.danger,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: ClaimFlowColors.danger,
                fontSize: 12.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

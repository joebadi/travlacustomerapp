import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:travla_customer_app/app/theme/app_colors.dart';
import 'package:travla_customer_app/core/auth/secure_token_store.dart';
import 'package:travla_customer_app/core/config/app_config.dart';
import 'package:travla_customer_app/core/network/api_failure.dart';
import 'package:travla_customer_app/features/journeys/data/journey_record_task_handler.dart';
import 'package:travla_customer_app/features/journeys/data/journey_repository.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';
import 'package:travla_customer_app/features/journeys/presentation/drop_road_tag_sheet.dart';
import 'package:travla_customer_app/features/journeys/presentation/journey_map_style.dart';
import 'package:travla_customer_app/features/journeys/presentation/journey_vector_map.dart';
import 'package:travla_customer_app/features/journeys/presentation/road_tag_sheet.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Whether a journey recording is live in the background service — used to
/// offer "return to recording" after the app was closed or navigated away.
Future<bool> isJourneyRecordingActive() async {
  try {
    if (!await FlutterForegroundTask.isRunningService) return false;
    final id = await FlutterForegroundTask.getData<String>(
      key: kJourneyActiveId,
    );
    return id != null && id.isNotEmpty;
  } catch (_) {
    return false;
  }
}

enum _Follow { free, follow, headingUp }

/// The animated head of the trail: where the puck is drawn this frame.
class _Head {
  const _Head(this.point, this.bearing);
  final LatLng point;
  final double? bearing;
}

class RecordJourneyScreen extends ConsumerStatefulWidget {
  const RecordJourneyScreen({
    super.key,
    this.initialTitle,
    this.initialMode = 'DRIVING',
    this.initialVehicleId,
  });

  final String? initialTitle;
  final String initialMode;
  final String? initialVehicleId;

  @override
  ConsumerState<RecordJourneyScreen> createState() =>
      _RecordJourneyScreenState();
}

class _RecordJourneyScreenState extends ConsumerState<RecordJourneyScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _mapController = MapController();
  bool _mapReady = false;

  late final TextEditingController _titleCtrl;
  late String _mode;
  String? _vehicleId;

  bool _recording = false;
  bool _busy = false;
  String? _error;

  String? _journeyId;
  Timer? _ticker;
  DateTime? _startedAt;
  int _elapsed = 0;

  // Recording runs in a foreground-service isolate (journey_record_task_handler)
  // which owns the trail; this screen renders what it streams and re-syncs a
  // full snapshot whenever it (re)attaches — e.g. after the camera was opened
  // to photograph a pothole, or the app was backgrounded.
  final List<LatLng> _trail = [];
  final List<NearbyRoadReport> _pins = [];
  double _distanceM = 0;
  double? _speed;
  double? _accuracy;
  bool _moving = false;
  DateTime? _lastAcceptedAt;
  DateTime? _lastFixAt;

  // Smooth follow: each fix glides the puck (and camera) from where it is now
  // to the new position over roughly the fix interval, instead of jumping.
  late final AnimationController _glide;
  final ValueNotifier<_Head?> _head = ValueNotifier(null);
  LatLng? _from;
  LatLng? _to;
  double? _fromBearing;
  double? _toBearing;

  _Follow _follow = _Follow.follow;

  // Zooming in or out keeps you centred; only a pan hands the camera to the
  // user, and it comes back by itself after a few seconds of not touching.
  double? _lastZoom;
  _Follow _followBeforeFree = _Follow.follow;
  Timer? _recenterTimer;
  static const _recenterAfter = Duration(seconds: 8);

  // Pause: the service stops taking GPS, paused time is left off the clock,
  // and recording resumes as a new segment (the gap is drawn dashed and not
  // counted towards distance).
  bool _paused = false;
  int? _pausedAtMs;
  int _pausedMs = 0;
  final Set<int> _breaks = {};

  Completer<Map<dynamic, dynamic>>? _snapshotWaiter;
  Completer<bool>? _flushWaiter;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _titleCtrl = TextEditingController(
      text: widget.initialTitle?.trim().isNotEmpty == true
          ? widget.initialTitle!.trim()
          : 'Journey ${now.day}/${now.month}',
    );
    _mode =
        transportModeOptions.any((option) => option.value == widget.initialMode)
        ? widget.initialMode
        : 'DRIVING';
    _vehicleId = widget.initialVehicleId;
    _glide = AnimationController(vsync: this)..addListener(_onGlide);
    WidgetsBinding.instance.addObserver(this);
    FlutterForegroundTask.addTaskDataCallback(_onServiceData);
    WakelockPlus.enable();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _start();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FlutterForegroundTask.removeTaskDataCallback(_onServiceData);
    WakelockPlus.disable();
    _ticker?.cancel();
    _recenterTimer?.cancel();
    _glide.dispose();
    _head.dispose();
    // Deliberately NOT stopping the service here: if this screen is torn down
    // while recording (a notification deep link, the OS recreating the app
    // after the camera), the journey keeps recording and can be re-opened.
    _titleCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the camera / background: pull the full trail so nothing
    // recorded meanwhile is missing from the map.
    if (state == AppLifecycleState.resumed && _recording) {
      FlutterForegroundTask.sendDataToTask({'cmd': kJourneyCmdSnapshot});
    }
  }

  Future<bool> _ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      setState(() => _error = 'Turn on location (GPS), then try again.');
      return false;
    }
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) {
      p = await Geolocator.requestPermission();
    }
    if (p == LocationPermission.denied ||
        p == LocationPermission.deniedForever) {
      setState(
        () => _error = 'Location permission is required to record a journey.',
      );
      return false;
    }
    return true;
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await _ensurePermission()) return;

      // A recording already live in the background? Re-attach to it.
      if (await _tryAttach()) return;
      if (await FlutterForegroundTask.isRunningService) {
        throw const ApiFailure(
          'Live vehicle tracking is using GPS right now. Stop it from the '
          "vehicle's Tracking tab, then start your journey.",
        );
      }

      final id = await ref
          .read(journeyRepositoryProvider)
          .create(
            title: _titleCtrl.text,
            transportMode: _mode,
            vehicleId: _vehicleId,
          );
      if (id.isEmpty) {
        throw const ApiFailure('The journey could not be started.');
      }
      _journeyId = id;
      _startedAt = DateTime.now();
      // Seed the camera on the user's current spot so recording opens centred
      // on them before the first service fix lands.
      final seed = await _quickFix();
      if (seed != null) _head.value = _Head(seed, null);
      await _startRecordingService(id);
      _beginTicker();
      setState(() => _recording = true);
    } on ApiFailure catch (f) {
      setState(() => _error = f.message);
    } catch (e) {
      setState(() => _error = 'Could not start recording: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Re-attaches to a recording that is still running in the service.
  Future<bool> _tryAttach() async {
    if (!await isJourneyRecordingActive()) return false;
    final id = await FlutterForegroundTask.getData<String>(
      key: kJourneyActiveId,
    );
    final snapshot = await _requestSnapshot();
    if (snapshot == null || snapshot['journey_id']?.toString() != id) {
      // Stale marker from a recording that died — clear it and start fresh.
      await _clearActiveKeys();
      return false;
    }
    _journeyId = id;
    final title = await FlutterForegroundTask.getData<String>(
      key: kJourneyActiveTitle,
    );
    if (title != null && title.isNotEmpty) _titleCtrl.text = title;
    _mode =
        await FlutterForegroundTask.getData<String>(
          key: kJourneyTransportMode,
        ) ??
        _mode;
    final startedMs = await FlutterForegroundTask.getData<int>(
      key: kJourneyStartedAt,
    );
    _startedAt = startedMs != null
        ? DateTime.fromMillisecondsSinceEpoch(startedMs)
        : DateTime.now();
    _applySnapshot(snapshot);
    if (_trail.isNotEmpty) _head.value = _Head(_trail.last, null);
    _beginTicker();
    unawaited(_loadPins());
    setState(() => _recording = true);
    return true;
  }

  /// Pins already dropped on this journey (after re-attaching).
  Future<void> _loadPins() async {
    final id = _journeyId;
    if (id == null) return;
    try {
      final journey = await ref.read(journeyRepositoryProvider).show(id);
      if (!mounted) return;
      setState(() {
        for (final pin in journey.roadReports) {
          if (!_pins.any((p) => p.id == pin.id)) _pins.add(pin);
        }
      });
    } catch (_) {
      // Pins are a nice-to-have on the live map.
    }
  }

  Future<Map<dynamic, dynamic>?> _requestSnapshot() async {
    final waiter = Completer<Map<dynamic, dynamic>>();
    _snapshotWaiter = waiter;
    FlutterForegroundTask.sendDataToTask({'cmd': kJourneyCmdSnapshot});
    try {
      return await waiter.future.timeout(const Duration(seconds: 3));
    } catch (_) {
      return null;
    } finally {
      _snapshotWaiter = null;
    }
  }

  void _applySnapshot(Map<dynamic, dynamic> data) {
    final raw = data['trail'];
    if (raw is List) {
      _trail
        ..clear()
        ..addAll(
          raw
              .whereType<List>()
              .where((e) => e.length >= 2)
              .map(
                (e) =>
                    LatLng((e[0] as num).toDouble(), (e[1] as num).toDouble()),
              ),
        );
    }
    final breaks = data['breaks'];
    if (breaks is List) {
      _breaks
        ..clear()
        ..addAll(breaks.whereType<num>().map((e) => e.toInt()));
    }
    _distanceM = (data['distance_m'] as num?)?.toDouble() ?? _distanceM;
    _applyPauseState(data);
  }

  void _applyPauseState(Map<dynamic, dynamic> data) {
    if (!data.containsKey('paused')) return;
    _paused = data['paused'] == true;
    _pausedAtMs = (data['paused_at'] as num?)?.toInt();
    _pausedMs = (data['paused_ms'] as num?)?.toInt() ?? _pausedMs;
    _elapsed = _movingSeconds;
  }

  /// Time on the move: wall-clock since start minus every pause.
  int get _movingSeconds {
    final started = _startedAt;
    if (started == null) return 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var ms = nowMs - started.millisecondsSinceEpoch - _pausedMs;
    final at = _pausedAtMs;
    if (at != null) ms -= nowMs - at;
    return math.max(0, ms ~/ 1000);
  }

  void _togglePause() {
    if (_busy || !_recording) return;
    final pausing = !_paused;
    final now = DateTime.now().millisecondsSinceEpoch;
    HapticFeedback.mediumImpact();
    _glide.stop();
    setState(() {
      if (pausing) {
        _paused = true;
        _pausedAtMs = now;
        _moving = false;
        _speed = null;
      } else {
        final at = _pausedAtMs;
        if (at != null) _pausedMs += now - at;
        _paused = false;
        _pausedAtMs = null;
        // Fresh GPS hint until the restarted stream delivers.
        _lastFixAt = null;
        _lastAcceptedAt = null;
      }
      _elapsed = _movingSeconds;
    });
    // The service confirms with a 'state' message (authoritative totals).
    FlutterForegroundTask.sendDataToTask({
      'cmd': pausing ? kJourneyCmdPause : kJourneyCmdResume,
    });
  }

  void _beginTicker() {
    _ticker?.cancel();
    void tick() {
      final started = _startedAt;
      if (mounted && started != null) {
        setState(() => _elapsed = _movingSeconds);
      }
    }

    tick();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  /// A fast best-effort current position for seeding the camera at start —
  /// last-known first (instant), then a short live read.
  Future<LatLng?> _quickFix() async {
    try {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) return LatLng(last.latitude, last.longitude);
    } catch (_) {}
    try {
      final now = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
      return LatLng(now.latitude, now.longitude);
    } catch (_) {
      return null;
    }
  }

  /// Locate button: free → follow (north up) → heading-up → follow …
  void _cycleFollow() {
    _recenterTimer?.cancel();
    final head = _head.value;
    setState(() {
      _follow = switch (_follow) {
        _Follow.free => _followBeforeFree,
        _Follow.follow => _Follow.headingUp,
        _Follow.headingUp => _Follow.follow,
      };
    });
    if (!_mapReady || head == null) return;
    final zoom = math.max(_mapController.camera.zoom, 15.5);
    if (_follow == _Follow.follow) {
      _mapController.moveAndRotate(head.point, zoom, 0);
    } else {
      _mapController.moveAndRotate(head.point, zoom, -(head.bearing ?? 0));
    }
  }

  /// Map camera moved. Zoom gestures keep the puck centred (follow survives);
  /// a pan hands the camera over and schedules an automatic re-centre.
  void _onMapMoved(MapCamera camera, bool hasGesture) {
    final last = _lastZoom;
    final zoomed = last != null && (camera.zoom - last).abs() > 1e-6;
    _lastZoom = camera.zoom;
    if (!hasGesture) return;
    if (_follow != _Follow.free) {
      final head = _head.value;
      if (zoomed && head != null) {
        _mapController.moveAndRotate(head.point, camera.zoom, camera.rotation);
        return;
      }
      _followBeforeFree = _follow;
      setState(() => _follow = _Follow.free);
    }
    _recenterTimer?.cancel();
    _recenterTimer = Timer(_recenterAfter, () {
      if (mounted && _follow == _Follow.free) _recenter();
    });
  }

  /// Back to following, at the current zoom.
  void _recenter() {
    _recenterTimer?.cancel();
    final head = _head.value;
    setState(() => _follow = _followBeforeFree);
    if (!_mapReady || head == null) return;
    final rotation = _follow == _Follow.headingUp ? -(head.bearing ?? 0) : 0.0;
    _mapController.moveAndRotate(
      head.point,
      _mapController.camera.zoom,
      rotation,
    );
  }

  /// Start the foreground recording service, handing it the points endpoint +
  /// bearer token so its isolate can upload while the app is backgrounded.
  Future<void> _startRecordingService(String journeyId) async {
    await FlutterForegroundTask.requestNotificationPermission();
    final token = await SecureTokenStore(const FlutterSecureStorage()).read();

    await FlutterForegroundTask.saveData(
      key: kJourneyPointsUrl,
      value: '${AppConfig.apiBaseUrl}/journeys/$journeyId/points',
    );
    await FlutterForegroundTask.saveData(
      key: kJourneyBearer,
      value: token ?? '',
    );
    await FlutterForegroundTask.saveData(
      key: kJourneyAppType,
      value: AppConfig.appType,
    );
    await FlutterForegroundTask.saveData(
      key: kJourneyTransportMode,
      value: _mode,
    );
    await FlutterForegroundTask.saveData(
      key: kJourneyActiveId,
      value: journeyId,
    );
    await FlutterForegroundTask.saveData(
      key: kJourneyActiveTitle,
      value: _titleCtrl.text,
    );
    await FlutterForegroundTask.saveData(
      key: kJourneyStartedAt,
      value: _startedAt!.millisecondsSinceEpoch,
    );

    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'travla_journeys',
        channelName: 'Journey recording',
        channelDescription: 'Shown while a journey is being recorded.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        // GPS arrives on a continuous stream; this beat only drives the
        // watchdog, notification text and upload flushing.
        eventAction: ForegroundTaskEventAction.repeat(3000),
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );

    final result = await FlutterForegroundTask.startService(
      serviceTypes: [ForegroundServiceTypes.location],
      notificationTitle: 'Recording journey',
      notificationText: '0.00 km',
      notificationButtons: const [kJourneyPauseButton],
      callback: journeyRecordCallback,
    );
    if (result is ServiceRequestFailure) {
      await _clearActiveKeys();
      throw ApiFailure('Could not start recording: ${result.error}');
    }
  }

  Future<void> _clearActiveKeys() async {
    for (final key in [
      kJourneyActiveId,
      kJourneyActiveTitle,
      kJourneyStartedAt,
      kJourneyPausedAt,
      kJourneyPausedMs,
    ]) {
      try {
        await FlutterForegroundTask.removeData(key: key);
      } catch (_) {}
    }
  }

  /// Ask the service to upload everything it holds, then stop it.
  Future<void> _stopRecordingService() async {
    if (_recording) {
      final waiter = Completer<bool>();
      _flushWaiter = waiter;
      FlutterForegroundTask.sendDataToTask({'cmd': kJourneyCmdFlush});
      try {
        await waiter.future.timeout(const Duration(seconds: 8));
      } catch (_) {
        // Offline — the service's own final flush still gets a chance.
      } finally {
        _flushWaiter = null;
      }
    }
    _recording = false;
    await _clearActiveKeys();
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {
      // Already stopped — nothing to do.
    }
  }

  /// Everything streamed from the recording isolate.
  void _onServiceData(Object data) {
    if (data is! Map || !mounted) return;
    switch (data['type']) {
      case 'snapshot':
        final waiter = _snapshotWaiter;
        if (waiter != null && !waiter.isCompleted) {
          waiter.complete(data);
        } else if (_recording && data['journey_id']?.toString() == _journeyId) {
          setState(() => _applySnapshot(data));
        }
        return;
      case 'state':
        if (_recording) setState(() => _applyPauseState(data));
        return;
      case 'flushed':
        final waiter = _flushWaiter;
        if (waiter != null && !waiter.isCompleted) {
          waiter.complete(data['ok'] == true);
        }
        return;
    }
    if (!_recording) return;
    _onFix(data);
  }

  void _onFix(Map<dynamic, dynamic> data) {
    if (_paused) return; // a fix that was in flight as we paused
    final now = DateTime.now();
    final decision = data['decision']?.toString();
    _lastFixAt = now;
    if (decision == 'rejected') {
      // Too inaccurate to trust — keep the puck where it is.
      setState(() => _accuracy = (data['accuracy'] as num?)?.toDouble());
      return;
    }
    final lat = (data['lat'] as num?)?.toDouble();
    final lng = (data['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return;
    final anchor = LatLng(lat, lng);
    final moving = data['moving'] == true;
    _lastAcceptedAt = now;

    if (decision == 'moved') {
      if (data['segment_start'] == true && _trail.isNotEmpty) {
        _breaks.add(_trail.length);
      }
      _trail.add(anchor);
      // The service is the source of truth — if we missed fixes while
      // paused, re-sync the whole trail.
      final serverCount = (data['points'] as num?)?.toInt();
      if (serverCount != null && serverCount != _trail.length) {
        FlutterForegroundTask.sendDataToTask({'cmd': kJourneyCmdSnapshot});
      }
    }

    // While rolling, show the raw fix (the filter's anchor lags behind real
    // movement by up to its gate); while parked, the steady anchor.
    final rawLat = (data['raw_lat'] as num?)?.toDouble();
    final rawLng = (data['raw_lng'] as num?)?.toDouble();
    final display = moving && rawLat != null && rawLng != null
        ? LatLng(rawLat, rawLng)
        : anchor;

    final speedMps = (data['speed_mps'] as num?)?.toDouble() ?? -1;
    final heading = (data['heading'] as num?)?.toDouble() ?? -1;
    final current = _head.value;
    double? bearing = current?.bearing;
    if (speedMps >= 1.5 && heading >= 0) {
      bearing = heading;
    } else if (current != null &&
        const Distance().as(LengthUnit.Meter, current.point, display) > 4) {
      bearing = bearingBetween(current.point, display);
    }

    setState(() {
      _distanceM = (data['distance_m'] as num?)?.toDouble() ?? _distanceM;
      _speed = (data['speed_kmh'] as num?)?.toDouble();
      _accuracy = (data['accuracy'] as num?)?.toDouble();
      _moving = moving;
    });
    _glideTo(display, bearing);
  }

  void _glideTo(LatLng target, double? bearing) {
    final current = _head.value;
    if (current == null) {
      _head.value = _Head(target, bearing);
      _followCamera(target, bearing);
      return;
    }
    _from = current.point;
    _fromBearing = current.bearing ?? bearing;
    _to = target;
    _toBearing = bearing;
    // ~1 s between fixes; glide a touch shorter so we arrive before the next.
    _glide.duration = const Duration(milliseconds: 900);
    _glide.forward(from: 0);
  }

  void _onGlide() {
    final from = _from, to = _to;
    if (from == null || to == null) return;
    final t = Curves.easeOut.transform(_glide.value);
    final point = LatLng(
      from.latitude + (to.latitude - from.latitude) * t,
      from.longitude + (to.longitude - from.longitude) * t,
    );
    final fb = _fromBearing, tb = _toBearing;
    final bearing = fb == null || tb == null
        ? (tb ?? fb)
        : lerpBearing(fb, tb, t);
    _head.value = _Head(point, bearing);
    _followCamera(point, bearing);
  }

  void _followCamera(LatLng point, double? bearing) {
    if (!_mapReady || _follow == _Follow.free) return;
    final zoom = _mapController.camera.zoom;
    if (_follow == _Follow.headingUp && bearing != null) {
      _mapController.moveAndRotate(point, zoom, -bearing);
    } else {
      _mapController.move(point, zoom);
    }
  }

  /// A journey worth saving needs at least two recorded points *and* enough
  /// real ground covered — separates "I actually went somewhere" from "I
  /// stood still and GPS jittered".
  double get _minSaveDistanceM {
    if (_mode == 'WALKING') return 8;
    if (_mode == 'OTHER') return 12;
    return 25;
  }

  bool get _hasRealTrail =>
      _trail.length >= 2 && _distanceM >= _minSaveDistanceM;

  /// What the HUD should say about GPS / movement, or null when all is well.
  String? get _gpsHint {
    if (_paused) return null;
    final now = DateTime.now();
    if (_lastFixAt == null) return 'Getting a GPS fix…';
    final accepted = _lastAcceptedAt;
    if (accepted == null || now.difference(accepted).inSeconds >= 8) {
      return 'Weak GPS signal — keep the phone where it can see the sky';
    }
    if (_moving || _hasRealTrail) return null;
    return _mode == 'WALKING'
        ? 'Walk a little to build your trail…'
        : 'Waiting for movement…';
  }

  /// The "Stop & save" button. Saves when there's a real trail; otherwise
  /// there's nothing to save, so we offer to discard or keep recording.
  Future<void> _stop() async {
    if (_busy) return;
    if (_hasRealTrail) {
      final save = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Finish this journey?'),
          content: Text(
            '${(_distanceM / 1000).toStringAsFixed(2)} km in '
            '${_hms(_elapsed)}. It will be saved to My journeys.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(c).pop(false),
              child: Text(_paused ? 'Stay paused' : 'Keep recording'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.forest700,
              ),
              onPressed: () => Navigator.of(c).pop(true),
              child: const Text('Finish & save'),
            ),
          ],
        ),
      );
      if (save == true) await _saveAndLeave();
      return;
    }
    final action = await _askNoMovement();
    if (action == 'discard') await _discardAndLeave();
  }

  /// Road modes get their trace snapped to the road network on save.
  static const _roadModes = {'DRIVING', 'BUS', 'MOTORCYCLE'};

  Future<void> _saveAndLeave() async {
    setState(() => _busy = true);
    _ticker?.cancel();
    await _stopRecordingService();
    final id = _journeyId;
    // Snap to roads before showing the result, so the saved journey opens
    // already road-matched. Best-effort — the raw trail stands if it fails.
    if (id != null && id.isNotEmpty && _roadModes.contains(_mode)) {
      try {
        await ref.read(journeyRepositoryProvider).match(id);
      } catch (_) {
        // Keep the raw trail if matching is unavailable/offline.
      }
    }
    ref.invalidate(journeysProvider);
    if (id != null) ref.invalidate(journeyProvider(id));
    if (!mounted) return;
    if (id != null && id.isNotEmpty) {
      context.pushReplacement('/journeys/$id');
    } else {
      context.pop();
    }
  }

  /// Cancel recording and remove the draft journey created at start, so we
  /// never leave an empty, unopenable journey behind.
  Future<void> _discardAndLeave() async {
    setState(() => _busy = true);
    _ticker?.cancel();
    await _stopRecordingService();
    final id = _journeyId;
    if (id != null && id.isNotEmpty) {
      try {
        await ref.read(journeyRepositoryProvider).delete(id);
      } catch (_) {
        // Best-effort cleanup — a leftover empty draft is filtered from the
        // list anyway.
      }
    }
    ref.invalidate(journeysProvider);
    if (mounted) context.pop();
  }

  /// Returns 'discard', 'keep', or null (dismissed).
  Future<String?> _askNoMovement() {
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('No movement recorded'),
        content: const Text(
          "We haven't detected any real movement yet, so there's nothing to "
          'save. Keep recording once you start moving, or discard this journey.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(c).pop('keep'),
            child: const Text('Keep recording'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(c).pop('discard'),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
  }

  /// Handles hardware-back / swipe-back while the screen is up, so exiting
  /// never silently drops a real trail or leaves an empty draft behind.
  Future<void> _onPopInvoked(bool didPop) async {
    if (didPop || _busy) return;
    if (!_recording) {
      // Still connecting or errored — bin any draft that was created.
      await _discardAndLeave();
      return;
    }
    if (_hasRealTrail) {
      final action = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Finish this journey?'),
          content: const Text(
            'Save what you have recorded so far, or keep going.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(c).pop('keep'),
              child: const Text('Keep recording'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(c).pop('save'),
              child: const Text('Save & exit'),
            ),
          ],
        ),
      );
      if (action == 'save') await _saveAndLeave();
      return;
    }
    final action = await _askNoMovement();
    if (action == 'discard') await _discardAndLeave();
  }

  /// Drop a road-report tag (photo/audio/video) at the current position. The
  /// recording carries on in the service while the sheet / camera is open.
  void _dropTag() {
    final at = _head.value?.point;
    if (at == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Waiting for your GPS position…')),
        );
      return;
    }
    showDropRoadTagSheet(
      context,
      position: at,
      journeyId: _journeyId,
      onDropped: (pin) {
        if (mounted) setState(() => _pins.add(pin));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) => _onPopInvoked(didPop),
      child: !_recording
          ? _startingView()
          : Scaffold(
              backgroundColor: AppColors.canvas,
              appBar: AppBar(
                title: Text(
                  _titleCtrl.text.trim().isEmpty
                      ? 'Recording…'
                      : _titleCtrl.text.trim(),
                  overflow: TextOverflow.ellipsis,
                ),
                actions: [
                  Padding(
                    padding: const EdgeInsets.only(right: 14),
                    child: _paused ? const _PausedChip() : const _RecDot(),
                  ),
                ],
              ),
              body: _recordingView(),
            ),
    );
  }

  Widget _startingView() {
    return Scaffold(
      backgroundColor: AppColors.forest950,
      body: Stack(
        fit: StackFit.expand,
        children: [
          FlutterMap(
            options: const MapOptions(
              initialCenter: LatLng(9.0820, 8.6753),
              initialZoom: 5.7,
            ),
            children: [travlaVectorTileLayer()],
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.forest950.withValues(alpha: .22),
            ),
          ),
          Center(
            child: Container(
              width: math.min(MediaQuery.sizeOf(context).width - 32, 360),
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xE805100C),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppColors.forest600),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 30,
                    offset: Offset(0, 14),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_error == null)
                    const SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                        color: Color(0xFF6DE4B0),
                        strokeWidth: 2.4,
                      ),
                    )
                  else
                    const Icon(
                      Icons.location_off_rounded,
                      color: AppColors.orange,
                      size: 30,
                    ),
                  const SizedBox(height: 14),
                  Text(
                    _error == null
                        ? 'Preparing your journey'
                        : 'Journey not started',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    _error ?? 'Connecting to GPS and preparing live recording…',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFB8CEC5),
                      fontSize: 12.5,
                      height: 1.45,
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 17),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => context.pop(),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(
                                color: AppColors.forest600,
                              ),
                            ),
                            child: const Text('Back'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            onPressed: _start,
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.orange,
                            ),
                            child: const Text('Try again'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _recordingView() {
    final center =
        _head.value?.point ??
        (_trail.isNotEmpty ? _trail.last : const LatLng(9.0820, 8.6753));
    final hint = _gpsHint;
    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: center,
            initialZoom: 16,
            maxZoom: 19,
            onMapReady: () => _mapReady = true,
            // While following, pinch zooms about the puck (no pinch-pan or
            // twist), so zooming never knocks you off centre; a one-finger
            // pan still lets you look around (see _onMapMoved).
            interactionOptions: InteractionOptions(
              flags: _follow == _Follow.free
                  ? InteractiveFlag.all
                  : InteractiveFlag.all &
                        ~InteractiveFlag.pinchMove &
                        ~InteractiveFlag.rotate,
            ),
            onPositionChanged: _onMapMoved,
          ),
          children: [
            travlaVectorTileLayer(),
            PolylineLayer(
              polylines: segmentedTrailPolylines(List.of(_trail), _breaks),
            ),
            if (_trail.isNotEmpty)
              MarkerLayer(
                markers: [journeyEndpointMarker(_trail.first, start: true)],
              ),
            // The live head: the line from the last recorded point to the
            // gliding puck, the accuracy halo and the puck itself.
            ValueListenableBuilder<_Head?>(
              valueListenable: _head,
              builder: (context, head, _) {
                if (head == null) return const SizedBox.shrink();
                final acc = _accuracy;
                return Stack(
                  children: [
                    if (_moving && !_paused && _trail.isNotEmpty)
                      PolylineLayer(
                        polylines: trailPolylines([_trail.last, head.point]),
                      ),
                    if (!_paused && acc != null && acc > 8 && acc < 80)
                      CircleLayer(
                        circles: [
                          CircleMarker(
                            point: head.point,
                            radius: acc,
                            useRadiusInMeter: true,
                            color: JourneyMapStyle.live.withValues(alpha: .10),
                            borderColor: JourneyMapStyle.live.withValues(
                              alpha: .25,
                            ),
                            borderStrokeWidth: 1,
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: head.point,
                          width: 30,
                          height: 30,
                          child: LivePuck(
                            bearing: _paused ? null : head.bearing,
                            color: _paused
                                ? const Color(0xFF8A9590)
                                : JourneyMapStyle.live,
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
            if (_pins.isNotEmpty)
              MarkerLayer(
                markers: [
                  for (final pin in _pins)
                    roadPinMarker(
                      pin,
                      onTap: () => showRoadTagSheet(context, report: pin),
                    ),
                ],
              ),
          ],
        ),
        Positioned(
          top: 12,
          left: 12,
          right: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .12),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    _liveStat((_distanceM / 1000).toStringAsFixed(2), 'km'),
                    _div(),
                    _liveStat(_hms(_elapsed), 'time'),
                    _div(),
                    _liveStat(
                      _speed != null ? '${_speed!.round()}' : '—',
                      'km/h',
                    ),
                    if (_pins.isNotEmpty) ...[
                      _div(),
                      _liveStat(
                        '${_pins.length}',
                        _pins.length == 1 ? 'pin' : 'pins',
                      ),
                    ],
                  ],
                ),
                if (_paused) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF4DB),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.pause_circle_filled_rounded,
                          size: 16,
                          color: Color(0xFFB7791F),
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Paused — your trail and time are on hold. '
                            'Tap Resume to carry on.',
                            style: TextStyle(
                              color: Color(0xFF7A4E0B),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (hint != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.forest600,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          hint,
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        // Locate / follow-mode button, above the dock.
        Positioned(
          right: 16,
          bottom: _dockInset + _dockHeight + 14,
          child: FloatingActionButton.small(
            heroTag: 'record-locate',
            tooltip: switch (_follow) {
              _Follow.free => 'Re-centre',
              _Follow.follow => 'Face my direction',
              _Follow.headingUp => 'North up',
            },
            elevation: 3,
            backgroundColor: AppColors.white,
            foregroundColor: _follow == _Follow.free
                ? AppColors.ink
                : JourneyMapStyle.live,
            onPressed: _cycleFollow,
            child: Icon(switch (_follow) {
              _Follow.free => Icons.my_location_rounded,
              _Follow.follow => Icons.gps_fixed_rounded,
              _Follow.headingUp => Icons.navigation_rounded,
            }),
          ),
        ),
        // Looking around? A clear way back (it also happens by itself).
        if (_follow == _Follow.free)
          Positioned(
            left: 0,
            right: 0,
            bottom: _dockInset + _dockHeight + 18,
            child: Center(
              child: Material(
                color: AppColors.ink,
                shape: const StadiumBorder(),
                elevation: 3,
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: _recenter,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.navigation_rounded,
                          size: 15,
                          color: Colors.white,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Re-centre',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        Positioned(
          left: 16,
          right: 16,
          bottom: _dockInset,
          child: _controlDock(),
        ),
      ],
    );
  }

  /// Dock sits 16 px above the system gesture bar / nav buttons.
  double get _dockInset => 16 + MediaQuery.paddingOf(context).bottom;

  /// Approximate dock height, for placing controls just above it.
  static const double _dockHeight = 106;

  /// Drop pin · Pause/Resume · Finish — the one place recording is driven
  /// from. Pause is the big centre control; the destructive Finish sits at
  /// the far edge, away from it.
  Widget _controlDock() {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .16),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: _DockAction(
              icon: Icons.add_location_alt_rounded,
              label: 'Drop pin',
              tint: AppColors.orange,
              onTap: _busy ? null : _dropTag,
            ),
          ),
          _PauseResumeButton(
            paused: _paused,
            onTap: _busy ? null : _togglePause,
          ),
          Expanded(
            child: _DockAction(
              icon: Icons.stop_rounded,
              label: _busy ? 'Saving…' : 'Finish',
              tint: AppColors.danger,
              onTap: _busy ? null : _stop,
            ),
          ),
        ],
      ),
    );
  }

  Widget _liveStat(String value, String label) => Expanded(
    child: Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: 17,
            color: AppColors.ink,
          ),
        ),
        Text(
          label,
          style: const TextStyle(color: AppColors.muted, fontSize: 10.5),
        ),
      ],
    ),
  );

  Widget _div() => Container(width: 1, height: 26, color: AppColors.border);

  String _hms(int s) {
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '${two(h)}:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
  }
}

/// Pulsing red "recording" dot for the app bar.
class _RecDot extends StatefulWidget {
  const _RecDot();

  @override
  State<_RecDot> createState() => _RecDotState();
}

class _RecDotState extends State<_RecDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween<double>(begin: .35, end: 1).animate(_c),
    child: Container(
      width: 11,
      height: 11,
      decoration: const BoxDecoration(
        color: AppColors.danger,
        shape: BoxShape.circle,
      ),
    ),
  );
}

/// A side action in the control dock: tinted round icon over a label.
class _DockAction extends StatelessWidget {
  const _DockAction({
    required this.icon,
    required this.label,
    required this.tint,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color tint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Opacity(
          opacity: enabled ? 1 : .45,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: .11),
                    shape: BoxShape.circle,
                    border: Border.all(color: tint.withValues(alpha: .22)),
                  ),
                  child: Icon(icon, color: tint, size: 25),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  style: const TextStyle(
                    color: AppColors.ink,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The big centre control. Recording: dark, with a pause glyph. Paused: the
/// brand green with a play glyph and a soft pulse, so it's obvious the
/// journey is waiting on you.
class _PauseResumeButton extends StatefulWidget {
  const _PauseResumeButton({required this.paused, required this.onTap});

  final bool paused;
  final VoidCallback? onTap;

  @override
  State<_PauseResumeButton> createState() => _PauseResumeButtonState();
}

class _PauseResumeButtonState extends State<_PauseResumeButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (widget.paused) _pulse.repeat();
  }

  @override
  void didUpdateWidget(covariant _PauseResumeButton old) {
    super.didUpdateWidget(old);
    if (widget.paused && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!widget.paused && _pulse.isAnimating) {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paused = widget.paused;
    final colors = paused
        ? const [Color(0xFF12A473), AppColors.forest700]
        : const [Color(0xFF26342E), AppColors.ink];
    final label = paused ? 'Resume' : 'Pause';
    return Semantics(
      button: true,
      label: paused ? 'Resume journey' : 'Pause journey',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 66,
              height: 66,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (paused)
                    AnimatedBuilder(
                      animation: _pulse,
                      builder: (_, _) => Container(
                        width: 58 + 10 * _pulse.value,
                        height: 58 + 10 * _pulse.value,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(
                            0xFF12A473,
                          ).withValues(alpha: .28 * (1 - _pulse.value)),
                        ),
                      ),
                    ),
                  Material(
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    elevation: 4,
                    shadowColor: colors.last.withValues(alpha: .5),
                    child: Ink(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: colors,
                        ),
                      ),
                      child: InkWell(
                        onTap: widget.onTap,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          transitionBuilder: (child, a) =>
                              ScaleTransition(scale: a, child: child),
                          child: Icon(
                            paused
                                ? Icons.play_arrow_rounded
                                : Icons.pause_rounded,
                            key: ValueKey(paused),
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: paused ? AppColors.forest700 : AppColors.ink,
                fontSize: 12,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// App-bar marker while paused (replaces the pulsing red REC dot).
class _PausedChip extends StatelessWidget {
  const _PausedChip();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF4DB),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFF0C46A)),
    ),
    child: const Text(
      'PAUSED',
      style: TextStyle(
        color: Color(0xFF7A4E0B),
        fontSize: 10,
        fontWeight: FontWeight.w900,
        letterSpacing: .6,
      ),
    ),
  );
}

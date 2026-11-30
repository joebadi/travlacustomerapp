import 'dart:async';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_track_filter.dart';

/// Keys shared between the UI and the recording isolate.
const kJourneyPointsUrl = 'journey_points_url';
const kJourneyBearer = 'journey_bearer';
const kJourneyAppType = 'journey_app_type';
const kJourneyTransportMode = 'journey_transport_mode';

/// Set while a journey recording is live, so a fresh UI (after the app was
/// backgrounded, the activity was recreated by the camera, or a notification
/// navigated away) can re-attach to it instead of losing it.
const kJourneyActiveId = 'journey_active_id';
const kJourneyActiveTitle = 'journey_active_title';
const kJourneyStartedAt = 'journey_started_at';

/// Pause state, persisted so a re-attaching UI (or a restarted service) knows
/// the journey is paused and how much paused time to leave out of the clock.
const kJourneyPausedAt = 'journey_paused_at'; // epoch ms while paused
const kJourneyPausedMs = 'journey_paused_ms'; // finished pauses, total ms

/// Messages the UI sends to the recording isolate.
const kJourneyCmdSnapshot = 'snapshot';
const kJourneyCmdFlush = 'flush';
const kJourneyCmdPause = 'pause';
const kJourneyCmdResume = 'resume';

/// Notification action buttons (ids double as the commands above).
const kJourneyPauseButton = NotificationButton(
  id: kJourneyCmdPause,
  text: 'Pause',
);
const kJourneyResumeButton = NotificationButton(
  id: kJourneyCmdResume,
  text: 'Resume',
);

/// Entry point for the isolate that keeps recording GPS to the journey while
/// the app is backgrounded or the screen is locked, behind a persistent
/// foreground-service notification (like a maps app minimised).
@pragma('vm:entry-point')
void journeyRecordCallback() {
  FlutterForegroundTask.setTaskHandler(_JourneyRecordTaskHandler());
}

/// The recording isolate is the single source of truth for a live journey:
/// it holds a continuous GPS stream (not one-shot polls — those return cold,
/// inaccurate fixes with no Doppler speed and were the reason movement went
/// undetected), filters it, keeps the accepted trail in memory and uploads it
/// in batches. The UI only renders what this sends and can ask for a full
/// snapshot whenever it (re)attaches.
class _JourneyRecordTaskHandler extends TaskHandler {
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
    ),
  );
  JourneyTrackFilter _filter = JourneyTrackFilter();
  final List<Map<String, dynamic>> _pending = [];

  /// Accepted trail as [lat, lng] pairs — replayed to the UI on re-attach.
  final List<List<double>> _trail = [];

  /// Indexes into [_trail] where a new segment starts (first fix after a
  /// resume) — the gap into them is not part of the route.
  final List<int> _breaks = [];

  String? _transportMode;
  bool _paused = false;
  int? _pausedAtMs;
  int _pausedMs = 0;

  /// The next accepted fix is the first after a resume.
  bool _resumeNext = false;

  StreamSubscription<Position>? _sub;
  DateTime _lastFix = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastMoved = DateTime.fromMillisecondsSinceEpoch(0);

  String? _journeyId;
  String? _url;
  String? _bearer;
  String? _appType;

  int _seq = 0;
  double _distanceM = 0;
  DateTime _lastFlush = DateTime.now();
  bool _flushing = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    _journeyId = await FlutterForegroundTask.getData<String>(
      key: kJourneyActiveId,
    );
    _url = await FlutterForegroundTask.getData<String>(key: kJourneyPointsUrl);
    _bearer = await FlutterForegroundTask.getData<String>(key: kJourneyBearer);
    _appType = await FlutterForegroundTask.getData<String>(
      key: kJourneyAppType,
    );
    _transportMode = await FlutterForegroundTask.getData<String>(
      key: kJourneyTransportMode,
    );
    _filter = JourneyTrackFilter.forTransportMode(_transportMode);
    _pausedMs =
        await FlutterForegroundTask.getData<int>(key: kJourneyPausedMs) ?? 0;
    _pausedAtMs = await FlutterForegroundTask.getData<int>(
      key: kJourneyPausedAt,
    );
    _paused = _pausedAtMs != null;
    if (!_paused) _listen();
    _notify();
  }

  /// Stop taking GPS until resumed (also saves battery while parked up).
  Future<void> _pause() async {
    if (_paused) return;
    _paused = true;
    _pausedAtMs = DateTime.now().millisecondsSinceEpoch;
    await _sub?.cancel();
    _sub = null;
    await FlutterForegroundTask.saveData(
      key: kJourneyPausedAt,
      value: _pausedAtMs!,
    );
    _notify();
    _sendState();
    unawaited(_flush());
  }

  Future<void> _resume() async {
    if (!_paused) return;
    _paused = false;
    final at = _pausedAtMs;
    if (at != null) {
      _pausedMs += DateTime.now().millisecondsSinceEpoch - at;
    }
    _pausedAtMs = null;
    await FlutterForegroundTask.removeData(key: kJourneyPausedAt);
    await FlutterForegroundTask.saveData(
      key: kJourneyPausedMs,
      value: _pausedMs,
    );
    // Fresh filter: the first fix after resuming seeds a new segment rather
    // than being judged (and distance-counted) against where we paused.
    _filter = JourneyTrackFilter.forTransportMode(_transportMode);
    _resumeNext = true;
    _lastFix = DateTime.now(); // give the stream a moment before the watchdog
    _listen();
    _notify();
    _sendState();
  }

  void _sendState() {
    FlutterForegroundTask.sendDataToMain({
      'type': 'state',
      'paused': _paused,
      'paused_at': _pausedAtMs,
      'paused_ms': _pausedMs,
    });
  }

  void _notify() {
    final km = (_distanceM / 1000).toStringAsFixed(2);
    FlutterForegroundTask.updateService(
      notificationTitle: _paused ? 'Journey paused' : 'Recording journey',
      notificationText: _paused ? '$km km · tap Resume to carry on' : '$km km',
      notificationButtons: [
        _paused ? kJourneyResumeButton : kJourneyPauseButton,
      ],
    );
  }

  void _listen() {
    _sub?.cancel();
    final LocationSettings settings = Platform.isAndroid
        ? AndroidSettings(
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 0,
            intervalDuration: const Duration(seconds: 1),
          )
        : Platform.isIOS
        ? AppleSettings(
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 0,
            activityType: ActivityType.automotiveNavigation,
            pauseLocationUpdatesAutomatically: false,
            allowBackgroundLocationUpdates: true,
            showBackgroundLocationIndicator: true,
          )
        : const LocationSettings(
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 0,
          );
    _sub = Geolocator.getPositionStream(locationSettings: settings).listen(
      _onPosition,
      // A transient provider error must not end the recording — the watchdog
      // in onRepeatEvent re-subscribes.
      onError: (_) {},
      cancelOnError: false,
    );
  }

  void _onPosition(Position pos) {
    if (_paused) return; // a fix already in flight when we paused
    _lastFix = DateTime.now();
    final sample = _filter.add(pos);

    var segmentStart = false;
    if (sample.decision == TrackDecision.moved) {
      if (_resumeNext) {
        _resumeNext = false;
        segmentStart = _trail.isNotEmpty;
        if (segmentStart) _breaks.add(_trail.length);
      }
      _lastMoved = _lastFix;
      _distanceM += sample.movedMeters;
      _trail.add([sample.point.latitude, sample.point.longitude]);
      _pending.add({
        if (segmentStart) 'resumed': true,
        'latitude': sample.point.latitude,
        'longitude': sample.point.longitude,
        'sequence': _seq++,
        if (pos.speed >= 0) 'speed': pos.speed,
        if (pos.heading >= 0) 'heading': pos.heading,
        if (pos.accuracy >= 0) 'accuracy': pos.accuracy,
        'recorded_at': pos.timestamp.toUtc().toIso8601String(),
      });
    }

    FlutterForegroundTask.sendDataToMain({
      'type': 'fix',
      'decision': sample.decision.name, // moved | holding | rejected
      'lat': sample.point.latitude,
      'lng': sample.point.longitude,
      'raw_lat': pos.latitude,
      'raw_lng': pos.longitude,
      'accuracy': pos.accuracy,
      'heading': pos.heading,
      'speed_mps': pos.speed,
      'distance_m': _distanceM,
      'speed_kmh': sample.speedKmh,
      'points': _trail.length,
      if (segmentStart) 'segment_start': true,
      // Moving "recently" — drives the HUD so it doesn't say "waiting" while
      // the vehicle is rolling between accepted points.
      'moving':
          sample.decision == TrackDecision.moved ||
          DateTime.now().difference(_lastMoved).inSeconds < 6 ||
          (sample.speedKmh ?? 0) >= 4,
    });

    if (_pending.length >= 5 ||
        (_pending.isNotEmpty &&
            DateTime.now().difference(_lastFlush).inSeconds >= 10)) {
      unawaited(_flush());
    }
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    // Watchdog: if the stream has gone quiet (provider hiccup, OEM battery
    // saver), re-subscribe rather than silently stop recording.
    if (!_paused && DateTime.now().difference(_lastFix).inSeconds >= 12) {
      _lastFix = DateTime.now();
      _listen();
    }

    _notify();
    if (_pending.isNotEmpty &&
        DateTime.now().difference(_lastFlush).inSeconds >= 10) {
      unawaited(_flush());
    }
  }

  @override
  void onReceiveData(Object data) {
    if (data is! Map) return;
    switch (data['cmd']) {
      case kJourneyCmdSnapshot:
        FlutterForegroundTask.sendDataToMain({
          'type': 'snapshot',
          'journey_id': _journeyId,
          'trail': _trail,
          'breaks': _breaks,
          'distance_m': _distanceM,
          'paused': _paused,
          'paused_at': _pausedAtMs,
          'paused_ms': _pausedMs,
        });
      case kJourneyCmdPause:
        unawaited(_pause());
      case kJourneyCmdResume:
        unawaited(_resume());
      case kJourneyCmdFlush:
        // The UI asks before stopping so the saved journey is complete.
        _flushAll().then(
          (ok) => FlutterForegroundTask.sendDataToMain({
            'type': 'flushed',
            'ok': ok,
          }),
        );
    }
  }

  @override
  void onNotificationButtonPressed(String id) {
    if (id == kJourneyCmdPause) unawaited(_pause());
    if (id == kJourneyCmdResume) unawaited(_resume());
  }

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp();
  }

  /// Uploads everything still buffered; true when nothing is left.
  Future<bool> _flushAll() async {
    for (var attempt = 0; attempt < 3 && _pending.isNotEmpty; attempt++) {
      // Wait out an in-flight batch rather than racing it.
      while (_flushing) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      await _flush();
    }
    return _pending.isEmpty;
  }

  Future<void> _flush() async {
    final url = _url;
    if (_flushing || url == null || _pending.isEmpty) return;
    _flushing = true;
    final batch = List<Map<String, dynamic>>.from(_pending);
    _pending.clear();
    _lastFlush = DateTime.now();
    try {
      await _dio.post<dynamic>(
        url,
        data: {'points': batch},
        options: Options(
          headers: {
            'Accept': 'application/json',
            if (_bearer != null && _bearer!.isNotEmpty)
              'Authorization': 'Bearer $_bearer',
            if (_appType != null && _appType!.isNotEmpty)
              'X-App-Type': _appType,
          },
        ),
      );
    } catch (_) {
      // Re-queue so the next flush retries (idempotent on (journey, sequence)).
      _pending.insertAll(0, batch);
    } finally {
      _flushing = false;
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    await _sub?.cancel();
    await _flushAll(); // best-effort final flush on stop
  }
}

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../utils/feeding_progress.dart';
import '../models/control_types.dart';
import 'connectivity_service.dart';
import 'sensor_service.dart';
import 'settings_service.dart';

class FeederService extends ChangeNotifier {
  static final FeederService instance = FeederService._();
  FeederService._();

  static const _months = [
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

  /// Formats an epoch-ms timestamp as "3:45 PM" (matches the old pre-formatted
  /// string the ESP32 used to send).
  static String _formatTime(DateTime dt) {
    final h = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '$h:${dt.minute.toString().padLeft(2, '0')} $ampm';
  }

  /// Formats an epoch-ms timestamp as "Aug 17, 2026".
  static String _formatDate(DateTime dt) =>
      '${_months[dt.month - 1]} ${dt.day}, ${dt.year}';

  /// Accepts canonical Firestore Timestamps plus legacy epoch-ms, DateTime,
  /// ISO-string, and epoch-second values during the migration.
  static int _parseLoggedAtMillis(dynamic raw) {
    if (raw == null) return 0;
    if (raw is Timestamp) return raw.toDate().toUtc().millisecondsSinceEpoch;
    if (raw is DateTime) return raw.toUtc().millisecondsSinceEpoch;
    if (raw is num) {
      final numeric = raw.toDouble();
      if (!numeric.isFinite || numeric <= 0) return 0;
      final value = numeric.round();
      // Legacy integrations occasionally stored Unix seconds rather than ms.
      return value < 100000000000 ? value * 1000 : value;
    }
    if (raw is String) {
      final text = raw.trim();
      if (text.isEmpty) return 0;
      final numeric = num.tryParse(text);
      if (numeric != null) return _parseLoggedAtMillis(numeric);
      final parsed = DateTime.tryParse(text);
      if (parsed != null) return parsed.toUtc().millisecondsSinceEpoch;
    }
    return 0;
  }

  // The feeder schedule times (and the Cloud Function that dispatches/confirms
  // them) are always expressed in Asia/Manila wall-clock time, regardless of
  // where the viewing device is physically located (e.g. someone
  // checking in from a different timezone). Using DateTime.now() directly
  // would compare schedule times against the DEVICE's local clock instead,
  // causing missed-schedule false positives and feederDispatched date-key
  // mismatches with the Cloud Function (functions/backend/index.js,
  // which hardcodes MANILA_OFFSET_MS). Mirror that same fixed +8h approach
  // here so both sides agree on "today" and "now".
  static const _manilaOffset = Duration(hours: 8);
  static const _maxFutureHeartbeatSkew = Duration(seconds: 60);
  DateTime _manilaNow() => manilaWallClock();

  bool _initialized = false;

  /// Resolved tank_id for the signed-in user. Feeder data now lives under
  /// tanks/{tank_id}/feeder, feeder_schedules, feeder_logs, feeder_commands.
  String? _tankId;
  int _listenerGeneration = 0;

  Future<String?> _resolveTankId() async {
    if (_tankId != null) return _tankId;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    try {
      final profileDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get();
      final profile = profileDoc.data();
      if (FirebaseAuth.instance.currentUser?.uid != uid) return null;
      final role = profile?['role']?.toString().trim().toLowerCase();
      if (role == 'admin') return null;
      if (!profileDoc.exists || role != 'owner') return null;
      _tankId = uid;
      return _tankId;
    } catch (e) {
      debugPrint('[FeederService] Failed to resolve tank for $uid: $e');
      return null;
    }
  }

  DocumentReference<Map<String, dynamic>>? _tankDoc() => _tankId == null
      ? null
      : FirebaseFirestore.instance.collection('tanks').doc(_tankId);

  StreamSubscription? _statusSub;
  StreamSubscription? _schedulesSub;
  StreamSubscription? _logsSub;
  StreamSubscription? _todayLogsSub;
  StreamSubscription? _legacyTodayLogsSub;
  final Map<String, Map<String, dynamic>> _todayTimestampLogDocs = {};
  final Map<String, Map<String, dynamic>> _legacyTodayLogDocs = {};
  StreamSubscription<User?>? _authSub;
  String _totalsDayKey = '';
  double _estimatedConsumptionToday = 0;
  int _completedFeedingsToday = 0;
  double? _lastSyncedDailyCapGrams;

  bool _isRunning = false;
  DateTime? _manualRequestPendingUntil;
  String _status = 'idle';
  String? _statusCommandId;
  String _statusReason = '';
  String _triggerSource = '';
  String? _lastQueuedCommandId;
  int _dispenseCount = 0;
  double? _feedLevelPercent;
  DateTime _lastSeen = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastError;
  String? _lastFeedRequestError;
  bool _schedulesLoaded = false;

  final List<LogEntry> _logs = [];
  final List<ScheduleItem> _schedules = [];
  final List<String> _scheduleKeys = [];

  Timer? _scheduleTimer;
  bool _scheduleCheckInProgress = false;
  String _lastCheckDate = '';
  final Set<String> _missedLogged = {};

  bool get isRunning => _isRunning;
  String get status => _status;
  String? get statusCommandId => _statusCommandId;
  String get statusReason => _statusReason;
  String get triggerSource => _triggerSource;
  String? get lastQueuedCommandId => _lastQueuedCommandId;
  int get dispenseCount => _dispenseCount;
  double? get feedLevelPercent => _feedLevelPercent;
  DateTime get lastSeen => _lastSeen;
  String? get lastError => _lastError;
  String? get lastFeedRequestError => _lastFeedRequestError;
  bool get manualRequestPending =>
      _manualRequestPendingUntil?.isAfter(DateTime.now()) ?? false;

  bool get isOnline {
    final age = DateTime.now().difference(_lastSeen);
    return !age.isNegative && age < const Duration(seconds: 45);
  }

  List<LogEntry> get logs => List.unmodifiable(_logs);
  List<ScheduleItem> get schedules => List.unmodifiable(_schedules);

  double get estimatedConsumptionToday {
    return _estimatedConsumptionToday;
  }

  int get completedFeedingsToday => _completedFeedingsToday;

  // Totals must not depend on the 50-entry history preview (which also
  // contains schedule edits, skipped feeds and other non-consumption events).
  void _listenTodayTotals() {
    final tank = _tankDoc();
    if (tank == null) return;
    final now = _manilaNow();
    final dayKey = '${now.year}-${now.month}-${now.day}';
    if (_totalsDayKey == dayKey &&
        _todayLogsSub != null &&
        _legacyTodayLogsSub != null) {
      return;
    }
    _totalsDayKey = dayKey;
    _todayLogsSub?.cancel();
    _legacyTodayLogsSub?.cancel();
    _todayTimestampLogDocs.clear();
    _legacyTodayLogDocs.clear();
    _estimatedConsumptionToday = 0;
    _completedFeedingsToday = 0;
    _lastSyncedDailyCapGrams = null;
    notifyListeners();
    final start = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).subtract(_manilaOffset);
    final end = start.add(const Duration(days: 1));
    final logs = tank.collection('feeder_logs');
    _todayLogsSub = logs
        .where('logged_at', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
        .where('logged_at', isLessThan: Timestamp.fromDate(end))
        .orderBy('logged_at')
        .snapshots()
        .listen(
          (snapshot) {
            _todayTimestampLogDocs
              ..clear()
              ..addEntries(
                snapshot.docs.map((doc) => MapEntry(doc.id, doc.data())),
              );
            _recalculateTodayTotals();
          },
          onError: (Object error) {
            debugPrint('[FeederService] Today Timestamp totals failed: $error');
          },
        );
    // Read legacy integer-epoch records during the gradual ESP32/app rollout.
    final startMs = start.millisecondsSinceEpoch;
    final endMs = end.millisecondsSinceEpoch;
    _legacyTodayLogsSub = logs
        .where('logged_at', isGreaterThanOrEqualTo: startMs)
        .where('logged_at', isLessThan: endMs)
        .orderBy('logged_at')
        .snapshots()
        .listen(
          (snapshot) {
            _legacyTodayLogDocs
              ..clear()
              ..addEntries(
                snapshot.docs.map((doc) => MapEntry(doc.id, doc.data())),
              );
            _recalculateTodayTotals();
          },
          onError: (Object error) {
            debugPrint('[FeederService] Legacy today totals failed: $error');
          },
        );
  }

  void _recalculateTodayTotals() {
    final now = _manilaNow();
    final todayDate = DateTime(now.year, now.month, now.day);
    var estimatedGrams = 0.0;
    var completedFeeds = 0;

    // Primary: calculate from parsed _logs stream (single source of truth for UI)
    for (final log in _logs) {
      if (log.timestamp <= 0) continue;
      final instant = DateTime.fromMillisecondsSinceEpoch(log.timestamp, isUtc: true);
      final manila = instant.add(_manilaOffset);
      final logDay = DateTime(manila.year, manila.month, manila.day);
      if (logDay != todayDate) continue;

      final status = (log.status ?? '').toLowerCase();
      if (status != 'completed' && status != 'forced') continue;

      completedFeeds++;
      final g = log.estimatedDispensedGrams ?? log.requestedGrams ?? 0.0;
      if (g > 0 && g.isFinite) {
        estimatedGrams += g;
      }
    }

    // Secondary fallback: if _logs has not populated yet, check raw today query docs
    if (completedFeeds == 0) {
      final todayDocs = {..._legacyTodayLogDocs, ..._todayTimestampLogDocs};
      for (final data in todayDocs.values) {
        final status = (data['status'] as String? ?? '').toLowerCase();
        if (status != 'completed' && status != 'forced') continue;
        completedFeeds++;

        final rawGrams = data['requested_grams'] ??
            data['grams'];
        double? parsedGrams;
        if (rawGrams is num && rawGrams.isFinite) {
          parsedGrams = rawGrams.toDouble();
        } else if (rawGrams is String) {
          parsedGrams = double.tryParse(rawGrams);
        }
        if (parsedGrams != null && parsedGrams > 0) {
          estimatedGrams += parsedGrams;
        }
      }
    }

    _estimatedConsumptionToday = estimatedGrams;
    _completedFeedingsToday = completedFeeds;
    notifyListeners();
  }

  void init() {
    if (_initialized) return;
    _initialized = true;
    try {
      _startScheduleTimer();
      if (FirebaseAuth.instance.currentUser != null) {
        unawaited(_reinitListeners());
      }
      _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
        if (user != null) {
          _cancelSubscriptions();
          _tankId = null;
          unawaited(_reinitListeners());
        } else {
          _cancelSubscriptions();
          _tankId = null;
        }
      });
    } catch (e) {
      debugPrint('[FeederService] Initialization error: $e');
    }
    ConnectivityService.instance.addOnConnectCallback(_onReconnect);
  }

  Future<void> _reinitListeners() async {
    final generation = _listenerGeneration;
    final tankId = await _resolveTankId();
    if (generation != _listenerGeneration) return;
    if (tankId == null) {
      debugPrint(
        '[FeederService] No tank_id resolved for user; feeder listeners not started.',
      );
      return;
    }
    _listenStatus();
    _listenSchedules();
    _listenLogs();
    _listenTodayTotals();
  }

  String feedSafetyIssue({double? grams}) {
    final sensors = SensorService.instance;
    const keys = ['temp', 'do', 'ph', 'turb', 'feedlevel'];
    return feederPreflightIssue(
      internetOnline: ConnectivityService.instance.isOnline,
      feederOnline: isOnline,
      busy: _isRunning || manualRequestPending,
      schedulesLoaded: _schedulesLoaded,
      values: {for (final key in keys) key: sensors.getLatestValue(key)},
      freshSensors: {
        for (final key in keys)
          if (sensors.hasFreshData(key)) key,
      },
      ranges: SettingsService.instance.currentRanges,
      grams: grams,
    );
  }

  List<String> get waterQualityWarnings {
    final sensors = SensorService.instance;
    const keys = ['temp', 'do', 'ph', 'turb'];
    return feederWaterQualityWarnings(
      values: {for (final key in keys) key: sensors.getLatestValue(key)},
      freshSensors: {
        for (final key in keys)
          if (sensors.hasFreshData(key)) key,
      },
      ranges: SettingsService.instance.currentRanges,
      turbidityAir: sensors.turbidityAir,
    );
  }

  bool canFeedNow({double? grams}) => feedSafetyIssue(grams: grams).isEmpty;

  /// Syncs the biomass-derived daily feeding cap to `tanks/{tankId}/feeder/config`
  /// so the ESP32 enforces the same daily cap for onsite and scheduled feeds.
  Future<void> syncDailyCapConfig(double dailyCapGrams) async {
    if (!dailyCapGrams.isFinite || dailyCapGrams < 0 || dailyCapGrams > 2000) {
      return;
    }
    final normalized = dailyCapGrams.roundToDouble();
    if (_lastSyncedDailyCapGrams == normalized) return;
    final tankDoc = _tankDoc();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (tankDoc == null || uid == null || uid != _tankId) return;
    _lastSyncedDailyCapGrams = normalized;
    try {
      await tankDoc.collection('feeder').doc('config').set({
        'daily_cap_grams': normalized,
        'updated_at': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('[FeederService] syncDailyCapConfig skipped: $e');
    }
  }

  void _onReconnect() {
    debugPrint('[FeederService] Internet reconnected — refreshing listeners');
    if (FirebaseAuth.instance.currentUser != null) {
      _cancelSubscriptions();
      unawaited(_reinitListeners());
    }
  }

  void _cancelSubscriptions() {
    _listenerGeneration++;
    _statusSub?.cancel();
    _schedulesSub?.cancel();
    _logsSub?.cancel();
    _todayLogsSub?.cancel();
    _legacyTodayLogsSub?.cancel();
    _todayLogsSub = null;
    _legacyTodayLogsSub = null;
    _todayTimestampLogDocs.clear();
    _legacyTodayLogDocs.clear();
    _totalsDayKey = '';
    _estimatedConsumptionToday = 0;
    _completedFeedingsToday = 0;
    _lastSyncedDailyCapGrams = null;
    _statusSub = null;
    _schedulesSub = null;
    _logsSub = null;
    _schedules.clear();
    _scheduleKeys.clear();
    _logs.clear();
    _missedLogged.clear();
    _lastCheckDate = '';
    _isRunning = false;
    _status = 'idle';
    _statusCommandId = null;
    _statusReason = '';
    _triggerSource = '';
    _lastQueuedCommandId = null;
    _manualRequestPendingUntil = null;
    _dispenseCount = 0;
    _feedLevelPercent = null;
    _lastSeen = DateTime.fromMillisecondsSinceEpoch(0);
    _lastError = null;
    _lastFeedRequestError = null;
    _schedulesLoaded = false;
    FeedState.schedules.value = [];
    FeedState.feederLogs.value = [];
    notifyListeners();
  }

  void _listenStatus() {
    _statusSub?.cancel();
    final tankDoc = _tankDoc();
    if (tankDoc == null) return;
    try {
      _statusSub = tankDoc
          .collection('feeder')
          .doc('status')
          .snapshots()
          .listen(
            (snapshot) {
              _lastError = null;
              if (!snapshot.exists || snapshot.data() == null) return;
              try {
                final data = snapshot.data()!;
                _status = data['status'] as String? ?? 'idle';
                _statusCommandId = data['command_id'] as String?;
                if (_statusCommandId != null &&
                    _statusCommandId == _lastQueuedCommandId &&
                    const [
                      'completed',
                      'skipped_insufficient',
                      'blocked',
                      'failed',
                    ].contains(_status)) {
                  _manualRequestPendingUntil = null;
                }
                _statusReason = data['status_reason'] as String? ?? '';
                _triggerSource = data['trigger_source'] as String? ??
                    data['feed_source'] as String? ??
                    '';
                _isRunning =
                    _status == 'dispensing' || _status == 'checking_feed_level';
                _feedLevelPercent = (data['feed_level'] as num?)?.toDouble();
                _dispenseCount =
                    (data['dispenseCount'] as num?)?.toInt() ?? _dispenseCount;

                final seenMs = _parseLoggedAtMillis(data['lastSeen']);
                if (seenMs > 0) {
                  final parsed = DateTime.fromMillisecondsSinceEpoch(seenMs);
                  final now = DateTime.now();
                  final futureSkew = parsed.difference(now);
                  if (futureSkew > _maxFutureHeartbeatSkew) {
                    _lastError =
                        'Feeder heartbeat has an invalid future timestamp.';
                  } else {
                    _lastSeen = parsed.isAfter(now) ? now : parsed;
                  }
                }
              } catch (e) {
                debugPrint('[FeederService] Status parse error: $e');
              }
              notifyListeners();
            },
            onError: (error) {
              _lastError = error.toString();
              debugPrint('[FeederService] Status stream error: $error');
              notifyListeners();
            },
          );
    } catch (e) {
      debugPrint('[FeederService] Status listen error: $e');
    }
  }

  void _listenSchedules() {
    _schedulesSub?.cancel();
    final tankDoc = _tankDoc();
    if (tankDoc == null) return;
    try {
      _schedulesSub = tankDoc
          .collection('feeder_schedules')
          .snapshots()
          .listen(
            (snapshot) {
              try {
                final parsedSchedules = <MapEntry<String, ScheduleItem>>[];
                for (final doc in snapshot.docs) {
                  final data = doc.data();
                  DateTime? effectiveAt;
                  final effectiveRaw = data['effective_at_ms'];
                  if (effectiveRaw is num && effectiveRaw.toInt() > 0) {
                    effectiveAt = DateTime.fromMillisecondsSinceEpoch(
                      effectiveRaw.toInt(),
                      isUtc: true,
                    );
                  } else {
                    final createdRaw = data['created_at'];
                    if (createdRaw is Timestamp) {
                      effectiveAt = createdRaw.toDate();
                    } else if (createdRaw is num && createdRaw.toInt() > 0) {
                      effectiveAt = DateTime.fromMillisecondsSinceEpoch(
                        createdRaw.toInt(),
                        isUtc: true,
                      );
                    }
                  }
                  final minute = feederScheduleMinuteFromFields(data);
                  if (minute == null) {
                    debugPrint(
                      '[FeederService] Ignoring schedule ${doc.id} with an invalid time.',
                    );
                    continue;
                  }
                  parsedSchedules.add(
                    MapEntry(
                      doc.id,
                      ScheduleItem.fromMinuteOfDay(
                        minute,
                        enabled: data['enabled'] as bool? ?? true,
                        isDone: data['isDone'] as bool? ?? false,
                        grams: (data['grams'] as num?)?.toDouble(),
                        days: data['days'] as String? ?? '1111111',
                        id: doc.id,
                        effectiveAt: effectiveAt,
                        lastOutcome: data['last_outcome'] as String?,
                        lastOccurrenceAt:
                            _parseLoggedAtMillis(data['last_occurrence_at']) > 0
                            ? DateTime.fromMillisecondsSinceEpoch(
                                _parseLoggedAtMillis(
                                  data['last_occurrence_at'],
                                ),
                                isUtc: true,
                              )
                            : null,
                      ),
                    ),
                  );
                }
                parsedSchedules.sort(
                  (a, b) => feederScheduleMinutes(
                    a.value,
                  ).compareTo(feederScheduleMinutes(b.value)),
                );
                _scheduleKeys
                  ..clear()
                  ..addAll(parsedSchedules.map((entry) => entry.key));
                _schedules
                  ..clear()
                  ..addAll(parsedSchedules.map((entry) => entry.value));
                FeedState.schedules.value = List.from(_schedules);
                _schedulesLoaded = true;
              } catch (e) {
                _schedulesLoaded = false;
                debugPrint('[FeederService] Schedules parse error: $e');
              }
              notifyListeners();
            },
            onError: (error) {
              _schedulesLoaded = false;
              debugPrint('[FeederService] Schedules stream error: $error');
              notifyListeners();
            },
          );
    } catch (e) {
      debugPrint('[FeederService] Schedules listen error: $e');
    }
  }

  void _listenLogs() {
    _logsSub?.cancel();
    final tankDoc = _tankDoc();
    if (tankDoc == null) return;
    try {
      _logsSub = tankDoc
          .collection('feeder_logs')
          .orderBy('logged_at', descending: true)
          .snapshots()
          .listen(
            (snapshot) {
              try {
                _logs.clear();
                for (final doc in snapshot.docs) {
                  try {
                    final data = doc.data();
                    // time/date are derived from logged_at (no longer stored) so the
                    // display matches the single source of truth for "when". Schedules
                    // and ESP NTP are anchored to Asia/Manila wall-clock time, so the
                    // log timestamps must be rendered in Manila too — otherwise a
                    // device in a different timezone fails to match its log against
                    // the schedule (false "Feed missed" detection).
                    final ts = _parseLoggedAtMillis(data['logged_at']);
                    final dt = ts > 0
                        ? DateTime.fromMillisecondsSinceEpoch(
                            ts,
                            isUtc: true,
                          ).add(_manilaOffset)
                        : null;
                    _logs.add(
                      LogEntry(
                        data['action'] as String? ?? '',
                        data['type'] as String? ?? 'auto',
                        dt == null ? '' : _formatTime(dt),
                        dt == null ? '' : _formatDate(dt),
                        timestamp: ts,
                        scheduleKey: data['schedule_key'] as String?,
                        scheduleTime: data['schedule_time'] as String?,
                        status: data['status'] as String?,
                        commandId: data['command_id'] as String?,
                        requestedGrams: (data['requested_grams'] as num?)?.toDouble() ??
                            (data['grams'] as num?)?.toDouble() ??
                            double.tryParse(data['requested_grams']?.toString() ?? '') ??
                            double.tryParse(data['grams']?.toString() ?? ''),
                        estimatedDispensedGrams:
                            (data['requested_grams'] as num?)?.toDouble() ??
                            (data['grams'] as num?)?.toDouble() ??
                            double.tryParse(data['requested_grams']?.toString() ?? '') ??
                            double.tryParse(data['grams']?.toString() ?? ''),
                        occurrenceTimestamp: data['occurrence_at'] == null
                            ? null
                            : _parseLoggedAtMillis(data['occurrence_at']),
                      ),
                    );
                  } catch (e) {
                    debugPrint(
                      '[FeederService] Skipping malformed log ${doc.id}: $e',
                    );
                  }
                }
                FeedState.feederLogs.value = List.from(_logs);
                _recalculateTodayTotals();
              } catch (e) {
                debugPrint('[FeederService] Logs parse error: $e');
              }
              notifyListeners();
            },
            onError: (error) {
              debugPrint('[FeederService] Logs stream error: $error');
            },
          );
    } catch (e) {
      debugPrint('[FeederService] Logs listen error: $e');
    }
  }

  Future<bool> feedNow({
    required double grams,
    bool nearScheduleConfirmed = false,
    String? coverScheduleKey,
    int? coverOccurrenceAtMs,
    String? coverScheduleTime,
  }) async {
    // Recheck after any confirmation dialog, immediately before dispatch.
    // Callers outside ControlsScreen receive exactly the same protections.
    final issue = feedSafetyIssue(grams: grams);
    if (issue.isNotEmpty) {
      _lastFeedRequestError = issue;
      return false;
    }
    final guard = manualFeedScheduleGuard(_schedules, _manilaNow());
    if (guard.isBlocked ||
        (guard.needsConfirmation && !nearScheduleConfirmed)) {
      _lastFeedRequestError = guard.isBlocked
          ? 'Scheduled feeding is due. Feed Now is temporarily unavailable.'
          : 'Confirm the nearby scheduled feeding before using Feed Now.';
      return false;
    }
    _lastQueuedCommandId = null;
    final tankDoc = _tankDoc();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (tankDoc == null || uid == null || uid != _tankId) {
      _lastFeedRequestError = 'Sign in to the owner account before feeding.';
      return false;
    }
    _lastFeedRequestError = null;
    _manualRequestPendingUntil = DateTime.now().add(
      const Duration(seconds: 60),
    );
    try {
      // New structure: tanks/{tank_id}/feeder_commands/{autoId}
      // ESP32 listens here, executes, then deletes the command.
      final cmd = <String, dynamic>{
        'command_type': 'feed_now',
        'issued_by': uid,
        'issued_at': FieldValue.serverTimestamp(),
        'near_schedule_confirmed': nearScheduleConfirmed,
        // A queued offline write must not become a fresh motor command when
        // Firestore finally commits its server timestamp after reconnect.
        'expires_at': Timestamp.fromDate(
          DateTime.now().add(const Duration(seconds: 60)),
        ),
      };
      // Every Feed Now command must carry the dose explicitly.
      cmd['grams'] = grams;
      // Only a final top-up that completes the slot carries a schedule cover.
      // Partial feedings stay plain manual logs and never close a schedule.
      if (coverScheduleKey != null &&
          coverScheduleKey.isNotEmpty &&
          !coverScheduleKey.contains('/') &&
          coverOccurrenceAtMs != null) {
        cmd['cover_schedule_key'] = coverScheduleKey;
        cmd['cover_occurrence_at'] = Timestamp.fromMillisecondsSinceEpoch(
          coverOccurrenceAtMs,
        );
        if (coverScheduleTime != null && coverScheduleTime.isNotEmpty) {
          cmd['cover_schedule_time'] = coverScheduleTime;
        }
      }
      final ref = tankDoc.collection('feeder_commands').doc();
      _lastQueuedCommandId = ref.id;
      await ref.set(cmd);
      // NOTE: do NOT write a feeder_logs entry here.
      // The ESP32 writes the confirmed log after the servo physically completes,
      // which is the reliable source of truth. Writing here too causes duplicates.
      // Scheduled dispatch is owned by the ESP32 (it compares its synced
      // schedules against its own NTP-synced clock); the app does not enqueue
      // feed commands on a schedule.
      notifyListeners();
      return true;
    } catch (e) {
      // The command never reached Firestore, so release the local pending lock
      // immediately. Keeping it set would falsely block a retry for 60 seconds.
      _manualRequestPendingUntil = null;
      _lastQueuedCommandId = null;
      _lastFeedRequestError =
          'Could not send the Feed Now command. Check your connection.';
      debugPrint('[FeederService] feedNow error: $e');
      notifyListeners();
      return false;
    }
  }

  Future<void> logFeedFailure() async {
    await _addLogEntry(action: 'Feed failed to dispense', type: 'error');
  }

  Future<void> _addLogEntry({
    required String action,
    required String type,
  }) async {
    final tankDoc = _tankDoc();
    if (tankDoc == null) return;
    try {
      // tanks/{tank_id}/feeder_logs/{autoId}
      //
      // Use Firestore's native Timestamp for event time. The Manila wall-clock
      // conversion is applied only when formatting.
      // `type` is the source of truth for how the feed was initiated:
      //   auto/missed → clock-driven (scheduled)
      //   error/manual → user-initiated or failure
      await tankDoc.collection('feeder_logs').add({
        'action': action,
        'type': type,
        'logged_at': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('[FeederService] addLogEntry error: $e');
    }
  }

  Future<void> addSchedule(
    String time,
    String ampm, {
    required double grams,
    String days = '1111111',
  }) async {
    if (_tankDoc() == null) {
      throw StateError(
        'No tank is connected to this account. Ask the admin to assign the hardware first.',
      );
    }
    final requested = ScheduleItem(time, ampm, grams: grams, days: days);
    final doseError = validateFeederGrams(grams);
    if (doseError != null) throw ArgumentError(doseError);
    _throwIfScheduleConflicts(requested);
    final progress = computeFeedingProgress(
      recommendedGrams: grams,
      logs: _logs,
      now: manilaWallClock(),
    );
    final slotDispensed = feederScheduleMinutes(requested) < 720
        ? progress.morningDispensedGrams
        : progress.eveningDispensedGrams;
    final remainingToday = (grams - slotDispensed).clamp(0.0, grams).floorToDouble();
    final effectiveGrams =
        (slotDispensed > 0 && remainingToday >= 1 && remainingToday < grams)
            ? remainingToday
            : grams;
    await _mutateSchedule({
      'operation': 'add',
      'scheduled_time': feederScheduleTime24(requested),
      'grams': effectiveGrams,
      'base_grams': grams,
      'days': days,
      'enabled': true,
    }, requested: requested);
    notifyListeners();
  }

  String getScheduleTime(int index) {
    if (index < 0 || index >= _schedules.length) return '';
    final s = _schedules[index];
    return '${s.time} ${s.ampm}';
  }

  Future<void> deleteSchedule(int index) async {
    if (index < 0 || index >= _scheduleKeys.length) return;
    if (_tankDoc() == null) return;
    await _mutateSchedule({
      'operation': 'delete',
      'scheduleId': _scheduleKeys[index],
    });
    notifyListeners();
  }

  /// Quick ON/OFF toggle for a schedule (alarm-clock style). Toggles the
  /// `enabled` flag without opening the edit modal.
  Future<void> toggleSchedule(int index, bool enabled) async {
    if (index < 0 ||
        index >= _scheduleKeys.length ||
        index >= _schedules.length) {
      return;
    }
    if (_tankDoc() == null) return;
    final scheduleKey = _scheduleKeys[index];
    final previous = _schedules[index];

    if (enabled) {
      final doseError = validateFeederGrams(
        previous.grams ?? defaultFeederGrams,
      );
      if (doseError != null) throw ArgumentError(doseError);
      _throwIfScheduleConflicts(
        ScheduleItem(
          previous.time,
          previous.ampm,
          enabled: true,
          grams: previous.grams,
          days: previous.days,
        ),
        excludingIndex: index,
      );
    }

    // Update the switch immediately; Firestore persistence continues in the
    // background. This avoids making the UI animation wait on the network and
    // the audit-log write.
    final nowManila = DateTime.now().toUtc().add(const Duration(hours: 8));
    final today = DateTime(nowManila.year, nowManila.month, nowManila.day);
    final wasCompletedToday = feederOutcomeOnDate(previous, today) == 'completed' ||
        feederRecordedOutcome(previous, today, _logs) == 'completed';

    final effectiveNow = enabled
        ? (wasCompletedToday && previous.effectiveAt != null
            ? previous.effectiveAt!
            : DateTime.now().toUtc())
        : previous.effectiveAt;
    _schedules[index] = ScheduleItem(
      previous.time,
      previous.ampm,
      enabled: enabled,
      isDone: false,
      grams: previous.grams,
      days: previous.days,
      id: previous.id,
      effectiveAt: effectiveNow,
      lastOutcome: previous.lastOutcome,
      lastOccurrenceAt: previous.lastOccurrenceAt,
    );
    FeedState.schedules.value = List.from(_schedules);
    notifyListeners();

    try {
      await _mutateSchedule({
        'operation': 'toggle',
        'scheduleId': scheduleKey,
        'enabled': enabled,
      }, requested: previous);
    } catch (e) {
      debugPrint('[FeederService] toggleSchedule error: $e');
      // Roll back only if this same schedule has not received a newer toggle
      // or been replaced by a realtime Firestore snapshot in the meantime.
      if (index < _scheduleKeys.length &&
          index < _schedules.length &&
          _scheduleKeys[index] == scheduleKey &&
          _schedules[index].enabled == enabled) {
        _schedules[index] = previous;
        FeedState.schedules.value = List.from(_schedules);
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> editSchedule(
    int index, {
    required String time,
    required String ampm,
    bool? enabled,
    required double grams,
    String days = '1111111',
  }) async {
    if (index < 0 || index >= _scheduleKeys.length) return;
    if (_tankDoc() == null) return;
    final requested = ScheduleItem(
      time,
      ampm,
      enabled: enabled ?? _schedules[index].enabled,
      grams: grams,
      days: days,
    );
    _throwIfScheduleConflicts(requested, excludingIndex: index);
    final doseError = validateFeederGrams(grams);
    if (doseError != null) throw ArgumentError(doseError);
    final progress = computeFeedingProgress(
      recommendedGrams: grams,
      logs: _logs,
      now: manilaWallClock(),
    );
    final slotDispensed = feederScheduleMinutes(requested) < 720
        ? progress.morningDispensedGrams
        : progress.eveningDispensedGrams;
    final remainingToday = (grams - slotDispensed).clamp(0.0, grams).floorToDouble();
    final effectiveGrams =
        (slotDispensed > 0 && remainingToday >= 1 && remainingToday < grams)
            ? remainingToday
            : grams;
    await _mutateSchedule({
      'operation': 'edit',
      'scheduleId': _scheduleKeys[index],
      'scheduled_time': feederScheduleTime24(requested),
      'enabled': requested.enabled,
      'grams': effectiveGrams,
      'base_grams': grams,
      'days': days,
    }, requested: requested);
    notifyListeners();
  }

  /// Spark-compatible schedule mutation. New documents use their HH:mm time
  /// as the ID, so concurrent clients cannot create two schedules at one time.
  /// A server read also checks pre-existing random-ID schedules before writes.
  Future<void> _mutateSchedule(
    Map<String, dynamic> payload, {
    ScheduleItem? requested,
  }) async {
    if (!ConnectivityService.instance.isOnline) {
      throw StateError('Connect to the internet to update feeding schedules.');
    }
    final tank = _tankDoc();
    if (tank == null || FirebaseAuth.instance.currentUser == null) {
      throw StateError(
        'Sign in to the assigned tank before changing schedules.',
      );
    }
    final operation = payload['operation'] as String?;
    final oldId = payload['scheduleId'] as String?;
    final schedules = tank.collection('feeder_schedules');
    final requestedTime = payload['scheduled_time'] as String?;
    final targetId = requestedTime ?? oldId;
    if (targetId == null) throw ArgumentError('Choose a valid schedule.');
    final targetRef = schedules.doc(targetId);
    final oldRef = oldId == null ? null : schedules.doc(oldId);

    // The original backend used random IDs. Check those legacy rows from the
    // server before the transaction; all new writes are serialized by time ID.
    try {
      if (requested != null) {
        final existing = await schedules
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 12));
        for (final doc in existing.docs) {
          if (doc.id == oldId || doc.id == targetId) continue;
          final minute = feederScheduleMinuteFromFields(doc.data());
          if (minute == null || minute != feederScheduleMinutes(requested)) {
            continue;
          }
          throw FeederScheduleConflictException(
            requested,
            ScheduleItem.fromMinuteOfDay(minute),
          );
        }
      }
      await FirebaseFirestore.instance
          .runTransaction((tx) async {
            final targetSnap = await tx.get(targetRef);
            final oldSnap = oldRef == null || oldId == targetId
                ? targetSnap
                : await tx.get(oldRef);
            if (operation == 'add' && targetSnap.exists) {
              throw FeederScheduleConflictException(
                requested!,
                ScheduleItem.fromMinuteOfDay(feederScheduleMinutes(requested)),
              );
            }
            if (operation != 'add' && !oldSnap.exists) {
              throw StateError(
                'This schedule was removed. Refresh and try again.',
              );
            }
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            if (operation == 'delete') {
              tx.delete(oldRef!);
            } else if (operation == 'toggle') {
              final enabled = payload['enabled'] == true;
              final oldData = oldSnap.data() ?? {};
              final lastOutcome = oldData['last_outcome']?.toString();
              final lastOcc = oldData['last_occurrence_at'];
              final oldEffectiveMs = oldData['effective_at_ms'] as num?;

              bool alreadyCompletedToday = false;
              if (lastOutcome == 'completed' && lastOcc != null) {
                DateTime? lastOccDt;
                if (lastOcc is Timestamp) {
                  lastOccDt = lastOcc.toDate();
                } else if (lastOcc is int) {
                  lastOccDt = DateTime.fromMillisecondsSinceEpoch(lastOcc, isUtc: true);
                }
                if (lastOccDt != null) {
                  final manilaOcc = lastOccDt.toUtc().add(const Duration(hours: 8));
                  final nowManila = DateTime.now().toUtc().add(const Duration(hours: 8));
                  if (manilaOcc.year == nowManila.year &&
                      manilaOcc.month == nowManila.month &&
                      manilaOcc.day == nowManila.day) {
                    alreadyCompletedToday = true;
                  }
                }
              }

              tx.update(oldRef!, {
                'enabled': enabled,
                'isDone': false,
                if (enabled)
                  'effective_at_ms': (alreadyCompletedToday && oldEffectiveMs != null)
                      ? oldEffectiveMs.toInt()
                      : nowMs,
              });
            } else if (operation == 'add' || operation == 'edit') {
              if (operation == 'edit' &&
                  oldId != targetId &&
                  targetSnap.exists) {
                throw FeederScheduleConflictException(
                  requested!,
                  ScheduleItem.fromMinuteOfDay(
                    feederScheduleMinutes(requested),
                  ),
                );
              }
              final data = <String, dynamic>{
                'scheduled_time': targetId,
                'days': payload['days'],
                'grams': (payload['grams'] as num).toInt(),
                'enabled': payload['enabled'] == true,
                'isDone': false,
                'effective_at_ms': nowMs,
              };
              if (operation == 'add' || oldId != targetId) {
                tx.set(targetRef, {
                  ...data,
                  'created_at': FieldValue.serverTimestamp(),
                });
                if (operation == 'edit') tx.delete(oldRef!);
              } else {
                tx.update(targetRef, {
                  ...data,
                  'time': FieldValue.delete(),
                  'ampm': FieldValue.delete(),
                  'timeValue': FieldValue.delete(),
                  'allow_high_turbidity': FieldValue.delete(),
                  'last_outcome': FieldValue.delete(),
                  'last_occurrence_at': FieldValue.delete(),
                });
              }
            } else {
              throw ArgumentError('Unknown schedule action.');
            }
            // NOTE: Only actual dispensing events belong in feeder_logs.
            // Schedule configuration changes (add, edit, toggle, delete)
            // are NOT recorded into feeder_logs.
          }, maxAttempts: 3)
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw StateError(
        'Could not confirm the schedule update. Refresh schedules before retrying.',
      );
    } on FirebaseException catch (error) {
      debugPrint(
        '[FeederService] schedule write failed: ${error.code} ${error.message}',
      );
      if (error.code == 'permission-denied') {
        throw StateError(
          'Schedule save was denied. Check that the tank is initialized and the new Firestore rules are published.',
        );
      }
      throw StateError(
        'Could not save the schedule (${error.code}). Refresh schedules before retrying.',
      );
    }
  }

  void _throwIfScheduleConflicts(
    ScheduleItem requested, {
    int? excludingIndex,
  }) {
    for (var index = 0; index < _schedules.length; index++) {
      if (index == excludingIndex) continue;
      final existing = _schedules[index];
      if (feederSchedulesConflict(requested, existing)) {
        throw FeederScheduleConflictException(requested, existing);
      }
    }
  }

  void _startScheduleTimer() {
    _scheduleTimer?.cancel();
    _scheduleTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_scheduleCheckInProgress) return;
      _scheduleCheckInProgress = true;
      unawaited(
        _checkSchedules()
            .catchError((Object error) {
              debugPrint(
                '[FeederService] Schedule reconciliation failed: $error',
              );
            })
            .whenComplete(() => _scheduleCheckInProgress = false),
      );
    });
  }

  Future<void> _checkSchedules() async {
    final generation = _listenerGeneration;
    final tankDoc = _tankDoc();
    if (tankDoc == null) return;
    _listenTodayTotals();
    final now = _manilaNow();
    final todayKey = '${now.year}-${now.month}-${now.day}';
    if (_lastCheckDate != todayKey) {
      // Wait until the Firestore listener has loaded the schedule keys. If the
      // timer marks the date first while the list is still empty, yesterday's
      // isDone values would never be reset after startup.
      if (_scheduleKeys.isEmpty) return;
      _missedLogged.clear();
      // Device outcomes carry their occurrence date; never reset them on app startup.
      _lastCheckDate = todayKey;
    }

    for (int i = 0; i < _schedules.length; i++) {
      if (generation != _listenerGeneration) return;
      final s = _schedules[i];
      if (!s.enabled || feederRecordedOutcome(s, now, _logs) != null) continue;
      // Skip schedules that are not active on today's weekday (Sunday-first).
      if (!feederScheduleRunsOnDate(s, now)) continue;
      final key = i < _scheduleKeys.length
          ? _scheduleKeys[i]
          : (s.id ?? '${s.time}_${s.ampm}');

      final scheduleMinutes = feederScheduleMinutes(s);
      final hour24 = scheduleMinutes ~/ 60;
      final m = scheduleMinutes % 60;
      final scheduleDt = DateTime(now.year, now.month, now.day, hour24, m);
      if (!feederScheduleWasEffectiveAt(s, scheduleDt)) continue;
      final occurrenceKey = '$key|$scheduleMinutes';
      if (_missedLogged.contains(occurrenceKey)) continue;

      final expectedDate = '${_months[now.month - 1]} ${now.day}, ${now.year}';
      final expectedTime = '${s.time} ${s.ampm}';
      final alreadyConfirmed = _logs.any((log) {
        final action = log.action.toLowerCase();
        return log.type == 'auto' &&
            (action.contains('dispensed feed (scheduled)') ||
                action.contains('auto feed dispensed')) &&
            log.time == expectedTime &&
            log.date == expectedDate;
      });
      if (alreadyConfirmed) continue;

      if (now.difference(scheduleDt).inMinutes >= 5) {
        const reason = 'Awaiting device confirmation';
        // Use a deterministic document ID so an app restart or multiple
        // devices cannot write duplicate "Feed skipped" logs for the same
        // schedule on the same Manila day.
        final missedDocId = 'missed_${todayKey}_${key}_$scheduleMinutes'
            .replaceAll('/', '_')
            .replaceAll(RegExp(r'[^\w.\-]'), '_');
        final missedRef = tankDoc.collection('feeder_logs').doc(missedDocId);
        var alreadyExists = false;
        try {
          alreadyExists = (await missedRef.get(
            const GetOptions(source: Source.cache),
          )).exists;
        } catch (_) {
          // No cached snapshot is normal on the first run or while offline.
        }
        if (generation != _listenerGeneration) return;

        if (alreadyExists) {
          _missedLogged.add(occurrenceKey);
          continue;
        }

        try {
          await missedRef.set({
            'action': reason,
            'type': 'pending_confirmation',
            // Store the real current UTC instant. `now` is only a Manila
            // wall-clock view used for schedule comparison/date keys.
            'logged_at': FieldValue.serverTimestamp(),
            'schedule_key': key,
            'schedule_time': expectedTime,
          });
          if (generation != _listenerGeneration) return;
          _missedLogged.add(occurrenceKey);
          debugPrint('[FeederService] Missed schedule: $key ($reason)');
        } catch (e) {
          // Do not mark the occurrence as handled when the write failed. A
          // later timer pass may retry after connectivity/permission recovers.
          debugPrint('[FeederService] Pending confirmation write failed: $e');
        }
      }
    }
  }

  @override
  void dispose() {
    _listenerGeneration++;
    _todayLogsSub?.cancel();
    _legacyTodayLogsSub?.cancel();
    _statusSub?.cancel();
    _schedulesSub?.cancel();
    _logsSub?.cancel();
    _authSub?.cancel();
    _authSub = null;
    _scheduleTimer?.cancel();
    ConnectivityService.instance.removeOnConnectCallback(_onReconnect);
    _initialized = false;
    super.dispose();
  }
}

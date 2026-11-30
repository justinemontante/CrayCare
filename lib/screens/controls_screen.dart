import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../theme/app_colors.dart';
import '../widgets/animated_banner_bubbles.dart';
import '../widgets/controls/feeder_tab.dart';
import '../widgets/controls/feed_now_sheet.dart';
import '../widgets/controls/dispensing_blower_animation.dart';
import '../widgets/controls/actuators_tab.dart';
import '../models/control_types.dart';
import '../services/feeder_service.dart';
import '../services/tank_service.dart';
import '../services/sensor_service.dart';
import '../services/settings_service.dart';
import '../services/connectivity_service.dart';
import '../services/esp_service.dart';
import '../services/actuator_log_service.dart';
import '../services/database_service.dart';
import '../services/feeder_sound_service.dart';
import '../utils/feeding_progress.dart';
import '../utils/snackbar_helper.dart';

class ControlsScreen extends StatefulWidget {
  const ControlsScreen({super.key});

  @override
  State<ControlsScreen> createState() => ControlsScreenState();
}

enum _FeedState { hidden, waiting, dispensing, done, failed }

class ControlsScreenState extends State<ControlsScreen> {
  // Feeder schedules and the ESP clock are anchored to Asia/Manila. The
  // nearest-schedule match below must compare against Manila wall-clock time,
  // not the device's local timezone.
  DateTime _manilaNow() => manilaWallClock();

  void switchToTab(int index) {
    if (index < 0 || index > 1) return;
    setState(() => _activeTab = index);
  }

  int _activeTab = 0;
  _FeedState _feedState = _FeedState.hidden;

  /// True while the current dispense was initiated by the owner tapping
  /// "Feed Now" (manual). Scheduled feeds started by the ESP32 leave this
  /// false, so the overlay can tell the two apart without a status field.
  bool _manualFeedInitiated = false;
  String? _activeCommandId;
  double? _activeFeedGrams;
  String _feedNotice =
      'No confirmation received. Check feeding history before retrying.';
  bool _wasRunning = false;
  int _lastDispenseCount = 0;
  int _dispenseCountAtStart = 0;
  Timer? _feedTimer;
  Timer? _dispenseTimer;
  bool _isTabActive = false;
  final TextEditingController _timeCtl = TextEditingController();
  final Set<String> _fedToday = {};
  String _lastDateKey = '';

  @override
  void initState() {
    super.initState();
    final svc = FeederService.instance;
    _wasRunning = svc.isRunning;
    _lastDispenseCount = svc.dispenseCount;
    _dispenseCountAtStart = svc.dispenseCount;
    _lastDateKey = _todayKey();
    svc.addListener(_onFeederUpdate);
    SensorService.instance.addListener(_onSensorDataUpdate);
    SettingsService.instance.addListener(_onSensorDataUpdate);
    ConnectivityService.instance.addListener(_onSensorDataUpdate);
    EspService.instance.addListener(_onEspUpdate);
    EspService.instance.init();
    ActuatorLogService.instance.init();
    _initActuatorModes();
    _runtimeTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _isTabActive) {
        setState(() => _computeRuntimeLabels());
      }
    });
  }

  void setTabActive(bool active) {
    if (_isTabActive == active) return;
    _isTabActive = active;
    if (active && mounted) {
      setState(() => _computeRuntimeLabels());
    }
  }

  void _updateState(VoidCallback update) {
    if (!mounted) return;
    if (_isTabActive) {
      setState(update);
    } else {
      update();
    }
  }

  void _notifyIfActive() {
    if (mounted && _isTabActive) setState(() {});
  }

  Future<void> _initActuatorModes() async {
    // actuator modes/{actuatorId} migrated to tanks/{tank_id}/actuators/{actuatorId},
    // with the mode stored under 'control_mode' instead of 'mode'.
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final profileDoc = await FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .get();
    if (profileDoc.data()?['role']?.toString().trim().toLowerCase() == 'admin') {
      return;
    }
    final tankId = uid;

    _actuatorsSub = FirebaseFirestore.instance
        .collection('tanks')
        .doc(tankId)
        .collection('actuators')
        .limit(10)
        .snapshots()
        .listen((snapshot) {
          final modes = <String, String>{};
          final reportedStates = <String, String>{};
          final lastChangedAt = <String, DateTime?>{};
          for (final doc in snapshot.docs) {
            final data = doc.data();
            modes[doc.id] =
                data['control_mode'] as String? ??
                data['mode'] as String? ??
                'auto';
            reportedStates[doc.id] =
                data['current_state']?.toString().trim().toLowerCase() ??
                'unknown';
            final rawChangedAt = data['last_changed'];
            lastChangedAt[doc.id] = rawChangedAt is Timestamp
                ? rawChangedAt.toDate().toLocal()
                : rawChangedAt is DateTime
                ? rawChangedAt.toLocal()
                : null;
          }
          _updateState(() {
            _actuatorModes = modes;
            _actuatorReportedStates = reportedStates;
            _actuatorLastChangedAt = lastChangedAt;
            _computeRuntimeLabels();
          });
        });
  }

  void _computeRuntimeLabels() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final labels = <String, String>{};

    for (final actuatorId in _actuatorReportedStates.keys) {
      final state = _actuatorReportedStates[actuatorId];
      if (state == 'off') {
        labels[actuatorId] = 'OFF';
      } else if (state == 'on') {
        final changedAt = _actuatorLastChangedAt[actuatorId];
        if (changedAt == null) {
          labels[actuatorId] = 'ON';
        } else {
          final elapsed = now - changedAt.millisecondsSinceEpoch;
          labels[actuatorId] =
              'ON · ${_formatDuration(elapsed < 0 ? 0 : elapsed ~/ 1000)}';
        }
      } else {
        labels[actuatorId] = 'Unknown';
      }
    }

    _actuatorRuntimeLabels = labels;
  }

  String _formatDuration(int seconds) {
    if (seconds < 60) return '${seconds}s';
    final minutes = seconds ~/ 60;
    if (minutes < 60) return '${minutes}m';
    final hours = minutes ~/ 60;
    final mins = minutes % 60;
    if (hours < 24) return '${hours}h ${mins}m';
    final days = hours ~/ 24;
    final hrs = hours % 24;
    return '${days}d ${hrs}h';
  }

  void _onSensorDataUpdate() {
    if (mounted && _isTabActive) setState(() {});
  }

  void _onEspUpdate() {
    if (mounted && _isTabActive) setState(() {});
  }

  @override
  void dispose() {
    FeederService.instance.removeListener(_onFeederUpdate);
    SensorService.instance.removeListener(_onSensorDataUpdate);
    SettingsService.instance.removeListener(_onSensorDataUpdate);
    ConnectivityService.instance.removeListener(_onSensorDataUpdate);
    EspService.instance.removeListener(_onEspUpdate);
    _actuatorsSub?.cancel();
    _feedTimer?.cancel();
    _dispenseTimer?.cancel();
    _runtimeTimer?.cancel();
    _timeCtl.dispose();
    unawaited(FeederSoundService.instance.stop());
    super.dispose();
  }

  String _todayKey() {
    final now = _manilaNow();
    return '${now.year}-${now.month}-${now.day}';
  }

  void _checkDateReset() {
    final key = _todayKey();
    if (_lastDateKey != key) {
      _fedToday.clear();
      _lastDateKey = key;
    }
  }

  Duration _dispenseTimeoutForGrams(double? grams) {
    if (grams == null || !grams.isFinite || grams <= 0) {
      return const Duration(seconds: 60);
    }
    return Duration(milliseconds: ((grams * 2.5 + 30.0) * 1000).round());
  }

  void _onFeederUpdate() {
    _checkDateReset();
    final svc = FeederService.instance;
    final isRunning = svc.isRunning;
    if (_manualFeedInitiated) {
      final outcome = manualFeedingOutcome(
        commandId: _activeCommandId,
        statusCommandId: svc.statusCommandId,
        status: svc.status,
        logs: svc.logs,
      );
      if (outcome != null &&
          (_feedState == _FeedState.waiting ||
              _feedState == _FeedState.dispensing)) {
        _dispenseTimer?.cancel();
        final completed = outcome == 'completed';
        _feedState = completed ? _FeedState.done : _FeedState.failed;
        if (completed) {
          unawaited(HapticFeedback.mediumImpact());
          unawaited(FeederSoundService.instance.playDone(success: true));
        } else {
          unawaited(FeederSoundService.instance.playDone(success: false));
        }
        _feedNotice = outcome == 'skipped_insufficient'
            ? 'Skipped: feed level is critical. Refill the hopper before feeding.'
            : outcome == 'blocked'
            ? (svc.statusCommandId == _activeCommandId &&
                      svc.statusReason.isNotEmpty
                  ? 'Blocked: ${svc.statusReason}'
                  : 'The feeder blocked this request. Check feeding history.')
            : 'Feeding could not be confirmed. Check feeding history before retrying.';
        _feedTimer?.cancel();
        _feedTimer = Timer(
          Duration(milliseconds: completed ? 1850 : 3800),
          () {
            _updateState(() {
              _feedState = _FeedState.hidden;
              _manualFeedInitiated = false;
              _activeCommandId = null;
              _activeFeedGrams = null;
            });
            unawaited(FeederSoundService.instance.stop());
          },
        );
      } else if (svc.statusCommandId == _activeCommandId &&
          isRunning &&
          _feedState == _FeedState.waiting) {
        _feedState = _FeedState.dispensing;
        unawaited(HapticFeedback.lightImpact());
        unawaited(FeederSoundService.instance.playDispensing());
      }
      _wasRunning = isRunning;
      _lastDispenseCount = svc.dispenseCount;
      _notifyIfActive();
      return;
    }

    // Detect start: isRunning false → true
    if (_wasRunning != isRunning) {
      if (isRunning) {
        _dispenseCountAtStart = svc.dispenseCount;
        _feedState = _FeedState.dispensing;
        unawaited(FeederSoundService.instance.playDispensing());
        _dispenseTimer?.cancel();
        _dispenseTimer = Timer(_dispenseTimeoutForGrams(_activeFeedGrams), () {
          if (!mounted) return;
          _feedNotice =
              'No confirmation received. Check feeding history before retrying.';
          _feedState = _FeedState.failed;
          unawaited(FeederSoundService.instance.playDone(success: false));
          _feedTimer?.cancel();
          _feedTimer = Timer(const Duration(seconds: 3), () {
            _updateState(() {
              _feedState = _FeedState.hidden;
              _manualFeedInitiated = false;
              _activeFeedGrams = null;
            });
            unawaited(FeederSoundService.instance.stop());
          });
          _notifyIfActive();
        });
      } else {
        _dispenseTimer?.cancel();
        // isRunning went true → false: check if feed actually dispensed
        if (_feedState == _FeedState.dispensing &&
            svc.dispenseCount == _dispenseCountAtStart) {
          _feedNotice =
              'Feeding could not be confirmed. Check feeding history before retrying.';
          _feedState = _FeedState.failed;
          unawaited(FeederSoundService.instance.playDone(success: false));
          _feedTimer?.cancel();
          _feedTimer = Timer(const Duration(seconds: 3), () {
            _updateState(() {
              _feedState = _FeedState.hidden;
              _manualFeedInitiated = false;
            });
            unawaited(FeederSoundService.instance.stop());
          });
        }
      }
      _wasRunning = isRunning;
    }

    // Detect completion: dispenseCount incremented
    if (svc.dispenseCount != _lastDispenseCount) {
      if (_feedState == _FeedState.dispensing) {
        _dispenseTimer?.cancel();
        _feedState = _FeedState.done;
        unawaited(HapticFeedback.mediumImpact());
        unawaited(FeederSoundService.instance.playDone(success: true));
        _feedTimer?.cancel();
        _feedTimer = Timer(const Duration(milliseconds: 1850), () {
          _updateState(() {
            _feedState = _FeedState.hidden;
            _manualFeedInitiated = false;
            _activeFeedGrams = null;
          });
          unawaited(FeederSoundService.instance.stop());
        });
      }
      _lastDispenseCount = svc.dispenseCount;
      // A feed the owner did not initiate is a scheduled (ESP-local) feed.
      if (!_manualFeedInitiated) _markNearestScheduleFed();
    }

    _notifyIfActive();
  }

  void _markNearestScheduleFed() {
    final now = _manilaNow();
    final svc = FeederService.instance;
    for (final s in svc.schedules) {
      int h = int.tryParse(s.time.split(':')[0]) ?? 6;
      final m = int.tryParse(s.time.split(':')[1]) ?? 0;
      if (s.ampm == 'PM' && h != 12) h += 12;
      if (s.ampm == 'AM' && h == 12) h = 0;
      final scheduleDt = DateTime(now.year, now.month, now.day, h, m);
      if (now.difference(scheduleDt).inMinutes.abs() <= 2) {
        _fedToday.add('${s.time}_${s.ampm}');
      }
    }
  }

  Map<String, String> _actuatorModes = {
    'aerator1': 'auto',
    'aerator2': 'auto',
    'pump': 'auto',
  };
  Map<String, String> _actuatorReportedStates = {};
  Map<String, DateTime?> _actuatorLastChangedAt = {};
  StreamSubscription? _actuatorsSub;
  Map<String, String> _actuatorRuntimeLabels = {};
  Timer? _runtimeTimer;

  String get _feedSafetyIssue => FeederService.instance.feedSafetyIssue();

  bool get _canFeed => _feedSafetyIssue.isEmpty;

  String get _feedBlockedReason {
    final issue = _feedSafetyIssue;
    return issue.isEmpty ? '' : 'Feed blocked: $issue';
  }

  String _manualFeedScheduleLabel(ManualFeedScheduleGuard guard) {
    final schedule = guard.schedule;
    final occurrence = guard.occurrence;
    if (schedule == null || occurrence == null) return 'the nearby schedule';
    final now = _manilaNow();
    final today = DateTime(now.year, now.month, now.day);
    final occurrenceDay = DateTime(
      occurrence.year,
      occurrence.month,
      occurrence.day,
    );
    final dayLabel = occurrenceDay == today
        ? 'today'
        : occurrenceDay == today.add(const Duration(days: 1))
        ? 'tomorrow'
        : occurrenceDay == today.subtract(const Duration(days: 1))
        ? 'yesterday'
        : '';
    return '${schedule.time} ${schedule.ampm} $dayLabel';
  }

  Future<bool> _confirmManualFeedTiming(ManualFeedScheduleGuard guard) async {
    final label = _manualFeedScheduleLabel(guard);
    final blocked = guard.isBlocked;
    final occurredAlready =
        guard.occurrence != null && guard.occurrence!.isBefore(_manilaNow());
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: !blocked,
      animationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 220),
        reverseDuration: Duration(milliseconds: 180),
      ),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: (blocked ? AppColors.critical : AppColors.warning)
                      .withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  blocked
                      ? Icons.schedule_rounded
                      : Icons.warning_amber_rounded,
                  color: blocked ? AppColors.critical : AppColors.warningDark,
                  size: 27,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                blocked
                    ? 'Scheduled feeding is due'
                    : occurredAlready
                    ? 'Feeding may be duplicated'
                    : 'Feeding times are close',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.dark,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                blocked
                    ? 'Feed Now is temporarily unavailable because an automatic feeding is scheduled at $label.'
                    : occurredAlready
                    ? 'An automatic feeding was scheduled at $label. Feeding again may result in duplicate feeding.'
                    : 'An automatic feeding is scheduled at $label. If you continue, that schedule will still run.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.subtitleText,
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 18),
              if (blocked)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Got it'),
                  ),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(dialogContext, false),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.dark,
                          side: BorderSide(color: AppColors.faintBorder),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(dialogContext, true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('Continue'),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    return result ?? false;
  }

  Future<void> _feedNow({
    required double grams,
    FeedNowCover? cover,
  }) async {
    final svc = FeederService.instance;
    if (svc.isRunning ||
        _feedState == _FeedState.waiting ||
        _feedState == _FeedState.dispensing) {
      return;
    }
    final preflightIssue = svc.feedSafetyIssue(grams: grams);
    if (preflightIssue.isNotEmpty) {
      _feedNotice = 'Feed blocked: $preflightIssue';
      setState(() => _feedState = _FeedState.failed);
      final reason = _feedNotice;
      if (mounted && reason.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(reason), backgroundColor: AppColors.critical),
        );
      }
      _feedTimer?.cancel();
      _feedTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _feedState = _FeedState.hidden);
      });
      return;
    }
    final scheduleGuard = manualFeedScheduleGuard(svc.schedules, _manilaNow());
    if (scheduleGuard.isBlocked) {
      await _confirmManualFeedTiming(scheduleGuard);
      return;
    }
    var nearScheduleConfirmed = false;
    if (scheduleGuard.needsConfirmation) {
      nearScheduleConfirmed = await _confirmManualFeedTiming(scheduleGuard);
      if (!nearScheduleConfirmed || !mounted) return;
      // Re-evaluate after the owner responds. The hard one-minute window may
      // have started while the confirmation dialog was open.
      final refreshedGuard = manualFeedScheduleGuard(
        svc.schedules,
        _manilaNow(),
      );
      if (refreshedGuard.isBlocked) {
        await _confirmManualFeedTiming(refreshedGuard);
        return;
      }
    }
    if (svc.isRunning || !mounted) return;
    final refreshedIssue = svc.feedSafetyIssue(grams: grams);
    if (refreshedIssue.isNotEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Feed blocked: $refreshedIssue'),
            backgroundColor: AppColors.critical,
          ),
        );
      }
      return;
    }
    _manualFeedInitiated = true;
    _activeFeedGrams = grams;
    _feedTimer?.cancel();
    setState(() => _feedState = _FeedState.waiting);
    _dispenseCountAtStart = svc.dispenseCount;
    _dispenseTimer?.cancel();
    _dispenseTimer = Timer(_dispenseTimeoutForGrams(grams), () {
      if (!mounted) return;
      _feedNotice =
          'No confirmation received. Check feeding history before retrying.';
      _feedState = _FeedState.failed;
      _feedTimer?.cancel();
      _feedTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) {
          setState(() {
            _feedState = _FeedState.hidden;
            _manualFeedInitiated = false;
            _activeCommandId = null;
            _activeFeedGrams = null;
          });
        }
      });
      if (mounted) setState(() {});
    });
    final request = svc.feedNow(
      grams: grams,
      nearScheduleConfirmed: nearScheduleConfirmed,
      coverScheduleKey: cover?.scheduleKey,
      coverOccurrenceAtMs: cover?.occurrenceAtMs,
      coverScheduleTime: cover?.scheduleTime,
    );
    _activeCommandId = svc.lastQueuedCommandId;
    final requestId = _activeCommandId;
    final queued = await request;
    if (!mounted || _activeCommandId != requestId) return;
    if (!queued) {
      _manualFeedInitiated = false;
      _activeCommandId = null;
      _feedNotice =
          svc.lastFeedRequestError ??
          'Could not send the Feed Now command. Check your connection.';
      _dispenseTimer?.cancel();
      if (!mounted) return;
      setState(() => _feedState = _FeedState.failed);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not send the Feed Now command. Check your connection and try again.',
          ),
          backgroundColor: AppColors.critical,
        ),
      );
      _feedTimer?.cancel();
      _feedTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _feedState = _FeedState.hidden);
      });
      return;
    }
    if (mounted) _onFeederUpdate();
  }

  /// Earliest still-outstanding schedule in the current half-day. Only the
  /// final top-up that completes the slot attaches this cover to its log, so a
  /// partial feeding never marks the schedule as completed.
  FeedNowCover? _coverForCurrentSlot(
    FeedingProgress progress,
    List<ScheduleItem> schedules,
  ) {
    final now = _manilaNow();
    final today = DateTime(now.year, now.month, now.day);
    final morning = progress.slot == FeedingSlot.morning;
    final logs = FeederService.instance.logs;

    ScheduleItem? target;
    DateTime? targetAt;
    for (final schedule in schedules) {
      if (!schedule.enabled || !feederScheduleRunsOnDate(schedule, today)) {
        continue;
      }
      final minute = feederScheduleMinutes(schedule);
      if (morning ? minute >= 720 : minute < 720) continue;

      final occurrence = DateTime(
        today.year,
        today.month,
        today.day,
        minute ~/ 60,
        minute % 60,
      );
      if (!feederScheduleWasEffectiveAt(schedule, occurrence)) continue;
      if (feederOutcomeOnDate(schedule, today) != null) continue;
      if (feederRecordedOutcome(schedule, today, logs) != null) continue;

      if (targetAt == null || occurrence.isBefore(targetAt)) {
        target = schedule;
        targetAt = occurrence;
      }
    }

    if (target?.id == null || targetAt == null) return null;
    final occurrenceUtc = DateTime.utc(
      targetAt.year,
      targetAt.month,
      targetAt.day,
      targetAt.hour,
      targetAt.minute,
    ).subtract(manilaUtcOffset);

    return FeedNowCover(
      scheduleKey: target!.id!,
      scheduleTime: '${target.time} ${target.ampm}',
      occurrenceAtMs: occurrenceUtc.millisecondsSinceEpoch,
    );
  }

  Future<void> _showFeedNowDialog() async {
    final rec = FeederRecommendation.compute();
    FeedingProgress? progress;
    FeedNowCover? cover;

    if (rec.hasData) {
      final batch = TankService.instance.selectedBatch;
      DateTime? batchStart;
      DateTime? batchEndExclusive;
      if (batch != null) {
        batchStart = feedingManilaDate(batch.stockingDate);
        final endRaw = batch.harvestDate ?? batch.endedAt;
        if (endRaw != null) {
          batchEndExclusive = feedingManilaDate(endRaw).add(
            const Duration(days: 1),
          );
        }
      }
      progress = computeFeedingProgress(
        recommendedGrams: rec.perFeedingGrams,
        logs: FeederService.instance.logs,
        now: _manilaNow(),
        batchStart: batchStart,
        batchEndExclusive: batchEndExclusive,
      );
      if (progress.canApply && !progress.isDone) {
        cover = _coverForCurrentSlot(progress, FeederService.instance.schedules);
      }
    }

    final result = await showModalBottomSheet<FeedNowResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 260),
        reverseDuration: Duration(milliseconds: 220),
      ),
      builder: (_) => FeedNowSheet(progress: progress, cover: cover),
    );
    if (!mounted || result == null) return;
    // The modal owns its input lifecycle. Start the request only after the
    // sheet has returned, never from a context being deactivated.
    await _feedNow(grams: result.grams, cover: result.cover);
  }

  String _formatTimeInput(String val) {
    final parts = val.split(':');
    if (parts.length != 2) return val;
    final h = int.tryParse(parts[0]) ?? 0;
    final m = parts[1].padLeft(2, '0');
    final ampm = h >= 12 ? 'PM' : 'AM';
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$h12:$m $ampm';
  }

  Future<bool> _addSchedule({
    required double grams,
    String days = '1111111',
  }) async {
    if (_timeCtl.text.isEmpty) return false;
    final formatted = _formatTimeInput(_timeCtl.text);
    final isPM = formatted.contains('PM');
    final hStr = formatted.split(':')[0];
    final hour = int.tryParse(hStr) ?? 6;
    final timeStr = '$hour:${formatted.split(':')[1].split(' ')[0]}';
    try {
      await FeederService.instance.addSchedule(
        timeStr,
        isPM ? 'PM' : 'AM',
        grams: grams,
        days: days,
      );
      _timeCtl.clear();
      if (mounted) {
        showBeautifulSnackbar(context, 'Feeding schedule added.', true);
      }
      return true;
    } on FeederScheduleConflictException catch (error) {
      _showScheduleConflict(error);
      return false;
    } catch (error) {
      if (mounted) {
        showBeautifulSnackbar(
          context,
          _scheduleErrorText(error),
          false,
          title: 'Schedule not added',
        );
      }
      return false;
    }
  }

  Future<void> _deleteSchedule(int index) async {
    try {
      await FeederService.instance.deleteSchedule(index);
    } catch (_) {
      if (!mounted) return;
      showBeautifulSnackbar(
        context,
        'Could not remove the schedule. Please try again.',
        false,
        title: 'Schedule not removed',
      );
    }
  }

  Future<bool> _editSchedule(int index, ScheduleItem item) async {
    final grams = item.grams;
    if (grams == null) {
      if (mounted) {
        showBeautifulSnackbar(
          context,
          'Enter the feeding amount before saving this schedule.',
          false,
          title: 'Grams required',
        );
      }
      return false;
    }
    try {
      await FeederService.instance.editSchedule(
        index,
        time: item.time,
        ampm: item.ampm,
        enabled: item.enabled,
        grams: grams,
        days: item.days,
      );
      return true;
    } on FeederScheduleConflictException catch (error) {
      _showScheduleConflict(error);
      return false;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not save schedule: ${_scheduleErrorText(error)}',
            ),
          ),
        );
      }
      return false;
    }
  }

  Future<void> _toggleSchedule(int index, bool enabled) async {
    try {
      await FeederService.instance.toggleSchedule(index, enabled);
    } on FeederScheduleConflictException catch (error) {
      _showScheduleConflict(error);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not update schedule: ${_scheduleErrorText(error)}',
            ),
          ),
        );
      }
    }
  }

  /// Service failures surface as `StateError`/`ArgumentError`, whose
  /// [Object.toString] prefixes the human message with "Bad state: " /
  /// "Invalid argument: ". Show only the message the service wrote.
  static String _scheduleErrorText(Object error) {
    final text = error.toString();
    for (final prefix in ['Bad state: ', 'Exception: ', 'Invalid argument: ']) {
      if (text.startsWith(prefix)) return text.substring(prefix.length);
    }
    return text;
  }

  void _showScheduleConflict(FeederScheduleConflictException error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error.message),
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.critical,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  void _setActuatorMode(String actuatorId, String mode) {
    setState(() => _actuatorModes[actuatorId] = mode);
    DatabaseService.instance
        .saveActuatorMode(actuatorId: actuatorId, mode: mode)
        .catchError((e) {
          debugPrint('[Controls] ERROR saving $actuatorId: $e');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Failed to save $actuatorId mode: $e'),
                backgroundColor: Colors.redAccent,
              ),
            );
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    final sensors = SensorService.instance;
    final hasFeedLevel = sensors.hasSensorData('feedlevel');

    return Container(
      color: Colors.white,
      child: Stack(
        children: [
          Column(
            children: [
              _buildHeader(),
              _buildTabBar(),
              Expanded(
                child: IndexedStack(
                  index: _activeTab,
                  children: [
                    FeederTab(
                      schedules: FeederService.instance.schedules,
                      timeCtl: _timeCtl,
                      onFeedNow: _showFeedNowDialog,
                      onAddSchedule: (grams, days) =>
                          _addSchedule(grams: grams, days: days),
                      waterQualityWarnings:
                          FeederService.instance.waterQualityWarnings,
                      onDeleteSchedule: (index) =>
                          unawaited(_deleteSchedule(index)),
                      onEditSchedule: (index, item) =>
                          _editSchedule(index, item),
                      onToggleSchedule: (index, enabled) =>
                          unawaited(_toggleSchedule(index, enabled)),
                      feederLogs: FeederService.instance.logs,
                      fedToday: _fedToday,
                      isOnline: FeederService.instance.isOnline,
                      isRunning: FeederService.instance.isRunning,
                      canFeed: _canFeed,
                      feedBlockedReason: _feedBlockedReason,
                      feedLevelPercent: hasFeedLevel
                          ? sensors.getLatestValue('feedlevel')
                          : null,
                      feedLevelZone: hasFeedLevel
                          ? sensors.getZone('feedlevel')
                          : null,
                      estimatedConsumptionToday:
                          FeederService.instance.estimatedConsumptionToday,
                    ),
                    ActuatorsTab(
                      actuatorModes: _actuatorModes,
                      actuatorReportedStates: _actuatorReportedStates,
                      onSetActuatorMode: _setActuatorMode,
                      onShowGroupLog: _showActuatorGroupLog,
                      actuatorRuntimeLabels: _actuatorRuntimeLabels,
                      isOnline: EspService.instance.isEspOnline,
                    ),
                  ],
                ),
              ),
            ],
          ),
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: _feedState == _FeedState.hidden
                  ? const SizedBox.shrink(key: ValueKey('feed-overlay-hidden'))
                  : _buildFeedOverlay(),
            ),
          ),
        ],
      ),
    );
  }

  double? _resolveOverlayFeedGrams(bool isScheduled) {
    if (_activeFeedGrams != null && _activeFeedGrams! > 0) {
      return _activeFeedGrams;
    }
    if (!isScheduled) return null;
    final now = _manilaNow();
    for (final s in FeederService.instance.schedules) {
      if (!s.enabled) continue;
      int h = int.tryParse(s.time.split(':')[0]) ?? 6;
      final m = int.tryParse(s.time.split(':')[1]) ?? 0;
      if (s.ampm == 'PM' && h != 12) h += 12;
      if (s.ampm == 'AM' && h == 12) h = 0;
      final scheduleDt = DateTime(now.year, now.month, now.day, h, m);
      final g = s.grams;
      if (now.difference(scheduleDt).inMinutes.abs() <= 3 &&
          g != null &&
          g > 0) {
        return g;
      }
    }
    return null;
  }

  Widget _buildFeedOverlay() {
    final isFailed = _feedState == _FeedState.failed;
    final isDone = _feedState == _FeedState.done;
    final isDispensing = _feedState == _FeedState.dispensing;
    final isWaiting = _feedState == _FeedState.waiting;
    final triggerSource = FeederService.instance.triggerSource
        .trim()
        .toLowerCase();
    final isOnsite = !_manualFeedInitiated && triggerSource == 'onsite';
    final isScheduled = !_manualFeedInitiated && triggerSource != 'onsite';

    final (String modeLabel, IconData modeIcon) = isOnsite
        ? ('Onsite Button', Icons.touch_app_rounded)
        : isScheduled
        ? ('Scheduled Feed', Icons.event_repeat_rounded)
        : ('Manual Feed', Icons.bolt_rounded);

    final (String title, String subtitle) = switch ((
      isFailed,
      isDone,
      isDispensing,
      isOnsite,
      isScheduled,
    )) {
      (true, _, _, _, _) => ('Feeding Update', _feedNotice),
      (_, true, _, true, _) => (
        'Onsite Feed Complete!',
        'Feed pellets have been scattered into your tank.',
      ),
      (_, true, _, _, true) => (
        'Scheduled Feed Complete!',
        'Scheduled feed ration has been dispensed into the tank.',
      ),
      (_, true, _, false, false) => (
        'Feed Complete!',
        'Feed pellets have been dispensed into your tank.',
      ),
      (_, _, true, true, _) => (
        'Onsite Feeding...',
        'Blower is scattering feed pellets via physical button.',
      ),
      (_, _, true, _, true) => (
        'Auto-Feeding...',
        'Blower is scattering your scheduled feed ration.',
      ),
      (_, _, true, false, false) => (
        'Dispensing Feed...',
        'Blower is scattering pellets across the tank.',
      ),
      _ => (
        'Connecting to Feeder...',
        'Sending dispense command and verifying hopper safety.',
      ),
    };

    return Material(
      key: const ValueKey('feed-overlay-visible'),
      type: MaterialType.transparency,
      child: FeederDispenseModal(
        stageKey: '${_feedState.name}_${isOnsite}_$isScheduled',
        isWaiting: isWaiting,
        isDispensing: isDispensing,
        isDone: isDone,
        isFailed: isFailed,
        modeLabel: modeLabel,
        modeIcon: modeIcon,
        grams: _resolveOverlayFeedGrams(isScheduled),
        title: title,
        subtitle: subtitle,
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFF8FFFF),
            Color(0xFFF2FDFD),
            Color(0xFFE8FAFA),
            Color(0xFFDAF4F5),
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: AppShadows.brandCard,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBannerBubbles(),
            ),
          ),
          const Positioned(
            right: 0,
            bottom: 0,
            width: 220,
            height: 140,
            child: IgnorePointer(
              child: AnimatedBannerArt(
                assetPath: 'assets/images/controls_image.png',
                swayAmount: 0.048,
                breathAmount: 0.018,
                floatYAmount: 0.0,
                duration: Duration(milliseconds: 3800),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(width: 14),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Controls',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.dark,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Feeder & Actuators',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.dark.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabBar() {
    final tabs = [
      (Icons.bubble_chart, 'Feeding'),
      (Icons.developer_board_outlined, 'Actuators'),
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: AppColors.dark.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: List.generate(tabs.length, (i) {
          final isActive = _activeTab == i;
          return Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _activeTab = i),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: isActive ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: isActive
                      ? [
                          BoxShadow(
                            color: AppColors.dark.withValues(alpha: 0.05),
                            blurRadius: 10,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      tabs[i].$1,
                      size: 14,
                      color: isActive
                          ? AppColors.primary
                          : AppColors.dark.withValues(alpha: 0.4),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      tabs[i].$2,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isActive
                            ? AppColors.primary
                            : AppColors.dark.withValues(alpha: 0.4),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  void _showActuatorGroupLog(
    BuildContext context,
    String label,
    List<(String, String, String, String?)> actuators,
  ) {
    final allLogs = <LogEntry>[];
    for (final d in actuators) {
      final actuatorId = d.$1;
      final logs = ActuatorLogService.instance.getLogs(actuatorId);
      allLogs.addAll(logs);
    }
    allLogs.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final imageAsset = actuators.isNotEmpty ? actuators.first.$4 : null;
    _showActuatorLogSheet(
      context,
      label,
      '',
      '',
      allLogs,
      null,
      imageAsset: imageAsset,
    );
  }

  List<Widget> _buildGroupedActuatorLogEntries(List<LogEntry> logs) {
    final groups = <String, List<LogEntry>>{};
    for (final log in logs) {
      final date = log.date.isEmpty ? 'Date unavailable' : log.date;
      groups.putIfAbsent(date, () => <LogEntry>[]).add(log);
    }

    final now = DateTime.now();
    final today = _formatActuatorLogDate(now);
    final yesterday = _formatActuatorLogDate(
      now.subtract(const Duration(days: 1)),
    );

    return [
      for (final group in groups.entries) ...[
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 7),
          child: Row(
            children: [
              Icon(
                Icons.calendar_today_rounded,
                size: 11,
                color: AppColors.primary.withValues(alpha: 0.8),
              ),
              const SizedBox(width: 6),
              Text(
                group.key == today
                    ? 'Today · ${group.key}'
                    : group.key == yesterday
                    ? 'Yesterday · ${group.key}'
                    : group.key,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: AppColors.dark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  height: 1,
                  color: AppColors.dark.withValues(alpha: 0.08),
                ),
              ),
            ],
          ),
        ),
        for (final log in group.value) _buildActuatorLogEntry(log),
      ],
    ];
  }

  String _formatActuatorLogDate(DateTime date) {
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
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  Widget _buildActuatorLogEntry(LogEntry log) {
    final color = switch (log.type.toLowerCase()) {
      'on' => AppColors.primary,
      'auto' => AppColors.warning,
      'off' => AppColors.critical,
      _ => AppColors.dark.withValues(alpha: 0.35),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.dark.withValues(alpha: 0.025),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: AppColors.dark.withValues(alpha: 0.06)),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  log.action,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.dark,
                  ),
                ),
                if (log.time.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    log.time,
                    style: TextStyle(
                      fontSize: 9,
                      color: AppColors.dark.withValues(alpha: 0.48),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showActuatorLogSheet(
    BuildContext context,
    String title,
    String subtitle,
    String mode,
    List<LogEntry> logs,
    String? actuatorId, {
    String? imageAsset,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 260),
        reverseDuration: Duration(milliseconds: 220),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.75,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: const Color(
                              0xFF1FA5A5,
                            ).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: imageAsset != null
                              ? Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: Image.asset(
                                    imageAsset,
                                    fit: BoxFit.contain,
                                  ),
                                )
                              : Icon(
                                  Icons.air,
                                  size: 22,
                                  color: AppColors.primary,
                                ),
                        ),
                        const SizedBox(width: 14),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: AppColors.dark,
                              ),
                            ),
                            Text(
                              subtitle,
                              style: TextStyle(
                                fontSize: 10,
                                color: const Color(
                                  0xFF0B3C49,
                                ).withValues(alpha: 0.45),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    if (actuatorId != null) ...[
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: mode == 'on'
                                  ? const Color(
                                      0xFF1FA5A5,
                                    ).withValues(alpha: 0.12)
                                  : mode == 'auto'
                                  ? const Color(
                                      0xFFf59e0b,
                                    ).withValues(alpha: 0.12)
                                  : const Color(
                                      0xFFE63946,
                                    ).withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              mode.toUpperCase(),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: mode == 'on'
                                    ? AppColors.primary
                                    : mode == 'auto'
                                    ? const Color(0xFFc97d08)
                                    : AppColors.critical,
                              ),
                            ),
                          ),
                          Text(
                            'Last changed: ${logs.isNotEmpty ? logs.first.time : '--'}',
                            style: TextStyle(
                              fontSize: 9,
                              color: const Color(
                                0xFF0B3C49,
                              ).withValues(alpha: 0.4),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'ACTIVITY LOG',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: AppColors.darkWith(0.4),
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${logs.length}',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (logs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Center(
                          child: Text(
                            'No activity yet.',
                            style: TextStyle(
                              fontSize: 11,
                              color: const Color(
                                0xFF0B3C49,
                              ).withValues(alpha: 0.35),
                            ),
                          ),
                        ),
                      )
                    else
                      ..._buildGroupedActuatorLogEntries(logs),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: TextButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text(
                          'Close',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

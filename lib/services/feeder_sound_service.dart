import 'package:flutter/foundation.dart';
import 'package:audioplayers/audioplayers.dart';
import 'notification_service.dart';

/// Isolated feeder dispensing sound service.
/// - Animations are NEVER touched — this only plays audio.
/// - All calls are try/catch; missing assets or errors = silent fallback (no crash).
/// - Respects user's sound setting from notification_settings/preferences.
/// - Hum loops during dispensing, stops on done/failed/hidden.
class FeederSoundService {
  static final FeederSoundService instance = FeederSoundService._();
  FeederSoundService._();

  AudioPlayer? _humPlayer;
  AudioPlayer? _fxPlayer;
  bool _humPlaying = false;

  bool get _shouldPlaySound {
    try {
      // If NotificationService not yet initialized, default to true (device volume controls it).
      return NotificationService.instance.isSoundEnabled;
    } catch (_) {
      return true;
    }
  }

  Future<void> _ensureHumPlayer() async {
    _humPlayer ??= AudioPlayer();
    try {
      await _humPlayer!.setReleaseMode(ReleaseMode.loop);
      await _humPlayer!.setVolume(0.32);
    } catch (_) {}
  }

  Future<void> _ensureFxPlayer() async {
    _fxPlayer ??= AudioPlayer();
    try {
      await _fxPlayer!.setReleaseMode(ReleaseMode.stop);
    } catch (_) {}
  }

  /// Called when dispensing starts (isRunning true or _feedState waiting->dispensing).
  Future<void> playDispensing() async {
    if (!_shouldPlaySound) return;
    try {
      await _ensureHumPlayer();
      if (_humPlaying) return;
      // Loop-friendly hum; if file missing, AudioPlayers throws — we swallow.
      await _humPlayer!.play(
        AssetSource('sounds/blower_hum.mp3'),
        volume: 0.32,
      );
      _humPlaying = true;
      if (kDebugMode) debugPrint('[FeederSound] hum play');
    } catch (e) {
      if (kDebugMode) debugPrint('[FeederSound] playDispensing skipped: $e');
      _humPlaying = false;
    }
  }

  /// Called when dispensing ends or overlay hides.
  Future<void> stop() async {
    try {
      if (_humPlayer != null && _humPlaying) {
        await _humPlayer!.stop();
        if (kDebugMode) debugPrint('[FeederSound] hum stop');
      }
    } catch (_) {}
    _humPlaying = false;
  }

  /// Celebratory sound on completed, soft buzz on failed.
  Future<void> playDone({required bool success}) async {
    try {
      await stop();
      if (!_shouldPlaySound) return;
      await _ensureFxPlayer();
      final asset = success ? 'sounds/done_ding.mp3' : 'sounds/error_buzz.mp3';
      await _fxPlayer!.play(AssetSource(asset), volume: success ? 0.85 : 0.5);
      if (kDebugMode) debugPrint('[FeederSound] playDone success=$success');
    } catch (e) {
      if (kDebugMode) debugPrint('[FeederSound] playDone skipped: $e');
    }
  }

  /// Optional single puff/splash per pellet — call sparingly to avoid spam.
  Future<void> playTick() async {
    if (!_shouldPlaySound) return;
    try {
      await _ensureFxPlayer();
      await _fxPlayer!.play(AssetSource('sounds/puff_tick.mp3'), volume: 0.25);
    } catch (_) {}
  }

  Future<void> dispose() async {
    try {
      await _humPlayer?.dispose();
      await _fxPlayer?.dispose();
    } catch (_) {}
    _humPlayer = null;
    _fxPlayer = null;
    _humPlaying = false;
  }
}

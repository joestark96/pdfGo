import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Offline metronome engine backed by Android AudioTrack clicks.
class MetronomeService extends ChangeNotifier {
  static const MethodChannel _channel = MethodChannel(
    'com.librepdf.reader/metronome',
  );

  Timer? _timer;
  bool _isPlaying = false;
  int _bpm = 90;
  int _beatsPerMeasure = 4;
  int _currentBeat = 0; // 1-based while playing, 0 when stopped
  final List<DateTime> _tapTimes = [];

  bool get isPlaying => _isPlaying;
  int get bpm => _bpm;
  int get beatsPerMeasure => _beatsPerMeasure;
  int get currentBeat => _currentBeat;

  void setBpm(int value) {
    final clamped = value.clamp(40, 220);
    if (_bpm == clamped) return;
    _bpm = clamped;
    if (_isPlaying) {
      _restartTimer();
    }
    notifyListeners();
  }

  void setBeatsPerMeasure(int beats) {
    if (beats < 1 || beats > 12 || _beatsPerMeasure == beats) return;
    _beatsPerMeasure = beats;
    if (_currentBeat > _beatsPerMeasure) {
      _currentBeat = 1;
    }
    notifyListeners();
  }

  void tapTempo() {
    final now = DateTime.now();
    if (_tapTimes.isNotEmpty &&
        now.difference(_tapTimes.last).inMilliseconds > 2000) {
      _tapTimes.clear();
    }
    _tapTimes.add(now);
    if (_tapTimes.length > 5) {
      _tapTimes.removeAt(0);
    }
    if (_tapTimes.length >= 2) {
      var totalMs = 0;
      for (var i = 1; i < _tapTimes.length; i++) {
        totalMs += _tapTimes[i].difference(_tapTimes[i - 1]).inMilliseconds;
      }
      final avgMs = totalMs / (_tapTimes.length - 1);
      if (avgMs > 0) {
        setBpm((60000 / avgMs).round());
      }
    }
  }

  void toggle() {
    if (_isPlaying) {
      stop();
    } else {
      start();
    }
  }

  void start() {
    _isPlaying = true;
    _currentBeat = 0;
    _fireBeat();
    _restartTimer();
    notifyListeners();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _isPlaying = false;
    _currentBeat = 0;
    notifyListeners();
  }

  void _restartTimer() {
    _timer?.cancel();
    final intervalMs = (60000 / _bpm).round().clamp(250, 2000);
    _timer = Timer.periodic(
      Duration(milliseconds: intervalMs),
      (_) => _fireBeat(),
    );
  }

  void _fireBeat() {
    _currentBeat = (_currentBeat % _beatsPerMeasure) + 1;
    final accent = _currentBeat == 1;
    _channel.invokeMethod<void>('tick', {'accent': accent}).catchError((_) {});
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

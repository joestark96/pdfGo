import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'musicxml_parser.dart';

/// Offline polyphonic MusicXML playback service backed by Android AudioTrack.
class MusicPlaybackService extends ChangeNotifier {
  static const MethodChannel _channel = MethodChannel(
    'com.librepdf.reader/metronome',
  );

  bool _isPlaying = false;
  int _activeMeasureIndex = -1;
  int _bpm = 90;
  int _playbackToken = 0;

  bool get isPlaying => _isPlaying;
  int get activeMeasureIndex => _activeMeasureIndex;
  int get bpm => _bpm;

  void setBpm(int value) {
    _bpm = value.clamp(40, 220);
    notifyListeners();
  }

  static double noteToFrequency(String step, int alter, int octave) {
    const semitones = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11};
    final base = semitones[step.toUpperCase()] ?? 0;
    final midi = (octave + 1) * 12 + base + alter;
    return 440.0 * math.pow(2.0, (midi - 69) / 12.0);
  }

  static int noteDurationMs(String noteType, int dots, int bpm) {
    final quarterMs = 60000.0 / bpm.clamp(40, 220);
    final multiplier = switch (noteType) {
      'whole' => 4.0,
      'half' => 2.0,
      'quarter' => 1.0,
      'eighth' => 0.5,
      '16th' => 0.25,
      '32nd' => 0.125,
      _ => 1.0,
    };
    var total = quarterMs * multiplier;
    var add = total * 0.5;
    for (var i = 0; i < dots; i++) {
      total += add;
      add *= 0.5;
    }
    return total.round().clamp(80, 4000);
  }

  Future<void> playPart(MusicPart part, {int startMeasureIndex = 0}) async {
    stop();
    if (part.measures.isEmpty) return;

    final token = ++_playbackToken;
    _isPlaying = true;
    notifyListeners();

    for (var mIdx = startMeasureIndex; mIdx < part.measures.length; mIdx++) {
      if (!_isPlaying || token != _playbackToken) break;
      _activeMeasureIndex = mIdx;
      notifyListeners();

      final measure = part.measures[mIdx];
      final events = _groupChordEvents(measure.notes);
      for (final group in events) {
        if (!_isPlaying || token != _playbackToken) break;
        final lead = group.first;
        final durMs = noteDurationMs(lead.noteType, lead.dots, _bpm);
        final freqs = group
            .where((n) => !n.isRest)
            .map((n) => noteToFrequency(n.step, n.alter, n.octave))
            .toList();

        if (freqs.isNotEmpty) {
          _channel
              .invokeMethod<void>('playNotes', {
                'frequencies': freqs,
                'durationMs': durMs,
              })
              .catchError((_) {});
        }
        await Future<void>.delayed(Duration(milliseconds: durMs));
      }
    }

    if (token == _playbackToken) {
      _isPlaying = false;
      _activeMeasureIndex = -1;
      notifyListeners();
    }
  }

  List<List<MusicNote>> _groupChordEvents(List<MusicNote> notes) {
    final groups = <List<MusicNote>>[];
    for (final note in notes) {
      if (note.isChord && groups.isNotEmpty) {
        groups.last.add(note);
      } else {
        groups.add([note]);
      }
    }
    return groups;
  }

  void stop() {
    _playbackToken++;
    if (_isPlaying || _activeMeasureIndex != -1) {
      _isPlaying = false;
      _activeMeasureIndex = -1;
      notifyListeners();
    }
    _channel.invokeMethod<void>('stopNotes').catchError((_) {});
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

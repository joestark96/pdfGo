import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

class TtsService extends ChangeNotifier {
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;
  bool _isSpeaking = false;
  double _rate = 0.5;

  List<String> _chunks = const [];
  int _chunkIndex = 0;
  VoidCallback? _onAllFinished;
  int _sessionId = 0;

  bool get isSpeaking => _isSpeaking;
  double get rate => _rate;

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    _initialized = true;
    try {
      await _tts.awaitSpeakCompletion(true);
      await _tts.setLanguage('es-MX');
      await _tts.setSpeechRate(_rate);
      await _tts.setPitch(1.0);
    } catch (_) {}
  }

  Future<void> setRate(double rate) async {
    _rate = rate.clamp(0.2, 1.0);
    await _ensureInitialized();
    await _tts.setSpeechRate(_rate);
    notifyListeners();
  }

  Future<void> speakText(String rawText, {VoidCallback? onFinished}) async {
    final cleaned = rawText.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) {
      onFinished?.call();
      return;
    }

    await stop();
    await _ensureInitialized();

    _sessionId++;
    final currentSession = _sessionId;
    _chunks = _splitIntoChunks(cleaned, maxLen: 360);
    _chunkIndex = 0;
    _onAllFinished = onFinished;
    _isSpeaking = true;
    notifyListeners();

    unawaited(_speakNext(currentSession));
  }

  Future<void> _speakNext(int sessionId) async {
    while (_isSpeaking &&
        sessionId == _sessionId &&
        _chunkIndex < _chunks.length) {
      final chunk = _chunks[_chunkIndex];
      try {
        await _tts.speak(chunk);
      } catch (_) {
        break;
      }
      if (!_isSpeaking || sessionId != _sessionId) return;
      _chunkIndex++;
    }

    if (sessionId == _sessionId && _isSpeaking) {
      _isSpeaking = false;
      notifyListeners();
      _onAllFinished?.call();
    }
  }

  Future<void> stop() async {
    _sessionId++;
    _isSpeaking = false;
    _chunks = const [];
    _chunkIndex = 0;
    _onAllFinished = null;
    try {
      await _tts.stop();
    } catch (_) {}
    notifyListeners();
  }

  List<String> _splitIntoChunks(String text, {int maxLen = 360}) {
    final sentences = text.split(RegExp(r'(?<=[.!?])\s+'));
    final result = <String>[];
    final buf = StringBuffer();

    for (final s in sentences) {
      if (s.length > maxLen) {
        if (buf.isNotEmpty) {
          result.add(buf.toString().trim());
          buf.clear();
        }
        for (var i = 0; i < s.length; i += maxLen) {
          final end = (i + maxLen < s.length) ? i + maxLen : s.length;
          result.add(s.substring(i, end).trim());
        }
        continue;
      }
      if (buf.length + s.length + 1 > maxLen && buf.isNotEmpty) {
        result.add(buf.toString().trim());
        buf.clear();
      }
      if (buf.isNotEmpty) buf.write(' ');
      buf.write(s);
    }
    if (buf.isNotEmpty) {
      result.add(buf.toString().trim());
    }
    return result.where((c) => c.isNotEmpty).toList();
  }

  @override
  void dispose() {
    _sessionId++;
    _tts.stop();
    super.dispose();
  }
}

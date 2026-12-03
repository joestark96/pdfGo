import 'dart:async';
import 'package:flutter/services.dart';

class IntentService {
  static const MethodChannel _methodChannel = MethodChannel(
    'com.librepdf.reader/intent',
  );
  static const EventChannel _eventChannel = EventChannel(
    'com.librepdf.reader/intent_stream',
  );

  Future<List<String>> getInitialPdfPaths() async {
    try {
      final result = await _methodChannel.invokeListMethod<String>(
        'getInitialPdfPaths',
      );
      return result?.where((p) => p.isNotEmpty).toList() ?? const [];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  Stream<List<String>> get incomingPdfPathsStream {
    return _eventChannel
        .receiveBroadcastStream()
        .map((event) {
          if (event is List) {
            return event
                .whereType<String>()
                .where((p) => p.isNotEmpty)
                .toList();
          }
          return const <String>[];
        })
        .handleError((Object _) {});
  }
}

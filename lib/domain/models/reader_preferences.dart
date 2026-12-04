import 'package:flutter/material.dart';

enum ReaderScrollMode { verticalContinuous, horizontalPaged }

enum ReaderColorMode { normal, nightInverted, sepia }

enum ReaderOrientationLock { auto, portrait, landscape }

@immutable
class ReaderPreferences {
  const ReaderPreferences({
    this.scrollMode = ReaderScrollMode.verticalContinuous,
    this.colorMode = ReaderColorMode.normal,
    this.themeMode = ThemeMode.system,
    this.keepScreenOn = false,
    this.orientationLock = ReaderOrientationLock.auto,
    this.epubFontSize = 18.0,
    this.ttsRate = 0.5,
  });

  final ReaderScrollMode scrollMode;
  final ReaderColorMode colorMode;
  final ThemeMode themeMode;
  final bool keepScreenOn;
  final ReaderOrientationLock orientationLock;
  final double epubFontSize;
  final double ttsRate;

  ReaderPreferences copyWith({
    ReaderScrollMode? scrollMode,
    ReaderColorMode? colorMode,
    ThemeMode? themeMode,
    bool? keepScreenOn,
    ReaderOrientationLock? orientationLock,
    double? epubFontSize,
    double? ttsRate,
  }) {
    return ReaderPreferences(
      scrollMode: scrollMode ?? this.scrollMode,
      colorMode: colorMode ?? this.colorMode,
      themeMode: themeMode ?? this.themeMode,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      orientationLock: orientationLock ?? this.orientationLock,
      epubFontSize: epubFontSize ?? this.epubFontSize,
      ttsRate: ttsRate ?? this.ttsRate,
    );
  }

  Map<String, Object?> toJson() => {
    'scrollMode': scrollMode.name,
    'colorMode': colorMode.name,
    'themeMode': themeMode.name,
    'keepScreenOn': keepScreenOn,
    'orientationLock': orientationLock.name,
    'epubFontSize': epubFontSize,
    'ttsRate': ttsRate,
  };

  factory ReaderPreferences.fromJson(Map<String, Object?> json) {
    return ReaderPreferences(
      scrollMode: ReaderScrollMode.values.firstWhere(
        (m) => m.name == json['scrollMode'],
        orElse: () => ReaderScrollMode.verticalContinuous,
      ),
      colorMode: ReaderColorMode.values.firstWhere(
        (m) => m.name == json['colorMode'],
        orElse: () => ReaderColorMode.normal,
      ),
      themeMode: ThemeMode.values.firstWhere(
        (m) => m.name == json['themeMode'],
        orElse: () => ThemeMode.system,
      ),
      keepScreenOn: (json['keepScreenOn'] as bool?) ?? false,
      orientationLock: ReaderOrientationLock.values.firstWhere(
        (m) => m.name == json['orientationLock'],
        orElse: () => ReaderOrientationLock.auto,
      ),
      epubFontSize: (json['epubFontSize'] as num?)?.toDouble() ?? 18.0,
      ttsRate: (json['ttsRate'] as num?)?.toDouble() ?? 0.5,
    );
  }
}

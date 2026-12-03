import 'package:flutter/material.dart';

enum ReaderScrollMode { verticalContinuous, horizontalPaged }

enum ReaderColorMode { normal, nightInverted, sepia }

@immutable
class ReaderPreferences {
  const ReaderPreferences({
    this.scrollMode = ReaderScrollMode.verticalContinuous,
    this.colorMode = ReaderColorMode.normal,
    this.themeMode = ThemeMode.system,
  });

  final ReaderScrollMode scrollMode;
  final ReaderColorMode colorMode;
  final ThemeMode themeMode;

  ReaderPreferences copyWith({
    ReaderScrollMode? scrollMode,
    ReaderColorMode? colorMode,
    ThemeMode? themeMode,
  }) {
    return ReaderPreferences(
      scrollMode: scrollMode ?? this.scrollMode,
      colorMode: colorMode ?? this.colorMode,
      themeMode: themeMode ?? this.themeMode,
    );
  }

  Map<String, Object?> toJson() => {
    'scrollMode': scrollMode.name,
    'colorMode': colorMode.name,
    'themeMode': themeMode.name,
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
    );
  }
}

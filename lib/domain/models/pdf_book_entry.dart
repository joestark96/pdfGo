import 'package:flutter/foundation.dart';

@immutable
class PdfBookEntry {
  const PdfBookEntry({
    required this.path,
    required this.title,
    required this.sizeBytes,
    required this.lastOpenedAt,
    this.pageCount = 0,
    this.lastPage = 1,
    this.isFavorite = false,
    this.tag = '',
  });

  final String path;
  final String title;
  final int sizeBytes;
  final DateTime lastOpenedAt;
  final int pageCount;
  final int lastPage;
  final bool isFavorite;
  final String tag;

  bool get isEpub => path.toLowerCase().endsWith('.epub');
  bool get isMusicXml =>
      path.toLowerCase().endsWith('.musicxml') ||
      path.toLowerCase().endsWith('.mxl');

  double get readingProgress {
    if (pageCount <= 0) return 0;
    return (lastPage / pageCount).clamp(0.0, 1.0);
  }

  PdfBookEntry copyWith({
    String? path,
    String? title,
    int? sizeBytes,
    DateTime? lastOpenedAt,
    int? pageCount,
    int? lastPage,
    bool? isFavorite,
    String? tag,
  }) {
    return PdfBookEntry(
      path: path ?? this.path,
      title: title ?? this.title,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
      pageCount: pageCount ?? this.pageCount,
      lastPage: lastPage ?? this.lastPage,
      isFavorite: isFavorite ?? this.isFavorite,
      tag: tag ?? this.tag,
    );
  }

  Map<String, Object?> toJson() => {
    'path': path,
    'title': title,
    'sizeBytes': sizeBytes,
    'lastOpenedAt': lastOpenedAt.toIso8601String(),
    'pageCount': pageCount,
    'lastPage': lastPage,
    'isFavorite': isFavorite,
    'tag': tag,
  };

  factory PdfBookEntry.fromJson(Map<String, Object?> json) {
    return PdfBookEntry(
      path: (json['path'] as String?) ?? '',
      title: (json['title'] as String?) ?? 'Documento.pdf',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      lastOpenedAt:
          DateTime.tryParse((json['lastOpenedAt'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      pageCount: (json['pageCount'] as num?)?.toInt() ?? 0,
      lastPage: (json['lastPage'] as num?)?.toInt() ?? 1,
      isFavorite: (json['isFavorite'] as bool?) ?? false,
      tag: (json['tag'] as String?) ?? '',
    );
  }
}

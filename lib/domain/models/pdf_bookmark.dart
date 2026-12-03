import 'package:flutter/foundation.dart';

@immutable
class PdfBookmark {
  const PdfBookmark({
    required this.id,
    required this.pageNumber,
    required this.label,
    required this.createdAt,
  });

  final String id;
  final int pageNumber;
  final String label;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'pageNumber': pageNumber,
    'label': label,
    'createdAt': createdAt.toIso8601String(),
  };

  factory PdfBookmark.fromJson(Map<String, Object?> json) {
    return PdfBookmark(
      id: (json['id'] as String?) ?? '',
      pageNumber: (json['pageNumber'] as num?)?.toInt() ?? 1,
      label: (json['label'] as String?) ?? 'Página',
      createdAt:
          DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

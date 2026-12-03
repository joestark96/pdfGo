import 'dart:convert';
import 'package:flutter/foundation.dart';

@immutable
class SavedSignature {
  const SavedSignature({
    required this.id,
    required this.name,
    required this.pngBase64,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String pngBase64;
  final DateTime createdAt;

  Uint8List get pngBytes => base64Decode(pngBase64);

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'pngBase64': pngBase64,
    'createdAt': createdAt.toIso8601String(),
  };

  factory SavedSignature.fromJson(Map<String, Object?> json) {
    return SavedSignature(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Firma',
      pngBase64: (json['pngBase64'] as String?) ?? '',
      createdAt:
          DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

import 'dart:ui';
import 'package:flutter/foundation.dart';

enum AnnotationType {
  highlight,
  underline,
  strikethrough,
  ink,
  rect,
  circle,
  arrow,
  stickyNote,
  textBox,
  signature,
}

@immutable
class NormalizedPoint {
  const NormalizedPoint(this.x, this.y);

  final double x;
  final double y;

  Offset toOffset(Size pageSize) =>
      Offset(x * pageSize.width, y * pageSize.height);

  factory NormalizedPoint.fromOffset(Offset offset, Size pageSize) {
    final nx = pageSize.width <= 0
        ? 0.0
        : (offset.dx / pageSize.width).clamp(0.0, 1.0);
    final ny = pageSize.height <= 0
        ? 0.0
        : (offset.dy / pageSize.height).clamp(0.0, 1.0);
    return NormalizedPoint(nx, ny);
  }

  Map<String, Object?> toJson() => {'x': x, 'y': y};

  factory NormalizedPoint.fromJson(Map<String, Object?> json) {
    return NormalizedPoint(
      (json['x'] as num?)?.toDouble() ?? 0.0,
      (json['y'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

@immutable
class NormalizedRect {
  const NormalizedRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => (right - left).clamp(0.0, 1.0);
  double get height => (bottom - top).clamp(0.0, 1.0);

  Rect toRect(Size pageSize) => Rect.fromLTRB(
    left * pageSize.width,
    top * pageSize.height,
    right * pageSize.width,
    bottom * pageSize.height,
  );

  factory NormalizedRect.fromRect(Rect rect, Size pageSize) {
    if (pageSize.width <= 0 || pageSize.height <= 0) {
      return const NormalizedRect(left: 0, top: 0, right: 0, bottom: 0);
    }
    return NormalizedRect(
      left: (rect.left / pageSize.width).clamp(0.0, 1.0),
      top: (rect.top / pageSize.height).clamp(0.0, 1.0),
      right: (rect.right / pageSize.width).clamp(0.0, 1.0),
      bottom: (rect.bottom / pageSize.height).clamp(0.0, 1.0),
    );
  }

  NormalizedRect translate(double dx, double dy) {
    final w = width;
    final h = height;
    final newLeft = (left + dx).clamp(0.0, (1.0 - w).clamp(0.0, 1.0));
    final newTop = (top + dy).clamp(0.0, (1.0 - h).clamp(0.0, 1.0));
    return NormalizedRect(
      left: newLeft,
      top: newTop,
      right: (newLeft + w).clamp(0.0, 1.0),
      bottom: (newTop + h).clamp(0.0, 1.0),
    );
  }

  Map<String, Object?> toJson() => {
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
  };

  factory NormalizedRect.fromJson(Map<String, Object?> json) {
    return NormalizedRect(
      left: (json['left'] as num?)?.toDouble() ?? 0.0,
      top: (json['top'] as num?)?.toDouble() ?? 0.0,
      right: (json['right'] as num?)?.toDouble() ?? 0.0,
      bottom: (json['bottom'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

@immutable
class PdfAnnotation {
  const PdfAnnotation({
    required this.id,
    required this.pageNumber,
    required this.type,
    required this.colorValue,
    required this.createdAt,
    this.rects = const [],
    this.points = const [],
    this.bounds,
    this.strokeWidth = 3.0,
    this.opacity = 1.0,
    this.fontSize = 14.0,
    this.text = '',
    this.signaturePngBase64,
  });

  final String id;
  final int pageNumber;
  final AnnotationType type;
  final int colorValue;
  final DateTime createdAt;

  /// Used for text markup (highlight, underline, strikethrough).
  final List<NormalizedRect> rects;

  /// Used for freehand ink drawing and arrows.
  final List<NormalizedPoint> points;

  /// Used for rect, circle, stickyNote, textBox (form field), and placed signature.
  final NormalizedRect? bounds;

  final double strokeWidth;
  final double opacity;
  final double fontSize;
  final String text;
  final String? signaturePngBase64;

  Color get color =>
      Color(colorValue).withValues(alpha: opacity.clamp(0.1, 1.0));

  PdfAnnotation copyWith({
    int? colorValue,
    List<NormalizedRect>? rects,
    List<NormalizedPoint>? points,
    NormalizedRect? bounds,
    double? strokeWidth,
    double? opacity,
    double? fontSize,
    String? text,
    String? signaturePngBase64,
  }) {
    return PdfAnnotation(
      id: id,
      pageNumber: pageNumber,
      type: type,
      colorValue: colorValue ?? this.colorValue,
      createdAt: createdAt,
      rects: rects ?? this.rects,
      points: points ?? this.points,
      bounds: bounds ?? this.bounds,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      opacity: opacity ?? this.opacity,
      fontSize: fontSize ?? this.fontSize,
      text: text ?? this.text,
      signaturePngBase64: signaturePngBase64 ?? this.signaturePngBase64,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'pageNumber': pageNumber,
    'type': type.name,
    'colorValue': colorValue,
    'createdAt': createdAt.toIso8601String(),
    'rects': rects.map((r) => r.toJson()).toList(),
    'points': points.map((pt) => pt.toJson()).toList(),
    'bounds': bounds?.toJson(),
    'strokeWidth': strokeWidth,
    'opacity': opacity,
    'fontSize': fontSize,
    'text': text,
    'signaturePngBase64': signaturePngBase64,
  };

  factory PdfAnnotation.fromJson(Map<String, Object?> json) {
    final typeName = (json['type'] as String?) ?? AnnotationType.highlight.name;
    final parsedType = AnnotationType.values.firstWhere(
      (t) => t.name == typeName,
      orElse: () => AnnotationType.highlight,
    );

    final rawRects = (json['rects'] as List<Object?>?) ?? const [];
    final rawPoints = (json['points'] as List<Object?>?) ?? const [];
    final rawBounds = json['bounds'] as Map<Object?, Object?>?;

    return PdfAnnotation(
      id: (json['id'] as String?) ?? '',
      pageNumber: (json['pageNumber'] as num?)?.toInt() ?? 1,
      type: parsedType,
      colorValue: (json['colorValue'] as num?)?.toInt() ?? 0xFFFFEB3B,
      createdAt:
          DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      rects: rawRects
          .whereType<Map<Object?, Object?>>()
          .map((m) => NormalizedRect.fromJson(m.cast<String, Object?>()))
          .toList(),
      points: rawPoints
          .whereType<Map<Object?, Object?>>()
          .map((m) => NormalizedPoint.fromJson(m.cast<String, Object?>()))
          .toList(),
      bounds: rawBounds != null
          ? NormalizedRect.fromJson(rawBounds.cast<String, Object?>())
          : null,
      strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 3.0,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 14.0,
      text: (json['text'] as String?) ?? '',
      signaturePngBase64: json['signaturePngBase64'] as String?,
    );
  }
}

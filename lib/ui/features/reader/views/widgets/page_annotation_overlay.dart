import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../../../../data/services/pdf_manipulation_service.dart';
import '../../../../../domain/models/pdf_annotation.dart';
import '../../view_models/reader_view_model.dart';

class PageAnnotationOverlay extends StatefulWidget {
  const PageAnnotationOverlay({
    super.key,
    required this.pageNumber,
    required this.pageRect,
    required this.annotations,
    required this.activeTool,
    required this.activeColor,
    required this.strokeWidth,
    required this.selectedAnnotationId,
    required this.onAddAnnotation,
    required this.onUpdateAnnotation,
    required this.onDeleteAnnotation,
    required this.onSelectAnnotation,
    required this.onTapCreateStickyNote,
    required this.onTapCreateFormText,
    required this.onTapPlaceSignature,
    required this.onTapEditAnnotation,
  });

  final int pageNumber;
  final Rect pageRect;
  final List<PdfAnnotation> annotations;
  final ReaderTool activeTool;
  final Color activeColor;
  final double strokeWidth;
  final String? selectedAnnotationId;
  final ValueChanged<PdfAnnotation> onAddAnnotation;
  final ValueChanged<PdfAnnotation> onUpdateAnnotation;
  final ValueChanged<String> onDeleteAnnotation;
  final ValueChanged<String?> onSelectAnnotation;
  final ValueChanged<NormalizedPoint> onTapCreateStickyNote;
  final ValueChanged<NormalizedPoint> onTapCreateFormText;
  final ValueChanged<NormalizedPoint> onTapPlaceSignature;
  final ValueChanged<PdfAnnotation> onTapEditAnnotation;

  @override
  State<PageAnnotationOverlay> createState() => _PageAnnotationOverlayState();
}

class _PageAnnotationOverlayState extends State<PageAnnotationOverlay> {
  List<NormalizedPoint>? _currentInkPoints;
  final Set<int> _downPointers = {};
  bool _multiTouchAborted = false;
  int? _activePointerId;
  Offset? _downPosition;
  bool _movedSignificantly = false;

  Size get _size => widget.pageRect.size;

  bool get _capturesCanvasGestures =>
      widget.activeTool == ReaderTool.freehandInk ||
      widget.activeTool == ReaderTool.stickyNote ||
      widget.activeTool == ReaderTool.formText ||
      widget.activeTool == ReaderTool.placeSignature ||
      widget.activeTool == ReaderTool.eraser;

  void _eraseNearPoint(Offset localPos) {
    final norm = NormalizedPoint.fromOffset(localPos, _size);
    for (final ann in widget.annotations.reversed) {
      if (ann.bounds != null) {
        final r = ann.bounds!.toRect(_size).inflate(10);
        if (r.contains(localPos)) {
          widget.onDeleteAnnotation(ann.id);
          return;
        }
      }
      for (final nr in ann.rects) {
        if (nr.toRect(_size).inflate(6).contains(localPos)) {
          widget.onDeleteAnnotation(ann.id);
          return;
        }
      }
      for (final pt in ann.points) {
        final dx = pt.x - norm.x;
        final dy = pt.y - norm.y;
        if (sqrt(dx * dx + dy * dy) < 0.035) {
          widget.onDeleteAnnotation(ann.id);
          return;
        }
      }
    }
  }

  void _handlePointerDown(PointerDownEvent event) {
    _downPointers.add(event.pointer);

    // If a second finger touches down, immediately abort any active 1-finger
    // stroke/tap so the user can pinch-zoom and 2-finger pan cleanly.
    if (_downPointers.length >= 2) {
      if (_currentInkPoints != null || _activePointerId != null) {
        setState(() {
          _currentInkPoints = null;
          _activePointerId = null;
          _multiTouchAborted = true;
        });
      } else {
        _multiTouchAborted = true;
      }
      return;
    }

    _multiTouchAborted = false;
    _activePointerId = event.pointer;
    _downPosition = event.localPosition;
    _movedSignificantly = false;

    if (widget.activeTool == ReaderTool.freehandInk) {
      setState(() {
        _currentInkPoints = [
          NormalizedPoint.fromOffset(event.localPosition, _size),
        ];
      });
    } else if (widget.activeTool == ReaderTool.eraser) {
      _eraseNearPoint(event.localPosition);
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (_multiTouchAborted ||
        _downPointers.length >= 2 ||
        event.pointer != _activePointerId) {
      return;
    }

    if (_downPosition != null &&
        (event.localPosition - _downPosition!).distance > 8.0) {
      _movedSignificantly = true;
    }

    if (widget.activeTool == ReaderTool.freehandInk) {
      setState(() {
        _currentInkPoints?.add(
          NormalizedPoint.fromOffset(event.localPosition, _size),
        );
      });
    } else if (widget.activeTool == ReaderTool.eraser) {
      _eraseNearPoint(event.localPosition);
    }
  }

  void _handlePointerUpOrCancel(PointerEvent event, {required bool isCancel}) {
    _downPointers.remove(event.pointer);

    final wasActivePointer = event.pointer == _activePointerId;
    if (wasActivePointer) {
      final pts = _currentInkPoints;
      final aborted = _multiTouchAborted || isCancel;
      final wasTap = !_movedSignificantly;

      setState(() {
        _currentInkPoints = null;
        _activePointerId = null;
      });

      if (!aborted) {
        if (widget.activeTool == ReaderTool.freehandInk &&
            pts != null &&
            pts.isNotEmpty) {
          widget.onAddAnnotation(
            PdfAnnotation(
              id: 'ink_${DateTime.now().microsecondsSinceEpoch}',
              pageNumber: widget.pageNumber,
              type: AnnotationType.ink,
              colorValue: widget.activeColor.toARGB32(),
              strokeWidth: widget.strokeWidth,
              points: pts,
              createdAt: DateTime.now(),
            ),
          );
        } else if (wasTap && event is PointerUpEvent) {
          final pt = NormalizedPoint.fromOffset(event.localPosition, _size);
          switch (widget.activeTool) {
            case ReaderTool.stickyNote:
              widget.onTapCreateStickyNote(pt);
            case ReaderTool.formText:
              widget.onTapCreateFormText(pt);
            case ReaderTool.placeSignature:
              widget.onTapPlaceSignature(pt);
            case ReaderTool.eraser:
              _eraseNearPoint(event.localPosition);
            case ReaderTool.freehandInk:
            case ReaderTool.panAndSelect:
              break;
          }
        }
      }
    }

    if (_downPointers.isEmpty) {
      _multiTouchAborted = false;
      _downPosition = null;
      _movedSignificantly = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final nonInteractiveAnns = widget.annotations
        .where(
          (a) =>
              a.type == AnnotationType.highlight ||
              a.type == AnnotationType.underline ||
              a.type == AnnotationType.strikethrough ||
              a.type == AnnotationType.ink,
        )
        .toList();

    final interactiveAnns = widget.annotations
        .where(
          (a) =>
              a.type == AnnotationType.stickyNote ||
              a.type == AnnotationType.textBox ||
              a.type == AnnotationType.signature,
        )
        .toList();

    return SizedBox(
      width: _size.width,
      height: _size.height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Vector markup & freehand ink layer
          IgnorePointer(
            child: CustomPaint(
              size: _size,
              painter: _MarkupAndInkPainter(
                annotations: nonInteractiveAnns,
                liveInkPoints: _currentInkPoints,
                liveColor: widget.activeColor,
                liveStrokeWidth: widget.strokeWidth,
              ),
            ),
          ),

          // Multi-touch aware surface: 1 finger draws/annotates, 2+ fingers pass through to InteractiveViewer
          if (_capturesCanvasGestures)
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: _handlePointerDown,
                onPointerMove: _handlePointerMove,
                onPointerUp: (e) =>
                    _handlePointerUpOrCancel(e, isCancel: false),
                onPointerCancel: (e) =>
                    _handlePointerUpOrCancel(e, isCancel: true),
                child: const SizedBox.expand(),
              ),
            ),

          // Draggable / interactive widgets (sticky notes, text fields, signatures)
          for (final ann in interactiveAnns) _buildInteractiveWidget(ann),
        ],
      ),
    );
  }

  Widget _buildInteractiveWidget(PdfAnnotation ann) {
    final bounds = ann.bounds;
    if (bounds == null) return const SizedBox.shrink();
    final rect = bounds.toRect(_size);
    final isSelected = widget.selectedAnnotationId == ann.id;

    Widget child;
    switch (ann.type) {
      case AnnotationType.stickyNote:
        child = Tooltip(
          message: ann.text,
          child: Container(
            decoration: BoxDecoration(
              color: ann.color,
              borderRadius: BorderRadius.circular(6),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black26,
                  blurRadius: 3,
                  offset: Offset(0, 1),
                ),
              ],
              border: Border.all(
                color: isSelected ? Colors.blueAccent : Colors.black26,
                width: isSelected ? 2 : 1,
              ),
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.sticky_note_2_outlined,
              size: 18,
              color: Colors.black87,
            ),
          ),
        );

      case AnnotationType.textBox:
        child = Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          decoration: isSelected
              ? BoxDecoration(
                  border: Border.all(color: Colors.blueAccent, width: 1.5),
                  color: Colors.blueAccent.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(4),
                )
              : null,
          child: Text(
            ann.text,
            style: TextStyle(
              color: ann.color,
              fontSize: ann.fontSize,
              fontWeight: FontWeight.w500,
            ),
          ),
        );

      case AnnotationType.signature:
        final bytes = ann.signaturePngBase64 != null
            ? base64Decode(ann.signaturePngBase64!)
            : null;
        child = Container(
          decoration: isSelected
              ? BoxDecoration(
                  border: Border.all(color: Colors.blueAccent, width: 1.5),
                  borderRadius: BorderRadius.circular(4),
                )
              : null,
          child: bytes != null
              ? Image.memory(bytes, fit: BoxFit.fill)
              : const SizedBox.shrink(),
        );

      case AnnotationType.highlight:
      case AnnotationType.underline:
      case AnnotationType.strikethrough:
      case AnnotationType.ink:
        return const SizedBox.shrink();
    }

    return Positioned(
      left: rect.left,
      top: rect.top,
      width: ann.type == AnnotationType.textBox ? null : max(28, rect.width),
      height: ann.type == AnnotationType.textBox ? null : max(28, rect.height),
      child: GestureDetector(
        onTap: () {
          if (widget.activeTool == ReaderTool.eraser) {
            widget.onDeleteAnnotation(ann.id);
            return;
          }
          widget.onSelectAnnotation(ann.id);
          if (ann.type == AnnotationType.stickyNote ||
              ann.type == AnnotationType.textBox) {
            widget.onTapEditAnnotation(ann);
          }
        },
        onPanUpdate: (details) {
          if (_size.width <= 0 || _size.height <= 0) return;
          final dx = details.delta.dx / _size.width;
          final dy = details.delta.dy / _size.height;
          widget.onUpdateAnnotation(
            ann.copyWith(bounds: bounds.translate(dx, dy)),
          );
        },
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            child,
            if (isSelected) ...[
              Positioned(
                top: -12,
                right: -12,
                child: GestureDetector(
                  onTap: () => widget.onDeleteAnnotation(ann.id),
                  child: const CircleAvatar(
                    radius: 11,
                    backgroundColor: Colors.redAccent,
                    child: Icon(Icons.close, size: 13, color: Colors.white),
                  ),
                ),
              ),
              if (ann.type == AnnotationType.signature)
                Positioned(
                  bottom: -10,
                  right: -10,
                  child: GestureDetector(
                    onPanUpdate: (details) {
                      if (_size.width <= 0 || _size.height <= 0) return;
                      final newRight =
                          (bounds.right + details.delta.dx / _size.width).clamp(
                            bounds.left + 0.05,
                            1.0,
                          );
                      final newBottom =
                          (bounds.bottom + details.delta.dy / _size.height)
                              .clamp(bounds.top + 0.03, 1.0);
                      widget.onUpdateAnnotation(
                        ann.copyWith(
                          bounds: NormalizedRect(
                            left: bounds.left,
                            top: bounds.top,
                            right: newRight,
                            bottom: newBottom,
                          ),
                        ),
                      );
                    },
                    child: const CircleAvatar(
                      radius: 10,
                      backgroundColor: Colors.blueAccent,
                      child: Icon(
                        Icons.open_in_full_rounded,
                        size: 11,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MarkupAndInkPainter extends CustomPainter {
  _MarkupAndInkPainter({
    required this.annotations,
    required this.liveInkPoints,
    required this.liveColor,
    required this.liveStrokeWidth,
  });

  final List<PdfAnnotation> annotations;
  final List<NormalizedPoint>? liveInkPoints;
  final Color liveColor;
  final double liveStrokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    PdfManipulationService.paintAnnotationsOnCanvas(
      canvas: canvas,
      pageSize: size,
      annotations: annotations,
    );

    final pts = liveInkPoints;
    if (pts != null && pts.isNotEmpty) {
      final paint = Paint()
        ..color = liveColor
        ..strokeWidth = liveStrokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      if (pts.length == 1) {
        canvas.drawCircle(
          pts.first.toOffset(size),
          liveStrokeWidth / 2,
          Paint()..color = liveColor,
        );
      } else {
        final path = Path();
        final first = pts.first.toOffset(size);
        path.moveTo(first.dx, first.dy);
        for (var i = 1; i < pts.length; i++) {
          final p = pts[i].toOffset(size);
          path.lineTo(p.dx, p.dy);
        }
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MarkupAndInkPainter oldDelegate) => true;
}

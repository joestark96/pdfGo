import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../../../domain/models/saved_signature.dart';

class SignaturePadDialog extends StatefulWidget {
  const SignaturePadDialog({super.key});

  static Future<SavedSignature?> show(BuildContext context) {
    return showDialog<SavedSignature>(
      context: context,
      builder: (_) => const SignaturePadDialog(),
    );
  }

  @override
  State<SignaturePadDialog> createState() => _SignaturePadDialogState();
}

class _SignaturePadDialogState extends State<SignaturePadDialog> {
  final List<List<Offset>> _strokes = [];
  List<Offset>? _activeStroke;
  Color _inkColor = const Color(0xFF0F172A);
  double _strokeWidth = 3.2;
  final TextEditingController _nameController = TextEditingController(
    text: 'Mi firma',
  );
  bool _isSaving = false;

  static const List<Color> _inkColors = [
    Color(0xFF0F172A), // Negro tinta
    Color(0xFF1D4ED8), // Azul bolígrafo
    Color(0xFFB91C1C), // Rojo sello
  ];

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  bool get _hasStrokes => _strokes.any((s) => s.isNotEmpty);

  void _clear() {
    setState(() {
      _strokes.clear();
      _activeStroke = null;
    });
  }

  void _undo() {
    if (_strokes.isEmpty) return;
    setState(() {
      _strokes.removeLast();
    });
  }

  Future<void> _saveSignature() async {
    if (!_hasStrokes || _isSaving) return;
    setState(() => _isSaving = true);

    try {
      // Compute tight bounding box of drawn strokes with padding
      var minX = double.infinity;
      var minY = double.infinity;
      var maxX = double.negativeInfinity;
      var maxY = double.negativeInfinity;

      for (final stroke in _strokes) {
        for (final pt in stroke) {
          minX = min(minX, pt.dx);
          minY = min(minY, pt.dy);
          maxX = max(maxX, pt.dx);
          maxY = max(maxY, pt.dy);
        }
      }

      const pad = 14.0;
      final width = max(60.0, (maxX - minX) + pad * 2);
      final height = max(36.0, (maxY - minY) + pad * 2);
      const exportScale = 2.0;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(
        recorder,
        Rect.fromLTWH(0, 0, width * exportScale, height * exportScale),
      );
      canvas.scale(exportScale, exportScale);

      final paint = Paint()
        ..color = _inkColor
        ..strokeWidth = _strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      for (final stroke in _strokes) {
        if (stroke.isEmpty) continue;
        if (stroke.length == 1) {
          final p0 = stroke.first - Offset(minX - pad, minY - pad);
          canvas.drawCircle(p0, _strokeWidth / 2, Paint()..color = _inkColor);
        } else {
          final path = Path();
          final first = stroke.first - Offset(minX - pad, minY - pad);
          path.moveTo(first.dx, first.dy);
          for (var i = 1; i < stroke.length; i++) {
            final pt = stroke[i] - Offset(minX - pad, minY - pad);
            path.lineTo(pt.dx, pt.dy);
          }
          canvas.drawPath(path, paint);
        }
      }

      final picture = recorder.endRecording();
      final image = await picture.toImage(
        (width * exportScale).round(),
        (height * exportScale).round(),
      );
      picture.dispose();

      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null || !mounted) return;

      final pngBytes = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      final label = _nameController.text.trim().isEmpty
          ? 'Firma'
          : _nameController.text.trim();

      final saved = SavedSignature(
        id: 'sig_${DateTime.now().microsecondsSinceEpoch}',
        name: label,
        pngBase64: base64Encode(pngBytes),
        createdAt: DateTime.now(),
      );

      Navigator.of(context).pop(saved);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.draw_rounded),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Crear firma',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Deshacer trazo',
                    onPressed: _strokes.isEmpty ? null : _undo,
                    icon: const Icon(Icons.undo_rounded),
                  ),
                  IconButton(
                    tooltip: 'Limpiar todo',
                    onPressed: _strokes.isEmpty ? null : _clear,
                    icon: const Icon(Icons.delete_sweep_outlined),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Nombre de la firma',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('Color:', style: TextStyle(fontSize: 13)),
                  const SizedBox(width: 10),
                  for (final c in _inkColors)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onTap: () => setState(() => _inkColor = c),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _inkColor == c
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.grey.shade400,
                              width: _inkColor == c ? 3 : 1,
                            ),
                          ),
                          child: _inkColor == c
                              ? const Icon(
                                  Icons.check,
                                  size: 16,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                    ),
                  const Spacer(),
                  const Text('Grosor:', style: TextStyle(fontSize: 13)),
                  SizedBox(
                    width: 100,
                    child: Slider(
                      value: _strokeWidth,
                      min: 1.5,
                      max: 6.0,
                      onChanged: (v) => setState(() => _strokeWidth = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                height: 190,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade400),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    Positioned(
                      left: 24,
                      right: 24,
                      bottom: 42,
                      child: Container(height: 1, color: Colors.grey.shade300),
                    ),
                    if (!_hasStrokes)
                      const Center(
                        child: IgnorePointer(
                          child: Text(
                            'Dibuja tu firma aquí con el dedo',
                            style: TextStyle(color: Colors.black38),
                          ),
                        ),
                      ),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (details) {
                        setState(() {
                          _activeStroke = [details.localPosition];
                          _strokes.add(_activeStroke!);
                        });
                      },
                      onPanUpdate: (details) {
                        setState(() {
                          _activeStroke?.add(details.localPosition);
                        });
                      },
                      onPanEnd: (_) => _activeStroke = null,
                      child: CustomPaint(
                        size: const Size(double.infinity, 190),
                        painter: _SignaturePadPainter(
                          strokes: _strokes,
                          color: _inkColor,
                          strokeWidth: _strokeWidth,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _hasStrokes && !_isSaving
                        ? _saveSignature
                        : null,
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Guardar firma'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SignaturePadPainter extends CustomPainter {
  _SignaturePadPainter({
    required this.strokes,
    required this.color,
    required this.strokeWidth,
  });

  final List<List<Offset>> strokes;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    for (final stroke in strokes) {
      if (stroke.isEmpty) continue;
      if (stroke.length == 1) {
        canvas.drawCircle(
          stroke.first,
          strokeWidth / 2,
          Paint()..color = color,
        );
      } else {
        final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
        for (var i = 1; i < stroke.length; i++) {
          path.lineTo(stroke[i].dx, stroke[i].dy);
        }
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SignaturePadPainter oldDelegate) => true;
}

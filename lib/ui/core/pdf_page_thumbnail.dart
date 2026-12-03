import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdfx/pdfx.dart';

/// Serializes Android PdfRenderer calls because Android's native PdfRenderer
/// only allows rendering one page at a time per document.
class PdfRenderQueue {
  static final Map<String, Future<void>> _chains = {};

  static Future<({Uint8List bytes, double width, double height})?> renderPage({
    required PdfDocument document,
    required int pageNumber,
    double targetWidth = 360,
    int quality = 85,
  }) async {
    if (document.isClosed) return null;
    final previous = _chains[document.id] ?? Future<void>.value();
    final completer =
        Completer<({Uint8List bytes, double width, double height})?>();

    _chains[document.id] = previous.then((_) async {
      try {
        if (document.isClosed) {
          completer.complete(null);
          return;
        }
        final page = await document.getPage(pageNumber);
        try {
          final aspect = page.height > 0 ? page.width / page.height : 0.75;
          final renderW = max(64.0, targetWidth);
          final renderH = max(64.0, renderW / aspect);
          final img = await page.render(
            width: renderW,
            height: renderH,
            format: PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
            quality: quality,
          );
          if (img == null) {
            completer.complete(null);
          } else {
            completer.complete((
              bytes: img.bytes,
              width: page.width.toDouble(),
              height: page.height.toDouble(),
            ));
          }
        } finally {
          await page.close();
        }
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });

    return completer.future;
  }
}

class PdfPageThumbnail extends StatefulWidget {
  const PdfPageThumbnail({
    super.key,
    required this.document,
    required this.pageNumber,
    this.targetWidth = 280,
    this.quarterTurns = 0,
  });

  final PdfDocument? document;
  final int pageNumber;
  final double targetWidth;
  final int quarterTurns;

  @override
  State<PdfPageThumbnail> createState() => _PdfPageThumbnailState();
}

class _PdfPageThumbnailState extends State<PdfPageThumbnail> {
  Uint8List? _bytes;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant PdfPageThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document?.id != widget.document?.id ||
        oldWidget.pageNumber != widget.pageNumber) {
      _bytes = null;
      _load();
    }
  }

  Future<void> _load() async {
    final doc = widget.document;
    if (doc == null || _loading) return;
    _loading = true;
    try {
      final result = await PdfRenderQueue.renderPage(
        document: doc,
        pageNumber: widget.pageNumber,
        targetWidth: widget.targetWidth,
      );
      if (mounted && result != null) {
        setState(() => _bytes = result.bytes);
      }
    } catch (_) {
      // Ignore canceled/closed document errors during fast scrolling
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) {
      return Container(
        color: Colors.white,
        alignment: Alignment.center,
        child: const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }

    Widget img = Image.memory(
      bytes,
      fit: BoxFit.contain,
      gaplessPlayback: true,
    );
    if (widget.quarterTurns % 4 != 0) {
      img = RotatedBox(quarterTurns: widget.quarterTurns % 4, child: img);
    }
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(color: Colors.black26, blurRadius: 3, offset: Offset(0, 1)),
        ],
      ),
      child: img,
    );
  }
}

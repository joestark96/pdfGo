import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' as dart_pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfx/pdfx.dart' as pdfx;

import '../../domain/models/pdf_annotation.dart';

@immutable
class PageOrganizeItem {
  const PageOrganizeItem({
    required this.originalPageNumber,
    this.quarterTurns = 0,
  });

  final int originalPageNumber;
  final int quarterTurns;

  PageOrganizeItem rotateClockwise() => PageOrganizeItem(
    originalPageNumber: originalPageNumber,
    quarterTurns: (quarterTurns + 1) % 4,
  );

  PageOrganizeItem rotateCounterClockwise() => PageOrganizeItem(
    originalPageNumber: originalPageNumber,
    quarterTurns: (quarterTurns + 3) % 4,
  );
}

class PdfManipulationService {
  /// Parses page range expressions like "1-3, 5, 8-10" into 1-based page numbers.
  static List<int> parsePageRanges(String rawSpec, int totalPages) {
    if (totalPages <= 0) {
      throw const FormatException('El documento no contiene páginas.');
    }
    final cleaned = rawSpec.trim();
    if (cleaned.isEmpty) {
      throw const FormatException(
        'Ingresa al menos una página o rango (ej. 1-3, 5).',
      );
    }

    final result = <int>[];
    final seen = <int>{};
    final parts = cleaned.split(',');

    for (final rawPart in parts) {
      final token = rawPart.trim();
      if (token.isEmpty) continue;

      if (token.contains('-')) {
        final bounds = token.split('-').map((s) => s.trim()).toList();
        if (bounds.length != 2) {
          throw FormatException('Rango inválido: "$token".');
        }
        final start = int.tryParse(bounds[0]);
        final end = bounds[1].isEmpty ? totalPages : int.tryParse(bounds[1]);
        if (start == null || end == null) {
          throw FormatException('Rango inválido: "$token".');
        }
        if (start < 1 || end < 1 || start > totalPages || end > totalPages) {
          throw FormatException(
            'El rango "$token" está fuera del límite (1-$totalPages).',
          );
        }
        if (start > end) {
          throw FormatException(
            'El inicio del rango no puede ser mayor al final: "$token".',
          );
        }
        for (var page = start; page <= end; page++) {
          if (seen.add(page)) {
            result.add(page);
          }
        }
      } else {
        final single = int.tryParse(token);
        if (single == null) {
          throw FormatException('Número de página inválido: "$token".');
        }
        if (single < 1 || single > totalPages) {
          throw FormatException(
            'La página $single está fuera del límite (1-$totalPages).',
          );
        }
        if (seen.add(single)) {
          result.add(single);
        }
      }
    }

    if (result.isEmpty) {
      throw const FormatException('No se seleccionó ninguna página válida.');
    }
    return result;
  }

  /// Merges multiple PDF files 100% offline.
  Future<File> mergePdfs({
    required List<String> inputPaths,
    required Directory outputDir,
    required String outputBaseName,
  }) async {
    if (inputPaths.length < 2) {
      throw ArgumentError('Selecciona al menos 2 archivos PDF para unir.');
    }

    final targetFile = _uniquePdfFile(outputDir, outputBaseName);
    final outDoc = pw.Document();

    for (final filePath in inputPaths) {
      final doc = await pdfx.PdfDocument.openFile(filePath);
      try {
        for (var i = 1; i <= doc.pagesCount; i++) {
          final page = await doc.getPage(i);
          try {
            final rendered = await _renderPdfxPageJpeg(page);
            _addJpegPageToPwDoc(
              outDoc: outDoc,
              jpegBytes: rendered.bytes,
              widthPts: rendered.widthPts,
              heightPts: rendered.heightPts,
            );
          } finally {
            await page.close();
          }
        }
      } finally {
        await doc.close();
      }
    }

    final bytes = await outDoc.save();
    await targetFile.writeAsBytes(bytes, flush: true);
    return targetFile;
  }

  /// Extracts/splits selected 1-based pages into a new PDF file.
  Future<File> extractPages({
    required String sourcePath,
    required List<int> pageNumbers,
    required Directory outputDir,
    required String outputBaseName,
  }) async {
    if (pageNumbers.isEmpty) {
      throw ArgumentError('Selecciona al menos una página para extraer.');
    }

    final targetFile = _uniquePdfFile(outputDir, outputBaseName);
    final outDoc = pw.Document();
    final srcDoc = await pdfx.PdfDocument.openFile(sourcePath);

    try {
      for (final pageNum in pageNumbers) {
        if (pageNum < 1 || pageNum > srcDoc.pagesCount) continue;
        final page = await srcDoc.getPage(pageNum);
        try {
          final rendered = await _renderPdfxPageJpeg(page);
          _addJpegPageToPwDoc(
            outDoc: outDoc,
            jpegBytes: rendered.bytes,
            widthPts: rendered.widthPts,
            heightPts: rendered.heightPts,
          );
        } finally {
          await page.close();
        }
      }
    } finally {
      await srcDoc.close();
    }

    final bytes = await outDoc.save();
    await targetFile.writeAsBytes(bytes, flush: true);
    return targetFile;
  }

  /// Reorders, deletes, and rotates pages 100% offline.
  Future<File> reorganizePages({
    required String sourcePath,
    required List<PageOrganizeItem> items,
    required Directory outputDir,
    required String outputBaseName,
  }) async {
    if (items.isEmpty) {
      throw ArgumentError(
        'El documento resultante debe tener al menos una página.',
      );
    }

    final targetFile = _uniquePdfFile(outputDir, outputBaseName);
    final outDoc = pw.Document();
    final srcDoc = await pdfx.PdfDocument.openFile(sourcePath);

    try {
      for (final item in items) {
        if (item.originalPageNumber < 1 ||
            item.originalPageNumber > srcDoc.pagesCount) {
          continue;
        }
        final page = await srcDoc.getPage(item.originalPageNumber);
        try {
          final rendered = await _renderPdfxPageJpeg(page);
          var jpegBytes = rendered.bytes;
          var w = rendered.widthPts;
          var h = rendered.heightPts;

          final turns = item.quarterTurns % 4;
          if (turns != 0) {
            final decoded = img.decodeJpg(jpegBytes);
            if (decoded != null) {
              final rotated = img.copyRotate(decoded, angle: turns * 90);
              jpegBytes = Uint8List.fromList(
                img.encodeJpg(rotated, quality: 92),
              );
              if (turns % 2 == 1) {
                final tmp = w;
                w = h;
                h = tmp;
              }
            }
          }

          _addJpegPageToPwDoc(
            outDoc: outDoc,
            jpegBytes: jpegBytes,
            widthPts: w,
            heightPts: h,
          );
        } finally {
          await page.close();
        }
      }
    } finally {
      await srcDoc.close();
    }

    final bytes = await outDoc.save();
    await targetFile.writeAsBytes(bytes, flush: true);
    return targetFile;
  }

  /// Exports a standard PDF file baking in annotations, text form entries,
  /// and signatures.
  Future<File> exportFlattenedPdf({
    required String sourcePath,
    required List<PdfAnnotation> annotations,
    required Directory outputDir,
    required String outputBaseName,
  }) async {
    final targetFile = _uniquePdfFile(outputDir, outputBaseName);
    if (annotations.isEmpty) {
      return File(sourcePath).copy(targetFile.path);
    }

    final byPage = <int, List<PdfAnnotation>>{};
    for (final ann in annotations) {
      byPage.putIfAbsent(ann.pageNumber, () => []).add(ann);
    }

    final outDoc = pw.Document();
    final srcDoc = await pdfx.PdfDocument.openFile(sourcePath);

    try {
      for (var pageNum = 1; pageNum <= srcDoc.pagesCount; pageNum++) {
        final page = await srcDoc.getPage(pageNum);
        try {
          final pageAnns = byPage[pageNum] ?? const [];
          if (pageAnns.isEmpty) {
            final rendered = await _renderPdfxPageJpeg(page);
            _addJpegPageToPwDoc(
              outDoc: outDoc,
              jpegBytes: rendered.bytes,
              widthPts: rendered.widthPts,
              heightPts: rendered.heightPts,
            );
          } else {
            final composited = await _renderAnnotatedPageToJpeg(page, pageAnns);
            _addJpegPageToPwDoc(
              outDoc: outDoc,
              jpegBytes: composited.bytes,
              widthPts: composited.widthPts,
              heightPts: composited.heightPts,
            );
          }
        } finally {
          await page.close();
        }
      }
    } finally {
      await srcDoc.close();
    }

    final encoded = await outDoc.save();
    await targetFile.writeAsBytes(encoded, flush: true);
    return targetFile;
  }

  Future<({Uint8List bytes, double widthPts, double heightPts})>
  _renderPdfxPageJpeg(pdfx.PdfPage page) async {
    const scale = 2.0;
    final maxDim = max(page.width * scale, page.height * scale);
    final effectiveScale = maxDim > 2400
        ? 2400 / max(page.width, page.height)
        : scale;
    final renderW = max(1.0, page.width * effectiveScale);
    final renderH = max(1.0, page.height * effectiveScale);

    final pageImage = await page.render(
      width: renderW,
      height: renderH,
      format: pdfx.PdfPageImageFormat.jpeg,
      backgroundColor: '#FFFFFF',
      quality: 92,
      forPrint: true,
    );
    if (pageImage == null) {
      throw StateError('No se pudo renderizar la página ${page.pageNumber}.');
    }
    return (
      bytes: pageImage.bytes,
      widthPts: page.width.toDouble(),
      heightPts: page.height.toDouble(),
    );
  }

  Future<({Uint8List bytes, double widthPts, double heightPts})>
  _renderAnnotatedPageToJpeg(
    pdfx.PdfPage page,
    List<PdfAnnotation> annotations,
  ) async {
    const baseScale = 2.2;
    final maxDim = max(page.width * baseScale, page.height * baseScale);
    final scale = maxDim > 2400
        ? 2400 / max(page.width, page.height)
        : baseScale;

    final pixelWidth = max(1, (page.width * scale).round());
    final pixelHeight = max(1, (page.height * scale).round());
    final canvasSize = Size(pixelWidth.toDouble(), pixelHeight.toDouble());

    final rendered = await page.render(
      width: canvasSize.width,
      height: canvasSize.height,
      format: pdfx.PdfPageImageFormat.png,
      backgroundColor: '#FFFFFF',
      forPrint: true,
    );
    if (rendered == null) {
      throw StateError('No se pudo renderizar la página ${page.pageNumber}.');
    }

    ui.Image? baseImage;
    final signatureImages = <String, ui.Image>{};
    try {
      final baseCodec = await ui.instantiateImageCodec(rendered.bytes);
      final baseFrame = await baseCodec.getNextFrame();
      baseImage = baseFrame.image;
      baseCodec.dispose();

      for (final ann in annotations) {
        if (ann.type == AnnotationType.signature &&
            ann.signaturePngBase64 != null &&
            ann.signaturePngBase64!.isNotEmpty) {
          final sigBytes = base64Decode(ann.signaturePngBase64!);
          final codec = await ui.instantiateImageCodec(sigBytes);
          final frame = await codec.getNextFrame();
          signatureImages[ann.id] = frame.image;
          codec.dispose();
        }
      }

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(
        recorder,
        Rect.fromLTWH(0, 0, canvasSize.width, canvasSize.height),
      );

      canvas.drawRect(
        Rect.fromLTWH(0, 0, canvasSize.width, canvasSize.height),
        Paint()..color = Colors.white,
      );
      canvas.drawImage(baseImage, Offset.zero, Paint());

      paintAnnotationsOnCanvas(
        canvas: canvas,
        pageSize: canvasSize,
        annotations: annotations,
        scaleFactor: scale,
        signatureImages: signatureImages,
      );

      final picture = recorder.endRecording();
      final composited = await picture.toImage(pixelWidth, pixelHeight);
      picture.dispose();
      try {
        final byteData = await composited.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        if (byteData == null) {
          throw StateError('Error al exportar los píxeles de la página.');
        }
        final raster = img.Image.fromBytes(
          width: pixelWidth,
          height: pixelHeight,
          bytes: byteData.buffer,
          bytesOffset: byteData.offsetInBytes,
          numChannels: 4,
          order: img.ChannelOrder.rgba,
        );
        return (
          bytes: Uint8List.fromList(img.encodeJpg(raster, quality: 92)),
          widthPts: page.width.toDouble(),
          heightPts: page.height.toDouble(),
        );
      } finally {
        composited.dispose();
      }
    } finally {
      baseImage?.dispose();
      for (final sigImg in signatureImages.values) {
        sigImg.dispose();
      }
    }
  }

  void _addJpegPageToPwDoc({
    required pw.Document outDoc,
    required Uint8List jpegBytes,
    required double widthPts,
    required double heightPts,
  }) {
    final memImage = pw.MemoryImage(jpegBytes);
    outDoc.addPage(
      pw.Page(
        pageFormat: dart_pdf.PdfPageFormat(widthPts, heightPts),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.FullPage(
          ignoreMargins: true,
          child: pw.Image(memImage, fit: pw.BoxFit.fill),
        ),
      ),
    );
  }

  /// Shared painter logic used both on-screen and when flattening PDFs.
  static void paintAnnotationsOnCanvas({
    required Canvas canvas,
    required Size pageSize,
    required List<PdfAnnotation> annotations,
    double scaleFactor = 1.0,
    Map<String, ui.Image> signatureImages = const {},
  }) {
    for (final ann in annotations) {
      switch (ann.type) {
        case AnnotationType.highlight:
          final paint = Paint()
            ..color = ann.color.withValues(alpha: 0.38)
            ..blendMode = BlendMode.multiply
            ..style = PaintingStyle.fill;
          for (final nr in ann.rects) {
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                nr.toRect(pageSize),
                Radius.circular(2 * scaleFactor),
              ),
              paint,
            );
          }

        case AnnotationType.underline:
          final paint = Paint()
            ..color = ann.color
            ..strokeWidth = 1.8 * scaleFactor
            ..style = PaintingStyle.stroke;
          for (final nr in ann.rects) {
            final r = nr.toRect(pageSize);
            canvas.drawLine(
              Offset(r.left, r.bottom - 1 * scaleFactor),
              Offset(r.right, r.bottom - 1 * scaleFactor),
              paint,
            );
          }

        case AnnotationType.strikethrough:
          final paint = Paint()
            ..color = ann.color
            ..strokeWidth = 1.8 * scaleFactor
            ..style = PaintingStyle.stroke;
          for (final nr in ann.rects) {
            final r = nr.toRect(pageSize);
            canvas.drawLine(
              Offset(r.left, r.center.dy),
              Offset(r.right, r.center.dy),
              paint,
            );
          }

        case AnnotationType.ink:
          if (ann.points.isEmpty) continue;
          final paint = Paint()
            ..color = ann.color
            ..strokeWidth = ann.strokeWidth * scaleFactor
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..style = PaintingStyle.stroke;
          if (ann.points.length == 1) {
            final pt = ann.points.first.toOffset(pageSize);
            canvas.drawCircle(
              pt,
              (ann.strokeWidth * scaleFactor) / 2,
              paint..style = PaintingStyle.fill,
            );
          } else {
            final path = Path();
            final first = ann.points.first.toOffset(pageSize);
            path.moveTo(first.dx, first.dy);
            for (var i = 1; i < ann.points.length; i++) {
              final pt = ann.points[i].toOffset(pageSize);
              path.lineTo(pt.dx, pt.dy);
            }
            canvas.drawPath(path, paint);
          }

        case AnnotationType.rect:
          final b = ann.bounds;
          if (b == null) continue;
          final paint = Paint()
            ..color = ann.color
            ..strokeWidth = ann.strokeWidth * scaleFactor
            ..style = PaintingStyle.stroke;
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              b.toRect(pageSize),
              Radius.circular(3 * scaleFactor),
            ),
            paint,
          );

        case AnnotationType.circle:
          final b = ann.bounds;
          if (b == null) continue;
          final paint = Paint()
            ..color = ann.color
            ..strokeWidth = ann.strokeWidth * scaleFactor
            ..style = PaintingStyle.stroke;
          canvas.drawOval(b.toRect(pageSize), paint);

        case AnnotationType.arrow:
          if (ann.points.length < 2) continue;
          final p1 = ann.points.first.toOffset(pageSize);
          final p2 = ann.points.last.toOffset(pageSize);
          final paint = Paint()
            ..color = ann.color
            ..strokeWidth = ann.strokeWidth * scaleFactor
            ..strokeCap = StrokeCap.round
            ..style = PaintingStyle.stroke;
          canvas.drawLine(p1, p2, paint);
          final angle = atan2(p2.dy - p1.dy, p2.dx - p1.dx);
          final headLen = max(
            12.0 * scaleFactor,
            ann.strokeWidth * scaleFactor * 3.2,
          );
          const spread = 0.45;
          final h1 = Offset(
            p2.dx - headLen * cos(angle - spread),
            p2.dy - headLen * sin(angle - spread),
          );
          final h2 = Offset(
            p2.dx - headLen * cos(angle + spread),
            p2.dy - headLen * sin(angle + spread),
          );
          canvas.drawLine(p2, h1, paint);
          canvas.drawLine(p2, h2, paint);

        case AnnotationType.stickyNote:
          final b = ann.bounds;
          if (b == null) continue;
          final rect = b.toRect(pageSize);
          final badgeSize = max(
            20.0 * scaleFactor,
            min(rect.width, rect.height),
          );
          final badgeRect = Rect.fromCenter(
            center: rect.center,
            width: badgeSize,
            height: badgeSize,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              badgeRect,
              Radius.circular(5 * scaleFactor),
            ),
            Paint()..color = ann.color,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              badgeRect,
              Radius.circular(5 * scaleFactor),
            ),
            Paint()
              ..color = Colors.black26
              ..strokeWidth = 1.2 * scaleFactor
              ..style = PaintingStyle.stroke,
          );
          final linePaint = Paint()
            ..color = Colors.black87
            ..strokeWidth = 1.4 * scaleFactor
            ..strokeCap = StrokeCap.round;
          for (var row = 0; row < 3; row++) {
            final y = badgeRect.top + badgeSize * (0.30 + row * 0.20);
            final rightTrim = row == 2 ? 0.58 : 0.76;
            canvas.drawLine(
              Offset(badgeRect.left + badgeSize * 0.22, y),
              Offset(badgeRect.left + badgeSize * rightTrim, y),
              linePaint,
            );
          }

        case AnnotationType.textBox:
          final b = ann.bounds;
          if (b == null || ann.text.trim().isEmpty) continue;
          final rect = b.toRect(pageSize);
          final tp =
              TextPainter(
                text: TextSpan(
                  text: ann.text,
                  style: TextStyle(
                    color: ann.color,
                    fontSize: ann.fontSize * scaleFactor,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                textDirection: TextDirection.ltr,
              )..layout(
                maxWidth: max(60 * scaleFactor, pageSize.width - rect.left),
              );
          tp.paint(canvas, rect.topLeft);

        case AnnotationType.signature:
          final b = ann.bounds;
          final sigImage = signatureImages[ann.id];
          if (b == null || sigImage == null) continue;
          final dst = b.toRect(pageSize);
          final src = Rect.fromLTWH(
            0,
            0,
            sigImage.width.toDouble(),
            sigImage.height.toDouble(),
          );
          canvas.drawImageRect(
            sigImage,
            src,
            dst,
            Paint()..filterQuality = FilterQuality.high,
          );
      }
    }
  }

  /// Generates a built-in Spanish welcome & quick-test PDF on first launch.
  Future<File> generateWelcomeSamplePdf(Directory outputDir) async {
    final doc = pw.Document(title: 'Guía Rápida de pdfGo!', author: 'pdfGo!');

    final accent = dart_pdf.PdfColor.fromInt(0xFFD32F2F);
    final slate = dart_pdf.PdfColor.fromInt(0xFF1E293B);
    final lightBg = dart_pdf.PdfColor.fromInt(0xFFF8FAFC);

    doc.addPage(
      pw.Page(
        pageFormat: dart_pdf.PdfPageFormat.letter,
        margin: const pw.EdgeInsets.all(42),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.all(20),
              decoration: pw.BoxDecoration(
                color: accent,
                borderRadius: pw.BorderRadius.circular(10),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'pdfGo!',
                    style: pw.TextStyle(
                      color: dart_pdf.PdfColors.white,
                      fontSize: 28,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    'Tu lector y editor PDF 100% libre, local, sin suscripciones ni IA.',
                    style: const pw.TextStyle(
                      color: dart_pdf.PdfColors.white,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 24),
            pw.Header(
              level: 0,
              text: '1. Lectura rápida y sin distracciones',
              textStyle: pw.TextStyle(
                fontSize: 18,
                fontWeight: pw.FontWeight.bold,
                color: slate,
              ),
            ),
            pw.Paragraph(
              text:
                  'Bienvenido a pdfGo!. Este documento de prueba fue generado localmente en tu dispositivo para que puedas probar todas las herramientas de inmediato sin necesidad de conexión a internet ni cuentas.',
              style: const pw.TextStyle(fontSize: 12, lineSpacing: 4),
            ),
            pw.SizedBox(height: 12),
            pw.Container(
              padding: const pw.EdgeInsets.all(14),
              decoration: pw.BoxDecoration(
                color: lightBg,
                border: pw.Border.all(color: dart_pdf.PdfColors.grey300),
                borderRadius: pw.BorderRadius.circular(8),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Bullet(
                    text:
                        'Desplazamiento continuo vertical o página por página horizontal.',
                  ),
                  pw.Bullet(
                    text:
                        'Modo Noche (invertido) y Modo Sepia para cuidar tu vista.',
                  ),
                  pw.Bullet(
                    text:
                        'Marcadores personalizados y vista rápida de miniaturas.',
                  ),
                  pw.Bullet(
                    text:
                        'Integración con Android: abre PDFs desde WhatsApp, Archivos o Descargas.',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    doc.addPage(
      pw.Page(
        pageFormat: dart_pdf.PdfPageFormat.letter,
        margin: const pw.EdgeInsets.all(42),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Header(
              level: 0,
              text: '2. Anotaciones, Notas y Herramientas Offline',
              textStyle: pw.TextStyle(
                fontSize: 18,
                fontWeight: pw.FontWeight.bold,
                color: slate,
              ),
            ),
            pw.Paragraph(
              text:
                  'Activa el botón "Anotar" abajo a la derecha para dibujar a mano alzada con distintos colores y grosores, colocar notas adhesivas en cualquier punto de la página o insertar texto sobre formularios.',
              style: const pw.TextStyle(fontSize: 12, lineSpacing: 5),
            ),
            pw.SizedBox(height: 20),
            pw.Header(
              level: 1,
              text: 'Herramientas de Páginas 100% Offline',
              textStyle: pw.TextStyle(
                fontSize: 15,
                fontWeight: pw.FontWeight.bold,
                color: accent,
              ),
            ),
            pw.Bullet(
              text: 'Unir PDFs: combina varios documentos en un solo archivo.',
            ),
            pw.Bullet(
              text:
                  'Dividir / Extraer: guarda rangos específicos (ej. 1-2) en un PDF nuevo.',
            ),
            pw.Bullet(
              text:
                  'Organizar y Rotar: reordena, gira 90 grados o elimina páginas.',
            ),
          ],
        ),
      ),
    );

    doc.addPage(
      pw.Page(
        pageFormat: dart_pdf.PdfPageFormat.letter,
        margin: const pw.EdgeInsets.all(42),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Header(
              level: 0,
              text: '3. Formulario de Prueba y Firma Digital',
              textStyle: pw.TextStyle(
                fontSize: 18,
                fontWeight: pw.FontWeight.bold,
                color: slate,
              ),
            ),
            pw.Paragraph(
              text:
                  'Usa la herramienta "Rellenar texto" para llenar los campos de abajo y la herramienta "Firmar" para dibujar tu firma y colocarla en el recuadro. Después toca "Guardar copia PDF con cambios" para exportar el archivo final.',
              style: const pw.TextStyle(fontSize: 12, lineSpacing: 4),
            ),
            pw.SizedBox(height: 20),
            _sampleFormField('Nombre completo:'),
            pw.SizedBox(height: 14),
            _sampleFormField('Ciudad y fecha:'),
            pw.SizedBox(height: 14),
            _sampleFormField('Observaciones:'),
            pw.SizedBox(height: 30),
            pw.Text(
              'Firma del interesado:',
              style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 8),
            pw.Container(
              width: 260,
              height: 100,
              alignment: pw.Alignment.bottomCenter,
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                color: lightBg,
                border: pw.Border.all(color: dart_pdf.PdfColors.grey500),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Text(
                'Coloca tu firma aquí',
                style: const pw.TextStyle(
                  fontSize: 10,
                  color: dart_pdf.PdfColors.grey600,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final file = File(p.join(outputDir.path, 'Guia_Rapida_pdfGo.pdf'));
    final bytes = await doc.save();
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  static pw.Widget _sampleFormField(String label) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 4),
        pw.Container(
          width: double.infinity,
          height: 28,
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: dart_pdf.PdfColors.grey400),
            borderRadius: pw.BorderRadius.circular(4),
          ),
        ),
      ],
    );
  }

  /// Compresses an existing PDF offline by re-encoding pages at the chosen scale & JPEG quality.
  Future<File> compressPdf({
    required String sourcePath,
    required Directory outputDir,
    required String outputBaseName,
    int jpegQuality = 60,
    double maxScale = 1.4,
  }) async {
    final targetFile = _uniquePdfFile(outputDir, outputBaseName);
    final outDoc = pw.Document();
    final srcDoc = await pdfx.PdfDocument.openFile(sourcePath);

    try {
      for (var i = 1; i <= srcDoc.pagesCount; i++) {
        final page = await srcDoc.getPage(i);
        try {
          final maxDim = max(page.width * maxScale, page.height * maxScale);
          final effectiveScale = maxDim > 1800
              ? 1800 / max(page.width, page.height)
              : maxScale;
          final renderW = max(1.0, page.width * effectiveScale);
          final renderH = max(1.0, page.height * effectiveScale);
          final pageImage = await page.render(
            width: renderW,
            height: renderH,
            format: pdfx.PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
            quality: jpegQuality.clamp(25, 95),
          );
          if (pageImage != null) {
            _addJpegPageToPwDoc(
              outDoc: outDoc,
              jpegBytes: pageImage.bytes,
              widthPts: page.width.toDouble(),
              heightPts: page.height.toDouble(),
            );
          }
        } finally {
          await page.close();
        }
      }
    } finally {
      await srcDoc.close();
    }

    final bytes = await outDoc.save();
    await targetFile.writeAsBytes(bytes, flush: true);
    return targetFile;
  }

  /// Converts camera scans or gallery images into a multi-page PDF.
  Future<File> imagesToPdf({
    required List<String> imagePaths,
    required Directory outputDir,
    required String outputBaseName,
    bool scanEnhance = false,
  }) async {
    if (imagePaths.isEmpty) {
      throw ArgumentError('Selecciona o escanea al menos una imagen.');
    }

    final targetFile = _uniquePdfFile(outputDir, outputBaseName);
    final outDoc = pw.Document();

    for (final path in imagePaths) {
      final rawBytes = await File(path).readAsBytes();
      var decoded = img.decodeImage(rawBytes);
      if (decoded == null) continue;

      if (decoded.width > 1800 || decoded.height > 1800) {
        decoded = decoded.width >= decoded.height
            ? img.copyResize(decoded, width: 1800)
            : img.copyResize(decoded, height: 1800);
      }

      if (scanEnhance) {
        decoded = img.grayscale(decoded);
        decoded = img.adjustColor(decoded, contrast: 1.55, brightness: 1.08);
      }

      final jpgBytes = Uint8List.fromList(img.encodeJpg(decoded, quality: 88));
      final memImg = pw.MemoryImage(jpgBytes);
      final isLandscape = decoded.width > decoded.height;
      final pageFormat = isLandscape
          ? dart_pdf.PdfPageFormat.letter.landscape
          : dart_pdf.PdfPageFormat.letter;

      outDoc.addPage(
        pw.Page(
          pageFormat: pageFormat,
          margin: const pw.EdgeInsets.all(16),
          build: (_) =>
              pw.Center(child: pw.Image(memImg, fit: pw.BoxFit.contain)),
        ),
      );
    }

    final bytes = await outDoc.save();
    await targetFile.writeAsBytes(bytes, flush: true);
    return targetFile;
  }

  /// Adds a diagonal watermark across every page of a PDF offline.
  Future<File> addWatermarkToPdf({
    required String sourcePath,
    required String watermarkText,
    required Directory outputDir,
    required String outputBaseName,
    double opacity = 0.25,
    Color color = const Color(0xFFD32F2F),
  }) async {
    final cleanText = watermarkText.trim();
    if (cleanText.isEmpty) {
      throw ArgumentError('Ingresa el texto de la marca de agua.');
    }

    final targetFile = _uniquePdfFile(outputDir, outputBaseName);
    final outDoc = pw.Document();
    final srcDoc = await pdfx.PdfDocument.openFile(sourcePath);

    try {
      for (var i = 1; i <= srcDoc.pagesCount; i++) {
        final page = await srcDoc.getPage(i);
        try {
          final rendered = await _renderPdfxPageJpeg(page);
          final memImage = pw.MemoryImage(rendered.bytes);
          final wmColor = dart_pdf.PdfColor(
            color.r,
            color.g,
            color.b,
            opacity.clamp(0.08, 0.8),
          );
          final fontSize = max(
            24.0,
            min(rendered.widthPts, rendered.heightPts) * 0.085,
          );

          outDoc.addPage(
            pw.Page(
              pageFormat: dart_pdf.PdfPageFormat(
                rendered.widthPts,
                rendered.heightPts,
              ),
              margin: pw.EdgeInsets.zero,
              build: (_) => pw.Stack(
                children: [
                  pw.Positioned.fill(
                    child: pw.Image(memImage, fit: pw.BoxFit.fill),
                  ),
                  pw.Positioned.fill(
                    child: pw.Center(
                      child: pw.Transform.rotate(
                        angle: 0.62,
                        child: pw.Text(
                          cleanText,
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(
                            fontSize: fontSize,
                            fontWeight: pw.FontWeight.bold,
                            color: wmColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        } finally {
          await page.close();
        }
      }
    } finally {
      await srcDoc.close();
    }

    final bytes = await outDoc.save();
    await targetFile.writeAsBytes(bytes, flush: true);
    return targetFile;
  }

  File _uniquePdfFile(Directory dir, String rawBaseName) {
    var stem = p.withoutExtension(rawBaseName).trim();
    if (stem.isEmpty) {
      stem = 'documento_${DateTime.now().millisecondsSinceEpoch}';
    }
    stem = stem.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

    var candidate = File(p.join(dir.path, '$stem.pdf'));
    var counter = 1;
    while (candidate.existsSync()) {
      candidate = File(p.join(dir.path, '${stem}_$counter.pdf'));
      counter++;
    }
    return candidate;
  }
}

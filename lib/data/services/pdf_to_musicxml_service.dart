import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdfx/pdfx.dart';

class DetectedStaffNote {
  const DetectedStaffNote({
    required this.x,
    required this.step,
    required this.octave,
    required this.noteType,
    required this.isChord,
  });

  final double x;
  final String step;
  final int octave;
  final String noteType;
  final bool isChord;
}

class DetectedMeasure {
  const DetectedMeasure({required this.number, required this.notes});

  final int number;
  final List<DetectedStaffNote> notes;
}

/// Offline Optical Music Recognition (OMR) converter from PDF pages to MusicXML.
class PdfToMusicXmlService {
  const PdfToMusicXmlService();

  Future<String> convertPdfToMusicXml({
    required String pdfPath,
    required String outputPath,
    int maxPages = 6,
    int bpm = 90,
    String clefSign = 'G',
    void Function(int currentPage, int totalPages)? onProgress,
  }) async {
    final doc = await PdfDocument.openFile(pdfPath);
    try {
      final total = math.min(doc.pagesCount, maxPages.clamp(1, 12));
      final allMeasures = <DetectedMeasure>[];
      var nextMeasureNum = 1;

      for (var pageNum = 1; pageNum <= total; pageNum++) {
        onProgress?.call(pageNum, total);
        final page = await doc.getPage(pageNum);
        try {
          const targetWidth = 1400;
          final targetHeight = ((page.height / page.width) * targetWidth)
              .round()
              .clamp(400, 3200);
          final rendered = await page.render(
            width: targetWidth.toDouble(),
            height: targetHeight.toDouble(),
            format: PdfPageImageFormat.png,
            backgroundColor: '#FFFFFF',
          );
          if (rendered != null) {
            final decoded = img.decodePng(rendered.bytes);
            if (decoded != null) {
              final pageMeasures = analyzePageImage(
                decoded,
                clefSign: clefSign,
                startMeasure: nextMeasureNum,
              );
              allMeasures.addAll(pageMeasures);
              nextMeasureNum += pageMeasures.length;
            }
          }
        } finally {
          await page.close();
        }
      }

      if (allMeasures.isEmpty) {
        allMeasures.add(const DetectedMeasure(number: 1, notes: []));
      }

      final xml = buildMusicXmlString(
        title: p.basenameWithoutExtension(pdfPath),
        bpm: bpm,
        clefSign: clefSign,
        measures: allMeasures,
      );
      final outFile = File(outputPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsString(xml);
      return outFile.path;
    } finally {
      await doc.close();
    }
  }

  /// Analyzes a single rendered score page image and extracts measures/notes.
  List<DetectedMeasure> analyzePageImage(
    img.Image image, {
    String clefSign = 'G',
    int startMeasure = 1,
  }) {
    final w = image.width;
    final h = image.height;
    if (w < 40 || h < 40) return const [];

    // 1. Build binary ink mask (true = dark ink).
    final ink = List<bool>.filled(w * h, false);
    final rowCounts = List<int>.filled(h, 0);
    for (var y = 0; y < h; y++) {
      var count = 0;
      final rowOffset = y * w;
      for (var x = 0; x < w; x++) {
        final pixel = image.getPixel(x, y);
        final lum = 0.299 * pixel.r + 0.587 * pixel.g + 0.114 * pixel.b;
        if (lum < 168) {
          ink[rowOffset + x] = true;
          count++;
        }
      }
      rowCounts[y] = count;
    }

    // 2. Detect horizontal staff line rows.
    final lineThreshold = (w * 0.34).round();
    final lineRows = <int>[];
    var y = 0;
    while (y < h) {
      if (rowCounts[y] >= lineThreshold) {
        var end = y;
        while (end + 1 < h && rowCounts[end + 1] >= lineThreshold) {
          end++;
        }
        lineRows.add((y + end) ~/ 2);
        y = end + 1;
      } else {
        y++;
      }
    }

    // 3. Group consecutive 5 lines into staves with consistent spacing.
    final staves = <({double top, double lineGap})>[];
    var i = 0;
    while (i + 4 < lineRows.length) {
      final gaps = [
        lineRows[i + 1] - lineRows[i],
        lineRows[i + 2] - lineRows[i + 1],
        lineRows[i + 3] - lineRows[i + 2],
        lineRows[i + 4] - lineRows[i + 3],
      ];
      final minGap = gaps.reduce(math.min);
      final maxGap = gaps.reduce(math.max);
      if (minGap >= 4 && maxGap <= 36 && (maxGap - minGap) <= 4) {
        final avgGap = gaps.reduce((a, b) => a + b) / 4.0;
        staves.add((top: lineRows[i].toDouble(), lineGap: avgGap));
        i += 5;
      } else {
        i++;
      }
    }

    if (staves.isEmpty) return const [];

    // 4. Create a working mask with staff lines erased so noteheads separate cleanly.
    final workInk = List<bool>.from(ink);
    final lineRowSet = lineRows.toSet();
    for (final ly in lineRowSet) {
      for (var dy = -1; dy <= 1; dy++) {
        final ry = ly + dy;
        if (ry <= 0 || ry >= h - 1) continue;
        final rowOffset = ry * w;
        for (var x = 0; x < w; x++) {
          if (workInk[rowOffset + x]) {
            final above = ink[(ry - 1) * w + x];
            final below = ink[(ry + 1) * w + x];
            // Only erase pixels that belong solely to the thin horizontal line.
            if (!above && !below) {
              workInk[rowOffset + x] = false;
            }
          }
        }
      }
    }

    final measures = <DetectedMeasure>[];
    var measureNum = startMeasure;

    for (final staff in staves) {
      final staffTop = staff.top;
      final lineGap = staff.lineGap;
      final staffBottom = staffTop + lineGap * 4;
      final bandTop = (staffTop - lineGap * 3.0).round().clamp(0, h - 1);
      final bandBottom = (staffBottom + lineGap * 3.0).round().clamp(0, h - 1);

      // Detect barline x positions in this staff.
      final barXs = _detectBarlines(
        ink: ink,
        width: w,
        staffTop: staffTop.round().clamp(0, h - 1),
        staffBottom: staffBottom.round().clamp(0, h - 1),
        lineGap: lineGap,
      );

      // Detect noteheads via connected components in the staff band.
      final rawNotes = _detectNoteheadsInBand(
        workInk: workInk,
        width: w,
        height: h,
        bandTop: bandTop,
        bandBottom: bandBottom,
        staffTop: staffTop,
        lineGap: lineGap,
        clefSign: clefSign,
      );

      if (rawNotes.isEmpty) continue;

      // Group into measures using detected barlines, or 4 notes per measure fallback.
      if (barXs.length >= 2) {
        final grouped = <int, List<DetectedStaffNote>>{};
        for (final note in rawNotes) {
          var mIdx = 0;
          for (var b = 0; b < barXs.length; b++) {
            if (note.x > barXs[b]) {
              mIdx = b + 1;
            }
          }
          grouped.putIfAbsent(mIdx, () => []).add(note);
        }
        final sortedKeys = grouped.keys.toList()..sort();
        for (final key in sortedKeys) {
          final notes = _markChords(grouped[key]!, lineGap);
          if (notes.isNotEmpty) {
            measures.add(DetectedMeasure(number: measureNum++, notes: notes));
          }
        }
      } else {
        final sorted = _markChords(rawNotes, lineGap);
        for (var k = 0; k < sorted.length; k += 4) {
          final end = math.min(k + 4, sorted.length);
          measures.add(
            DetectedMeasure(
              number: measureNum++,
              notes: sorted.sublist(k, end),
            ),
          );
        }
      }
    }

    return measures;
  }

  List<int> _detectBarlines({
    required List<bool> ink,
    required int width,
    required int staffTop,
    required int staffBottom,
    required double lineGap,
  }) {
    final span = (staffBottom - staffTop).clamp(1, 1000);
    final minVertical = (span * 0.85).round();
    final barXs = <int>[];
    var x = 0;
    while (x < width) {
      var darkCount = 0;
      for (var y = staffTop; y <= staffBottom; y++) {
        if (ink[y * width + x]) darkCount++;
      }
      if (darkCount >= minVertical) {
        var end = x;
        while (end + 1 < width) {
          var nextDark = 0;
          for (var y = staffTop; y <= staffBottom; y++) {
            if (ink[y * width + end + 1]) nextDark++;
          }
          if (nextDark >= minVertical) {
            end++;
          } else {
            break;
          }
        }
        final runWidth = end - x + 1;
        // Barlines are thin vertical lines, not thick blobs.
        if (runWidth <= math.max(4, (lineGap * 0.45).round())) {
          final centerX = (x + end) ~/ 2;
          if (barXs.isEmpty || (centerX - barXs.last) > lineGap * 2.5) {
            barXs.add(centerX);
          }
        }
        x = end + 1;
      } else {
        x++;
      }
    }
    return barXs;
  }

  List<DetectedStaffNote> _detectNoteheadsInBand({
    required List<bool> workInk,
    required int width,
    required int height,
    required int bandTop,
    required int bandBottom,
    required double staffTop,
    required double lineGap,
    required String clefSign,
  }) {
    final visited = List<bool>.filled(width * height, false);
    final results = <DetectedStaffNote>[];

    final minSize = math.max(3, (lineGap * 0.52).round());
    final maxH = (lineGap * 1.55).round();
    final maxW = (lineGap * 1.85).round();

    // Skip initial clef + key/time signature margin on the left (~9% of width).
    final startX = (width * 0.08).round();

    for (var y = bandTop; y <= bandBottom; y++) {
      for (var x = startX; x < width; x++) {
        final idx = y * width + x;
        if (!workInk[idx] || visited[idx]) continue;

        final queue = Queue<int>()..add(idx);
        visited[idx] = true;
        var minX = x, maxX = x, minY = y, maxY = y;
        var pixelCount = 0;

        while (queue.isNotEmpty) {
          final curr = queue.removeFirst();
          final cy = curr ~/ width;
          final cx = curr % width;
          pixelCount++;
          if (cx < minX) minX = cx;
          if (cx > maxX) maxX = cx;
          if (cy < minY) minY = cy;
          if (cy > maxY) maxY = cy;

          // Keep BFS bounded to avoid traversing huge connected regions.
          if (pixelCount > maxW * maxH * 2) continue;

          for (var dy = -1; dy <= 1; dy++) {
            final ny = cy + dy;
            if (ny < bandTop || ny > bandBottom) continue;
            for (var dx = -1; dx <= 1; dx++) {
              final nx = cx + dx;
              if (nx < startX || nx >= width) continue;
              final nIdx = ny * width + nx;
              if (workInk[nIdx] && !visited[nIdx]) {
                visited[nIdx] = true;
                queue.add(nIdx);
              }
            }
          }
        }

        final bw = maxX - minX + 1;
        final bh = maxY - minY + 1;
        if (bw < minSize || bh < minSize || bw > maxW || bh > maxH) {
          continue;
        }
        final aspect = bw / bh;
        if (aspect < 0.65 || aspect > 1.85) continue;

        final centerY = (minY + maxY) / 2.0;
        final centerX = (minX + maxX) / 2.0;
        final fillRatio = pixelCount / (bw * bh);
        final noteType = fillRatio < 0.48 ? 'half' : 'quarter';

        final pitch = _yToPitch(
          y: centerY,
          staffTop: staffTop,
          lineGap: lineGap,
          clefSign: clefSign,
        );
        results.add(
          DetectedStaffNote(
            x: centerX,
            step: pitch.step,
            octave: pitch.octave,
            noteType: noteType,
            isChord: false,
          ),
        );
      }
    }

    results.sort((a, b) => a.x.compareTo(b.x));
    return results;
  }

  List<DetectedStaffNote> _markChords(
    List<DetectedStaffNote> notes,
    double lineGap,
  ) {
    if (notes.isEmpty) return const [];
    final sorted = List<DetectedStaffNote>.from(notes)
      ..sort((a, b) => a.x.compareTo(b.x));
    final out = <DetectedStaffNote>[];
    for (var i = 0; i < sorted.length; i++) {
      final n = sorted[i];
      final isChord = i > 0 && (n.x - sorted[i - 1].x).abs() <= lineGap * 0.65;
      out.add(
        DetectedStaffNote(
          x: n.x,
          step: n.step,
          octave: n.octave,
          noteType: n.noteType,
          isChord: isChord,
        ),
      );
    }
    return out;
  }

  ({String step, int octave}) _yToPitch({
    required double y,
    required double staffTop,
    required double lineGap,
    required String clefSign,
  }) {
    const steps = ['C', 'D', 'E', 'F', 'G', 'A', 'B'];
    final topLineDiatonic = switch (clefSign) {
      'F' => 26, // A3
      'C' => 32, // G4
      _ => 38, // F5
    };
    final stepsFromTop = ((y - staffTop) / (lineGap / 2.0)).round();
    final diatonic = (topLineDiatonic - stepsFromTop).clamp(14, 55);
    final octave = diatonic ~/ 7;
    final step = steps[diatonic % 7];
    return (step: step, octave: octave);
  }

  String buildMusicXmlString({
    required String title,
    required int bpm,
    required String clefSign,
    required List<DetectedMeasure> measures,
  }) {
    final escapedTitle = _escapeXml(title);
    final clefLine = clefSign == 'F'
        ? 4
        : clefSign == 'C'
        ? 3
        : 2;

    final buf = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<!DOCTYPE score-partwise PUBLIC')
      ..writeln(
        '  "-//Recordare//DTD MusicXML 3.1 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">',
      )
      ..writeln('<score-partwise version="3.1">')
      ..writeln('  <work><work-title>$escapedTitle</work-title></work>')
      ..writeln('  <part-list>')
      ..writeln(
        '    <score-part id="P1"><part-name>Piano</part-name></score-part>',
      )
      ..writeln('  </part-list>')
      ..writeln('  <part id="P1">');

    for (var i = 0; i < measures.length; i++) {
      final m = measures[i];
      buf.writeln('    <measure number="${m.number}">');
      if (i == 0) {
        buf
          ..writeln('      <attributes>')
          ..writeln('        <divisions>4</divisions>')
          ..writeln('        <key><fifths>0</fifths></key>')
          ..writeln(
            '        <time><beats>4</beats><beat-type>4</beat-type></time>',
          )
          ..writeln(
            '        <clef><sign>$clefSign</sign><line>$clefLine</line></clef>',
          )
          ..writeln('      </attributes>')
          ..writeln('      <sound tempo="${bpm.clamp(40, 220)}"/>');
      }
      if (m.notes.isEmpty) {
        buf.writeln(
          '      <note><rest/><duration>16</duration><type>whole</type></note>',
        );
      } else {
        for (final n in m.notes) {
          final dur = n.noteType == 'half' ? 8 : 4;
          buf.writeln('      <note>');
          if (n.isChord) {
            buf.writeln('        <chord/>');
          }
          buf
            ..writeln('        <pitch>')
            ..writeln('          <step>${n.step}</step>')
            ..writeln('          <octave>${n.octave}</octave>')
            ..writeln('        </pitch>')
            ..writeln('        <duration>$dur</duration>')
            ..writeln('        <type>${n.noteType}</type>')
            ..writeln('      </note>');
        }
      }
      buf.writeln('    </measure>');
    }

    buf
      ..writeln('  </part>')
      ..writeln('</score-partwise>');
    return buf.toString();
  }

  String _escapeXml(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }
}

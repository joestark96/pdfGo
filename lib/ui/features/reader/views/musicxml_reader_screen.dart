import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../../data/repositories/library_repository.dart';
import '../../../../data/repositories/settings_repository.dart';
import '../../../../data/services/metronome_service.dart';
import '../../../../data/services/music_playback_service.dart';
import '../../../../data/services/musicxml_parser.dart';
import '../../../../domain/models/reader_preferences.dart';
import '../../../core/app_theme.dart';

class MusicXmlReaderScreen extends StatefulWidget {
  const MusicXmlReaderScreen({
    super.key,
    required this.filePath,
    required this.libraryRepository,
    required this.settingsRepository,
  });

  final String filePath;
  final LibraryRepository libraryRepository;
  final SettingsRepository settingsRepository;

  @override
  State<MusicXmlReaderScreen> createState() => _MusicXmlReaderScreenState();
}

class _MusicXmlReaderScreenState extends State<MusicXmlReaderScreen> {
  final MusicXmlParser _parser = const MusicXmlParser();
  final MetronomeService _metronome = MetronomeService();
  final MusicPlaybackService _playback = MusicPlaybackService();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();

  MusicScore? _score;
  int _selectedPartIndex = 0;
  bool _isLoading = true;
  String? _error;

  ReaderColorMode _filter = ReaderColorMode.normal;
  double _zoom = 1.0;
  bool _keepScreenOn = true;
  bool _autoScroll = false;
  double _autoScrollSpeed = 28; // px per second
  Timer? _autoScrollTimer;
  bool _zenMode = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await widget.settingsRepository.loadPreferences();
      final score = await _parser.parseFile(widget.filePath);
      if (!mounted) return;
      _metronome.setBpm(score.initialTempo);
      _playback.setBpm(score.initialTempo);
      if (score.parts.isNotEmpty && score.parts.first.measures.isNotEmpty) {
        _metronome.setBeatsPerMeasure(score.parts.first.measures.first.beats);
      }
      await WakelockPlus.enable();
      setState(() {
        _score = score;
        _filter = prefs.colorMode;
        _isLoading = false;
      });
      await widget.libraryRepository.updateReadingProgress(
        widget.filePath,
        lastPage: 1,
        pageCount: score.parts.isNotEmpty
            ? score.parts.first.measures.length
            : 1,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _playback.dispose();
    _metronome.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    WakelockPlus.disable();
    super.dispose();
  }

  void _toggleAutoScroll() {
    setState(() => _autoScroll = !_autoScroll);
    _autoScrollTimer?.cancel();
    if (_autoScroll) {
      _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 32), (_) {
        if (!_scrollController.hasClients) return;
        final max = _scrollController.position.maxScrollExtent;
        final next = _scrollController.offset + (_autoScrollSpeed * 0.032);
        if (next >= max) {
          _scrollController.jumpTo(max);
          setState(() => _autoScroll = false);
          _autoScrollTimer?.cancel();
        } else {
          _scrollController.jumpTo(next);
        }
      });
    }
  }

  void _scrollByPage(int direction) {
    if (!_scrollController.hasClients) return;
    final viewport = _scrollController.position.viewportDimension;
    final target = (_scrollController.offset + direction * viewport * 0.8)
        .clamp(0.0, _scrollController.position.maxScrollExtent);
    _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.space) {
      _scrollByPage(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowUp) {
      _scrollByPage(-1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _toggleKeepScreenOn() async {
    final next = !_keepScreenOn;
    setState(() => _keepScreenOn = next);
    if (next) {
      await WakelockPlus.enable();
    } else {
      await WakelockPlus.disable();
    }
  }

  Color get _bgColor => switch (_filter) {
    ReaderColorMode.nightInverted => const Color(0xFF141418),
    ReaderColorMode.sepia => const Color(0xFFF4ECD8),
    ReaderColorMode.normal => const Color(0xFFFCFCFA),
  };

  Color get _inkColor => switch (_filter) {
    ReaderColorMode.nightInverted => const Color(0xFFECECF1),
    ReaderColorMode.sepia => const Color(0xFF3E2D1C),
    ReaderColorMode.normal => const Color(0xFF1A1A1F),
  };

  @override
  Widget build(BuildContext context) {
    final score = _score;
    final title = score?.title ?? p.basenameWithoutExtension(widget.filePath);
    final parts = score?.parts ?? const [];
    final currentPart = parts.isNotEmpty
        ? parts[_selectedPartIndex.clamp(0, parts.length - 1)]
        : null;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: _bgColor,
        appBar: _zenMode
            ? null
            : AppBar(
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$title (Beta)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16),
                    ),
                    if (score != null && score.composer.isNotEmpty)
                      Text(
                        score.composer,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11),
                      ),
                  ],
                ),
                actions: [
                  if (parts.length > 1)
                    PopupMenuButton<int>(
                      tooltip: 'Instrumento / Parte',
                      icon: const Icon(Icons.queue_music_rounded),
                      onSelected: (idx) =>
                          setState(() => _selectedPartIndex = idx),
                      itemBuilder: (_) => [
                        for (var i = 0; i < parts.length; i++)
                          PopupMenuItem(value: i, child: Text(parts[i].name)),
                      ],
                    ),
                  IconButton(
                    tooltip: _keepScreenOn
                        ? 'Pantalla siempre encendida: SÍ'
                        : 'Pantalla siempre encendida: NO',
                    icon: Icon(
                      _keepScreenOn
                          ? Icons.light_mode_rounded
                          : Icons.bedtime_outlined,
                    ),
                    onPressed: _toggleKeepScreenOn,
                  ),
                  PopupMenuButton<ReaderColorMode>(
                    tooltip: 'Tema de atril',
                    icon: const Icon(Icons.palette_outlined),
                    onSelected: (f) => setState(() => _filter = f),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: ReaderColorMode.normal,
                        child: Text('Papel claro'),
                      ),
                      PopupMenuItem(
                        value: ReaderColorMode.sepia,
                        child: Text('Sepia cálido'),
                      ),
                      PopupMenuItem(
                        value: ReaderColorMode.nightInverted,
                        child: Text('Modo noche'),
                      ),
                    ],
                  ),
                  IconButton(
                    tooltip: 'Modo atril (ocultar barras)',
                    icon: const Icon(Icons.fullscreen_rounded),
                    onPressed: () => setState(() => _zenMode = true),
                  ),
                ],
              ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'No se pudo leer la partitura MusicXML:\n$_error',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _inkColor),
                  ),
                ),
              )
            : currentPart == null || currentPart.measures.isEmpty
            ? Center(
                child: Text(
                  'La partitura no contiene compases legibles.',
                  style: TextStyle(color: _inkColor),
                ),
              )
            : GestureDetector(
                onTapUp: (details) {
                  final width = MediaQuery.sizeOf(context).width;
                  if (details.localPosition.dx < width * 0.22) {
                    _scrollByPage(-1);
                  } else if (details.localPosition.dx > width * 0.78) {
                    _scrollByPage(1);
                  } else if (_zenMode) {
                    setState(() => _zenMode = false);
                  }
                },
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final targetMeasureWidth = 220 * _zoom;
                    final perRow = (constraints.maxWidth / targetMeasureWidth)
                        .floor()
                        .clamp(1, 4);
                    final rows = <List<MusicMeasure>>[];
                    for (
                      var i = 0;
                      i < currentPart.measures.length;
                      i += perRow
                    ) {
                      final end = (i + perRow).clamp(
                        0,
                        currentPart.measures.length,
                      );
                      rows.add(currentPart.measures.sublist(i, end));
                    }

                    return ListenableBuilder(
                      listenable: _playback,
                      builder: (context, _) {
                        return ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.fromLTRB(12, 16, 12, 140),
                          itemCount: rows.length,
                          itemBuilder: (context, rowIdx) {
                            final rowMeasures = rows[rowIdx];
                            final rowStartMeasure = rowIdx * perRow;
                            final activeIdx = _playback.activeMeasureIndex;
                            final localActive =
                                (activeIdx >= rowStartMeasure &&
                                    activeIdx <
                                        rowStartMeasure + rowMeasures.length)
                                ? activeIdx - rowStartMeasure
                                : -1;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 18),
                              child: SizedBox(
                                height: 150 * _zoom,
                                width: double.infinity,
                                child: CustomPaint(
                                  painter: _StaffSystemPainter(
                                    measures: rowMeasures,
                                    inkColor: _inkColor,
                                    accentColor: AppTheme.brandRed,
                                    showInitialClef: true,
                                    zoom: _zoom,
                                    activeMeasureIndex: localActive,
                                  ),
                                ),
                              ),
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
        bottomNavigationBar: _zenMode ? null : _buildMusicStandBar(currentPart),
      ),
    );
  }

  Widget _buildMusicStandBar(MusicPart? currentPart) {
    return ListenableBuilder(
      listenable: Listenable.merge([_metronome, _playback]),
      builder: (context, _) {
        return Material(
          elevation: 8,
          color: Theme.of(context).colorScheme.surface,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      if (currentPart != null) ...[
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          onPressed: () {
                            if (_playback.isPlaying) {
                              _playback.stop();
                            } else {
                              _playback.playPart(currentPart);
                            }
                          },
                          icon: Icon(
                            _playback.isPlaying
                                ? Icons.stop_rounded
                                : Icons.volume_up_rounded,
                            size: 18,
                          ),
                          label: Text(
                            _playback.isPlaying ? 'Detener' : 'Escuchar',
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      IconButton.filledTonal(
                        tooltip: _metronome.isPlaying
                            ? 'Detener metrónomo'
                            : 'Iniciar metrónomo',
                        onPressed: _metronome.toggle,
                        icon: Icon(
                          _metronome.isPlaying
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded,
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Bajar BPM',
                        onPressed: () {
                          final next = _metronome.bpm - 5;
                          _metronome.setBpm(next);
                          _playback.setBpm(next);
                        },
                        icon: const Icon(Icons.remove_circle_outline_rounded),
                      ),
                      Text(
                        '${_metronome.bpm}',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Subir BPM',
                        onPressed: () {
                          final next = _metronome.bpm + 5;
                          _metronome.setBpm(next);
                          _playback.setBpm(next);
                        },
                        icon: const Icon(Icons.add_circle_outline_rounded),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: const Size(0, 32),
                        ),
                        onPressed: () {
                          _metronome.tapTempo();
                          _playback.setBpm(_metronome.bpm);
                        },
                        child: const Text('TAP'),
                      ),
                      const Spacer(),
                      Row(
                        children: [
                          for (var b = 1; b <= _metronome.beatsPerMeasure; b++)
                            Container(
                              width: 10,
                              height: 10,
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _metronome.currentBeat == b
                                    ? (b == 1
                                          ? AppTheme.brandRed
                                          : Theme.of(
                                              context,
                                            ).colorScheme.primary)
                                    : Theme.of(
                                        context,
                                      ).colorScheme.outlineVariant,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _toggleAutoScroll,
                        icon: Icon(
                          _autoScroll
                              ? Icons.pause_rounded
                              : Icons.vertical_align_bottom_rounded,
                        ),
                        label: Text(
                          _autoScroll ? 'Pausar scroll' : 'Auto-scroll',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Slider(
                          value: _autoScrollSpeed,
                          min: 10,
                          max: 90,
                          onChanged: (v) =>
                              setState(() => _autoScrollSpeed = v),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Alejar partitura',
                        onPressed: () => setState(
                          () => _zoom = (_zoom - 0.15).clamp(0.7, 1.8),
                        ),
                        icon: const Icon(Icons.zoom_out_rounded),
                      ),
                      IconButton(
                        tooltip: 'Acercar partitura',
                        onPressed: () => setState(
                          () => _zoom = (_zoom + 0.15).clamp(0.7, 1.8),
                        ),
                        icon: const Icon(Icons.zoom_in_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StaffSystemPainter extends CustomPainter {
  const _StaffSystemPainter({
    required this.measures,
    required this.inkColor,
    required this.accentColor,
    required this.showInitialClef,
    required this.zoom,
    this.activeMeasureIndex = -1,
  });

  final List<MusicMeasure> measures;
  final Color inkColor;
  final Color accentColor;
  final bool showInitialClef;
  final double zoom;
  final int activeMeasureIndex;

  @override
  void paint(Canvas canvas, Size size) {
    if (measures.isEmpty) return;

    final linePaint = Paint()
      ..color = inkColor.withValues(alpha: 0.72)
      ..strokeWidth = 1.1;
    final barPaint = Paint()
      ..color = inkColor.withValues(alpha: 0.85)
      ..strokeWidth = 1.5;

    final lineGap = 10.0 * zoom;
    final staffTop = size.height * 0.32;
    final staffBottom = staffTop + lineGap * 4;

    for (var l = 0; l < 5; l++) {
      final y = staffTop + l * lineGap;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }

    canvas.drawLine(Offset(0, staffTop), Offset(0, staffBottom), barPaint);

    var cursorX = 8.0 * zoom;
    final first = measures.first;
    if (showInitialClef) {
      final clefGlyph = switch (first.clefSign) {
        'F' => '𝄢',
        'C' => '𝄡',
        _ => '𝄞',
      };
      _drawText(
        canvas,
        clefGlyph,
        Offset(cursorX, staffTop - 10 * zoom),
        fontSize: 38 * zoom,
        color: inkColor,
      );
      cursorX += 32 * zoom;

      if (first.fifths != 0) {
        final sharp = first.fifths > 0;
        final count = first.fifths.abs().clamp(0, 7);
        final sym = sharp ? '♯' : '♭';
        final sharpSteps = [0, 3, -1, 2, 5, 1, 4];
        final flatSteps = [4, 1, 5, 2, 6, 3, 7];
        for (var k = 0; k < count; k++) {
          final step = sharp ? sharpSteps[k] : flatSteps[k];
          final y = staffTop + step * (lineGap / 2) - 8 * zoom;
          _drawText(
            canvas,
            sym,
            Offset(cursorX, y),
            fontSize: 14 * zoom,
            color: inkColor,
          );
          cursorX += 9 * zoom;
        }
        cursorX += 4 * zoom;
      }

      _drawText(
        canvas,
        '${first.beats}',
        Offset(cursorX, staffTop - 2 * zoom),
        fontSize: 16 * zoom,
        weight: FontWeight.w800,
        color: inkColor,
      );
      _drawText(
        canvas,
        '${first.beatType}',
        Offset(cursorX, staffTop + lineGap * 2 - 2 * zoom),
        fontSize: 16 * zoom,
        weight: FontWeight.w800,
        color: inkColor,
      );
      cursorX += 20 * zoom;
    }

    final remainingWidth = (size.width - cursorX).clamp(60.0, size.width);
    final measureWidth = remainingWidth / measures.length;

    for (var mIdx = 0; mIdx < measures.length; mIdx++) {
      final measure = measures[mIdx];
      final mLeft = cursorX + mIdx * measureWidth;
      final mRight = mLeft + measureWidth;

      if (mIdx == activeMeasureIndex) {
        canvas.drawRect(
          Rect.fromLTRB(
            mLeft,
            staffTop - 16 * zoom,
            mRight,
            staffBottom + 16 * zoom,
          ),
          Paint()..color = accentColor.withValues(alpha: 0.14),
        );
      }

      _drawText(
        canvas,
        '${measure.number}',
        Offset(mLeft + 4, staffTop - 26 * zoom),
        fontSize: 10 * zoom,
        color: inkColor.withValues(alpha: 0.55),
      );

      final notes = measure.notes;
      final visibleSlots = notes.where((n) => !n.isChord).length.clamp(1, 32);
      final innerLeft = mLeft + 14 * zoom;
      final innerWidth = (measureWidth - 22 * zoom).clamp(24.0, measureWidth);
      final slotStep = innerWidth / visibleSlots;

      var slot = -1;
      for (var nIdx = 0; nIdx < notes.length; nIdx++) {
        final note = notes[nIdx];
        if (!note.isChord) {
          slot++;
        }
        final x = innerLeft + slot * slotStep + slotStep * 0.3;

        for (final h in measure.harmonies) {
          if (h.noteIndex == nIdx) {
            _drawText(
              canvas,
              h.label,
              Offset(x - 6, staffTop - 38 * zoom),
              fontSize: 12 * zoom,
              weight: FontWeight.w800,
              color: accentColor,
            );
          }
        }

        if (note.isRest) {
          final restGlyph = switch (note.noteType) {
            'whole' || 'half' => '𝄼',
            'eighth' => '𝄾',
            '16th' => '𝄿',
            _ => '𝄽',
          };
          _drawText(
            canvas,
            restGlyph,
            Offset(x - 4, staffTop + lineGap * 0.8),
            fontSize: 22 * zoom,
            color: inkColor.withValues(alpha: 0.8),
          );
          continue;
        }

        final y = _noteY(
          step: note.step,
          octave: note.octave,
          clefSign: measure.clefSign,
          staffTop: staffTop,
          lineGap: lineGap,
        );

        // Ledger lines above or below the 5-line staff.
        if (y < staffTop - lineGap * 0.4) {
          for (
            var ly = staffTop - lineGap;
            ly >= y - lineGap * 0.2;
            ly -= lineGap
          ) {
            canvas.drawLine(
              Offset(x - 8 * zoom, ly),
              Offset(x + 8 * zoom, ly),
              linePaint,
            );
          }
        } else if (y > staffBottom + lineGap * 0.4) {
          for (
            var ly = staffBottom + lineGap;
            ly <= y + lineGap * 0.2;
            ly += lineGap
          ) {
            canvas.drawLine(
              Offset(x - 8 * zoom, ly),
              Offset(x + 8 * zoom, ly),
              linePaint,
            );
          }
        }

        if (note.alter != 0) {
          _drawText(
            canvas,
            note.alter > 0 ? '♯' : '♭',
            Offset(x - 13 * zoom, y - 9 * zoom),
            fontSize: 12 * zoom,
            color: inkColor,
          );
        }

        final isHollow = note.noteType == 'whole' || note.noteType == 'half';
        final headPaint = Paint()
          ..color = inkColor
          ..style = isHollow ? PaintingStyle.stroke : PaintingStyle.fill
          ..strokeWidth = 1.6;

        canvas.save();
        canvas.translate(x, y);
        canvas.rotate(-0.3);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset.zero,
            width: 10.5 * zoom,
            height: 7.5 * zoom,
          ),
          headPaint,
        );
        canvas.restore();

        if (note.dots > 0) {
          canvas.drawCircle(
            Offset(x + 8 * zoom, y - 2),
            1.8 * zoom,
            Paint()..color = inkColor,
          );
        }

        if (note.noteType != 'whole') {
          final middleY = staffTop + lineGap * 2;
          final stemDown = y < middleY;
          final stemX = stemDown ? x - 4.5 * zoom : x + 4.5 * zoom;
          final stemEndY = stemDown ? y + 28 * zoom : y - 28 * zoom;
          canvas.drawLine(
            Offset(stemX, y),
            Offset(stemX, stemEndY),
            Paint()
              ..color = inkColor
              ..strokeWidth = 1.4,
          );

          if (note.noteType == 'eighth' || note.noteType == '16th') {
            final flagDir = stemDown ? -1.0 : 1.0;
            final flagPath = Path()
              ..moveTo(stemX, stemEndY)
              ..quadraticBezierTo(
                stemX + 9 * zoom,
                stemEndY + 7 * zoom * flagDir,
                stemX + 5 * zoom,
                stemEndY + 16 * zoom * flagDir,
              );
            canvas.drawPath(
              flagPath,
              Paint()
                ..color = inkColor
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.8,
            );
          }
        }

        if (note.lyric != null && note.lyric!.isNotEmpty) {
          _drawText(
            canvas,
            note.lyric!,
            Offset(x - 8, staffBottom + 14 * zoom),
            fontSize: 11 * zoom,
            color: inkColor.withValues(alpha: 0.85),
          );
        }
      }

      canvas.drawLine(
        Offset(mRight, staffTop),
        Offset(mRight, staffBottom),
        barPaint,
      );
    }
  }

  double _noteY({
    required String step,
    required int octave,
    required String clefSign,
    required double staffTop,
    required double lineGap,
  }) {
    const stepOrder = {'C': 0, 'D': 1, 'E': 2, 'F': 3, 'G': 4, 'A': 5, 'B': 6};
    final diatonic = octave * 7 + (stepOrder[step] ?? 0);
    // Top staff line diatonic index:
    // Treble (G): F5 = 5*7 + 3 = 38
    // Bass (F): A3 = 3*7 + 5 = 26
    // Alto (C): G4 = 4*7 + 4 = 32
    final topLineDiatonic = switch (clefSign) {
      'F' => 26,
      'C' => 32,
      _ => 38,
    };
    final stepsFromTop = topLineDiatonic - diatonic;
    return staffTop + stepsFromTop * (lineGap / 2);
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset offset, {
    required double fontSize,
    required Color color,
    FontWeight weight = FontWeight.w400,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: fontSize, fontWeight: weight, color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _StaffSystemPainter oldDelegate) {
    return oldDelegate.measures != measures ||
        oldDelegate.inkColor != inkColor ||
        oldDelegate.zoom != zoom ||
        oldDelegate.activeMeasureIndex != activeMeasureIndex;
  }
}

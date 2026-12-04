import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_epub_engine/open_epub_engine.dart';
import 'package:path/path.dart' as p;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../../data/repositories/library_repository.dart';
import '../../../../data/repositories/settings_repository.dart';
import '../../../../data/services/tts_service.dart';
import '../../../../domain/models/reader_preferences.dart';
import '../../../core/app_theme.dart';

class EpubReaderScreen extends StatefulWidget {
  const EpubReaderScreen({
    super.key,
    required this.filePath,
    required this.libraryRepository,
    required this.settingsRepository,
    this.initialChapter = 1,
  });

  final String filePath;
  final int initialChapter;
  final LibraryRepository libraryRepository;
  final SettingsRepository settingsRepository;

  @override
  State<EpubReaderScreen> createState() => _EpubReaderScreenState();
}

class _EpubReaderScreenState extends State<EpubReaderScreen> {
  EpubBookSession? _session;
  Object? _loadError;
  int _chapterIndex = 0;
  List<String> _paragraphs = const [];

  ReaderPreferences _prefs = const ReaderPreferences();
  final TtsService _ttsService = TtsService();
  final ScrollController _scrollController = ScrollController();

  bool _showChrome = true;
  bool _showTtsBar = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    _prefs = await widget.settingsRepository.loadPreferences();
    await _ttsService.setRate(_prefs.ttsRate);
    await _applyEnvironment();

    try {
      final session = await EpubBookSession.open(
        EpubSource.file(widget.filePath),
      );
      if (!mounted) {
        await session.dispose();
        return;
      }
      final total = session.book.spine.length;
      final startIdx = total > 0
          ? (widget.initialChapter - 1).clamp(0, total - 1)
          : 0;
      setState(() {
        _session = session;
        _chapterIndex = startIdx;
      });
      _loadChapter(startIdx);
      await widget.libraryRepository.updateReadingProgress(
        widget.filePath,
        lastPage: startIdx + 1,
        pageCount: total,
      );
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _applyEnvironment() async {
    try {
      await WakelockPlus.toggle(enable: _prefs.keepScreenOn);
    } catch (_) {}
    switch (_prefs.orientationLock) {
      case ReaderOrientationLock.auto:
        await SystemChrome.setPreferredOrientations(const []);
      case ReaderOrientationLock.portrait:
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ]);
      case ReaderOrientationLock.landscape:
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
    }
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations(const []);
    _ttsService.dispose();
    _scrollController.dispose();
    _session?.dispose();
    super.dispose();
  }

  void _loadChapter(int index) {
    final session = _session;
    if (session == null || session.book.spine.isEmpty) return;
    final clamped = index.clamp(0, session.book.spine.length - 1);
    final href = session.book.spine[clamped].href;
    final xhtml = session.readSpineXhtml(href) ?? '';
    final decoded = const SpineTextExtractor().decodePlainText(xhtml).decoded;

    final rawParas = decoded
        .split(RegExp(r'\n\s*\n+|\r\n\s*\r\n+'))
        .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((line) => line.isNotEmpty)
        .toList();

    setState(() {
      _chapterIndex = clamped;
      _paragraphs = rawParas.isEmpty ? [decoded.trim()] : rawParas;
    });

    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }

    widget.libraryRepository.updateReadingProgress(
      widget.filePath,
      lastPage: clamped + 1,
      pageCount: session.book.spine.length,
    );
  }

  Future<void> _toggleTts() async {
    setState(() => _showTtsBar = !_showTtsBar);
    if (!_showTtsBar) {
      await _ttsService.stop();
    } else {
      await _speakCurrentChapter();
    }
  }

  Future<void> _speakCurrentChapter() async {
    final text = _paragraphs.join('. ').trim();
    if (text.isEmpty) {
      await _advanceChapterAndSpeak();
      return;
    }
    await _ttsService.speakText(
      text,
      onFinished: () async {
        if (!mounted || !_showTtsBar) return;
        await _advanceChapterAndSpeak();
      },
    );
  }

  Future<void> _advanceChapterAndSpeak() async {
    final total = _session?.book.spine.length ?? 0;
    if (_chapterIndex + 1 < total) {
      _loadChapter(_chapterIndex + 1);
      if (mounted && _showTtsBar) {
        await _speakCurrentChapter();
      }
    }
  }

  Future<void> _savePrefs(ReaderPreferences updated) async {
    setState(() => _prefs = updated);
    await widget.settingsRepository.savePreferences(updated);
    await _applyEnvironment();
  }

  void _openChaptersSheet() {
    final session = _session;
    if (session == null) return;
    final spine = session.book.spine;
    final outlineItems = session.outline.items;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.65,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
                child: Row(
                  children: [
                    const Icon(Icons.menu_book_rounded),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        session.book.metadata.title.isNotEmpty
                            ? session.book.metadata.title
                            : p.basename(widget.filePath),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.separated(
                  itemCount: spine.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, idx) {
                    final item = spine[idx];
                    final outlineMatch = outlineItems
                        .where((o) => o.spineHref.split('#').first == item.href)
                        .firstOrNull;
                    final label = outlineMatch?.title.isNotEmpty == true
                        ? outlineMatch!.title
                        : 'Capítulo ${idx + 1}';
                    final selected = idx == _chapterIndex;
                    return ListTile(
                      leading: CircleAvatar(
                        radius: 15,
                        backgroundColor: selected ? AppTheme.brandRed : null,
                        child: Text(
                          '${idx + 1}',
                          style: TextStyle(
                            fontSize: 12,
                            color: selected ? Colors.white : null,
                          ),
                        ),
                      ),
                      title: Text(
                        label,
                        style: TextStyle(
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                      onTap: () {
                        Navigator.of(context).pop();
                        _loadChapter(idx);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => StatefulBuilder(
        builder: (context, setModalState) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Ajustes de lectura EPUB',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      const Text(
                        'Tamaño de letra:',
                        style: TextStyle(fontSize: 13),
                      ),
                      Expanded(
                        child: Slider(
                          value: _prefs.epubFontSize,
                          min: 13.0,
                          max: 28.0,
                          divisions: 15,
                          label: '${_prefs.epubFontSize.round()}',
                          onChanged: (v) {
                            setModalState(() {});
                            _savePrefs(_prefs.copyWith(epubFontSize: v));
                          },
                        ),
                      ),
                      Text(
                        '${_prefs.epubFontSize.round()}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Tema de lectura',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<ReaderColorMode>(
                    segments: const [
                      ButtonSegment(
                        value: ReaderColorMode.normal,
                        icon: Icon(Icons.wb_sunny_outlined),
                        label: Text('Día'),
                      ),
                      ButtonSegment(
                        value: ReaderColorMode.nightInverted,
                        icon: Icon(Icons.nights_stay_outlined),
                        label: Text('Noche'),
                      ),
                      ButtonSegment(
                        value: ReaderColorMode.sepia,
                        icon: Icon(Icons.auto_stories_outlined),
                        label: Text('Sepia'),
                      ),
                    ],
                    selected: {_prefs.colorMode},
                    onSelectionChanged: (sel) {
                      setModalState(() {});
                      _savePrefs(_prefs.copyWith(colorMode: sel.first));
                    },
                  ),
                  const SizedBox(height: 14),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.light_mode_outlined),
                    title: const Text('Mantener pantalla encendida'),
                    value: _prefs.keepScreenOn,
                    onChanged: (val) {
                      setModalState(() {});
                      _savePrefs(_prefs.copyWith(keepScreenOn: val));
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bgColor = switch (_prefs.colorMode) {
      ReaderColorMode.normal => const Color(0xFFFFFFFF),
      ReaderColorMode.nightInverted => const Color(0xFF0F172A),
      ReaderColorMode.sepia => const Color(0xFFF5EBD6),
    };
    final fgColor = switch (_prefs.colorMode) {
      ReaderColorMode.normal => const Color(0xFF1E293B),
      ReaderColorMode.nightInverted => const Color(0xFFE2E8F0),
      ReaderColorMode.sepia => const Color(0xFF3E2C1C),
    };

    final session = _session;
    final total = session?.book.spine.length ?? 0;
    final bookTitle = session != null && session.book.metadata.title.isNotEmpty
        ? session.book.metadata.title
        : p.basename(widget.filePath);

    return Scaffold(
      backgroundColor: bgColor,
      appBar: _showChrome
          ? AppBar(
              title: Text(
                bookTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16),
              ),
              actions: [
                IconButton(
                  tooltip: 'Leer en voz alta (Text Aloud)',
                  onPressed: _toggleTts,
                  icon: Icon(
                    _showTtsBar
                        ? Icons.volume_up_rounded
                        : Icons.volume_up_outlined,
                    color: _showTtsBar ? AppTheme.brandRed : null,
                  ),
                ),
                IconButton(
                  tooltip: 'Capítulos',
                  onPressed: _openChaptersSheet,
                  icon: const Icon(Icons.toc_rounded),
                ),
                IconButton(
                  tooltip: 'Ajustes de lectura',
                  onPressed: _openSettingsSheet,
                  icon: const Icon(Icons.tune_rounded),
                ),
              ],
            )
          : null,
      body: _loadError != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('No se pudo abrir el EPUB:\n$_loadError'),
              ),
            )
          : session == null
          ? const Center(child: CircularProgressIndicator())
          : Stack(
              children: [
                GestureDetector(
                  onTap: () => setState(() => _showChrome = !_showChrome),
                  child: SelectionArea(
                    child: ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(22, 24, 22, 100),
                      itemCount: _paragraphs.length,
                      itemBuilder: (context, idx) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Text(
                            _paragraphs[idx],
                            style: TextStyle(
                              fontSize: _prefs.epubFontSize,
                              height: 1.65,
                              color: fgColor,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                if (_showTtsBar)
                  Positioned(
                    bottom: 12,
                    left: 12,
                    right: 12,
                    child: ListenableBuilder(
                      listenable: _ttsService,
                      builder: (context, _) {
                        return Card(
                          elevation: 6,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.record_voice_over_rounded,
                                  color: AppTheme.brandRed,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Text Aloud • Cap. ${_chapterIndex + 1}',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Slider(
                                        value: _ttsService.rate,
                                        min: 0.25,
                                        max: 0.85,
                                        onChanged: (v) {
                                          _ttsService.setRate(v);
                                          _savePrefs(
                                            _prefs.copyWith(ttsRate: v),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton.filled(
                                  onPressed: () {
                                    if (_ttsService.isSpeaking) {
                                      _ttsService.stop();
                                    } else {
                                      _speakCurrentChapter();
                                    }
                                  },
                                  icon: Icon(
                                    _ttsService.isSpeaking
                                        ? Icons.stop_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                                ),
                                IconButton(
                                  onPressed: _toggleTts,
                                  icon: const Icon(Icons.close_rounded),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
      bottomNavigationBar: _showChrome && total > 0
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).appBarTheme.backgroundColor,
                  border: Border(
                    top: BorderSide(color: Theme.of(context).dividerColor),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Capítulo anterior',
                      onPressed: _chapterIndex > 0
                          ? () => _loadChapter(_chapterIndex - 1)
                          : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Expanded(
                      child: Text(
                        'Capítulo ${_chapterIndex + 1} de $total',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Capítulo siguiente',
                      onPressed: _chapterIndex + 1 < total
                          ? () => _loadChapter(_chapterIndex + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}

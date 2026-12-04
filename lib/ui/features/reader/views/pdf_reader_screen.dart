import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:pdfx/pdfx.dart';
import 'package:printing/printing.dart';
import 'package:read_pdf_text/read_pdf_text.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../../data/repositories/document_data_repository.dart';
import '../../../../data/repositories/library_repository.dart';
import '../../../../data/repositories/settings_repository.dart';
import '../../../../data/services/metronome_service.dart';
import '../../../../data/services/pdf_manipulation_service.dart';
import '../../../../data/services/tts_service.dart';
import '../../../../domain/models/pdf_annotation.dart';
import '../../../../domain/models/reader_preferences.dart';
import '../../../../domain/models/saved_signature.dart';
import '../../../core/app_theme.dart';
import '../../../core/pdf_page_thumbnail.dart';
import '../../home/views/widgets/signature_pad_dialog.dart';
import '../view_models/reader_view_model.dart';
import 'widgets/outline_bookmarks_sheet.dart';
import 'widgets/page_annotation_overlay.dart';
import 'widgets/thumbnails_grid_sheet.dart';

class PdfReaderScreen extends StatefulWidget {
  const PdfReaderScreen({
    super.key,
    required this.filePath,
    required this.libraryRepository,
    required this.documentDataRepository,
    required this.settingsRepository,
    required this.pdfService,
    this.initialPage = 1,
  });

  final String filePath;
  final int initialPage;
  final LibraryRepository libraryRepository;
  final DocumentDataRepository documentDataRepository;
  final SettingsRepository settingsRepository;
  final PdfManipulationService pdfService;

  @override
  State<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

class _PdfReaderScreenState extends State<PdfReaderScreen> {
  late final ReaderViewModel _viewModel;
  PdfDocument? _document;
  Object? _loadError;

  final ScrollController _verticalController = ScrollController();
  late PageController _pageController;
  final TransformationController _zoomController = TransformationController();

  final Map<int, ({Uint8List bytes, double aspectRatio})> _renderedPages = {};
  final Set<int> _renderingInFlight = {};
  final Map<int, GlobalKey> _pageKeys = {};

  final Set<int> _activePointers = {};
  double _currentZoom = 1.0;

  final TtsService _ttsService = TtsService();
  List<String>? _cachedPagesText;
  bool _showTtsBar = false;

  final MetronomeService _metronome = MetronomeService();
  final FocusNode _keyboardFocusNode = FocusNode();
  bool _looksLikeScore = false;
  bool _scoreMode = false;
  bool _autoScroll = false;
  double _autoScrollSpeed = 24;
  Timer? _autoScrollTimer;
  bool _isExtractingTts = false;

  bool _showChrome = true;
  bool _showAnnotationBar = false;

  static const List<Color> _palette = [
    Color(0xFFFFFFFF), // Blanco (ideal para corregir o fondos oscuros)
    Color(0xFF0F172A), // Negro tinta
    Color(0xFF64748B), // Gris
    Color(0xFFD32F2F), // Rojo
    Color(0xFFEA580C), // Naranja
    Color(0xFFFACC15), // Amarillo
    Color(0xFF16A34A), // Verde
    Color(0xFF0891B2), // Cian
    Color(0xFF2563EB), // Azul
    Color(0xFF9333EA), // Morado
    Color(0xFFDB2777), // Rosa
  ];

  @override
  void initState() {
    super.initState();
    _zoomController.addListener(_onZoomChanged);
    _pageController = PageController(
      initialPage: max(0, widget.initialPage - 1),
    );
    _viewModel =
        ReaderViewModel(
            filePath: widget.filePath,
            libraryRepository: widget.libraryRepository,
            documentDataRepository: widget.documentDataRepository,
            settingsRepository: widget.settingsRepository,
            pdfService: widget.pdfService,
          )
          ..initialize(initialPage: widget.initialPage).then((_) {
            _applyReadingEnvironment();
            _ttsService.setRate(_viewModel.preferences.ttsRate);
          });
    _openDocument();
  }

  Future<void> _applyReadingEnvironment() async {
    final prefs = _viewModel.preferences;
    try {
      await WakelockPlus.toggle(enable: prefs.keepScreenOn);
    } catch (_) {}
    switch (prefs.orientationLock) {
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

  void _onZoomChanged() {
    final z = _zoomController.value.getMaxScaleOnAxis();
    final wasZoomed = _currentZoom > 1.02;
    final isZoomed = z > 1.02;
    _currentZoom = z;
    if (wasZoomed != isZoomed && mounted) {
      setState(() {});
    }
  }

  Future<void> _openDocument({String? password}) async {
    try {
      final doc = await PdfDocument.openFile(
        widget.filePath,
        password: password,
      );
      if (!mounted) {
        await doc.close();
        return;
      }
      setState(() {
        _document = doc;
        _loadError = null;
      });
      _viewModel.onDocumentReady(doc.pagesCount);
      _detectIfScore();
      if (widget.initialPage > 1 && widget.initialPage <= doc.pagesCount) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _goToPage(widget.initialPage);
        });
      }
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().toLowerCase();
      if (password == null &&
          (msg.contains('password') || msg.contains('security'))) {
        final pwd = await _promptPassword();
        if (pwd != null) {
          await _openDocument(password: pwd);
          return;
        }
      }
      setState(() => _loadError = e);
    }
  }

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _metronome.dispose();
    _keyboardFocusNode.dispose();
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations(const []);
    _ttsService.dispose();
    _zoomController.removeListener(_onZoomChanged);
    _document?.close();
    _verticalController.dispose();
    _pageController.dispose();
    _zoomController.dispose();
    _viewModel.dispose();
    super.dispose();
  }

  Future<void> _toggleTtsBar() async {
    setState(() => _showTtsBar = !_showTtsBar);
    if (!_showTtsBar) {
      await _ttsService.stop();
    } else if (!_ttsService.isSpeaking) {
      await _speakCurrentPage();
    }
  }

  Future<void> _detectIfScore() async {
    var detected = false;
    final lowerName = p.basename(widget.filePath).toLowerCase();
    const keywords = [
      'partitura',
      'score',
      'sheet',
      'piano',
      'guitar',
      'tab',
      'chords',
      'acordes',
      'sonata',
      'vals',
      'etude',
      'estudio',
      'bach',
      'mozart',
      'chopin',
      'beethoven',
      'music',
      'cancion',
      'songbook',
    ];
    if (keywords.any(lowerName.contains)) {
      detected = true;
    }

    if (!detected) {
      try {
        final books = await widget.libraryRepository.loadBooks();
        final canonical = p.canonicalize(widget.filePath);
        final match = books
            .where((b) => p.canonicalize(b.path) == canonical)
            .firstOrNull;
        if (match?.tag == 'Partituras') {
          detected = true;
        }
      } catch (_) {}
    }

    if (!detected) {
      try {
        _cachedPagesText ??= await ReadPdfText.getPDFtextPaginated(
          widget.filePath,
        );
        final sample = _cachedPagesText!.take(2).join('\n').toLowerCase();
        final hasMusicCue = RegExp(
          r'\b(allegro|andante|moderato|adagio|largo|presto|bpm|capo|clef|transpos)\b|[𝄞𝄢♯♭]',
        ).hasMatch(sample);
        final chordMatches = RegExp(
          r'\b[A-G][#b]?(?:maj7|m7|min7|dim|aug|sus[24]|m|7)\b',
        ).allMatches(_cachedPagesText!.take(2).join('\n')).length;
        if (hasMusicCue || chordMatches >= 4) {
          detected = true;
        }
      } catch (_) {}
    }

    if (detected && mounted && !_looksLikeScore) {
      setState(() => _looksLikeScore = true);
    }
  }

  Future<void> _toggleScoreMode() async {
    final next = !_scoreMode;
    setState(() {
      _scoreMode = next;
      if (next) {
        _showTtsBar = false;
      } else {
        _autoScroll = false;
      }
    });
    if (next) {
      await _ttsService.stop();
      try {
        await WakelockPlus.enable();
      } catch (_) {}
    } else {
      _autoScrollTimer?.cancel();
      _metronome.stop();
      await _applyReadingEnvironment();
    }
  }

  void _toggleAutoScroll() {
    setState(() => _autoScroll = !_autoScroll);
    _autoScrollTimer?.cancel();
    if (!_autoScroll) return;

    final isHorizontal =
        _viewModel.preferences.scrollMode == ReaderScrollMode.horizontalPaged;
    if (isHorizontal) {
      final intervalSec = ((100 - _autoScrollSpeed) * 0.25).round().clamp(
        3,
        25,
      );
      _autoScrollTimer = Timer.periodic(Duration(seconds: intervalSec), (_) {
        if (_viewModel.currentPage < _viewModel.totalPages) {
          _goToPage(_viewModel.currentPage + 1);
        } else {
          setState(() => _autoScroll = false);
          _autoScrollTimer?.cancel();
        }
      });
    } else {
      _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 32), (_) {
        if (!_verticalController.hasClients) return;
        final max = _verticalController.position.maxScrollExtent;
        final next = _verticalController.offset + (_autoScrollSpeed * 0.032);
        if (next >= max) {
          _verticalController.jumpTo(max);
          setState(() => _autoScroll = false);
          _autoScrollTimer?.cancel();
        } else {
          _verticalController.jumpTo(next);
        }
      });
    }
  }

  KeyEventResult _handlePedalKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.space) {
      if (_viewModel.currentPage < _viewModel.totalPages) {
        _goToPage(_viewModel.currentPage + 1);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowUp) {
      if (_viewModel.currentPage > 1) {
        _goToPage(_viewModel.currentPage - 1);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _speakCurrentPage() async {
    if (_isExtractingTts) return;
    setState(() => _isExtractingTts = true);
    try {
      _cachedPagesText ??= await ReadPdfText.getPDFtextPaginated(
        widget.filePath,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo extraer texto de este PDF: $e')),
        );
      }
      if (mounted) setState(() => _isExtractingTts = false);
      return;
    }
    if (mounted) setState(() => _isExtractingTts = false);

    final pages = _cachedPagesText ?? const [];
    final idx = _viewModel.currentPage - 1;
    if (idx < 0 || idx >= pages.length) return;
    final text = pages[idx].trim();

    if (text.isEmpty) {
      if (_viewModel.currentPage < _viewModel.totalPages) {
        await _goToPage(_viewModel.currentPage + 1);
        await _speakCurrentPage();
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Esta página es una imagen escaneada sin capa de texto.',
            ),
          ),
        );
      }
      return;
    }

    await _ttsService.speakText(
      text,
      onFinished: () async {
        if (!mounted || !_showTtsBar) return;
        if (_viewModel.currentPage < _viewModel.totalPages) {
          await _goToPage(_viewModel.currentPage + 1);
          if (mounted && _showTtsBar) {
            await _speakCurrentPage();
          }
        }
      },
    );
  }

  Future<void> _stampTodayDate() async {
    final now = DateTime.now();
    final dateStr = DateFormat('dd/MM/yyyy').format(now);
    await _viewModel.addAnnotation(
      PdfAnnotation(
        id: 'date_${now.microsecondsSinceEpoch}',
        pageNumber: _viewModel.currentPage,
        type: AnnotationType.textBox,
        colorValue: const Color(0xFF0F172A).toARGB32(),
        fontSize: _viewModel.fontSize,
        bounds: const NormalizedRect(
          left: 0.36,
          top: 0.48,
          right: 0.64,
          bottom: 0.53,
        ),
        text: dateStr,
        createdAt: now,
      ),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Fecha "$dateStr" colocada. Arrástrala donde la necesites.',
          ),
        ),
      );
    }
  }

  Future<String?> _promptPassword() async {
    if (!mounted) return null;
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('PDF protegido con contraseña'),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Ingresa la contraseña',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (val) => Navigator.of(ctx).pop(val),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Abrir'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  Future<void> _ensurePageRendered(int pageNumber, double targetWidthPx) async {
    final doc = _document;
    if (doc == null ||
        _renderedPages.containsKey(pageNumber) ||
        _renderingInFlight.contains(pageNumber)) {
      return;
    }
    _renderingInFlight.add(pageNumber);
    try {
      final rendered = await PdfRenderQueue.renderPage(
        document: doc,
        pageNumber: pageNumber,
        targetWidth: targetWidthPx,
        quality: 92,
      );
      if (mounted && rendered != null) {
        final aspect = rendered.height > 0
            ? rendered.width / rendered.height
            : 0.77;
        setState(() {
          _renderedPages[pageNumber] = (
            bytes: rendered.bytes,
            aspectRatio: aspect,
          );
          // Keep memory bounded on very large documents
          if (_renderedPages.length > 18) {
            final keysToDrop = _renderedPages.keys
                .where((k) => (k - _viewModel.currentPage).abs() > 8)
                .toList();
            for (final k in keysToDrop) {
              _renderedPages.remove(k);
            }
          }
        });
      }
    } catch (_) {
    } finally {
      _renderingInFlight.remove(pageNumber);
    }
  }

  Future<void> _goToPage(int pageNumber) async {
    final doc = _document;
    if (doc == null) return;
    final clamped = pageNumber.clamp(1, doc.pagesCount);
    _viewModel.onPageChanged(clamped);

    if (_viewModel.preferences.scrollMode == ReaderScrollMode.horizontalPaged) {
      if (_pageController.hasClients) {
        _pageController.jumpToPage(clamped - 1);
      }
    } else {
      final key = _pageKeys[clamped];
      final ctx = key?.currentContext;
      if (ctx != null) {
        await Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      } else if (_verticalController.hasClients) {
        final maxScroll = _verticalController.position.maxScrollExtent;
        final fraction = doc.pagesCount > 1
            ? (clamped - 1) / (doc.pagesCount - 1)
            : 0.0;
        _verticalController.jumpTo(maxScroll * fraction);
      }
    }
  }

  void _changeZoom(double factor) {
    final currentScale = _zoomController.value.getMaxScaleOnAxis();
    final nextScale = (currentScale * factor).clamp(1.0, 4.0);
    _zoomController.value = Matrix4.identity()
      ..scaleByDouble(nextScale, nextScale, 1.0, 1.0);
  }

  ColorFilter? _colorFilterFor(ReaderColorMode mode) {
    return switch (mode) {
      ReaderColorMode.normal => null,
      ReaderColorMode.nightInverted => const ColorFilter.matrix(<double>[
        -0.88, 0, 0, 0, 238, // R
        0, -0.88, 0, 0, 238, // G
        0, 0, -0.88, 0, 242, // B
        0, 0, 0, 1, 0, // A
      ]),
      ReaderColorMode.sepia => const ColorFilter.matrix(<double>[
        0.94, 0.04, 0.00, 0, 8, // R
        0.02, 0.89, 0.03, 0, 2, // G
        0.00, 0.05, 0.76, 0, -10, // B
        0, 0, 0, 1, 0, // A
      ]),
    };
  }

  Future<void> _promptStickyNote(int pageNumber, NormalizedPoint pt) async {
    final ctrl = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nueva nota adhesiva'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'Escribe tu comentario o recordatorio...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Guardar nota'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (note == null || note.trim().isEmpty) return;

    await _viewModel.addAnnotation(
      PdfAnnotation(
        id: 'note_${DateTime.now().microsecondsSinceEpoch}',
        pageNumber: pageNumber,
        type: AnnotationType.stickyNote,
        colorValue: const Color(0xFFFDE047).toARGB32(),
        bounds: NormalizedRect(
          left: (pt.x - 0.025).clamp(0.0, 0.95),
          top: (pt.y - 0.02).clamp(0.0, 0.95),
          right: (pt.x + 0.025).clamp(0.05, 1.0),
          bottom: (pt.y + 0.02).clamp(0.05, 1.0),
        ),
        text: note.trim(),
        createdAt: DateTime.now(),
      ),
    );
    _viewModel.setActiveTool(ReaderTool.panAndSelect);
  }

  Future<void> _promptFormText(int pageNumber, NormalizedPoint pt) async {
    final ctrl = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Insertar texto / Rellenar campo'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 2,
          decoration: const InputDecoration(
            hintText: 'Escribe el texto aquí...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Colocar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (entered == null || entered.trim().isEmpty) return;

    await _viewModel.addAnnotation(
      PdfAnnotation(
        id: 'txt_${DateTime.now().microsecondsSinceEpoch}',
        pageNumber: pageNumber,
        type: AnnotationType.textBox,
        colorValue: _viewModel.activeColor.toARGB32(),
        fontSize: _viewModel.fontSize,
        bounds: NormalizedRect(
          left: pt.x.clamp(0.0, 0.92),
          top: (pt.y - 0.012).clamp(0.0, 0.96),
          right: (pt.x + 0.25).clamp(0.08, 1.0),
          bottom: (pt.y + 0.03).clamp(0.04, 1.0),
        ),
        text: entered.trim(),
        createdAt: DateTime.now(),
      ),
    );
    _viewModel.setActiveTool(ReaderTool.panAndSelect);
  }

  Future<void> _editExistingAnnotation(PdfAnnotation ann) async {
    final isNote = ann.type == AnnotationType.stickyNote;
    final ctrl = TextEditingController(text: ann.text);
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isNote ? 'Nota adhesiva' : 'Editar texto'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: isNote ? 4 : 2,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop('__DELETE__'),
            child: const Text('Eliminar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (action == null) return;
    if (action == '__DELETE__') {
      await _viewModel.deleteAnnotation(ann.id);
    } else if (action.trim().isNotEmpty) {
      await _viewModel.updateAnnotation(ann.copyWith(text: action.trim()));
    }
  }

  Future<void> _selectSignatureTool() async {
    final sigs = _viewModel.signatures;
    if (sigs.isEmpty) {
      final created = await SignaturePadDialog.show(context);
      if (created != null) {
        await _viewModel.saveNewSignature(created);
        _viewModel.setActiveTool(ReaderTool.placeSignature, signature: created);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Toca cualquier punto de la página para colocar tu firma.',
              ),
            ),
          );
        }
      }
      return;
    }

    final chosen = await showModalBottomSheet<SavedSignature>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Selecciona una firma',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      final created = await SignaturePadDialog.show(ctx);
                      if (created != null) {
                        await _viewModel.saveNewSignature(created);
                        if (ctx.mounted) Navigator.of(ctx).pop(created);
                      }
                    },
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Crear otra'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              for (final sig in sigs)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: Container(
                      width: 68,
                      height: 38,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.grey.shade300),
                      ),
                      child: Image.memory(sig.pngBytes, fit: BoxFit.contain),
                    ),
                    title: Text(sig.name),
                    onTap: () => Navigator.of(ctx).pop(sig),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    if (chosen != null && mounted) {
      _viewModel.setActiveTool(ReaderTool.placeSignature, signature: chosen);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Toca la página donde deseas estampar la firma.'),
        ),
      );
    }
  }

  Future<void> _placeSignatureAt(int pageNumber, NormalizedPoint pt) async {
    final sig = _viewModel.pendingSignature;
    if (sig == null) return;
    const widthNorm = 0.28;
    const heightNorm = 0.085;
    final left = (pt.x - widthNorm / 2).clamp(0.0, 1.0 - widthNorm);
    final top = (pt.y - heightNorm / 2).clamp(0.0, 1.0 - heightNorm);

    await _viewModel.addAnnotation(
      PdfAnnotation(
        id: 'sig_${DateTime.now().microsecondsSinceEpoch}',
        pageNumber: pageNumber,
        type: AnnotationType.signature,
        colorValue: Colors.black.toARGB32(),
        bounds: NormalizedRect(
          left: left,
          top: top,
          right: left + widthNorm,
          bottom: top + heightNorm,
        ),
        signaturePngBase64: sig.pngBase64,
        createdAt: DateTime.now(),
      ),
    );
  }

  Future<void> _openBookmarksSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ListenableBuilder(
        listenable: _viewModel,
        builder: (context, _) => OutlineBookmarksSheet(
          bookmarks: _viewModel.bookmarks,
          onSelectBookmarkPage: _goToPage,
          onDeleteBookmark: _viewModel.removeBookmark,
        ),
      ),
    );
  }

  Future<void> _openThumbnailsSheet() async {
    final doc = _document;
    if (doc == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ThumbnailsGridSheet(
        document: doc,
        currentPage: _viewModel.currentPage,
        onSelectPage: _goToPage,
      ),
    );
  }

  Future<void> _showViewModeSettings() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => ListenableBuilder(
        listenable: _viewModel,
        builder: (context, _) {
          final prefs = _viewModel.preferences;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Modo de visualización',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Desplazamiento',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<ReaderScrollMode>(
                    segments: const [
                      ButtonSegment(
                        value: ReaderScrollMode.verticalContinuous,
                        icon: Icon(Icons.swap_vert_rounded),
                        label: Text('Continuo'),
                      ),
                      ButtonSegment(
                        value: ReaderScrollMode.horizontalPaged,
                        icon: Icon(Icons.swap_horiz_rounded),
                        label: Text('Horizontal'),
                      ),
                    ],
                    selected: {prefs.scrollMode},
                    onSelectionChanged: (sel) async {
                      await _viewModel.setScrollMode(sel.first);
                      if (sel.first == ReaderScrollMode.horizontalPaged) {
                        _pageController = PageController(
                          initialPage: max(0, _viewModel.currentPage - 1),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Color de lectura',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<ReaderColorMode>(
                    segments: const [
                      ButtonSegment(
                        value: ReaderColorMode.normal,
                        icon: Icon(Icons.wb_sunny_outlined),
                        label: Text('Original'),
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
                    selected: {prefs.colorMode},
                    onSelectionChanged: (sel) =>
                        _viewModel.setColorMode(sel.first),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Orientación de pantalla',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<ReaderOrientationLock>(
                    segments: const [
                      ButtonSegment(
                        value: ReaderOrientationLock.auto,
                        icon: Icon(Icons.screen_rotation_rounded),
                        label: Text('Auto'),
                      ),
                      ButtonSegment(
                        value: ReaderOrientationLock.portrait,
                        icon: Icon(Icons.stay_current_portrait_rounded),
                        label: Text('Vertical'),
                      ),
                      ButtonSegment(
                        value: ReaderOrientationLock.landscape,
                        icon: Icon(Icons.stay_current_landscape_rounded),
                        label: Text('Apaisado'),
                      ),
                    ],
                    selected: {prefs.orientationLock},
                    onSelectionChanged: (sel) async {
                      await _viewModel.setOrientationLock(sel.first);
                      await _applyReadingEnvironment();
                    },
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.light_mode_outlined),
                    title: const Text('Mantener pantalla encendida'),
                    subtitle: const Text('Evita que se apague mientras lees'),
                    value: prefs.keepScreenOn,
                    onChanged: (val) async {
                      await _viewModel.setKeepScreenOn(val);
                      await _applyReadingEnvironment();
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

  Future<void> _exportFlattenedPdf({bool shareAfter = false}) async {
    final defaultName = '${p.withoutExtension(widget.filePath)}_anotado';
    final ctrl = TextEditingController(text: defaultName);
    final chosenName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          shareAfter
              ? 'Compartir copia con anotaciones'
              : 'Guardar copia PDF con cambios',
        ),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Nombre del archivo',
            suffixText: '.pdf',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Exportar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (chosenName == null || !mounted) return;

    try {
      final exported = await _viewModel.exportFlattenedCopy(
        outputBaseName: chosenName,
      );
      if (!mounted) return;
      if (shareAfter) {
        await SharePlus.instance.share(
          ShareParams(files: [XFile(exported.path)]),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Guardado: ${p.basename(exported.path)}'),
            action: SnackBarAction(
              label: 'Compartir',
              onPressed: () {
                SharePlus.instance.share(
                  ShareParams(files: [XFile(exported.path)]),
                );
              },
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error al exportar PDF: $e')));
    }
  }

  Future<void> _jumpToPageDialog() async {
    if (_viewModel.totalPages <= 0) return;
    final ctrl = TextEditingController(text: '${_viewModel.currentPage}');
    final target = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Ir a la página (1 - ${_viewModel.totalPages})'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
          onSubmitted: (v) => Navigator.of(ctx).pop(int.tryParse(v)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(int.tryParse(ctrl.text)),
            child: const Text('Ir'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (target != null) {
      await _goToPage(target);
    }
  }

  Widget _buildPageCanvas(
    BuildContext context,
    int pageNumber,
    double maxWidth,
  ) {
    final dpr = MediaQuery.of(context).devicePixelRatio;
    final targetPx = (maxWidth * min(dpr, 2.5)).clamp(720.0, 1800.0);
    _ensurePageRendered(pageNumber, targetPx);

    final cached = _renderedPages[pageNumber];
    final aspect = cached?.aspectRatio ?? 0.77;
    final pageWidth = maxWidth;
    final pageHeight = pageWidth / aspect;
    final key = _pageKeys.putIfAbsent(pageNumber, GlobalKey.new);

    return Center(
      key: key,
      child: Container(
        width: pageWidth,
        height: pageHeight,
        margin: const EdgeInsets.symmetric(vertical: 6),
        decoration: const BoxDecoration(
          color: Colors.white,
          boxShadow: [
            BoxShadow(
              color: Colors.black26,
              blurRadius: 4,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (cached != null)
              Image.memory(
                cached.bytes,
                fit: BoxFit.fill,
                gaplessPlayback: true,
              )
            else
              const Center(child: CircularProgressIndicator(strokeWidth: 2)),
            PageAnnotationOverlay(
              pageNumber: pageNumber,
              pageRect: Rect.fromLTWH(0, 0, pageWidth, pageHeight),
              annotations: _viewModel.annotationsForPage(pageNumber),
              activeTool: _viewModel.activeTool,
              activeColor: _viewModel.activeColor,
              strokeWidth: _viewModel.strokeWidth,
              opacity: _viewModel.opacity,
              selectedAnnotationId: _viewModel.selectedAnnotationId,
              onAddAnnotation: _viewModel.addAnnotation,
              onUpdateAnnotation: _viewModel.updateAnnotation,
              onDeleteAnnotation: _viewModel.deleteAnnotation,
              onSelectAnnotation: _viewModel.selectAnnotation,
              onTapCreateStickyNote: (pt) => _promptStickyNote(pageNumber, pt),
              onTapCreateFormText: (pt) => _promptFormText(pageNumber, pt),
              onTapPlaceSignature: (pt) => _placeSignatureAt(pageNumber, pt),
              onTapEditAnnotation: _editExistingAnnotation,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _viewModel,
      builder: (context, _) {
        final prefs = _viewModel.preferences;
        final isHorizontal =
            prefs.scrollMode == ReaderScrollMode.horizontalPaged;
        final isPanningEnabled =
            _viewModel.activeTool == ReaderTool.panAndSelect;
        final colorFilter = _colorFilterFor(prefs.colorMode);

        Widget bodyContent;
        if (_loadError != null) {
          bodyContent = Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('No se pudo abrir el PDF:\n$_loadError'),
            ),
          );
        } else if (_document == null) {
          bodyContent = Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: AppTheme.brandRed.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            Icons.picture_as_pdf_rounded,
                            color: AppTheme.brandRed,
                            size: 28,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          p.basename(widget.filePath),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Abriendo documento...',
                          style: TextStyle(
                            fontSize: 13,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const ClipRRect(
                          borderRadius: BorderRadius.all(Radius.circular(8)),
                          child: LinearProgressIndicator(minHeight: 5),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        } else {
          final doc = _document!;
          bodyContent = LayoutBuilder(
            builder: (context, constraints) {
              final pageWidth = max(240.0, constraints.maxWidth - 16);
              final isMultiTouch = _activePointers.length >= 2;
              final isZoomed = _currentZoom > 1.02;
              final allowListScroll =
                  isPanningEnabled && !isMultiTouch && !isZoomed;

              Widget scrollSurface;
              if (isHorizontal) {
                scrollSurface = PageView.builder(
                  controller: _pageController,
                  physics: allowListScroll
                      ? const PageScrollPhysics()
                      : const NeverScrollableScrollPhysics(),
                  itemCount: doc.pagesCount,
                  onPageChanged: (idx) => _viewModel.onPageChanged(idx + 1),
                  itemBuilder: (context, index) {
                    return SingleChildScrollView(
                      physics: allowListScroll
                          ? const BouncingScrollPhysics()
                          : const NeverScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(8),
                      child: _buildPageCanvas(context, index + 1, pageWidth),
                    );
                  },
                );
              } else {
                scrollSurface = ListView.builder(
                  controller: _verticalController,
                  physics: allowListScroll
                      ? const BouncingScrollPhysics()
                      : const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 10,
                  ),
                  itemCount: doc.pagesCount,
                  itemBuilder: (context, index) {
                    final pageNum = index + 1;
                    // Update visible page estimate as items build
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted &&
                          _verticalController.hasClients &&
                          _viewModel.currentPage != pageNum &&
                          _pageKeys[pageNum]?.currentContext != null) {
                        final box =
                            _pageKeys[pageNum]!.currentContext!
                                    .findRenderObject()
                                as RenderBox?;
                        if (box != null && box.hasSize) {
                          final top = box.localToGlobal(Offset.zero).dy;
                          final mid = MediaQuery.of(context).size.height / 2;
                          if (top <= mid && top + box.size.height >= mid) {
                            _viewModel.onPageChanged(pageNum);
                          }
                        }
                      }
                    });
                    return _buildPageCanvas(context, pageNum, pageWidth);
                  },
                );
              }

              Widget interactive = Listener(
                onPointerDown: (e) {
                  _activePointers.add(e.pointer);
                  if (_activePointers.length == 2 && mounted) {
                    setState(() {});
                  }
                },
                onPointerUp: (e) {
                  final hadTwo = _activePointers.length >= 2;
                  _activePointers.remove(e.pointer);
                  if (hadTwo && _activePointers.length < 2 && mounted) {
                    setState(() {});
                  }
                },
                onPointerCancel: (e) {
                  final hadTwo = _activePointers.length >= 2;
                  _activePointers.remove(e.pointer);
                  if (hadTwo && _activePointers.length < 2 && mounted) {
                    setState(() {});
                  }
                },
                child: InteractiveViewer(
                  transformationController: _zoomController,
                  // 2 fingers can always pan + zoom (even while drawing/annotating),
                  // and 1 finger pans when zoomed in during normal reading mode.
                  panEnabled: isMultiTouch || (isPanningEnabled && isZoomed),
                  scaleEnabled: isPanningEnabled || isMultiTouch,
                  minScale: 1.0,
                  maxScale: 4.5,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapUp: isPanningEnabled
                        ? (details) {
                            if (_viewModel.selectedAnnotationId != null) {
                              _viewModel.selectAnnotation(null);
                              return;
                            }
                            if (_scoreMode && _currentZoom <= 1.05) {
                              final width = MediaQuery.sizeOf(context).width;
                              if (details.localPosition.dx < width * 0.22) {
                                if (_viewModel.currentPage > 1) {
                                  _goToPage(_viewModel.currentPage - 1);
                                }
                                return;
                              }
                              if (details.localPosition.dx > width * 0.78) {
                                if (_viewModel.currentPage <
                                    _viewModel.totalPages) {
                                  _goToPage(_viewModel.currentPage + 1);
                                }
                                return;
                              }
                            }
                            setState(() => _showChrome = !_showChrome);
                          }
                        : null,
                    onDoubleTap: isPanningEnabled
                        ? () {
                            if (_currentZoom > 1.1) {
                              _zoomController.value = Matrix4.identity();
                            } else {
                              _changeZoom(2.0);
                            }
                          }
                        : null,
                    child: scrollSurface,
                  ),
                ),
              );

              if (colorFilter != null) {
                interactive = ColorFiltered(
                  colorFilter: colorFilter,
                  child: interactive,
                );
              }
              return Container(
                color: prefs.colorMode == ReaderColorMode.nightInverted
                    ? const Color(0xFF0A0A0A)
                    : const Color(0xFFE2E8F0),
                child: interactive,
              );
            },
          );
        }

        return Focus(
          focusNode: _keyboardFocusNode,
          autofocus: true,
          onKeyEvent: _handlePedalKeyEvent,
          child: Scaffold(
            appBar: _showChrome ? _buildAppBar(context) : null,
            body: Stack(
              children: [
                Positioned.fill(child: bodyContent),
                if (_document != null &&
                    (_renderingInFlight.isNotEmpty ||
                        !_renderedPages.containsKey(_viewModel.currentPage)))
                  const Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: LinearProgressIndicator(minHeight: 3),
                  ),
                if (_scoreMode)
                  Positioned(
                    bottom: 12,
                    left: 12,
                    right: 12,
                    child: _buildScoreModeBar(context),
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
                                        _isExtractingTts
                                            ? 'Preparando voz...'
                                            : 'Lectura en voz alta • Pág. ${_viewModel.currentPage}',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Row(
                                        children: [
                                          const Text(
                                            'Velocidad:',
                                            style: TextStyle(fontSize: 11),
                                          ),
                                          Expanded(
                                            child: Slider(
                                              value: _ttsService.rate,
                                              min: 0.25,
                                              max: 0.85,
                                              onChanged: (v) {
                                                _ttsService.setRate(v);
                                                _viewModel.setTtsRate(v);
                                              },
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton.filled(
                                  tooltip: _ttsService.isSpeaking
                                      ? 'Detener'
                                      : 'Reproducir página',
                                  onPressed: _isExtractingTts
                                      ? null
                                      : () {
                                          if (_ttsService.isSpeaking) {
                                            _ttsService.stop();
                                          } else {
                                            _speakCurrentPage();
                                          }
                                        },
                                  icon: Icon(
                                    _ttsService.isSpeaking
                                        ? Icons.stop_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Cerrar lectura en voz alta',
                                  onPressed: _toggleTtsBar,
                                  icon: const Icon(Icons.close_rounded),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                if (_currentZoom > 1.05)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: ActionChip(
                      avatar: const Icon(Icons.zoom_out_map_rounded, size: 16),
                      label: Text(
                        '${_currentZoom.toStringAsFixed(1)}x • Restablecer',
                      ),
                      onPressed: () {
                        _zoomController.value = Matrix4.identity();
                      },
                    ),
                  ),
                if (_viewModel.isExporting)
                  Container(
                    color: Colors.black45,
                    alignment: Alignment.center,
                    child: const Card(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(),
                            SizedBox(height: 14),
                            Text('Generando copia PDF con tus cambios...'),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            bottomNavigationBar: _showChrome ? _buildBottomBars(context) : null,
          ),
        );
      },
    );
  }

  Widget _buildScoreModeBar(BuildContext context) {
    return ListenableBuilder(
      listenable: _metronome,
      builder: (context, _) {
        return Card(
          elevation: 8,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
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
                      onPressed: () => _metronome.setBpm(_metronome.bpm - 5),
                      icon: const Icon(Icons.remove_circle_outline_rounded),
                    ),
                    Text(
                      '${_metronome.bpm}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Subir BPM',
                      onPressed: () => _metronome.setBpm(_metronome.bpm + 5),
                      icon: const Icon(Icons.add_circle_outline_rounded),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(0, 32),
                      ),
                      onPressed: _metronome.tapTempo,
                      child: const Text('TAP'),
                    ),
                    PopupMenuButton<int>(
                      tooltip: 'Compás',
                      onSelected: _metronome.setBeatsPerMeasure,
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 2, child: Text('2/4')),
                        PopupMenuItem(value: 3, child: Text('3/4')),
                        PopupMenuItem(value: 4, child: Text('4/4')),
                        PopupMenuItem(value: 6, child: Text('6/8')),
                      ],
                      child: Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          _metronome.beatsPerMeasure == 6
                              ? '6/8'
                              : '${_metronome.beatsPerMeasure}/4',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ),
                    const Spacer(),
                    for (var b = 1; b <= _metronome.beatsPerMeasure; b++)
                      Container(
                        width: 8,
                        height: 8,
                        margin: const EdgeInsets.symmetric(horizontal: 1.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _metronome.currentBeat == b
                              ? (b == 1
                                    ? AppTheme.brandRed
                                    : Theme.of(context).colorScheme.primary)
                              : Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Salir de Modo Partitura',
                      onPressed: _toggleScoreMode,
                      icon: const Icon(Icons.close_rounded),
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
                        size: 18,
                      ),
                      label: Text(_autoScroll ? 'Pausar' : 'Auto-scroll'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Slider(
                        value: _autoScrollSpeed,
                        min: 10,
                        max: 90,
                        onChanged: (v) {
                          setState(() => _autoScrollSpeed = v);
                          if (_autoScroll &&
                              _viewModel.preferences.scrollMode ==
                                  ReaderScrollMode.horizontalPaged) {
                            _toggleAutoScroll();
                            _toggleAutoScroll();
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  PreferredSizeWidget _buildAppBar(BuildContext context) {
    return AppBar(
      title: Text(
        p.basename(widget.filePath),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 16),
      ),
      actions: [
        if (_looksLikeScore || _scoreMode)
          IconButton(
            tooltip: 'Modo Partitura (Beta)',
            onPressed: _toggleScoreMode,
            icon: Icon(
              _scoreMode ? Icons.music_note_rounded : Icons.music_note_outlined,
              color: _scoreMode ? AppTheme.brandRed : null,
            ),
          ),
        IconButton(
          tooltip: 'Leer en voz alta (Text Aloud)',
          onPressed: _toggleTtsBar,
          icon: Icon(
            _showTtsBar ? Icons.volume_up_rounded : Icons.volume_up_outlined,
            color: _showTtsBar ? AppTheme.brandRed : null,
          ),
        ),
        IconButton(
          tooltip: _viewModel.isCurrentPageBookmarked
              ? 'Quitar marcador'
              : 'Guardar marcador en esta página',
          onPressed: _viewModel.toggleCurrentPageBookmark,
          icon: Icon(
            _viewModel.isCurrentPageBookmarked
                ? Icons.bookmark_rounded
                : Icons.bookmark_border_rounded,
            color: _viewModel.isCurrentPageBookmarked
                ? AppTheme.brandRed
                : null,
          ),
        ),
        IconButton(
          tooltip: 'Modo de lectura (Continuo / Horizontal / Noche)',
          onPressed: _showViewModeSettings,
          icon: const Icon(Icons.tune_rounded),
        ),
        PopupMenuButton<String>(
          onSelected: (action) async {
            switch (action) {
              case 'score_mode':
                await _toggleScoreMode();
              case 'bookmarks':
                await _openBookmarksSheet();
              case 'thumbnails':
                await _openThumbnailsSheet();
              case 'export':
                await _exportFlattenedPdf();
              case 'share_original':
                await SharePlus.instance.share(
                  ShareParams(files: [XFile(widget.filePath)]),
                );
              case 'share_annotated':
                await _exportFlattenedPdf(shareAfter: true);
              case 'print':
                final bytes = await File(widget.filePath).readAsBytes();
                await Printing.layoutPdf(onLayout: (_) async => bytes);
            }
          },
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'score_mode',
              child: ListTile(
                leading: Icon(
                  Icons.music_note_rounded,
                  color: _scoreMode ? AppTheme.brandRed : null,
                ),
                title: Text(
                  _scoreMode
                      ? 'Salir de Modo Partitura'
                      : 'Modo Partitura (Beta)',
                ),
                dense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
            const PopupMenuItem(
              value: 'bookmarks',
              child: ListTile(
                leading: Icon(Icons.bookmarks_outlined),
                title: Text('Mis Marcadores'),
                dense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
            const PopupMenuItem(
              value: 'thumbnails',
              child: ListTile(
                leading: Icon(Icons.grid_view_rounded),
                title: Text('Miniaturas de páginas'),
                dense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
            const PopupMenuDivider(),
            const PopupMenuItem(
              value: 'export',
              child: ListTile(
                leading: Icon(Icons.save_alt_rounded),
                title: Text('Guardar copia PDF con cambios'),
                dense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
            if (_viewModel.annotations.isNotEmpty)
              const PopupMenuItem(
                value: 'share_annotated',
                child: ListTile(
                  leading: Icon(Icons.ios_share_rounded),
                  title: Text('Compartir con anotaciones/firma'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            const PopupMenuItem(
              value: 'share_original',
              child: ListTile(
                leading: Icon(Icons.share_outlined),
                title: Text('Compartir PDF original'),
                dense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
            const PopupMenuItem(
              value: 'print',
              child: ListTile(
                leading: Icon(Icons.print_outlined),
                title: Text('Imprimir'),
                dense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildBottomBars(BuildContext context) {
    final activeTool = _viewModel.activeTool;

    return SafeArea(
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).appBarTheme.backgroundColor,
          border: Border(
            top: BorderSide(color: Theme.of(context).dividerColor),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_showAnnotationBar) ...[
              if (activeTool == ReaderTool.freehandInk ||
                  activeTool == ReaderTool.shapeRect ||
                  activeTool == ReaderTool.shapeCircle ||
                  activeTool == ReaderTool.shapeArrow ||
                  activeTool == ReaderTool.formText)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final c in _palette)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: GestureDetector(
                                        onTap: () =>
                                            _viewModel.setActiveColor(c),
                                        child: Container(
                                          width: 26,
                                          height: 26,
                                          decoration: BoxDecoration(
                                            color: c,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: _viewModel.activeColor == c
                                                  ? Theme.of(
                                                      context,
                                                    ).colorScheme.primary
                                                  : Colors.grey.shade400,
                                              width: _viewModel.activeColor == c
                                                  ? 2.8
                                                  : 1.2,
                                            ),
                                          ),
                                          child: _viewModel.activeColor == c
                                              ? Icon(
                                                  Icons.check_rounded,
                                                  size: 14,
                                                  color:
                                                      c.computeLuminance() > 0.6
                                                      ? Colors.black87
                                                      : Colors.white,
                                                )
                                              : null,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          if (activeTool != ReaderTool.formText)
                            SizedBox(
                              width: 96,
                              child: Slider(
                                value: _viewModel.strokeWidth,
                                min: 1.5,
                                max: 18.0,
                                onChanged: _viewModel.setStrokeWidth,
                              ),
                            )
                          else
                            SizedBox(
                              width: 96,
                              child: Slider(
                                value: _viewModel.fontSize,
                                min: 9.0,
                                max: 24.0,
                                onChanged: _viewModel.setFontSize,
                              ),
                            ),
                        ],
                      ),
                      if (activeTool != ReaderTool.formText)
                        Row(
                          children: [
                            const Icon(Icons.opacity_rounded, size: 16),
                            const SizedBox(width: 6),
                            Text(
                              'Opacidad ${(_viewModel.opacity * 100).round()}%',
                              style: const TextStyle(fontSize: 11),
                            ),
                            Expanded(
                              child: Slider(
                                value: _viewModel.opacity,
                                min: 0.2,
                                max: 1.0,
                                onChanged: _viewModel.setOpacity,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    _toolChip(
                      icon: Icons.pan_tool_alt_outlined,
                      label: 'Navegar',
                      selected: activeTool == ReaderTool.panAndSelect,
                      onTap: () =>
                          _viewModel.setActiveTool(ReaderTool.panAndSelect),
                    ),
                    _toolChip(
                      icon: Icons.gesture_rounded,
                      label: 'Dibujar',
                      selected: activeTool == ReaderTool.freehandInk,
                      onTap: () =>
                          _viewModel.setActiveTool(ReaderTool.freehandInk),
                    ),
                    _toolChip(
                      icon: Icons.crop_square_rounded,
                      label: 'Rectángulo',
                      selected: activeTool == ReaderTool.shapeRect,
                      onTap: () =>
                          _viewModel.setActiveTool(ReaderTool.shapeRect),
                    ),
                    _toolChip(
                      icon: Icons.circle_outlined,
                      label: 'Círculo',
                      selected: activeTool == ReaderTool.shapeCircle,
                      onTap: () =>
                          _viewModel.setActiveTool(ReaderTool.shapeCircle),
                    ),
                    _toolChip(
                      icon: Icons.north_east_rounded,
                      label: 'Flecha',
                      selected: activeTool == ReaderTool.shapeArrow,
                      onTap: () =>
                          _viewModel.setActiveTool(ReaderTool.shapeArrow),
                    ),
                    _toolChip(
                      icon: Icons.sticky_note_2_outlined,
                      label: 'Nota',
                      selected: activeTool == ReaderTool.stickyNote,
                      onTap: () =>
                          _viewModel.setActiveTool(ReaderTool.stickyNote),
                    ),
                    _toolChip(
                      icon: Icons.text_fields_rounded,
                      label: 'Texto',
                      selected: activeTool == ReaderTool.formText,
                      onTap: () =>
                          _viewModel.setActiveTool(ReaderTool.formText),
                    ),
                    _toolChip(
                      icon: Icons.draw_rounded,
                      label: 'Firmar',
                      selected: activeTool == ReaderTool.placeSignature,
                      onTap: _selectSignatureTool,
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.today_rounded, size: 17),
                      label: const Text(
                        'Fecha',
                        style: TextStyle(fontSize: 12),
                      ),
                      onPressed: _stampTodayDate,
                    ),
                    const SizedBox(width: 6),
                    _toolChip(
                      icon: Icons.cleaning_services_outlined,
                      label: 'Borrar',
                      selected: activeTool == ReaderTool.eraser,
                      onTap: () => _viewModel.setActiveTool(ReaderTool.eraser),
                    ),
                    IconButton(
                      tooltip: 'Deshacer última anotación',
                      onPressed: _viewModel.annotations.isNotEmpty
                          ? _viewModel.undoLastAnnotation
                          : null,
                      icon: const Icon(Icons.undo_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
            ],
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Mis Marcadores',
                    onPressed: _openBookmarksSheet,
                    icon: const Icon(Icons.bookmarks_outlined),
                  ),
                  IconButton(
                    tooltip: 'Miniaturas',
                    onPressed: _openThumbnailsSheet,
                    icon: const Icon(Icons.grid_view_rounded, size: 20),
                  ),
                  const Spacer(),
                  InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: _jumpToPageDialog,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        _viewModel.totalPages > 0
                            ? 'Pág. ${_viewModel.currentPage} / ${_viewModel.totalPages}'
                            : 'Cargando...',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Alejar zoom',
                    onPressed: () => _changeZoom(0.8),
                    icon: const Icon(Icons.zoom_out_rounded),
                  ),
                  IconButton(
                    tooltip: 'Acercar zoom',
                    onPressed: () => _changeZoom(1.25),
                    icon: const Icon(Icons.zoom_in_rounded),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      setState(() {
                        _showAnnotationBar = !_showAnnotationBar;
                        if (!_showAnnotationBar) {
                          _viewModel.setActiveTool(ReaderTool.panAndSelect);
                        }
                      });
                    },
                    icon: Icon(
                      _showAnnotationBar
                          ? Icons.check_rounded
                          : Icons.edit_note_rounded,
                      size: 18,
                    ),
                    label: Text(_showAnnotationBar ? 'Listo' : 'Anotar'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolChip({
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        avatar: Icon(icon, size: 17),
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: selected,
        onSelected: (_) => onTap(),
      ),
    );
  }
}

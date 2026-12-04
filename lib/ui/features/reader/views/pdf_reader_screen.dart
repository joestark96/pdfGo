import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:pdfx/pdfx.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../data/repositories/document_data_repository.dart';
import '../../../../data/repositories/library_repository.dart';
import '../../../../data/repositories/settings_repository.dart';
import '../../../../data/services/pdf_manipulation_service.dart';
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
    _viewModel = ReaderViewModel(
      filePath: widget.filePath,
      libraryRepository: widget.libraryRepository,
      documentDataRepository: widget.documentDataRepository,
      settingsRepository: widget.settingsRepository,
      pdfService: widget.pdfService,
    )..initialize(initialPage: widget.initialPage);
    _openDocument();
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
    _zoomController.removeListener(_onZoomChanged);
    _document?.close();
    _verticalController.dispose();
    _pageController.dispose();
    _zoomController.dispose();
    _viewModel.dispose();
    super.dispose();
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
                    onTap: isPanningEnabled
                        ? () {
                            if (_viewModel.selectedAnnotationId != null) {
                              _viewModel.selectAnnotation(null);
                            } else {
                              setState(() => _showChrome = !_showChrome);
                            }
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

        return Scaffold(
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
                  activeTool == ReaderTool.formText)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                  child: Row(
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
                                    onTap: () => _viewModel.setActiveColor(c),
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
                                              color: c.computeLuminance() > 0.6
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
                      if (activeTool == ReaderTool.freehandInk)
                        SizedBox(
                          width: 96,
                          child: Slider(
                            value: _viewModel.strokeWidth,
                            min: 1.5,
                            max: 12.0,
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
                      icon: Icons.sticky_note_2_outlined,
                      label: 'Nota',
                      selected: activeTool == ReaderTool.stickyNote,
                      onTap: () =>
                          _viewModel.setActiveTool(ReaderTool.stickyNote),
                    ),
                    _toolChip(
                      icon: Icons.text_fields_rounded,
                      label: 'Rellenar texto',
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

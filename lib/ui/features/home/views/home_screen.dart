import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../../data/repositories/document_data_repository.dart';
import '../../../../data/repositories/library_repository.dart';
import '../../../../data/repositories/settings_repository.dart';
import '../../../../data/services/intent_service.dart';
import '../../../../data/services/pdf_manipulation_service.dart';
import '../../../../domain/models/pdf_book_entry.dart';
import '../../../core/app_theme.dart';
import '../../../core/formatters.dart';
import '../../reader/views/epub_reader_screen.dart';
import '../../reader/views/musicxml_reader_screen.dart';
import '../../reader/views/pdf_reader_screen.dart';
import '../../tools/views/compress_pdf_screen.dart';
import '../../tools/views/merge_pdf_screen.dart';
import '../../tools/views/organize_pages_screen.dart';
import '../../tools/views/pdf_to_musicxml_screen.dart';
import '../../tools/views/scanner_images_screen.dart';
import '../../tools/views/split_extract_screen.dart';
import '../../tools/views/watermark_pdf_screen.dart';
import '../view_models/home_view_model.dart';
import 'widgets/document_tile.dart';
import 'widgets/signature_pad_dialog.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.viewModel,
    required this.libraryRepository,
    required this.documentDataRepository,
    required this.settingsRepository,
    required this.pdfService,
    required this.intentService,
  });

  final HomeViewModel viewModel;
  final LibraryRepository libraryRepository;
  final DocumentDataRepository documentDataRepository;
  final SettingsRepository settingsRepository;
  final PdfManipulationService pdfService;
  final IntentService intentService;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const String _appVersion = '1.0.7';
  int _selectedTab = 0;
  bool _isSearching = false;
  bool _isImportingPdf = false;
  final TextEditingController _searchController = TextEditingController();
  StreamSubscription<List<String>>? _intentSub;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    await widget.viewModel.initialize();
    if (!mounted) return;

    final initialPaths = await widget.intentService.getInitialPdfPaths();
    if (initialPaths.isNotEmpty && mounted) {
      await _handleIncomingIntentPaths(initialPaths);
    }

    _intentSub = widget.intentService.incomingPdfPathsStream.listen((paths) {
      if (paths.isNotEmpty && mounted) {
        _handleIncomingIntentPaths(paths);
      }
    });
  }

  Future<void> _handleIncomingIntentPaths(List<String> paths) async {
    if (paths.length == 1) {
      await _openPdf(paths.first);
    } else if (paths.length > 1) {
      for (final path in paths) {
        await widget.viewModel.registerOpenedFile(path);
      }
      if (!mounted) return;
      final mergedPath = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => MergePdfScreen(
            libraryRepository: widget.libraryRepository,
            pdfService: widget.pdfService,
            initialPaths: paths,
          ),
        ),
      );
      if (mergedPath != null && mounted) {
        await widget.viewModel.refresh();
        await _openPdf(mergedPath);
      }
    }
  }

  @override
  void dispose() {
    _intentSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openPdf(String filePath) async {
    final entry = await widget.viewModel.registerOpenedFile(filePath);
    if (!mounted) return;
    final lower = filePath.toLowerCase();
    final isEpub = lower.endsWith('.epub');
    final isMusicXml =
        lower.endsWith('.musicxml') ||
        lower.endsWith('.mxl') ||
        lower.endsWith('.xml');
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => isEpub
            ? EpubReaderScreen(
                filePath: filePath,
                initialChapter: entry?.lastPage ?? 1,
                libraryRepository: widget.libraryRepository,
                settingsRepository: widget.settingsRepository,
              )
            : isMusicXml
            ? MusicXmlReaderScreen(
                filePath: filePath,
                libraryRepository: widget.libraryRepository,
                settingsRepository: widget.settingsRepository,
              )
            : PdfReaderScreen(
                filePath: filePath,
                initialPage: entry?.lastPage ?? 1,
                libraryRepository: widget.libraryRepository,
                documentDataRepository: widget.documentDataRepository,
                settingsRepository: widget.settingsRepository,
                pdfService: widget.pdfService,
              ),
      ),
    );
    if (mounted) {
      await widget.viewModel.refresh();
    }
  }

  Future<void> _pickAndOpenPdf() async {
    if (_isImportingPdf) return;
    try {
      final path = await widget.viewModel.pickSinglePdf(
        onLoadingChanged: (isLoading) {
          if (mounted) setState(() => _isImportingPdf = isLoading);
        },
      );
      if (path != null && mounted) {
        setState(() => _isImportingPdf = true);
        await _openPdf(path);
      }
    } finally {
      if (mounted && _isImportingPdf) {
        setState(() => _isImportingPdf = false);
      }
    }
  }

  Future<void> _handleTileAction(
    PdfBookEntry entry,
    DocumentTileAction action,
  ) async {
    switch (action) {
      case DocumentTileAction.open:
        await _openPdf(entry.path);
      case DocumentTileAction.share:
        await SharePlus.instance.share(ShareParams(files: [XFile(entry.path)]));
      case DocumentTileAction.rename:
        await _showRenameDialog(entry);
      case DocumentTileAction.setTag:
        await _showTagDialog(entry);
      case DocumentTileAction.extractPages:
        final outPath = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => SplitExtractScreen(
              sourcePath: entry.path,
              libraryRepository: widget.libraryRepository,
              pdfService: widget.pdfService,
            ),
          ),
        );
        if (outPath != null && mounted) {
          await widget.viewModel.refresh();
          await _openPdf(outPath);
        }
      case DocumentTileAction.organizePages:
        final outPath = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => OrganizePagesScreen(
              sourcePath: entry.path,
              libraryRepository: widget.libraryRepository,
              pdfService: widget.pdfService,
            ),
          ),
        );
        if (outPath != null && mounted) {
          await widget.viewModel.refresh();
          await _openPdf(outPath);
        }
      case DocumentTileAction.compress:
        final outPath = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => CompressPdfScreen(
              sourcePath: entry.path,
              libraryRepository: widget.libraryRepository,
              pdfService: widget.pdfService,
            ),
          ),
        );
        if (outPath != null && mounted) {
          await widget.viewModel.refresh();
          await _openPdf(outPath);
        }
      case DocumentTileAction.watermark:
        final outPath = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => WatermarkPdfScreen(
              sourcePath: entry.path,
              libraryRepository: widget.libraryRepository,
              pdfService: widget.pdfService,
            ),
          ),
        );
        if (outPath != null && mounted) {
          await widget.viewModel.refresh();
          await _openPdf(outPath);
        }
      case DocumentTileAction.convertToMusicXml:
        final outPath = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => PdfToMusicXmlScreen(
              sourcePath: entry.path,
              libraryRepository: widget.libraryRepository,
            ),
          ),
        );
        if (outPath != null && mounted) {
          await widget.viewModel.refresh();
          await _openPdf(outPath);
        }
      case DocumentTileAction.removeFromRecent:
        await widget.viewModel.removeBook(entry.path);
      case DocumentTileAction.deleteFile:
        final confirmed = await _confirmDelete(entry);
        if (confirmed == true) {
          await widget.viewModel.removeBook(entry.path, deleteFromDisk: true);
        }
    }
  }

  Future<void> _showRenameDialog(PdfBookEntry entry) async {
    final ctrl = TextEditingController(text: entry.title);
    final newName = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cambiar nombre visible'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Título',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(ctrl.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (newName != null && newName.trim().isNotEmpty) {
      await widget.viewModel.renameBook(entry.path, newName);
    }
  }

  Future<void> _showTagDialog(PdfBookEntry entry) async {
    final options = HomeViewModel.availableTags
        .where((t) => t != 'Todos')
        .toList();
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Etiqueta / Carpeta'),
        content: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Sin etiqueta'),
              selected: entry.tag.isEmpty,
              onSelected: (_) => Navigator.of(context).pop(''),
            ),
            for (final tag in options)
              ChoiceChip(
                label: Text(tag),
                selected: entry.tag == tag,
                onSelected: (_) => Navigator.of(context).pop(tag),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
    if (selected != null) {
      await widget.viewModel.setBookTag(entry.path, selected);
    }
  }

  Future<bool?> _confirmDelete(PdfBookEntry entry) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eliminar archivo'),
        content: Text(
          '¿Seguro que deseas eliminar "${entry.title}" de tu dispositivo? Esta acción no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
  }

  Future<void> _openToolRequiringSinglePdf({required _PdfToolKind kind}) async {
    final path = await widget.libraryRepository.pickSinglePdfFile();
    if (path == null || !mounted) return;
    final outPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => switch (kind) {
          _PdfToolKind.extract => SplitExtractScreen(
            sourcePath: path,
            libraryRepository: widget.libraryRepository,
            pdfService: widget.pdfService,
          ),
          _PdfToolKind.organize => OrganizePagesScreen(
            sourcePath: path,
            libraryRepository: widget.libraryRepository,
            pdfService: widget.pdfService,
          ),
          _PdfToolKind.compress => CompressPdfScreen(
            sourcePath: path,
            libraryRepository: widget.libraryRepository,
            pdfService: widget.pdfService,
          ),
          _PdfToolKind.watermark => WatermarkPdfScreen(
            sourcePath: path,
            libraryRepository: widget.libraryRepository,
            pdfService: widget.pdfService,
          ),
          _PdfToolKind.pdfToMusicXml => PdfToMusicXmlScreen(
            sourcePath: path,
            libraryRepository: widget.libraryRepository,
          ),
        },
      ),
    );
    if (outPath != null && mounted) {
      await widget.viewModel.refresh();
      await _openPdf(outPath);
    }
  }

  Future<void> _openScannerTool() async {
    final outPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ScannerImagesScreen(
          libraryRepository: widget.libraryRepository,
          pdfService: widget.pdfService,
        ),
      ),
    );
    if (outPath != null && mounted) {
      await widget.viewModel.refresh();
      await _openPdf(outPath);
    }
  }

  Future<void> _openMergeTool() async {
    final outPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => MergePdfScreen(
          libraryRepository: widget.libraryRepository,
          pdfService: widget.pdfService,
        ),
      ),
    );
    if (outPath != null && mounted) {
      await widget.viewModel.refresh();
      await _openPdf(outPath);
    }
  }

  Future<void> _showSignaturesManager() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => ListenableBuilder(
        listenable: widget.viewModel,
        builder: (context, _) {
          final sigs = widget.viewModel.signatures;
          return SafeArea(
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
                          'Mis Firmas Guardadas',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: () async {
                          final created = await SignaturePadDialog.show(
                            context,
                          );
                          if (created != null) {
                            await widget.viewModel.addSignature(created);
                          }
                        },
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Nueva firma'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (sigs.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 28),
                      child: Text(
                        'Aún no tienes firmas guardadas. Crea una vez tu firma y úsala en cualquier PDF con un toque.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 320),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: sigs.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final sig = sigs[index];
                          return Card(
                            child: ListTile(
                              leading: Container(
                                width: 72,
                                height: 42,
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: Colors.grey.shade300,
                                  ),
                                ),
                                child: Image.memory(
                                  sig.pngBytes,
                                  fit: BoxFit.contain,
                                ),
                              ),
                              title: Text(sig.name),
                              subtitle: Text(
                                Formatters.shortDate(sig.createdAt),
                              ),
                              trailing: IconButton(
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: Colors.redAccent,
                                ),
                                onPressed: () =>
                                    widget.viewModel.deleteSignature(sig.id),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  IconData _themeIcon(ThemeMode mode) => switch (mode) {
    ThemeMode.system => Icons.brightness_auto_rounded,
    ThemeMode.dark => Icons.dark_mode_rounded,
    ThemeMode.light => Icons.light_mode_rounded,
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: _isSearching
                ? TextField(
                    controller: _searchController,
                    autofocus: true,
                    decoration: const InputDecoration(
                      hintText: 'Filtrar tus PDFs...',
                      border: InputBorder.none,
                    ),
                    onChanged: widget.viewModel.setSearchQuery,
                  )
                : Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.brandRed,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.picture_as_pdf_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Text('pdfGo!'),
                    ],
                  ),
            actions: [
              if (_selectedTab == 0 || _selectedTab == 1)
                IconButton(
                  tooltip: _isSearching ? 'Cerrar búsqueda' : 'Buscar PDF',
                  onPressed: () {
                    setState(() {
                      _isSearching = !_isSearching;
                      if (!_isSearching) {
                        _searchController.clear();
                        widget.viewModel.setSearchQuery('');
                      }
                    });
                  },
                  icon: Icon(
                    _isSearching ? Icons.close_rounded : Icons.search_rounded,
                  ),
                ),
              IconButton(
                tooltip: 'Cambiar tema (Sistema / Oscuro / Claro)',
                onPressed: widget.viewModel.cycleThemeMode,
                icon: Icon(_themeIcon(widget.viewModel.preferences.themeMode)),
              ),
            ],
          ),
          body: Stack(
            children: [
              Positioned.fill(
                child: widget.viewModel.isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : IndexedStack(
                        index: _selectedTab,
                        children: [
                          _buildBookList(
                            books: widget.viewModel.books,
                            emptyIcon: Icons.history_rounded,
                            emptyTitle: 'Sin documentos recientes',
                            emptySubtitle:
                                'Toca el botón "Abrir PDF" o usa "Abrir con pdfGo!" desde WhatsApp o Archivos.',
                          ),
                          _buildBookList(
                            books: widget.viewModel.favoriteBooks,
                            emptyIcon: Icons.star_border_rounded,
                            emptyTitle: 'Sin favoritos',
                            emptySubtitle:
                                'Marca con una estrella los documentos que consultas con frecuencia.',
                          ),
                          _buildFilesTab(),
                          _buildToolsTab(),
                        ],
                      ),
              ),
              if (_isImportingPdf)
                Container(
                  color: Colors.black45,
                  alignment: Alignment.center,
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
                                color: AppTheme.brandRed.withValues(
                                  alpha: 0.12,
                                ),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Icon(
                                Icons.picture_as_pdf_rounded,
                                color: AppTheme.brandRed,
                                size: 28,
                              ),
                            ),
                            const SizedBox(height: 14),
                            const Text(
                              'Cargando documento...',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Preparando el libro seleccionado para abrirlo.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 16),
                            const ClipRRect(
                              borderRadius: BorderRadius.all(
                                Radius.circular(8),
                              ),
                              child: LinearProgressIndicator(minHeight: 5),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _pickAndOpenPdf,
            icon: const Icon(Icons.folder_open_rounded),
            label: const Text('Abrir libro'),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _selectedTab,
            onDestinationSelected: (idx) => setState(() => _selectedTab = idx),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.schedule_outlined),
                selectedIcon: Icon(Icons.schedule_rounded),
                label: 'Recientes',
              ),
              NavigationDestination(
                icon: Icon(Icons.star_outline_rounded),
                selectedIcon: Icon(Icons.star_rounded),
                label: 'Favoritos',
              ),
              NavigationDestination(
                icon: Icon(Icons.folder_outlined),
                selectedIcon: Icon(Icons.folder_rounded),
                label: 'Archivos',
              ),
              NavigationDestination(
                icon: Icon(Icons.handyman_outlined),
                selectedIcon: Icon(Icons.handyman_rounded),
                label: 'Herramientas',
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBookList({
    required List<PdfBookEntry> books,
    required IconData emptyIcon,
    required String emptyTitle,
    required String emptySubtitle,
  }) {
    final selectedTag = widget.viewModel.selectedTag;
    final tagBar = SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        itemCount: HomeViewModel.availableTags.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final tag = HomeViewModel.availableTags[index];
          return ChoiceChip(
            label: Text(tag),
            selected: selectedTag == tag,
            onSelected: (_) => widget.viewModel.setSelectedTag(tag),
          );
        },
      ),
    );

    if (books.isEmpty) {
      return Column(
        children: [
          tagBar,
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      emptyIcon,
                      size: 56,
                      color: Theme.of(context).colorScheme.outline,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      emptyTitle,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      emptySubtitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        tagBar,
        Expanded(
          child: RefreshIndicator(
            onRefresh: widget.viewModel.refresh,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 96),
              itemCount: books.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final entry = books[index];
                return DocumentTile(
                  entry: entry,
                  onTap: () => _openPdf(entry.path),
                  onToggleFavorite: () =>
                      widget.viewModel.toggleFavorite(entry.path),
                  onAction: (action) => _handleTileAction(entry, action),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFilesTab() {
    final generated = widget.viewModel.generatedFiles;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 10,
            ),
            leading: CircleAvatar(
              backgroundColor: AppTheme.brandRed.withValues(alpha: 0.14),
              child: const Icon(
                Icons.sd_storage_rounded,
                color: AppTheme.brandRed,
              ),
            ),
            title: const Text(
              'Explorar almacenamiento del dispositivo',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: const Text(
              'Abre cualquier PDF desde Descargas, Documentos o tarjeta SD.',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: _pickAndOpenPdf,
          ),
        ),
        const SizedBox(height: 22),
        Text(
          'Guardados por pdfGo! (${generated.length})',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        if (generated.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'Los PDFs que unas, dividas, rotes o exportes con anotaciones y firmas aparecerán aquí.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          )
        else
          for (final File file in generated) ...[
            Card(
              child: ListTile(
                leading: Icon(
                  file.path.toLowerCase().endsWith('.musicxml')
                      ? Icons.music_note_rounded
                      : Icons.description_outlined,
                  color: file.path.toLowerCase().endsWith('.musicxml')
                      ? const Color(0xFF7C3AED)
                      : AppTheme.brandRed,
                ),
                title: Text(
                  p.basename(file.path),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${Formatters.fileSize(file.lengthSync())} • ${Formatters.shortDate(file.lastModifiedSync())}',
                ),
                trailing: IconButton(
                  tooltip: 'Compartir',
                  icon: const Icon(Icons.share_outlined),
                  onPressed: () => SharePlus.instance.share(
                    ShareParams(files: [XFile(file.path)]),
                  ),
                ),
                onTap: () => _openPdf(file.path),
              ),
            ),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _buildToolsTab() {
    final tools = [
      (
        icon: Icons.document_scanner_rounded,
        color: const Color(0xFF0F766E),
        title: 'Escáner / Fotos a PDF',
        subtitle:
            'Captura páginas con la cámara o galería, recorta en B/N y guarda en PDF.',
        onTap: _openScannerTool,
      ),
      (
        icon: Icons.merge_rounded,
        color: const Color(0xFFD32F2F),
        title: 'Unir PDFs',
        subtitle: 'Combina 2 o más documentos en un solo archivo vectorial.',
        onTap: _openMergeTool,
      ),
      (
        icon: Icons.call_split_rounded,
        color: const Color(0xFF0284C7),
        title: 'Dividir / Extraer',
        subtitle:
            'Extrae páginas sueltas o rangos específicos en un PDF nuevo.',
        onTap: () => _openToolRequiringSinglePdf(kind: _PdfToolKind.extract),
      ),
      (
        icon: Icons.grid_view_rounded,
        color: const Color(0xFF7C3AED),
        title: 'Organizar y Rotar',
        subtitle: 'Reordena páginas, gíralas 90° o elimina páginas sobrantes.',
        onTap: () => _openToolRequiringSinglePdf(kind: _PdfToolKind.organize),
      ),
      (
        icon: Icons.compress_rounded,
        color: const Color(0xFFEA580C),
        title: 'Comprimir PDF',
        subtitle:
            'Reduce el peso del archivo para enviarlo más rápido sin salir del teléfono.',
        onTap: () => _openToolRequiringSinglePdf(kind: _PdfToolKind.compress),
      ),
      (
        icon: Icons.branding_watermark_outlined,
        color: const Color(0xFF2563EB),
        title: 'Marca de agua',
        subtitle:
            'Estampa texto diagonal (ej. CONFIDENCIAL o tu nombre) en todo el PDF.',
        onTap: () => _openToolRequiringSinglePdf(kind: _PdfToolKind.watermark),
      ),
      (
        icon: Icons.music_note_rounded,
        color: const Color(0xFF9333EA),
        title: 'Partituras y MusicXML (Beta)',
        subtitle:
            'Abre archivos .musicxml / .mxl o usa el Modo Partitura con metrónomo y auto-scroll en PDF.',
        onTap: _pickAndOpenPdf,
      ),
      (
        icon: Icons.queue_music_rounded,
        color: const Color(0xFF6D28D9),
        title: 'PDF a MusicXML (Beta)',
        subtitle:
            'Convierte una partitura PDF limpia en archivo .musicxml offline para poder escucharla.',
        onTap: () =>
            _openToolRequiringSinglePdf(kind: _PdfToolKind.pdfToMusicXml),
      ),
      (
        icon: Icons.draw_rounded,
        color: const Color(0xFF059669),
        title: 'Mis Firmas',
        subtitle:
            'Dibuja y administra tus firmas para estamparlas en segundos.',
        onTap: _showSignaturesManager,
      ),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.brandRed.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Row(
            children: [
              Icon(Icons.offline_bolt_rounded, color: AppTheme.brandRed),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  '100% gratis, local y privado: todas las herramientas corren directo en tu teléfono sin subir tus archivos a ningún servidor.',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        for (final t in tools) ...[
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 10,
              ),
              leading: CircleAvatar(
                radius: 22,
                backgroundColor: t.color.withValues(alpha: 0.14),
                child: Icon(t.icon, color: t.color),
              ),
              title: Text(
                t.title,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(t.subtitle),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: t.onTap,
            ),
          ),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 8),
        Center(
          child: Text(
            'pdfGo! v$_appVersion • 100% offline',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

enum _PdfToolKind { extract, organize, compress, watermark, pdfToMusicXml }

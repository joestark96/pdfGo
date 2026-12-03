import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:pdfx/pdfx.dart';

import '../../../../data/repositories/library_repository.dart';
import '../../../../data/services/pdf_manipulation_service.dart';
import '../../../core/pdf_page_thumbnail.dart';

class SplitExtractScreen extends StatefulWidget {
  const SplitExtractScreen({
    super.key,
    required this.sourcePath,
    required this.libraryRepository,
    required this.pdfService,
  });

  final String sourcePath;
  final LibraryRepository libraryRepository;
  final PdfManipulationService pdfService;

  @override
  State<SplitExtractScreen> createState() => _SplitExtractScreenState();
}

class _SplitExtractScreenState extends State<SplitExtractScreen> {
  PdfDocument? _document;
  Object? _loadError;
  final Set<int> _selectedPages = {};
  final TextEditingController _rangeController = TextEditingController();
  late final TextEditingController _outputController = TextEditingController(
    text: '${p.withoutExtension(widget.sourcePath)}_extracto',
  );
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _openDocument();
  }

  Future<void> _openDocument() async {
    try {
      final doc = await PdfDocument.openFile(widget.sourcePath);
      if (mounted) {
        setState(() => _document = doc);
      } else {
        await doc.close();
      }
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  @override
  void dispose() {
    _document?.close();
    _rangeController.dispose();
    _outputController.dispose();
    super.dispose();
  }

  void _syncRangeText() {
    final sorted = _selectedPages.toList()..sort();
    _rangeController.text = sorted.join(', ');
  }

  void _applyRangeInput(int totalPages) {
    try {
      final parsed = PdfManipulationService.parsePageRanges(
        _rangeController.text,
        totalPages,
      );
      setState(() {
        _selectedPages
          ..clear()
          ..addAll(parsed);
      });
    } on FormatException catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _exportSelected(int totalPages) async {
    if (_isSaving) return;
    List<int> pagesToExtract;

    if (_rangeController.text.trim().isNotEmpty) {
      try {
        pagesToExtract = PdfManipulationService.parsePageRanges(
          _rangeController.text,
          totalPages,
        );
      } on FormatException catch (e) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
        return;
      }
    } else {
      pagesToExtract = _selectedPages.toList()..sort();
    }

    if (pagesToExtract.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Selecciona al menos una página.')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final outDir = await widget.libraryRepository.getOutputDirectory();
      final outFile = await widget.pdfService.extractPages(
        sourcePath: widget.sourcePath,
        pageNumbers: pagesToExtract,
        outputDir: outDir,
        outputBaseName: _outputController.text,
      );
      await widget.libraryRepository.registerOpenedFile(outFile.path);
      if (!mounted) return;
      Navigator.of(context).pop(outFile.path);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error al extraer páginas: $e')));
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Dividir / Extraer páginas')),
        body: Center(child: Text('No se pudo abrir el PDF: $_loadError')),
      );
    }
    final document = _document;
    if (document == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Dividir / Extraer páginas')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final totalPages = document.pagesCount;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dividir / Extraer páginas'),
        actions: [
          TextButton(
            onPressed: totalPages == 0
                ? null
                : () {
                    setState(() {
                      if (_selectedPages.length == totalPages) {
                        _selectedPages.clear();
                      } else {
                        _selectedPages
                          ..clear()
                          ..addAll(List.generate(totalPages, (i) => i + 1));
                      }
                      _syncRangeText();
                    });
                  },
            child: Text(
              _selectedPages.length == totalPages ? 'Ninguna' : 'Todas',
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _outputController,
              decoration: const InputDecoration(
                labelText: 'Nombre del nuevo PDF',
                suffixText: '.pdf',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _rangeController,
                    decoration: const InputDecoration(
                      labelText: 'Páginas o rangos (ej. 1-3, 5)',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _applyRangeInput(totalPages),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: totalPages == 0
                      ? null
                      : () => _applyRangeInput(totalPages),
                  child: const Text('Aplicar'),
                ),
              ],
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 165,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.72,
              ),
              itemCount: totalPages,
              itemBuilder: (context, index) {
                final pageNum = index + 1;
                final selected = _selectedPages.contains(pageNum);
                return GestureDetector(
                  onTap: () {
                    setState(() {
                      if (selected) {
                        _selectedPages.remove(pageNum);
                      } else {
                        _selectedPages.add(pageNum);
                      }
                      _syncRangeText();
                    });
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Theme.of(context).cardColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).dividerColor,
                        width: selected ? 2.5 : 1,
                      ),
                    ),
                    child: Column(
                      children: [
                        Expanded(
                          child: Stack(
                            children: [
                              Center(
                                child: PdfPageThumbnail(
                                  document: document,
                                  pageNumber: pageNum,
                                  targetWidth: 260,
                                ),
                              ),
                              Positioned(
                                top: 4,
                                right: 4,
                                child: CircleAvatar(
                                  radius: 12,
                                  backgroundColor: selected
                                      ? Theme.of(context).colorScheme.primary
                                      : Colors.black45,
                                  child: Icon(
                                    selected
                                        ? Icons.check_rounded
                                        : Icons.circle_outlined,
                                    size: 15,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Pág. $pageNum',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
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
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(
            onPressed: _isSaving ? null : () => _exportSelected(totalPages),
            icon: _isSaving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.call_split_rounded),
            label: Text(
              _isSaving
                  ? 'Extrayendo páginas...'
                  : 'Extraer páginas en nuevo PDF',
            ),
          ),
        ),
      ),
    );
  }
}

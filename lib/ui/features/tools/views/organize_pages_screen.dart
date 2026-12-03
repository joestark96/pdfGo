import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:pdfx/pdfx.dart';

import '../../../../data/repositories/library_repository.dart';
import '../../../../data/services/pdf_manipulation_service.dart';
import '../../../core/pdf_page_thumbnail.dart';

class OrganizePagesScreen extends StatefulWidget {
  const OrganizePagesScreen({
    super.key,
    required this.sourcePath,
    required this.libraryRepository,
    required this.pdfService,
  });

  final String sourcePath;
  final LibraryRepository libraryRepository;
  final PdfManipulationService pdfService;

  @override
  State<OrganizePagesScreen> createState() => _OrganizePagesScreenState();
}

class _OrganizePagesScreenState extends State<OrganizePagesScreen> {
  PdfDocument? _document;
  Object? _loadError;
  List<PageOrganizeItem>? _items;
  late final TextEditingController _outputController = TextEditingController(
    text: '${p.withoutExtension(widget.sourcePath)}_organizado',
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
        setState(() {
          _document = doc;
          _items = List.generate(
            doc.pagesCount,
            (i) => PageOrganizeItem(originalPageNumber: i + 1),
          );
        });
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
    _outputController.dispose();
    super.dispose();
  }

  Future<void> _saveChanges() async {
    final items = _items;
    if (items == null || items.isEmpty || _isSaving) return;

    setState(() => _isSaving = true);
    try {
      final outDir = await widget.libraryRepository.getOutputDirectory();
      final outFile = await widget.pdfService.reorganizePages(
        sourcePath: widget.sourcePath,
        items: items,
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
      ).showSnackBar(SnackBar(content: Text('Error al guardar cambios: $e')));
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Organizar y Rotar Páginas')),
        body: Center(child: Text('No se pudo abrir el PDF: $_loadError')),
      );
    }
    final document = _document;
    final items = _items;
    if (document == null || items == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Organizar y Rotar Páginas')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Organizar y Rotar'),
        actions: [
          TextButton.icon(
            onPressed: () {
              setState(() {
                _items = List.generate(
                  document.pagesCount,
                  (i) => PageOrganizeItem(originalPageNumber: i + 1),
                );
              });
            },
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('Restaurar'),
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
                labelText: 'Guardar resultado como',
                suffixText: '.pdf',
                isDense: true,
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 195,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.66,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '#${index + 1} (orig. ${item.originalPageNumber})',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (items.length > 1)
                              InkWell(
                                onTap: () {
                                  setState(() => _items!.removeAt(index));
                                },
                                child: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: Colors.redAccent,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Expanded(
                          child: PdfPageThumbnail(
                            document: document,
                            pageNumber: item.originalPageNumber,
                            quarterTurns: item.quarterTurns,
                            targetWidth: 260,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            IconButton(
                              tooltip: 'Mover antes',
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              onPressed: index > 0
                                  ? () {
                                      setState(() {
                                        final moved = _items!.removeAt(index);
                                        _items!.insert(index - 1, moved);
                                      });
                                    }
                                  : null,
                              icon: const Icon(Icons.arrow_back_rounded),
                            ),
                            IconButton(
                              tooltip: 'Girar 90° izquierda',
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              onPressed: () {
                                setState(() {
                                  _items![index] = item
                                      .rotateCounterClockwise();
                                });
                              },
                              icon: const Icon(Icons.rotate_left_rounded),
                            ),
                            IconButton(
                              tooltip: 'Girar 90° derecha',
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              onPressed: () {
                                setState(() {
                                  _items![index] = item.rotateClockwise();
                                });
                              },
                              icon: const Icon(Icons.rotate_right_rounded),
                            ),
                            IconButton(
                              tooltip: 'Mover después',
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              onPressed: index < items.length - 1
                                  ? () {
                                      setState(() {
                                        final moved = _items!.removeAt(index);
                                        _items!.insert(index + 1, moved);
                                      });
                                    }
                                  : null,
                              icon: const Icon(Icons.arrow_forward_rounded),
                            ),
                          ],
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
            onPressed: items.isNotEmpty && !_isSaving ? _saveChanges : null,
            icon: _isSaving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.save_alt_rounded),
            label: Text(
              _isSaving
                  ? 'Guardando PDF...'
                  : 'Guardar PDF (${items.length} págs.)',
            ),
          ),
        ),
      ),
    );
  }
}

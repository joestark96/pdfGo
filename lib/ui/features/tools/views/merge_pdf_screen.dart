import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../../data/repositories/library_repository.dart';
import '../../../../data/services/pdf_manipulation_service.dart';
import '../../../core/formatters.dart';

class MergePdfScreen extends StatefulWidget {
  const MergePdfScreen({
    super.key,
    required this.libraryRepository,
    required this.pdfService,
    this.initialPaths = const [],
  });

  final LibraryRepository libraryRepository;
  final PdfManipulationService pdfService;
  final List<String> initialPaths;

  @override
  State<MergePdfScreen> createState() => _MergePdfScreenState();
}

class _MergePdfScreenState extends State<MergePdfScreen> {
  late final List<String> _paths = List<String>.from(widget.initialPaths);
  final TextEditingController _outputNameController = TextEditingController(
    text: 'Documento_Unido',
  );
  bool _isMerging = false;

  @override
  void dispose() {
    _outputNameController.dispose();
    super.dispose();
  }

  Future<void> _addFiles() async {
    final picked = await widget.libraryRepository.pickMultiplePdfFiles();
    if (picked.isEmpty) return;
    setState(() {
      _paths.addAll(picked);
    });
  }

  Future<void> _runMerge() async {
    if (_paths.length < 2 || _isMerging) return;
    setState(() => _isMerging = true);
    try {
      final outDir = await widget.libraryRepository.getOutputDirectory();
      final outFile = await widget.pdfService.mergePdfs(
        inputPaths: _paths,
        outputDir: outDir,
        outputBaseName: _outputNameController.text,
      );
      await widget.libraryRepository.registerOpenedFile(outFile.path);
      if (!mounted) return;
      Navigator.of(context).pop(outFile.path);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error al unir PDFs: $e')));
    } finally {
      if (mounted) setState(() => _isMerging = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Unir PDFs'),
        actions: [
          IconButton(
            tooltip: 'Añadir PDFs',
            onPressed: _isMerging ? null : _addFiles,
            icon: const Icon(Icons.add_circle_outline_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              controller: _outputNameController,
              decoration: const InputDecoration(
                labelText: 'Nombre del PDF resultante',
                suffixText: '.pdf',
                prefixIcon: Icon(Icons.merge_type_rounded),
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                Text(
                  '${_paths.length} archivos seleccionados (arrastra para ordenar)',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _isMerging ? null : _addFiles,
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: const Text('Agregar'),
                ),
              ],
            ),
          ),
          Expanded(
            child: _paths.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.library_add_rounded,
                            size: 56,
                            color: Theme.of(context).colorScheme.outline,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Selecciona 2 o más archivos PDF para combinarlos en un solo documento sin perder calidad.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _addFiles,
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Seleccionar archivos PDF'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ReorderableListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    itemCount: _paths.length,
                    onReorderItem: (oldIndex, newIndex) {
                      setState(() {
                        final moved = _paths.removeAt(oldIndex);
                        _paths.insert(newIndex, moved);
                      });
                    },
                    itemBuilder: (context, index) {
                      final path = _paths[index];
                      final file = File(path);
                      final size = file.existsSync() ? file.lengthSync() : 0;
                      return Card(
                        key: ValueKey('$path#$index'),
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: CircleAvatar(
                            radius: 16,
                            child: Text('${index + 1}'),
                          ),
                          title: Text(
                            p.basename(path),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(Formatters.fileSize(size)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Quitar',
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () {
                                  setState(() => _paths.removeAt(index));
                                },
                              ),
                              const Icon(Icons.drag_handle_rounded),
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
            onPressed: _paths.length >= 2 && !_isMerging ? _runMerge : null,
            icon: _isMerging
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.merge_rounded),
            label: Text(
              _isMerging
                  ? 'Uniendo documentos...'
                  : 'Unir ${_paths.length} PDFs ahora',
            ),
          ),
        ),
      ),
    );
  }
}

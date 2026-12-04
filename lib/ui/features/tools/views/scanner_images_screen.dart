import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../data/repositories/library_repository.dart';
import '../../../../data/services/pdf_manipulation_service.dart';

class ScannerImagesScreen extends StatefulWidget {
  const ScannerImagesScreen({
    super.key,
    required this.libraryRepository,
    required this.pdfService,
    this.startWithCamera = false,
  });

  final LibraryRepository libraryRepository;
  final PdfManipulationService pdfService;
  final bool startWithCamera;

  @override
  State<ScannerImagesScreen> createState() => _ScannerImagesScreenState();
}

class _ScannerImagesScreenState extends State<ScannerImagesScreen> {
  final ImagePicker _picker = ImagePicker();
  final List<String> _imagePaths = [];
  final TextEditingController _nameController = TextEditingController(
    text: 'Documento_Escaneado',
  );
  bool _scanEnhance = true;
  bool _isGenerating = false;

  @override
  void initState() {
    super.initState();
    if (widget.startWithCamera) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _captureFromCamera());
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _captureFromCamera() async {
    try {
      final photo = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 92,
      );
      if (photo != null && mounted) {
        setState(() => _imagePaths.add(photo.path));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo abrir la cámara: $e')),
        );
      }
    }
  }

  Future<void> _pickFromGallery() async {
    try {
      final picked = await _picker.pickMultiImage(imageQuality: 92);
      if (picked.isNotEmpty && mounted) {
        setState(() => _imagePaths.addAll(picked.map((x) => x.path)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudieron cargar imágenes: $e')),
        );
      }
    }
  }

  Future<void> _generatePdf() async {
    if (_imagePaths.isEmpty || _isGenerating) return;
    setState(() => _isGenerating = true);
    try {
      final outDir = await widget.libraryRepository.getOutputDirectory();
      final outFile = await widget.pdfService.imagesToPdf(
        imagePaths: _imagePaths,
        outputDir: outDir,
        outputBaseName: _nameController.text,
        scanEnhance: _scanEnhance,
      );
      await widget.libraryRepository.registerOpenedFile(outFile.path);
      if (!mounted) return;
      Navigator.of(context).pop(outFile.path);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al crear PDF: $e')));
      }
    } finally {
      if (mounted) setState(() => _isGenerating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Escáner / Fotos a PDF')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Nombre del PDF resultante',
                suffixText: '.pdf',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          SwitchListTile(
            title: const Text('Modo Escáner (B&N alto contraste)'),
            subtitle: const Text(
              'Mejora legibilidad de documentos, recibos y apuntes',
            ),
            value: _scanEnhance,
            onChanged: (v) => setState(() => _scanEnhance = v),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _isGenerating ? null : _captureFromCamera,
                    icon: const Icon(Icons.camera_alt_rounded),
                    label: const Text('Tomar foto'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isGenerating ? null : _pickFromGallery,
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Galería'),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _imagePaths.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.document_scanner_outlined,
                            size: 58,
                            color: Theme.of(context).colorScheme.outline,
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Toma fotos con tu cámara o elige imágenes de tu galería para convertirlas en un PDF limpio.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                : ReorderableListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    itemCount: _imagePaths.length,
                    onReorderItem: (oldIndex, newIndex) {
                      setState(() {
                        final moved = _imagePaths.removeAt(oldIndex);
                        _imagePaths.insert(newIndex, moved);
                      });
                    },
                    itemBuilder: (context, index) {
                      final path = _imagePaths[index];
                      return Card(
                        key: ValueKey('$path#$index'),
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.file(
                              File(path),
                              width: 46,
                              height: 58,
                              fit: BoxFit.cover,
                            ),
                          ),
                          title: Text('Hoja ${index + 1}'),
                          subtitle: const Text('Arrastra para reordenar'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () =>
                                    setState(() => _imagePaths.removeAt(index)),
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
            onPressed: _imagePaths.isNotEmpty && !_isGenerating
                ? _generatePdf
                : null,
            icon: _isGenerating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.picture_as_pdf_rounded),
            label: Text(
              _isGenerating
                  ? 'Creando PDF...'
                  : 'Crear PDF (${_imagePaths.length} hojas)',
            ),
          ),
        ),
      ),
    );
  }
}

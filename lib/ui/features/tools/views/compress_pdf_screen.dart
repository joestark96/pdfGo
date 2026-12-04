import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../../data/repositories/library_repository.dart';
import '../../../../data/services/pdf_manipulation_service.dart';
import '../../../core/formatters.dart';

class CompressPdfScreen extends StatefulWidget {
  const CompressPdfScreen({
    super.key,
    required this.sourcePath,
    required this.libraryRepository,
    required this.pdfService,
  });

  final String sourcePath;
  final LibraryRepository libraryRepository;
  final PdfManipulationService pdfService;

  @override
  State<CompressPdfScreen> createState() => _CompressPdfScreenState();
}

class _CompressPdfScreenState extends State<CompressPdfScreen> {
  int _presetIndex = 1; // 0: Alta calidad, 1: Equilibrado, 2: Máxima compresión
  late final TextEditingController _outputController = TextEditingController(
    text: '${p.withoutExtension(widget.sourcePath)}_comprimido',
  );
  bool _isCompressing = false;

  static const _presets = [
    (
      label: 'Alta calidad',
      desc: 'Peso moderado, texto muy nítido',
      q: 80,
      s: 1.8,
    ),
    (
      label: 'Equilibrado (Recomendado)',
      desc: 'Ideal para WhatsApp y correo',
      q: 60,
      s: 1.4,
    ),
    (
      label: 'Máxima compresión',
      desc: 'Archivo más ligero posible',
      q: 38,
      s: 1.05,
    ),
  ];

  @override
  void dispose() {
    _outputController.dispose();
    super.dispose();
  }

  Future<void> _runCompress() async {
    if (_isCompressing) return;
    setState(() => _isCompressing = true);
    try {
      final preset = _presets[_presetIndex];
      final outDir = await widget.libraryRepository.getOutputDirectory();
      final outFile = await widget.pdfService.compressPdf(
        sourcePath: widget.sourcePath,
        outputDir: outDir,
        outputBaseName: _outputController.text,
        jpegQuality: preset.q,
        maxScale: preset.s,
      );
      await widget.libraryRepository.registerOpenedFile(outFile.path);
      if (!mounted) return;
      Navigator.of(context).pop(outFile.path);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al comprimir: $e')));
      }
    } finally {
      if (mounted) setState(() => _isCompressing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final originalBytes = File(widget.sourcePath).lengthSync();

    return Scaffold(
      appBar: AppBar(title: const Text('Comprimir PDF')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.picture_as_pdf_rounded,
                color: Colors.red,
              ),
              title: Text(p.basename(widget.sourcePath)),
              subtitle: Text(
                'Tamaño original: ${Formatters.fileSize(originalBytes)}',
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _outputController,
            decoration: const InputDecoration(
              labelText: 'Nombre del archivo comprimido',
              suffixText: '.pdf',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'Nivel de compresión',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < _presets.length; i++)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: Icon(
                  _presetIndex == i
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: _presetIndex == i
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
                title: Text(_presets[i].label),
                subtitle: Text(_presets[i].desc),
                onTap: () => setState(() => _presetIndex = i),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(
            onPressed: _isCompressing ? null : _runCompress,
            icon: _isCompressing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.compress_rounded),
            label: Text(_isCompressing ? 'Comprimiendo...' : 'Comprimir ahora'),
          ),
        ),
      ),
    );
  }
}

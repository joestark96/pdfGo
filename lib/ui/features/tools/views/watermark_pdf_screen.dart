import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../../data/repositories/library_repository.dart';
import '../../../../data/services/pdf_manipulation_service.dart';

class WatermarkPdfScreen extends StatefulWidget {
  const WatermarkPdfScreen({
    super.key,
    required this.sourcePath,
    required this.libraryRepository,
    required this.pdfService,
  });

  final String sourcePath;
  final LibraryRepository libraryRepository;
  final PdfManipulationService pdfService;

  @override
  State<WatermarkPdfScreen> createState() => _WatermarkPdfScreenState();
}

class _WatermarkPdfScreenState extends State<WatermarkPdfScreen> {
  final TextEditingController _textController = TextEditingController(
    text: 'CONFIDENCIAL',
  );
  late final TextEditingController _outputController = TextEditingController(
    text: '${p.withoutExtension(widget.sourcePath)}_marca',
  );
  double _opacity = 0.25;
  Color _color = const Color(0xFFD32F2F);
  bool _isSaving = false;

  static const _quickLabels = [
    'CONFIDENCIAL',
    'BORRADOR',
    'COPIA',
    'URGENTE',
    'NO REPRODUCIR',
  ];

  static const _colors = [
    Color(0xFFD32F2F),
    Color(0xFF0F172A),
    Color(0xFF2563EB),
    Color(0xFF64748B),
  ];

  @override
  void dispose() {
    _textController.dispose();
    _outputController.dispose();
    super.dispose();
  }

  Future<void> _applyWatermark() async {
    if (_textController.text.trim().isEmpty || _isSaving) return;
    setState(() => _isSaving = true);
    try {
      final outDir = await widget.libraryRepository.getOutputDirectory();
      final outFile = await widget.pdfService.addWatermarkToPdf(
        sourcePath: widget.sourcePath,
        watermarkText: _textController.text,
        outputDir: outDir,
        outputBaseName: _outputController.text,
        opacity: _opacity,
        color: _color,
      );
      await widget.libraryRepository.registerOpenedFile(outFile.path);
      if (!mounted) return;
      Navigator.of(context).pop(outFile.path);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al aplicar marca de agua: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Marca de agua en PDF')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _textController,
            decoration: const InputDecoration(
              labelText: 'Texto de la marca de agua',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final label in _quickLabels)
                ActionChip(
                  label: Text(label, style: const TextStyle(fontSize: 12)),
                  onPressed: () {
                    setState(() => _textController.text = label);
                  },
                ),
            ],
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _outputController,
            decoration: const InputDecoration(
              labelText: 'Nombre del archivo resultante',
              suffixText: '.pdf',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              const Text(
                'Color:',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 12),
              for (final c in _colors)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: GestureDetector(
                    onTap: () => setState(() => _color = c),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _color == c
                              ? Theme.of(context).colorScheme.primary
                              : Colors.grey.shade400,
                          width: _color == c ? 3 : 1,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Text('Opacidad (${(_opacity * 100).round()}%)'),
              Expanded(
                child: Slider(
                  value: _opacity,
                  min: 0.1,
                  max: 0.65,
                  onChanged: (v) => setState(() => _opacity = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            height: 140,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade300),
            ),
            alignment: Alignment.center,
            child: Transform.rotate(
              angle: -0.5,
              child: Text(
                _textController.text.isEmpty
                    ? 'VISTA PREVIA'
                    : _textController.text,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: _color.withValues(alpha: _opacity),
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(
            onPressed: _isSaving ? null : _applyWatermark,
            icon: _isSaving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.branding_watermark_rounded),
            label: Text(_isSaving ? 'Aplicando...' : 'Aplicar a todo el PDF'),
          ),
        ),
      ),
    );
  }
}

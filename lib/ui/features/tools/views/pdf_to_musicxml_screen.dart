import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../../data/repositories/library_repository.dart';
import '../../../../data/services/pdf_to_musicxml_service.dart';
import '../../../core/app_theme.dart';

class PdfToMusicXmlScreen extends StatefulWidget {
  const PdfToMusicXmlScreen({
    super.key,
    required this.sourcePath,
    required this.libraryRepository,
  });

  final String sourcePath;
  final LibraryRepository libraryRepository;

  @override
  State<PdfToMusicXmlScreen> createState() => _PdfToMusicXmlScreenState();
}

class _PdfToMusicXmlScreenState extends State<PdfToMusicXmlScreen> {
  final PdfToMusicXmlService _omrService = const PdfToMusicXmlService();
  late final TextEditingController _nameController = TextEditingController(
    text: p.basenameWithoutExtension(widget.sourcePath),
  );

  String _clefSign = 'G';
  int _bpm = 90;
  int _maxPages = 4;
  bool _isConverting = false;
  int _currentPage = 0;
  int _totalPages = 0;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _convert() async {
    if (_isConverting) return;
    setState(() {
      _isConverting = true;
      _currentPage = 0;
      _totalPages = 0;
    });

    try {
      final outDir = await widget.libraryRepository.getOutputDirectory();
      final rawName = _nameController.text.trim().isEmpty
          ? p.basenameWithoutExtension(widget.sourcePath)
          : _nameController.text.trim();
      final safeName = rawName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final outPath = p.join(outDir.path, '$safeName.musicxml');

      final resultPath = await _omrService.convertPdfToMusicXml(
        pdfPath: widget.sourcePath,
        outputPath: outPath,
        maxPages: _maxPages,
        bpm: _bpm,
        clefSign: _clefSign,
        onProgress: (curr, total) {
          if (!mounted) return;
          setState(() {
            _currentPage = curr;
            _totalPages = total;
          });
        },
      );

      if (!mounted) return;
      Navigator.of(context).pop(resultPath);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isConverting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo convertir la partitura: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('PDF a MusicXML (Beta)')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF7C3AED).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.auto_awesome_rounded, color: Color(0xFF7C3AED)),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Reconocimiento óptico musical 100% offline (Beta). Funciona mejor con partituras limpias, nítidas y de una sola melodía. Al terminar se abrirá para que puedas escucharla.',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const CircleAvatar(
              backgroundColor: Color(0x1FD32F2F),
              child: Icon(
                Icons.picture_as_pdf_rounded,
                color: AppTheme.brandRed,
              ),
            ),
            title: Text(
              p.basename(widget.sourcePath),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: const Text('Archivo PDF origen'),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _nameController,
            enabled: !_isConverting,
            decoration: const InputDecoration(
              labelText: 'Nombre del archivo .musicxml',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Clave principal',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'G', label: Text('Sol (𝄞)')),
              ButtonSegment(value: 'F', label: Text('Fa (𝄢)')),
              ButtonSegment(value: 'C', label: Text('Do (𝄡)')),
            ],
            selected: {_clefSign},
            onSelectionChanged: _isConverting
                ? null
                : (s) => setState(() => _clefSign = s.first),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              const Text(
                'Tempo inicial:',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                '$_bpm BPM',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ],
          ),
          Slider(
            value: _bpm.toDouble(),
            min: 50,
            max: 180,
            divisions: 26,
            onChanged: _isConverting
                ? null
                : (v) => setState(() => _bpm = v.round()),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Text(
                'Máximo de páginas a analizar:',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                '$_maxPages',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ],
          ),
          Slider(
            value: _maxPages.toDouble(),
            min: 1,
            max: 10,
            divisions: 9,
            onChanged: _isConverting
                ? null
                : (v) => setState(() => _maxPages = v.round()),
          ),
          const SizedBox(height: 20),
          if (_isConverting) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 10),
            Text(
              _totalPages > 0
                  ? 'Analizando pentagramas: página $_currentPage de $_totalPages...'
                  : 'Preparando páginas del PDF...',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
          ],
          FilledButton.icon(
            onPressed: _isConverting ? null : _convert,
            icon: const Icon(Icons.music_note_rounded),
            label: Text(
              _isConverting ? 'Convirtiendo...' : 'Convertir a MusicXML',
            ),
          ),
        ],
      ),
    );
  }
}

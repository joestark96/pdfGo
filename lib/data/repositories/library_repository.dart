import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

import '../../domain/models/pdf_book_entry.dart';
import '../services/local_storage_service.dart';
import '../services/pdf_manipulation_service.dart';

class LibraryRepository {
  LibraryRepository({required this._storageService, required this._pdfService});

  final LocalStorageService _storageService;
  final PdfManipulationService _pdfService;

  List<PdfBookEntry>? _cache;

  Future<List<PdfBookEntry>> loadBooks({bool pruneMissing = true}) async {
    final seeded = await _storageService.hasSeededSamplePdf();
    final raw = await _storageService.loadLibraryRaw();
    var books = raw.map(PdfBookEntry.fromJson).toList();

    if (pruneMissing) {
      books = books
          .where((b) => b.path.isNotEmpty && File(b.path).existsSync())
          .toList();
    }

    if (!seeded && books.isEmpty) {
      try {
        final docsDir = await _storageService.getGeneratedPdfsDirectory();
        final sampleFile = await _pdfService.generateWelcomeSamplePdf(docsDir);
        final stat = await sampleFile.stat();
        final sampleEntry = PdfBookEntry(
          path: sampleFile.path,
          title: 'Guía Rápida de pdfGo!.pdf',
          sizeBytes: stat.size,
          lastOpenedAt: DateTime.now(),
          pageCount: 3,
          lastPage: 1,
          isFavorite: true,
        );
        books = [sampleEntry];
        await _storageService.markSamplePdfSeeded();
        await _persist(books);
      } catch (_) {
        await _storageService.markSamplePdfSeeded();
      }
    }

    books.sort((a, b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
    _cache = books;
    return List.unmodifiable(books);
  }

  Future<PdfBookEntry?> registerOpenedFile(
    String filePath, {
    int? pageCount,
    int? lastPage,
  }) async {
    final file = File(filePath);
    if (!file.existsSync()) return null;

    final books = List<PdfBookEntry>.from(_cache ?? await loadBooks());
    final canonicalTarget = p.canonicalize(filePath);
    final existingIndex = books.indexWhere(
      (b) => p.canonicalize(b.path) == canonicalTarget,
    );

    final stat = await file.stat();
    final fileName = p.basename(filePath);
    final now = DateTime.now();

    PdfBookEntry updated;
    if (existingIndex >= 0) {
      final prev = books.removeAt(existingIndex);
      updated = prev.copyWith(
        path: filePath,
        sizeBytes: stat.size,
        lastOpenedAt: now,
        pageCount: pageCount ?? prev.pageCount,
        lastPage: lastPage ?? prev.lastPage,
      );
    } else {
      updated = PdfBookEntry(
        path: filePath,
        title: fileName,
        sizeBytes: stat.size,
        lastOpenedAt: now,
        pageCount: pageCount ?? 0,
        lastPage: lastPage ?? 1,
      );
    }

    books.insert(0, updated);
    await _persist(books);
    return updated;
  }

  Future<void> updateReadingProgress(
    String filePath, {
    required int lastPage,
    required int pageCount,
  }) async {
    final books = List<PdfBookEntry>.from(_cache ?? await loadBooks());
    final canonicalTarget = p.canonicalize(filePath);
    final idx = books.indexWhere(
      (b) => p.canonicalize(b.path) == canonicalTarget,
    );
    if (idx < 0) return;

    books[idx] = books[idx].copyWith(
      lastPage: lastPage,
      pageCount: pageCount,
      lastOpenedAt: DateTime.now(),
    );
    await _persist(books);
  }

  Future<List<PdfBookEntry>> toggleFavorite(String filePath) async {
    final books = List<PdfBookEntry>.from(_cache ?? await loadBooks());
    final canonicalTarget = p.canonicalize(filePath);
    final idx = books.indexWhere(
      (b) => p.canonicalize(b.path) == canonicalTarget,
    );
    if (idx >= 0) {
      books[idx] = books[idx].copyWith(isFavorite: !books[idx].isFavorite);
      await _persist(books);
    }
    return List.unmodifiable(books);
  }

  Future<List<PdfBookEntry>> renameEntry(
    String filePath,
    String newTitle,
  ) async {
    final books = List<PdfBookEntry>.from(_cache ?? await loadBooks());
    final canonicalTarget = p.canonicalize(filePath);
    final idx = books.indexWhere(
      (b) => p.canonicalize(b.path) == canonicalTarget,
    );
    if (idx >= 0 && newTitle.trim().isNotEmpty) {
      books[idx] = books[idx].copyWith(title: newTitle.trim());
      await _persist(books);
    }
    return List.unmodifiable(books);
  }

  Future<List<PdfBookEntry>> setTag(String filePath, String tag) async {
    final books = List<PdfBookEntry>.from(_cache ?? await loadBooks());
    final canonicalTarget = p.canonicalize(filePath);
    final idx = books.indexWhere(
      (b) => p.canonicalize(b.path) == canonicalTarget,
    );
    if (idx >= 0) {
      books[idx] = books[idx].copyWith(tag: tag.trim());
      await _persist(books);
    }
    return List.unmodifiable(books);
  }

  Future<List<PdfBookEntry>> removeFromLibrary(
    String filePath, {
    bool deleteFromDisk = false,
  }) async {
    final books = List<PdfBookEntry>.from(_cache ?? await loadBooks());
    final canonicalTarget = p.canonicalize(filePath);
    books.removeWhere((b) => p.canonicalize(b.path) == canonicalTarget);
    if (deleteFromDisk) {
      final f = File(filePath);
      if (f.existsSync()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
    await _persist(books);
    return List.unmodifiable(books);
  }

  Future<String?> pickSinglePdfFile({
    bool includeEpub = false,
    void Function(bool isLoading)? onLoadingChanged,
  }) async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: includeEpub
            ? const ['pdf', 'epub', 'musicxml', 'mxl', 'xml']
            : const ['pdf'],
        onFileLoading: (status) {
          onLoadingChanged?.call(status == FilePickerStatus.picking);
        },
      );
      return file?.path;
    } finally {
      onLoadingChanged?.call(false);
    }
  }

  Future<List<String>> pickMultiplePdfFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    return files
        .map((PlatformFile f) => f.path)
        .whereType<String>()
        .where((String path) => path.isNotEmpty)
        .toList();
  }

  Future<List<File>> listGeneratedPdfs() async {
    final dir = await _storageService.getGeneratedPdfsDirectory();
    if (!dir.existsSync()) return const [];
    final files = dir.listSync().whereType<File>().where((f) {
      final ext = p.extension(f.path).toLowerCase();
      return ext == '.pdf' || ext == '.musicxml';
    }).toList();
    files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    return files;
  }

  Future<Directory> getOutputDirectory() =>
      _storageService.getGeneratedPdfsDirectory();

  Future<void> _persist(List<PdfBookEntry> books) async {
    _cache = books;
    await _storageService.saveLibraryRaw(books.map((b) => b.toJson()).toList());
  }
}

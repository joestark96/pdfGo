import '../../domain/models/pdf_annotation.dart';
import '../../domain/models/pdf_bookmark.dart';
import '../../domain/models/saved_signature.dart';
import '../services/local_storage_service.dart';

class DocumentMetadataBundle {
  const DocumentMetadataBundle({
    required this.annotations,
    required this.bookmarks,
  });

  final List<PdfAnnotation> annotations;
  final List<PdfBookmark> bookmarks;
}

class DocumentDataRepository {
  DocumentDataRepository({required this._storageService});

  final LocalStorageService _storageService;

  Future<DocumentMetadataBundle> loadDocumentData(String pdfPath) async {
    final raw = await _storageService.loadDocumentMetadataRaw(pdfPath);
    final rawAnnotations = (raw['annotations'] as List<Object?>?) ?? const [];
    final rawBookmarks = (raw['bookmarks'] as List<Object?>?) ?? const [];

    final annotations = rawAnnotations
        .whereType<Map<Object?, Object?>>()
        .map((m) => PdfAnnotation.fromJson(m.cast<String, Object?>()))
        .toList();

    final bookmarks =
        rawBookmarks
            .whereType<Map<Object?, Object?>>()
            .map((m) => PdfBookmark.fromJson(m.cast<String, Object?>()))
            .toList()
          ..sort((a, b) => a.pageNumber.compareTo(b.pageNumber));

    return DocumentMetadataBundle(
      annotations: annotations,
      bookmarks: bookmarks,
    );
  }

  Future<void> saveDocumentData(
    String pdfPath, {
    required List<PdfAnnotation> annotations,
    required List<PdfBookmark> bookmarks,
  }) async {
    await _storageService.saveDocumentMetadataRaw(pdfPath, {
      'annotations': annotations.map((a) => a.toJson()).toList(),
      'bookmarks': bookmarks.map((b) => b.toJson()).toList(),
    });
  }

  Future<List<SavedSignature>> loadSavedSignatures() async {
    final raw = await _storageService.loadSignaturesRaw();
    final list = raw.map(SavedSignature.fromJson).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  Future<List<SavedSignature>> addSignature(SavedSignature signature) async {
    final current = await loadSavedSignatures();
    final updated = [signature, ...current];
    await _storageService.saveSignaturesRaw(
      updated.map((s) => s.toJson()).toList(),
    );
    return updated;
  }

  Future<List<SavedSignature>> deleteSignature(String id) async {
    final current = await loadSavedSignatures();
    final updated = current.where((s) => s.id != id).toList();
    await _storageService.saveSignaturesRaw(
      updated.map((s) => s.toJson()).toList(),
    );
    return updated;
  }
}

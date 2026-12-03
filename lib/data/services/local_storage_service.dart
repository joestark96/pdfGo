import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LocalStorageService {
  LocalStorageService({
    SharedPreferences? sharedPreferences,
    Directory? supportDir,
  }) : _prefsOverride = sharedPreferences,
       _supportDirOverride = supportDir;

  static const String _booksKey = 'pdfgo_books_v1';
  static const String _signaturesKey = 'pdfgo_signatures_v1';
  static const String _prefsKey = 'pdfgo_reader_prefs_v1';
  static const String _seededSampleKey = 'pdfgo_seeded_sample_v1';

  SharedPreferences? _prefsOverride;
  final Directory? _supportDirOverride;

  Future<SharedPreferences> get _prefs async =>
      _prefsOverride ??= await SharedPreferences.getInstance();

  Future<Directory> getSupportDirectory() async {
    if (_supportDirOverride != null) return _supportDirOverride;
    return getApplicationSupportDirectory();
  }

  Future<Directory> getGeneratedPdfsDirectory() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'pdfGo_Documentos'));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<bool> hasSeededSamplePdf() async {
    final prefs = await _prefs;
    return prefs.getBool(_seededSampleKey) ?? false;
  }

  Future<void> markSamplePdfSeeded() async {
    final prefs = await _prefs;
    await prefs.setBool(_seededSampleKey, true);
  }

  Future<List<Map<String, Object?>>> loadLibraryRaw() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_booksKey);
    if (raw == null || raw.isEmpty) return const [];
    return _decodeMapList(raw);
  }

  Future<void> saveLibraryRaw(List<Map<String, Object?>> items) async {
    final prefs = await _prefs;
    await prefs.setString(_booksKey, jsonEncode(items));
  }

  Future<List<Map<String, Object?>>> loadSignaturesRaw() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_signaturesKey);
    if (raw == null || raw.isEmpty) return const [];
    return _decodeMapList(raw);
  }

  Future<void> saveSignaturesRaw(List<Map<String, Object?>> items) async {
    final prefs = await _prefs;
    await prefs.setString(_signaturesKey, jsonEncode(items));
  }

  Future<Map<String, Object?>?> loadPreferencesRaw() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<Object?, Object?>) {
        return decoded.cast<String, Object?>();
      }
    } catch (_) {}
    return null;
  }

  Future<void> savePreferencesRaw(Map<String, Object?> map) async {
    final prefs = await _prefs;
    await prefs.setString(_prefsKey, jsonEncode(map));
  }

  Future<File> _metaFileForDocument(String pdfPath) async {
    final supportDir = await getSupportDirectory();
    final metaDir = Directory(p.join(supportDir.path, 'doc_metadata'));
    if (!metaDir.existsSync()) {
      await metaDir.create(recursive: true);
    }
    final normalized = p.canonicalize(pdfPath);
    final hash = sha256.convert(utf8.encode(normalized)).toString();
    return File(p.join(metaDir.path, '$hash.json'));
  }

  Future<Map<String, Object?>> loadDocumentMetadataRaw(String pdfPath) async {
    try {
      final file = await _metaFileForDocument(pdfPath);
      if (!file.existsSync()) return const {};
      final content = await file.readAsString();
      final decoded = jsonDecode(content);
      if (decoded is Map<Object?, Object?>) {
        return decoded.cast<String, Object?>();
      }
    } catch (_) {}
    return const {};
  }

  Future<void> saveDocumentMetadataRaw(
    String pdfPath,
    Map<String, Object?> metadata,
  ) async {
    final file = await _metaFileForDocument(pdfPath);
    await file.writeAsString(jsonEncode(metadata));
  }

  List<Map<String, Object?>> _decodeMapList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<Object?, Object?>>()
            .map((m) => m.cast<String, Object?>())
            .toList();
      }
    } catch (_) {}
    return const [];
  }
}

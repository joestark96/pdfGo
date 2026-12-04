import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../data/repositories/document_data_repository.dart';
import '../../../../data/repositories/library_repository.dart';
import '../../../../data/repositories/settings_repository.dart';
import '../../../../domain/models/pdf_book_entry.dart';
import '../../../../domain/models/reader_preferences.dart';
import '../../../../domain/models/saved_signature.dart';

class HomeViewModel extends ChangeNotifier {
  HomeViewModel({
    required this._libraryRepository,
    required this._documentDataRepository,
    required this._settingsRepository,
  });

  final LibraryRepository _libraryRepository;
  final DocumentDataRepository _documentDataRepository;
  final SettingsRepository _settingsRepository;

  static const List<String> availableTags = [
    'Todos',
    'Trabajo',
    'Escuela',
    'Libros',
    'Partituras',
    'Personal',
  ];

  List<PdfBookEntry> _books = const [];
  List<File> _generatedFiles = const [];
  List<SavedSignature> _signatures = const [];
  ReaderPreferences _preferences = const ReaderPreferences();
  String _searchQuery = '';
  String _selectedTag = 'Todos';
  bool _isLoading = true;
  bool _initialized = false;

  List<PdfBookEntry> get books => _filteredBooks(_books);
  List<PdfBookEntry> get favoriteBooks =>
      _filteredBooks(_books.where((b) => b.isFavorite).toList());
  List<File> get generatedFiles => _generatedFiles;
  List<SavedSignature> get signatures => _signatures;
  ReaderPreferences get preferences => _preferences;
  String get searchQuery => _searchQuery;
  String get selectedTag => _selectedTag;
  bool get isLoading => _isLoading;

  List<PdfBookEntry> _filteredBooks(List<PdfBookEntry> source) {
    final q = _searchQuery.trim().toLowerCase();
    return source.where((b) {
      if (_selectedTag != 'Todos' && b.tag != _selectedTag) {
        return false;
      }
      if (q.isEmpty) return true;
      return b.title.toLowerCase().contains(q) ||
          b.path.toLowerCase().contains(q) ||
          b.tag.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    if (!_isLoading) {
      _isLoading = true;
      notifyListeners();
    }
    try {
      _preferences = await _settingsRepository.loadPreferences();
      _books = await _libraryRepository.loadBooks();
      _generatedFiles = await _libraryRepository.listGeneratedPdfs();
      _signatures = await _documentDataRepository.loadSavedSignatures();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    _books = await _libraryRepository.loadBooks();
    _generatedFiles = await _libraryRepository.listGeneratedPdfs();
    _signatures = await _documentDataRepository.loadSavedSignatures();
    notifyListeners();
  }

  void setSearchQuery(String query) {
    if (_searchQuery == query) return;
    _searchQuery = query;
    notifyListeners();
  }

  void setSelectedTag(String tag) {
    if (_selectedTag == tag) return;
    _selectedTag = tag;
    notifyListeners();
  }

  Future<void> cycleThemeMode() async {
    final next = switch (_preferences.themeMode) {
      ThemeMode.system => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.light,
      ThemeMode.light => ThemeMode.system,
    };
    _preferences = _preferences.copyWith(themeMode: next);
    await _settingsRepository.savePreferences(_preferences);
    notifyListeners();
  }

  Future<String?> pickSinglePdf({
    void Function(bool isLoading)? onLoadingChanged,
  }) {
    return _libraryRepository.pickSinglePdfFile(
      includeEpub: true,
      onLoadingChanged: onLoadingChanged,
    );
  }

  Future<PdfBookEntry?> registerOpenedFile(
    String path, {
    int? pageCount,
    int? lastPage,
  }) async {
    final entry = await _libraryRepository.registerOpenedFile(
      path,
      pageCount: pageCount,
      lastPage: lastPage,
    );
    _books = await _libraryRepository.loadBooks();
    _generatedFiles = await _libraryRepository.listGeneratedPdfs();
    notifyListeners();
    return entry;
  }

  Future<void> toggleFavorite(String path) async {
    _books = await _libraryRepository.toggleFavorite(path);
    notifyListeners();
  }

  Future<void> renameBook(String path, String newTitle) async {
    _books = await _libraryRepository.renameEntry(path, newTitle);
    notifyListeners();
  }

  Future<void> setBookTag(String path, String tag) async {
    _books = await _libraryRepository.setTag(path, tag);
    notifyListeners();
  }

  Future<void> removeBook(String path, {bool deleteFromDisk = false}) async {
    _books = await _libraryRepository.removeFromLibrary(
      path,
      deleteFromDisk: deleteFromDisk,
    );
    _generatedFiles = await _libraryRepository.listGeneratedPdfs();
    notifyListeners();
  }

  Future<void> addSignature(SavedSignature sig) async {
    _signatures = await _documentDataRepository.addSignature(sig);
    notifyListeners();
  }

  Future<void> deleteSignature(String id) async {
    _signatures = await _documentDataRepository.deleteSignature(id);
    notifyListeners();
  }
}

import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../data/repositories/document_data_repository.dart';
import '../../../../data/repositories/library_repository.dart';
import '../../../../data/repositories/settings_repository.dart';
import '../../../../data/services/pdf_manipulation_service.dart';
import '../../../../domain/models/pdf_annotation.dart';
import '../../../../domain/models/pdf_bookmark.dart';
import '../../../../domain/models/reader_preferences.dart';
import '../../../../domain/models/saved_signature.dart';

enum ReaderTool {
  panAndSelect,
  freehandInk,
  shapeRect,
  shapeCircle,
  shapeArrow,
  stickyNote,
  formText,
  placeSignature,
  eraser,
}

class ReaderViewModel extends ChangeNotifier {
  ReaderViewModel({
    required this.filePath,
    required this._libraryRepository,
    required this._documentDataRepository,
    required this._settingsRepository,
    required this._pdfService,
  });

  final String filePath;
  final LibraryRepository _libraryRepository;
  final DocumentDataRepository _documentDataRepository;
  final SettingsRepository _settingsRepository;
  final PdfManipulationService _pdfService;

  List<PdfAnnotation> _annotations = [];
  List<PdfBookmark> _bookmarks = [];
  List<SavedSignature> _signatures = [];
  ReaderPreferences _preferences = const ReaderPreferences();

  ReaderTool _activeTool = ReaderTool.panAndSelect;
  Color _activeColor = const Color(0xFFFACC15);
  double _strokeWidth = 3.0;
  double _opacity = 1.0;
  double _fontSize = 13.0;
  SavedSignature? _pendingSignature;
  String? _selectedAnnotationId;

  int _currentPage = 1;
  int _totalPages = 0;
  bool _isExporting = false;

  List<PdfAnnotation> get annotations => List.unmodifiable(_annotations);
  List<PdfBookmark> get bookmarks => List.unmodifiable(_bookmarks);
  List<SavedSignature> get signatures => List.unmodifiable(_signatures);
  ReaderPreferences get preferences => _preferences;

  ReaderTool get activeTool => _activeTool;
  Color get activeColor => _activeColor;
  double get strokeWidth => _strokeWidth;
  double get opacity => _opacity;
  double get fontSize => _fontSize;
  SavedSignature? get pendingSignature => _pendingSignature;
  String? get selectedAnnotationId => _selectedAnnotationId;

  int get currentPage => _currentPage;
  int get totalPages => _totalPages;
  bool get isExporting => _isExporting;

  bool get isCurrentPageBookmarked =>
      _bookmarks.any((b) => b.pageNumber == _currentPage);

  List<PdfAnnotation> annotationsForPage(int pageNumber) =>
      _annotations.where((a) => a.pageNumber == pageNumber).toList();

  Future<void> initialize({required int initialPage}) async {
    _currentPage = initialPage;
    _preferences = await _settingsRepository.loadPreferences();
    final bundle = await _documentDataRepository.loadDocumentData(filePath);
    _annotations = List<PdfAnnotation>.from(bundle.annotations);
    _bookmarks = List<PdfBookmark>.from(bundle.bookmarks);
    _signatures = await _documentDataRepository.loadSavedSignatures();
    notifyListeners();
  }

  void onDocumentReady(int pageCount) {
    _totalPages = pageCount;
    _currentPage = _currentPage.clamp(1, pageCount > 0 ? pageCount : 1);
    _libraryRepository.updateReadingProgress(
      filePath,
      lastPage: _currentPage,
      pageCount: _totalPages,
    );
    notifyListeners();
  }

  void onPageChanged(int pageNumber) {
    if (_currentPage == pageNumber) return;
    _currentPage = pageNumber;
    if (_totalPages > 0) {
      _libraryRepository.updateReadingProgress(
        filePath,
        lastPage: _currentPage,
        pageCount: _totalPages,
      );
    }
    notifyListeners();
  }

  void setActiveTool(ReaderTool tool, {SavedSignature? signature}) {
    _activeTool = tool;
    _selectedAnnotationId = null;
    if (signature != null) {
      _pendingSignature = signature;
    }
    if ((tool == ReaderTool.freehandInk ||
            tool == ReaderTool.shapeRect ||
            tool == ReaderTool.shapeCircle ||
            tool == ReaderTool.shapeArrow) &&
        _activeColor == const Color(0xFFFACC15) &&
        _opacity == 1.0) {
      _activeColor = const Color(0xFFD32F2F);
    } else if (tool == ReaderTool.formText) {
      _activeColor = const Color(0xFF0F172A);
      _opacity = 1.0;
    } else if (tool == ReaderTool.stickyNote) {
      _activeColor = const Color(0xFFFDE047);
      _opacity = 1.0;
    }
    notifyListeners();
  }

  void setActiveColor(Color color) {
    _activeColor = color;
    notifyListeners();
  }

  void setStrokeWidth(double width) {
    _strokeWidth = width;
    notifyListeners();
  }

  void setOpacity(double value) {
    _opacity = value.clamp(0.15, 1.0);
    notifyListeners();
  }

  void setFontSize(double size) {
    _fontSize = size;
    notifyListeners();
  }

  void selectAnnotation(String? id) {
    if (_selectedAnnotationId == id) return;
    _selectedAnnotationId = id;
    notifyListeners();
  }

  Future<void> setScrollMode(ReaderScrollMode mode) async {
    _preferences = _preferences.copyWith(scrollMode: mode);
    await _settingsRepository.savePreferences(_preferences);
    notifyListeners();
  }

  Future<void> setColorMode(ReaderColorMode mode) async {
    _preferences = _preferences.copyWith(colorMode: mode);
    await _settingsRepository.savePreferences(_preferences);
    notifyListeners();
  }

  Future<void> setKeepScreenOn(bool value) async {
    _preferences = _preferences.copyWith(keepScreenOn: value);
    await _settingsRepository.savePreferences(_preferences);
    notifyListeners();
  }

  Future<void> setOrientationLock(ReaderOrientationLock lock) async {
    _preferences = _preferences.copyWith(orientationLock: lock);
    await _settingsRepository.savePreferences(_preferences);
    notifyListeners();
  }

  Future<void> setTtsRate(double rate) async {
    _preferences = _preferences.copyWith(ttsRate: rate);
    await _settingsRepository.savePreferences(_preferences);
    notifyListeners();
  }

  Future<void> addAnnotation(PdfAnnotation annotation) async {
    _annotations.add(annotation);
    if (annotation.type == AnnotationType.signature) {
      _selectedAnnotationId = annotation.id;
      _activeTool = ReaderTool.panAndSelect;
    }
    await _persistDocumentData();
    notifyListeners();
  }

  Future<void> updateAnnotation(PdfAnnotation updated) async {
    final idx = _annotations.indexWhere((a) => a.id == updated.id);
    if (idx < 0) return;
    _annotations[idx] = updated;
    await _persistDocumentData();
    notifyListeners();
  }

  Future<void> deleteAnnotation(String id) async {
    _annotations.removeWhere((a) => a.id == id);
    if (_selectedAnnotationId == id) {
      _selectedAnnotationId = null;
    }
    await _persistDocumentData();
    notifyListeners();
  }

  Future<void> undoLastAnnotation() async {
    if (_annotations.isEmpty) return;
    final removed = _annotations.removeLast();
    if (_selectedAnnotationId == removed.id) {
      _selectedAnnotationId = null;
    }
    await _persistDocumentData();
    notifyListeners();
  }

  Future<void> toggleCurrentPageBookmark({String? customLabel}) async {
    final existingIdx = _bookmarks.indexWhere(
      (b) => b.pageNumber == _currentPage,
    );
    if (existingIdx >= 0) {
      _bookmarks.removeAt(existingIdx);
    } else {
      _bookmarks.add(
        PdfBookmark(
          id: 'bm_${DateTime.now().microsecondsSinceEpoch}',
          pageNumber: _currentPage,
          label: customLabel?.trim().isNotEmpty == true
              ? customLabel!.trim()
              : 'Página $_currentPage',
          createdAt: DateTime.now(),
        ),
      );
      _bookmarks.sort((a, b) => a.pageNumber.compareTo(b.pageNumber));
    }
    await _persistDocumentData();
    notifyListeners();
  }

  Future<void> removeBookmark(String id) async {
    _bookmarks.removeWhere((b) => b.id == id);
    await _persistDocumentData();
    notifyListeners();
  }

  Future<void> saveNewSignature(SavedSignature signature) async {
    _signatures = await _documentDataRepository.addSignature(signature);
    _pendingSignature = signature;
    notifyListeners();
  }

  Future<File> exportFlattenedCopy({required String outputBaseName}) async {
    _isExporting = true;
    notifyListeners();
    try {
      final outDir = await _libraryRepository.getOutputDirectory();
      final exported = await _pdfService.exportFlattenedPdf(
        sourcePath: filePath,
        annotations: _annotations,
        outputDir: outDir,
        outputBaseName: outputBaseName,
      );
      await _libraryRepository.registerOpenedFile(exported.path);
      return exported;
    } finally {
      _isExporting = false;
      notifyListeners();
    }
  }

  Future<void> _persistDocumentData() async {
    await _documentDataRepository.saveDocumentData(
      filePath,
      annotations: _annotations,
      bookmarks: _bookmarks,
    );
  }
}

import 'package:flutter/material.dart';

import 'app.dart';
import 'data/repositories/document_data_repository.dart';
import 'data/repositories/library_repository.dart';
import 'data/repositories/settings_repository.dart';
import 'data/services/intent_service.dart';
import 'data/services/local_storage_service.dart';
import 'data/services/pdf_manipulation_service.dart';
import 'ui/features/home/view_models/home_view_model.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final storageService = LocalStorageService();
  final pdfService = PdfManipulationService();
  final intentService = IntentService();

  final libraryRepository = LibraryRepository(
    storageService: storageService,
    pdfService: pdfService,
  );
  final documentDataRepository = DocumentDataRepository(
    storageService: storageService,
  );
  final settingsRepository = SettingsRepository(storageService: storageService);

  final homeViewModel = HomeViewModel(
    libraryRepository: libraryRepository,
    documentDataRepository: documentDataRepository,
    settingsRepository: settingsRepository,
  );

  runApp(
    PdfGoApp(
      homeViewModel: homeViewModel,
      libraryRepository: libraryRepository,
      documentDataRepository: documentDataRepository,
      settingsRepository: settingsRepository,
      pdfService: pdfService,
      intentService: intentService,
    ),
  );
}

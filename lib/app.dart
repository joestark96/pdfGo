import 'package:flutter/material.dart';

import 'data/repositories/document_data_repository.dart';
import 'data/repositories/library_repository.dart';
import 'data/repositories/settings_repository.dart';
import 'data/services/intent_service.dart';
import 'data/services/pdf_manipulation_service.dart';
import 'ui/core/app_theme.dart';
import 'ui/features/home/view_models/home_view_model.dart';
import 'ui/features/home/views/home_screen.dart';

class PdfGoApp extends StatelessWidget {
  const PdfGoApp({
    super.key,
    required this.homeViewModel,
    required this.libraryRepository,
    required this.documentDataRepository,
    required this.settingsRepository,
    required this.pdfService,
    required this.intentService,
  });

  final HomeViewModel homeViewModel;
  final LibraryRepository libraryRepository;
  final DocumentDataRepository documentDataRepository;
  final SettingsRepository settingsRepository;
  final PdfManipulationService pdfService;
  final IntentService intentService;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: homeViewModel,
      builder: (context, _) {
        return MaterialApp(
          title: 'pdfGo!',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: homeViewModel.preferences.themeMode,
          home: HomeScreen(
            viewModel: homeViewModel,
            libraryRepository: libraryRepository,
            documentDataRepository: documentDataRepository,
            settingsRepository: settingsRepository,
            pdfService: pdfService,
            intentService: intentService,
          ),
        );
      },
    );
  }
}

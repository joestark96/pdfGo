import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:libre_pdf/app.dart';
import 'package:libre_pdf/data/repositories/document_data_repository.dart';
import 'package:libre_pdf/data/repositories/library_repository.dart';
import 'package:libre_pdf/data/repositories/settings_repository.dart';
import 'package:libre_pdf/data/services/intent_service.dart';
import 'package:libre_pdf/data/services/local_storage_service.dart';
import 'package:libre_pdf/data/services/music_playback_service.dart';
import 'package:libre_pdf/data/services/musicxml_parser.dart';
import 'package:libre_pdf/data/services/pdf_manipulation_service.dart';
import 'package:libre_pdf/data/services/pdf_to_musicxml_service.dart';
import 'package:libre_pdf/domain/models/pdf_annotation.dart';
import 'package:libre_pdf/domain/models/pdf_book_entry.dart';
import 'package:libre_pdf/domain/models/pdf_bookmark.dart';
import 'package:libre_pdf/ui/features/home/view_models/home_view_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('PdfManipulationService.parsePageRanges', () {
    test(
      'parses single pages, ranges, and open-ended ranges without duplicates',
      () {
        final pages = PdfManipulationService.parsePageRanges(
          '1-3, 2, 5, 8-',
          10,
        );
        expect(pages, equals([1, 2, 3, 5, 8, 9, 10]));
      },
    );

    test('throws FormatException on out-of-range or inverted ranges', () {
      expect(
        () => PdfManipulationService.parsePageRanges('0-2', 5),
        throwsFormatException,
      );
      expect(
        () => PdfManipulationService.parsePageRanges('4-2', 5),
        throwsFormatException,
      );
      expect(
        () => PdfManipulationService.parsePageRanges('1-9', 5),
        throwsFormatException,
      );
      expect(
        () => PdfManipulationService.parsePageRanges('   ', 5),
        throwsFormatException,
      );
    });
  });

  group('Domain models & persistence', () {
    late Directory tempDir;
    late LocalStorageService storage;
    late DocumentDataRepository docRepo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({'pdfgo_seeded_sample_v1': true});
      final prefs = await SharedPreferences.getInstance();
      tempDir = await Directory.systemTemp.createTemp('pdfgo_test_');
      storage = LocalStorageService(
        sharedPreferences: prefs,
        supportDir: tempDir,
      );
      docRepo = DocumentDataRepository(storageService: storage);
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('round-trips annotations and bookmarks for a PDF path', () async {
      final samplePdfPath =
          '${tempDir.path}${Platform.pathSeparator}contrato.pdf';
      final annotation = PdfAnnotation(
        id: 'ann_1',
        pageNumber: 2,
        type: AnnotationType.highlight,
        colorValue: 0xFFFACC15,
        createdAt: DateTime(2026, 12, 3),
        rects: const [
          NormalizedRect(left: 0.1, top: 0.2, right: 0.6, bottom: 0.24),
        ],
        text: 'Cláusula importante',
      );
      final bookmark = PdfBookmark(
        id: 'bm_1',
        pageNumber: 2,
        label: 'Firma de contrato',
        createdAt: DateTime(2026, 12, 3),
      );

      await docRepo.saveDocumentData(
        samplePdfPath,
        annotations: [annotation],
        bookmarks: [bookmark],
      );

      final loaded = await docRepo.loadDocumentData(samplePdfPath);
      expect(loaded.annotations, hasLength(1));
      expect(loaded.annotations.first.text, equals('Cláusula importante'));
      expect(loaded.annotations.first.type, equals(AnnotationType.highlight));
      expect(
        loaded.annotations.first.rects.first.toRect(const Size(100, 200)),
        equals(const Rect.fromLTRB(10, 40, 60, 48)),
      );
      expect(loaded.bookmarks, hasLength(1));
      expect(loaded.bookmarks.first.label, equals('Firma de contrato'));
    });

    test('PdfBookEntry calculates reading progress accurately', () {
      final entry = PdfBookEntry(
        path: '/storage/emulated/0/Download/manual.pdf',
        title: 'manual.pdf',
        sizeBytes: 204800,
        lastOpenedAt: DateTime(2026, 12, 3),
        pageCount: 10,
        lastPage: 4,
      );
      expect(entry.readingProgress, closeTo(0.4, 0.0001));
      final restored = PdfBookEntry.fromJson(entry.toJson());
      expect(restored.title, equals('manual.pdf'));
      expect(restored.lastPage, equals(4));
    });
  });

  testWidgets('PdfGoApp renders branding and bottom navigation tabs', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'pdfgo_seeded_sample_v1': true});
    final prefs = await SharedPreferences.getInstance();
    final tempDir = Directory.systemTemp.createTempSync('pdfgo_widget_');
    const pathProviderChannel = MethodChannel(
      'plugins.flutter.io/path_provider',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pathProviderChannel,
          (_) async => tempDir.path,
        );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null);
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    final storage = LocalStorageService(
      sharedPreferences: prefs,
      supportDir: tempDir,
    );
    final pdfService = PdfManipulationService();
    final libraryRepo = LibraryRepository(
      storageService: storage,
      pdfService: pdfService,
    );
    final docRepo = DocumentDataRepository(storageService: storage);
    final settingsRepo = SettingsRepository(storageService: storage);
    final homeVm = HomeViewModel(
      libraryRepository: libraryRepo,
      documentDataRepository: docRepo,
      settingsRepository: settingsRepo,
    );

    await tester.runAsync(() => homeVm.initialize());
    await tester.pumpWidget(
      PdfGoApp(
        homeViewModel: homeVm,
        libraryRepository: libraryRepo,
        documentDataRepository: docRepo,
        settingsRepository: settingsRepo,
        pdfService: pdfService,
        intentService: IntentService(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('pdfGo!'), findsOneWidget);
    expect(find.text('Recientes'), findsOneWidget);
    expect(find.text('Favoritos'), findsOneWidget);
    expect(find.text('Archivos'), findsOneWidget);
    expect(find.text('Herramientas'), findsOneWidget);

    await tester.tap(find.text('Herramientas'));
    await tester.pumpAndSettle();

    expect(find.text('Escáner / Fotos a PDF'), findsOneWidget);
    expect(find.text('Unir PDFs'), findsOneWidget);
    expect(find.text('Dividir / Extraer'), findsOneWidget);
    expect(find.text('Organizar y Rotar'), findsOneWidget);
    await tester.drag(find.text('Unir PDFs'), const Offset(0, -350));
    await tester.pumpAndSettle();
    expect(find.text('Comprimir PDF'), findsOneWidget);
    expect(find.text('Marca de agua'), findsOneWidget);
    await tester.drag(find.text('Comprimir PDF'), const Offset(0, -360));
    await tester.pumpAndSettle();
    expect(find.text('Partituras y MusicXML (Beta)'), findsOneWidget);
    expect(find.text('PDF a MusicXML (Beta)'), findsOneWidget);
    expect(find.text('Mis Firmas'), findsOneWidget);
  });

  test('MusicXmlParser parses basic score-partwise XML cleanly', () {
    const sampleXml = '''
<score-partwise version="3.1">
  <work><work-title>Vals de prueba</work-title></work>
  <identification><creator type="composer">J. Martinez</creator></identification>
  <part-list>
    <score-part id="P1"><part-name>Piano</part-name></score-part>
  </part-list>
  <part id="P1">
    <measure number="1">
      <attributes>
        <key><fifths>1</fifths></key>
        <time><beats>3</beats><beat-type>4</beat-type></time>
        <clef><sign>G</sign><line>2</line></clef>
      </attributes>
      <sound tempo="120"/>
      <harmony><root><root-step>G</root-step></root><kind>major</kind></harmony>
      <note><pitch><step>G</step><octave>4</octave></pitch><type>quarter</type></note>
      <note><rest/><type>half</type></note>
    </measure>
  </part>
</score-partwise>
''';
    final score = const MusicXmlParser().parseXmlString(sampleXml);
    expect(score.title, equals('Vals de prueba'));
    expect(score.composer, equals('J. Martinez'));
    expect(score.initialTempo, equals(120));
    expect(score.parts, hasLength(1));
    final measure = score.parts.first.measures.first;
    expect(measure.fifths, equals(1));
    expect(measure.beats, equals(3));
    expect(measure.beatType, equals(4));
    expect(measure.harmonies.first.label, equals('G'));
    expect(measure.notes, hasLength(2));
    expect(measure.notes.first.step, equals('G'));
    expect(measure.notes.last.isRest, isTrue);
  });

  test(
    'MusicPlaybackService computes accurate note frequencies and durations',
    () {
      expect(
        MusicPlaybackService.noteToFrequency('A', 0, 4),
        closeTo(440.0, 0.01),
      );
      expect(
        MusicPlaybackService.noteToFrequency('C', 0, 4),
        closeTo(261.63, 0.05),
      );
      expect(
        MusicPlaybackService.noteDurationMs('quarter', 0, 120),
        equals(500),
      );
      expect(
        MusicPlaybackService.noteDurationMs('quarter', 1, 120),
        equals(750),
      );
    },
  );

  test('PdfToMusicXmlService detects 5-line staff and noteheads', () {
    final canvas = img.Image(width: 400, height: 180);
    img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
    final black = img.ColorRgb8(0, 0, 0);

    // Draw 5 staff lines spaced 12px apart starting at y=50.
    for (var l = 0; l < 5; l++) {
      final y = 50 + l * 12;
      img.drawLine(canvas, x1: 20, y1: y, x2: 380, y2: y, color: black);
    }
    // Draw two filled noteheads (on F5 line y=50 and B4 middle line y=74).
    img.fillCircle(canvas, x: 140, y: 50, radius: 5, color: black);
    img.fillCircle(canvas, x: 220, y: 74, radius: 5, color: black);

    const omr = PdfToMusicXmlService();
    final measures = omr.analyzePageImage(canvas, clefSign: 'G');
    expect(measures, isNotEmpty);
    final notes = measures.expand((m) => m.notes).toList();
    expect(notes.length, greaterThanOrEqualTo(2));
    expect(notes.first.step, equals('F'));
    expect(notes.first.octave, equals(5));

    final xml = omr.buildMusicXmlString(
      title: 'Test OMR',
      bpm: 100,
      clefSign: 'G',
      measures: measures,
    );
    final parsed = const MusicXmlParser().parseXmlString(xml);
    expect(parsed.title, equals('Test OMR'));
    expect(parsed.initialTempo, equals(100));
    expect(parsed.parts.first.measures, isNotEmpty);
  });
}

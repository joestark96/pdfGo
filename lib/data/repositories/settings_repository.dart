import '../../domain/models/reader_preferences.dart';
import '../services/local_storage_service.dart';

class SettingsRepository {
  SettingsRepository({required this._storageService});

  final LocalStorageService _storageService;

  ReaderPreferences? _cached;

  Future<ReaderPreferences> loadPreferences() async {
    if (_cached != null) return _cached!;
    final raw = await _storageService.loadPreferencesRaw();
    _cached = raw != null
        ? ReaderPreferences.fromJson(raw)
        : const ReaderPreferences();
    return _cached!;
  }

  Future<void> savePreferences(ReaderPreferences prefs) async {
    _cached = prefs;
    await _storageService.savePreferencesRaw(prefs.toJson());
  }
}

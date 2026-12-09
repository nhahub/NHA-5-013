import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/constants/app_assets.dart';
import '../data/models/crop_prediction_result.dart';
import '../data/models/soil_input_model.dart';
import '../data/static_data/crops_database.dart';
import 'agrismart_random_forest_engine.dart';

/// Top-level parser function compatible with [compute] for off-UI-isolate JSON decoding.
AgrismartRandomForestEngine _parseAgrismartEngine(String jsonString) {
  return AgrismartRandomForestEngine.fromJsonString(jsonString);
}

/// User-facing Arabic validation exception thrown when soil/climate inputs
/// fall outside the approved AgriSmart model bounds.
/// [toString] intentionally returns only the clean Arabic message with no
/// internal class names or stack traces.
class SoilValidationException implements Exception {
  final String message;

  const SoilValidationException(this.message);

  @override
  String toString() => message;
}

class SoilPredictionService {
  static final Map<String, AgrismartRandomForestEngine> _sharedEngines = {};
  static final Map<String, Future<AgrismartRandomForestEngine>> _sharedFutures = {};

  static const Map<String, String> _arabicFeatureNames = <String, String>{
    'N': 'النيتروجين (N)',
    'P': 'الفوسفور (P)',
    'K': 'البوتاسيوم (K)',
    'temperature': 'درجة الحرارة',
    'humidity': 'الرطوبة الجوية',
    'ph': 'درجة الحموضة (pH)',
    'rainfall': 'معدل الأمطار',
  };

  final Future<String> Function(String) _assetLoader;
  final String _assetPath;
  final bool _useSharedCache;
  final bool _useBackgroundParse;
  AgrismartRandomForestEngine? _engine;
  Future<AgrismartRandomForestEngine>? _engineFuture;

  SoilPredictionService({
    AgrismartRandomForestEngine? engine,
    Future<String> Function(String)? assetLoader,
    String assetPath = AppAssets.agrismartRandomForestModel,
    bool? useSharedCache,
    bool useBackgroundParse = true,
  })  : _engine = engine,
        _assetLoader = assetLoader ?? rootBundle.loadString,
        _assetPath = assetPath,
        _useSharedCache = useSharedCache ?? (engine == null && assetLoader == null),
        _useBackgroundParse = useBackgroundParse;

  /// Clears the shared in-memory model cache. Intended for test isolation.
  @visibleForTesting
  static void clearSharedCache() {
    _sharedEngines.clear();
    _sharedFutures.clear();
  }

  /// Translates [AgrismartValidationException] into a clear, user-friendly
  /// Arabic message without exposing internal class names or stack traces.
  static String formatValidationErrorArabic(AgrismartValidationException error) {
    final List<String> translated = <String>[];
    final rangeRegex = RegExp(
      r"Feature '([^']+)' = .*? outside the valid range \[([^,]+), ([^\]]+)\]",
    );
    final missingRegex = RegExp(r"Missing required feature '([^']+)'");
    final finiteRegex = RegExp(r"Feature '([^']+)' must be a finite number");

    for (final raw in error.errors) {
      final rangeMatch = rangeRegex.firstMatch(raw);
      if (rangeMatch != null) {
        final key = rangeMatch.group(1)!;
        final minVal = _cleanNumericBound(rangeMatch.group(2)!);
        final maxVal = _cleanNumericBound(rangeMatch.group(3)!);
        final arabicName = _arabicFeatureNames[key] ?? key;
        translated.add(
          'قيمة $arabicName خارج النطاق المسموح (من $minVal إلى $maxVal).',
        );
        continue;
      }

      final missingMatch = missingRegex.firstMatch(raw);
      if (missingMatch != null) {
        final key = missingMatch.group(1)!;
        final arabicName = _arabicFeatureNames[key] ?? key;
        translated.add('يرجى إدخال قيمة $arabicName.');
        continue;
      }

      final finiteMatch = finiteRegex.firstMatch(raw);
      if (finiteMatch != null) {
        final key = finiteMatch.group(1)!;
        final arabicName = _arabicFeatureNames[key] ?? key;
        translated.add('يرجى إدخال رقم صحيح لقيمة $arabicName.');
        continue;
      }

      translated.add('يرجى مراجعة القيم المدخلة والتأكد من أنها ضمن النطاق الصحيح.');
    }

    return translated.isEmpty
        ? 'يرجى مراجعة القيم المدخلة والتأكد من أنها ضمن النطاق الصحيح.'
        : translated.join(' ');
  }

  static String _cleanNumericBound(String raw) {
    final parsed = double.tryParse(raw.trim());
    if (parsed == null) return raw.trim();
    return parsed == parsed.roundToDouble()
        ? parsed.toInt().toString()
        : parsed.toString();
  }

  Future<AgrismartRandomForestEngine> _loadAndParse() async {
    final jsonString = await _assetLoader(_assetPath);
    if (_useBackgroundParse) {
      return compute(_parseAgrismartEngine, jsonString);
    }
    return _parseAgrismartEngine(jsonString);
  }

  Future<AgrismartRandomForestEngine> _getEngine() {
    if (_engine != null) {
      return Future<AgrismartRandomForestEngine>.value(_engine!);
    }

    if (_useSharedCache) {
      final cached = _sharedEngines[_assetPath];
      if (cached != null) {
        _engine = cached;
        return Future<AgrismartRandomForestEngine>.value(cached);
      }

      final inFlight = _sharedFutures[_assetPath];
      if (inFlight != null) {
        return inFlight;
      }

      final loadFuture = _loadAndParse().then((loaded) {
        _sharedEngines[_assetPath] = loaded;
        _sharedFutures.remove(_assetPath);
        _engine = loaded;
        return loaded;
      }).catchError((Object err, StackTrace st) {
        // Clear failed Future so subsequent calls can retry cleanly.
        _sharedFutures.remove(_assetPath);
        _engineFuture = null;
        Error.throwWithStackTrace(err, st);
      });

      _sharedFutures[_assetPath] = loadFuture;
      return loadFuture;
    }

    _engineFuture ??= _loadAndParse().then((loaded) {
      _engine = loaded;
      return loaded;
    }).catchError((Object err, StackTrace st) {
      // Clear failed Future so subsequent calls can retry cleanly.
      _engineFuture = null;
      Error.throwWithStackTrace(err, st);
    });

    return _engineFuture!;
  }

  /// Predicts the best crop given soil & climate inputs using the offline
  /// pure-Dart AgriSmart Random Forest engine (200 trees, StandardScaler, 22 classes).
  Future<CropPredictionResult> predictCrop(SoilInput input) async {
    try {
      final engine = await _getEngine();
      final featuresMap = input.toFeaturesMap();
      final prediction = engine.predict(featuresMap);
      final rawPredictions = prediction.rankedPercentages;

      if (rawPredictions.isEmpty) {
        throw const SoilValidationException(
          'لم يتمكن النموذج من استخراج التنبؤات. يرجى مراجعة القيم المدخلة.',
        );
      }

      final List<CropPredictionItem> predictionItems = [];
      rawPredictions.forEach((cropKey, confidence) {
        final arabicName = CropsDatabase.getArabicName(cropKey);
        predictionItems.add(CropPredictionItem(
          cropKey: cropKey,
          arabicName: arabicName,
          confidence: confidence,
        ));
      });

      return CropPredictionResult(
        topCrop: predictionItems.first,
        allPredictions: predictionItems,
        rawProbabilities: rawPredictions,
      );
    } on AgrismartValidationException catch (e) {
      throw SoilValidationException(formatValidationErrorArabic(e));
    } on SoilValidationException {
      rethrow;
    } catch (_) {
      throw const SoilValidationException(
        'تعذر تحميل نموذج التنبؤ أو تحليل البيانات حالياً. يرجى المحاولة مرة أخرى.',
      );
    }
  }
}

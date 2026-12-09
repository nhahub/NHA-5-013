import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:agrihelper/data/models/soil_input_model.dart';
import 'package:agrihelper/data/static_data/crops_database.dart';
import 'package:agrihelper/screens/soil_analysis/prediction_result_screen.dart';
import 'package:agrihelper/services/soil_prediction_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SoilPredictionService.clearSharedCache();
  });

  group('Soil Prediction & Crops Database Tests', () {
    test('Crops Database contains all 22 required crops with complete data', () {
      expect(CropsDatabase.crops.length, 22);

      for (final crop in CropsDatabase.getAllCrops()) {
        expect(crop.key.isNotEmpty, true);
        expect(crop.arabicName.isNotEmpty, true);
        expect(crop.suitableSoil.isNotEmpty, true);
        expect(crop.waterRequirements.isNotEmpty, true);
        expect(crop.idealTemperature.isNotEmpty, true);
        expect(crop.growingSeason.isNotEmpty, true);
        expect(crop.careTips.isNotEmpty, true);
      }
    });

    test('SoilInput model correctly converts to feature map with 7 keys', () {
      const input = SoilInput(
        nitrogen: 90.0,
        phosphorus: 42.0,
        potassium: 43.0,
        temperature: 20.87,
        humidity: 82.0,
        ph: 6.5,
        rainfall: 202.93,
      );

      final map = input.toFeaturesMap();
      expect(map.length, 7);
      expect(map['nitrogen'], 90.0);
      expect(map['phosphorus'], 42.0);
      expect(map['potassium'], 43.0);
      expect(map['temperature'], 20.87);
      expect(map['humidity'], 82.0);
      expect(map['ph'], 6.5);
      expect(map['rainfall'], 202.93);
    });
  });

  group('SoilPredictionService — AgriSmart Random Forest Integration & Hardening', () {
    const sampleInput = SoilInput(
      nitrogen: 90.0,
      phosphorus: 42.0,
      potassium: 43.0,
      temperature: 24.5,
      humidity: 72.0,
      ph: 6.5,
      rainfall: 180.0,
    );

    test('Loads model asset via rootBundle and returns all 22 probabilities and Top-5', () async {
      final service = SoilPredictionService();
      final result = await service.predictCrop(sampleInput);

      // Verify full 22-class output contract
      expect(result.allPredictions.length, 22);
      expect(result.rawProbabilities.length, 22);
      expect(result.alternativeCrops.length, 4);

      // Verify percentage scale (0-100%) and sum == 100%
      expect(result.topCrop.confidence, greaterThan(0.0));
      expect(result.topCrop.confidence, lessThanOrEqualTo(100.0));
      final totalPct = result.rawProbabilities.values.reduce((a, b) => a + b);
      expect(totalPct, closeTo(100.0, 1e-4));

      // Verify descending order and Arabic name resolution
      for (int i = 0; i < result.allPredictions.length - 1; i++) {
        expect(
          result.allPredictions[i].confidence,
          greaterThanOrEqualTo(result.allPredictions[i + 1].confidence),
        );
      }
      expect(result.topCrop.arabicName, equals(CropsDatabase.getArabicName(result.topCrop.cropKey)));

      // Verify exact parity against Python reference fixture for the kouza sample preset
      final fixtureFile = File('test/fixtures/agrismart_parity_vectors.json');
      final fixture = jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
      final cases = fixture['cases'] as List<dynamic>;
      final presetCase = cases.firstWhere(
        (c) => (c as Map<String, dynamic>)['id'] == 'boundary_kouza_sample_preset',
      ) as Map<String, dynamic>;
      final expectedTop5 = (presetCase['top5_classes'] as List<dynamic>).cast<String>();
      final expectedConfPct = (presetCase['predicted_confidence'] as num).toDouble() * 100.0;

      expect(result.topCrop.cropKey, equals(presetCase['predicted_class']));
      expect(result.topCrop.confidence, closeTo(expectedConfPct, 1e-4));
      final actualTop5 = [
        result.topCrop.cropKey,
        ...result.alternativeCrops.map((e) => e.cropKey),
      ];
      expect(actualTop5, equals(expectedTop5));
    });

    test('Clears failed Future on load error and succeeds on retry', () async {
      final validJson = File('assets/models/agrismart_random_forest.json').readAsStringSync();
      int attempts = 0;
      final service = SoilPredictionService(
        useSharedCache: false,
        useBackgroundParse: false,
        assetLoader: (_) async {
          attempts++;
          if (attempts == 1) {
            throw StateError('Simulated transient asset load failure');
          }
          return validJson;
        },
      );

      // First call fails with user-friendly Arabic error (no raw class name)
      await expectLater(
        service.predictCrop(sampleInput),
        throwsA(
          isA<SoilValidationException>().having(
            (e) => e.toString(),
            'clean Arabic message',
            allOf(
              contains('تعذر تحميل نموذج التنبؤ'),
              isNot(contains('StateError')),
              isNot(contains('Exception')),
            ),
          ),
        ),
      );
      expect(attempts, 1);

      // Second call retries and succeeds cleanly
      final result = await service.predictCrop(sampleInput);
      expect(attempts, 2);
      expect(result.allPredictions.length, 22);
      expect(result.alternativeCrops.length, 4);
    });

    test('Shares parsed engine across separate SoilPredictionService instances', () async {
      final validJson = File('assets/models/agrismart_random_forest.json').readAsStringSync();
      int loadCalls = 0;
      Future<String> countingLoader(String _) async {
        loadCalls++;
        return validJson;
      }

      final serviceA = SoilPredictionService(
        assetLoader: countingLoader,
        useSharedCache: true,
        useBackgroundParse: false,
      );
      final serviceB = SoilPredictionService(
        assetLoader: countingLoader,
        useSharedCache: true,
        useBackgroundParse: false,
      );

      final resA = await serviceA.predictCrop(sampleInput);
      final resB = await serviceB.predictCrop(sampleInput);

      expect(loadCalls, 1, reason: 'Shared cache must parse the 837 KB JSON only once');
      expect(resA.topCrop.cropKey, equals(resB.topCrop.cropKey));
      expect(resA.topCrop.confidence, closeTo(resB.topCrop.confidence, 1e-12));
    });

    test('Accepts exact approved lower and upper range boundaries', () async {
      final service = SoilPredictionService();
      const minBoundary = SoilInput(
        nitrogen: 0.0,
        phosphorus: 0.0,
        potassium: 0.0,
        temperature: -5.0,
        humidity: 0.0,
        ph: 0.0,
        rainfall: 0.0,
      );
      const maxBoundary = SoilInput(
        nitrogen: 150.0,
        phosphorus: 150.0,
        potassium: 210.0,
        temperature: 55.0,
        humidity: 100.0,
        ph: 14.0,
        rainfall: 4000.0,
      );

      final minRes = await service.predictCrop(minBoundary);
      final maxRes = await service.predictCrop(maxBoundary);

      expect(minRes.allPredictions.length, 22);
      expect(maxRes.allPredictions.length, 22);
      expect(minRes.rawProbabilities.values.reduce((a, b) => a + b), closeTo(100.0, 1e-4));
      expect(maxRes.rawProbabilities.values.reduce((a, b) => a + b), closeTo(100.0, 1e-4));
    });

    test('Rejects out-of-range inputs with clean Arabic messages and no raw class names', () async {
      final service = SoilPredictionService();
      const invalidCases = <({SoilInput input, String expectedArabicFeature})>[
        (
          input: SoilInput(
            nitrogen: 151.0,
            phosphorus: 42.0,
            potassium: 43.0,
            temperature: 24.5,
            humidity: 72.0,
            ph: 6.5,
            rainfall: 180.0,
          ),
          expectedArabicFeature: 'النيتروجين (N)',
        ),
        (
          input: SoilInput(
            nitrogen: 90.0,
            phosphorus: 151.0,
            potassium: 43.0,
            temperature: 24.5,
            humidity: 72.0,
            ph: 6.5,
            rainfall: 180.0,
          ),
          expectedArabicFeature: 'الفوسفور (P)',
        ),
        (
          input: SoilInput(
            nitrogen: 90.0,
            phosphorus: 42.0,
            potassium: 211.0,
            temperature: 24.5,
            humidity: 72.0,
            ph: 6.5,
            rainfall: 180.0,
          ),
          expectedArabicFeature: 'البوتاسيوم (K)',
        ),
        (
          input: SoilInput(
            nitrogen: 90.0,
            phosphorus: 42.0,
            potassium: 43.0,
            temperature: -6.0,
            humidity: 72.0,
            ph: 6.5,
            rainfall: 180.0,
          ),
          expectedArabicFeature: 'درجة الحرارة',
        ),
        (
          input: SoilInput(
            nitrogen: 90.0,
            phosphorus: 42.0,
            potassium: 43.0,
            temperature: 24.5,
            humidity: 101.0,
            ph: 6.5,
            rainfall: 180.0,
          ),
          expectedArabicFeature: 'الرطوبة الجوية',
        ),
        (
          input: SoilInput(
            nitrogen: 90.0,
            phosphorus: 42.0,
            potassium: 43.0,
            temperature: 24.5,
            humidity: 72.0,
            ph: 14.5,
            rainfall: 180.0,
          ),
          expectedArabicFeature: 'درجة الحموضة (pH)',
        ),
        (
          input: SoilInput(
            nitrogen: 90.0,
            phosphorus: 42.0,
            potassium: 43.0,
            temperature: 24.5,
            humidity: 72.0,
            ph: 6.5,
            rainfall: 4001.0,
          ),
          expectedArabicFeature: 'معدل الأمطار',
        ),
      ];

      for (final tc in invalidCases) {
        await expectLater(
          service.predictCrop(tc.input),
          throwsA(
            isA<SoilValidationException>().having(
              (e) => e.toString(),
              'Arabic validation message',
              allOf(
                contains(tc.expectedArabicFeature),
                contains('خارج النطاق المسموح'),
                isNot(contains('AgrismartValidationException')),
                isNot(contains('SoilValidationException')),
              ),
            ),
          ),
        );
      }
    });

    testWidgets('PredictionResultScreen renders SoilPredictionService output with no regressions',
        (WidgetTester tester) async {
      final service = SoilPredictionService();
      final result = await tester.runAsync(() => service.predictCrop(sampleInput));
      expect(result, isNotNull);

      await tester.pumpWidget(
        MaterialApp(
          home: PredictionResultScreen(result: result!, input: sampleInput),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(result.topCrop.arabicName), findsWidgets);
      expect(find.text('${result.topCrop.confidence.toStringAsFixed(1)}%'), findsOneWidget);
      for (final alt in result.alternativeCrops) {
        expect(find.text(alt.arabicName), findsWidgets);
      }
    });
  });
}

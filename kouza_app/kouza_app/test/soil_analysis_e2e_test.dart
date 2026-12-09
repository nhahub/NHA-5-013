import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:agrihelper/core/constants/app_strings.dart';
import 'package:agrihelper/data/models/soil_input_model.dart';
import 'package:agrihelper/data/static_data/crops_database.dart';
import 'package:agrihelper/screens/soil_analysis/prediction_result_screen.dart';
import 'package:agrihelper/screens/soil_analysis/soil_analysis_screen.dart';
import 'package:agrihelper/services/soil_prediction_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SoilPredictionService.clearSharedCache();
  });

  group('Phase 3 End-to-End UI Flow (SoilAnalysisScreen -> PredictionResultScreen)', () {
    testWidgets('Complete UI prediction flow with sample preset, Top-5 parity, and navigation reuse',
        (WidgetTester tester) async {
      // Load expected Python reference result for kouza sample preset
      final fixture = jsonDecode(
        File('test/fixtures/agrismart_parity_vectors.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final presetCase = (fixture['cases'] as List<dynamic>).firstWhere(
        (c) => (c as Map<String, dynamic>)['id'] == 'boundary_kouza_sample_preset',
      ) as Map<String, dynamic>;
      final expectedTopCropKey = presetCase['predicted_class'] as String;
      final expectedConfPct = (presetCase['predicted_confidence'] as num).toDouble() * 100.0;
      final expectedTop5Keys = (presetCase['top5_classes'] as List<dynamic>).cast<String>();

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(home: SoilAnalysisScreen()),
      );
      await tester.pumpAndSettle();

      // 1. Tap the sample preset icon button to populate all 7 fields
      await tester.tap(find.byIcon(Icons.auto_fix_high));
      await tester.pumpAndSettle();

      // 2. Locate the Analyze button
      final analyzeBtn = find.text(AppStrings.analyzeButton);
      await tester.ensureVisible(analyzeBtn);
      await tester.pumpAndSettle();

      // Pre-warm shared cache inside runAsync so rootBundle/compute complete cleanly in testWidgets
      await tester.runAsync(() async {
        final prewarm = SoilPredictionService();
        await prewarm.predictCrop(
          const SoilInput(
            nitrogen: 90,
            phosphorus: 42,
            potassium: 43,
            temperature: 24.5,
            humidity: 72,
            ph: 6.5,
            rainfall: 180,
          ),
        );
      });

      await tester.tap(analyzeBtn);
      // Advance past the 600ms realistic delay in SoilAnalysisScreen._submitAnalysis()
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();

      // 3. Verify navigation to PredictionResultScreen
      expect(find.byType(PredictionResultScreen), findsOneWidget);

      // 4. Verify predicted crop Arabic name, confidence %, and all 4 Top-5 alternatives
      final expectedTopArabic = CropsDatabase.getArabicName(expectedTopCropKey);
      expect(find.text(expectedTopArabic), findsWidgets);
      expect(find.text('${expectedConfPct.toStringAsFixed(1)}%'), findsOneWidget);
      for (final altKey in expectedTop5Keys.skip(1)) {
        final altArabic = CropsDatabase.getArabicName(altKey);
        expect(find.text(altArabic), findsWidgets, reason: 'Missing Top-5 alternative $altKey');
      }

      // 5. Navigate back to SoilAnalysisScreen and verify re-submission uses cached engine smoothly
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(find.byType(SoilAnalysisScreen), findsOneWidget);

      await tester.ensureVisible(analyzeBtn);
      await tester.tap(analyzeBtn);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(find.byType(PredictionResultScreen), findsOneWidget);
      expect(find.text(expectedTopArabic), findsWidgets);
    });

    testWidgets('Rejects out-of-range inputs in SoilAnalysisScreen UI with Arabic validation messages',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(home: SoilAnalysisScreen()),
      );
      await tester.pumpAndSettle();

      // Populate valid sample values first
      await tester.tap(find.byIcon(Icons.auto_fix_high));
      await tester.pumpAndSettle();

      // Enter out-of-range Nitrogen (151 > max 150) and Potassium (211 > max 210)
      final textFields = find.byType(TextFormField);
      expect(textFields, findsNWidgets(7));

      await tester.enterText(textFields.at(0), '151'); // N
      await tester.enterText(textFields.at(2), '211'); // K
      await tester.pumpAndSettle();

      final analyzeBtn = find.text(AppStrings.analyzeButton);
      await tester.ensureVisible(analyzeBtn);
      await tester.tap(analyzeBtn);
      await tester.pumpAndSettle();

      // Must NOT navigate to PredictionResultScreen
      expect(find.byType(PredictionResultScreen), findsNothing);
      expect(find.byType(SoilAnalysisScreen), findsOneWidget);

      // Must display Arabic validation errors from CustomSoilTextField & SnackBar
      expect(find.textContaining('القيمة لا يمكن أن تزيد عن 150'), findsOneWidget);
      expect(find.textContaining('القيمة لا يمكن أن تزيد عن 210'), findsOneWidget);
    });
  });
}

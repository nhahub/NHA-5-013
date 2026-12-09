import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:agrihelper/services/agrismart_random_forest_engine.dart';

void main() {
  late AgrismartRandomForestEngine engine;
  late List<dynamic> stressCases;

  setUpAll(() {
    final modelJson =
        File('assets/models/agrismart_random_forest.json').readAsStringSync();
    engine = AgrismartRandomForestEngine.fromJsonString(modelJson);

    final stressJson = jsonDecode(
      File('test/fixtures/agrismart_stress_1000.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    stressCases = stressJson['cases'] as List<dynamic>;
  });

  group('Phase 8 — Dart Engine 1,000-Case Synthetic Stress & Parity Tests', () {
    test('Matches Python predictions on all 1,000 full-range synthetic stress cases', () {
      expect(stressCases.length, 1000);

      double maxConfErr = 0.0;
      int classMismatches = 0;
      int top5Mismatches = 0;

      final sw = Stopwatch()..start();
      for (final raw in stressCases) {
        final c = raw as Map<String, dynamic>;
        final input = (c['raw_input'] as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, (v as num).toDouble()));
        final expectedClass = c['predicted_class'] as String;
        final expectedConf = (c['predicted_confidence'] as num).toDouble();
        final expectedTop5 = (c['top5_classes'] as List<dynamic>).cast<String>();

        final pred = engine.predict(input);

        // All 22 probabilities finite and sum to 100%
        expect(pred.probabilitiesInClassOrder.length, 22);
        expect(pred.rankedPercentages.length, 22);
        final sumPct = pred.rankedPercentages.values.reduce((a, b) => a + b);
        expect(sumPct.isFinite, isTrue);
        expect(sumPct, closeTo(100.0, 1e-4));

        final confErr = (pred.confidence - expectedConf).abs();
        if (confErr > maxConfErr) maxConfErr = confErr;
        if (pred.predictedClass != expectedClass) classMismatches++;
        if (pred.top5Classes.join(',') != expectedTop5.join(',')) top5Mismatches++;

        expect(pred.predictedClass, equals(expectedClass), reason: 'Case ${c['id']}');
        expect(confErr, lessThanOrEqualTo(1e-6), reason: 'Case ${c['id']}');
        expect(pred.top5Classes, equals(expectedTop5), reason: 'Case ${c['id']}');
      }
      sw.stop();

      // ignore: avoid_print
      print('1,000-case Dart stress summary: '
          'classMismatches=$classMismatches, top5Mismatches=$top5Mismatches, '
          'maxConfErr=$maxConfErr, totalTime=${sw.elapsedMilliseconds} ms '
          '(avg ${(sw.elapsedMicroseconds / 1000.0).toStringAsFixed(1)} us/pred)');

      expect(classMismatches, 0);
      expect(top5Mismatches, 0);
      expect(maxConfErr, lessThanOrEqualTo(1e-6));
    });
  });
}

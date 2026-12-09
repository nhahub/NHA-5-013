import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:agrihelper/data/models/soil_input_model.dart';
import 'package:agrihelper/data/static_data/crops_database.dart';
import 'package:agrihelper/services/agrismart_random_forest_engine.dart';

void main() {
  late AgrismartRandomForestEngine engine;
  late Map<String, dynamic> parityFixture;

  setUpAll(() {
    final modelFile = File('assets/models/agrismart_random_forest.json');
    expect(modelFile.existsSync(), isTrue, reason: 'Exported RF JSON asset must exist');
    final swLoad = Stopwatch()..start();
    engine = AgrismartRandomForestEngine.fromJsonString(modelFile.readAsStringSync());
    swLoad.stop();

    final fixtureFile = File('test/fixtures/agrismart_parity_vectors.json');
    expect(fixtureFile.existsSync(), isTrue, reason: 'Python parity fixture JSON must exist');
    parityFixture = jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;

    // ignore: avoid_print
    print('Model load time (Dart): ${swLoad.elapsedMilliseconds} ms '
        '(${engine.treeCount} trees, ${engine.classCount} classes)');
  });

  group('AgriSmart Random Forest Structural & Contract Checks', () {
    test('Preserves exact 7-feature ordering and 22-class alphabetical order', () {
      expect(engine.treeCount, 200);
      expect(engine.classCount, 22);
      expect(
        engine.featureNames,
        equals(const ['N', 'P', 'K', 'temperature', 'humidity', 'ph', 'rainfall']),
      );
      for (final cropKey in engine.classes) {
        expect(
          CropsDatabase.getCrop(cropKey),
          isNotNull,
          reason: 'CropsDatabase must contain profile for $cropKey',
        );
      }
    });

    test('Maps SoilInput.toFeaturesMap() keys identically to AgriSmart feature keys', () {
      const soilInput = SoilInput(
        nitrogen: 90.0,
        phosphorus: 42.0,
        potassium: 43.0,
        temperature: 24.5,
        humidity: 72.0,
        ph: 6.5,
        rainfall: 180.0,
      );
      final fromFlutterKeys = engine.predict(soilInput.toFeaturesMap());
      final fromPythonKeys = engine.predict(const {
        'N': 90.0,
        'P': 42.0,
        'K': 43.0,
        'temperature': 24.5,
        'humidity': 72.0,
        'ph': 6.5,
        'rainfall': 180.0,
      });

      expect(fromFlutterKeys.predictedClass, equals(fromPythonKeys.predictedClass));
      expect(fromFlutterKeys.confidence, closeTo(fromPythonKeys.confidence, 1e-12));
    });
  });

  group('Cross-Runtime Python vs. Dart Parity Tests (500 Cases)', () {
    test('Exact parity on predicted class, top-5 order, scaling, and all 22 probabilities', () {
      final cases = parityFixture['cases'] as List<dynamic>;
      expect(cases.length, greaterThanOrEqualTo(440));

      double maxProbError = 0.0;
      double maxConfError = 0.0;
      double maxScaledError = 0.0;
      int classMismatches = 0;
      int top5Mismatches = 0;

      final swFirst = Stopwatch()..start();
      for (int idx = 0; idx < cases.length; idx++) {
        final c = cases[idx] as Map<String, dynamic>;
        final rawMap = (c['raw_input'] as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, (v as num).toDouble()));
        final expectedScaled = (c['scaled_vector'] as List<dynamic>)
            .map((e) => (e as num).toDouble())
            .toList();
        final expectedClass = c['predicted_class'] as String;
        final expectedConf = (c['predicted_confidence'] as num).toDouble();
        final expectedProbs = (c['probabilities'] as List<dynamic>)
            .map((e) => (e as num).toDouble())
            .toList();
        final expectedTop5 = (c['top5_classes'] as List<dynamic>)
            .map((e) => e.toString())
            .toList();

        final result = engine.predict(rawMap);
        if (idx == 0) {
          swFirst.stop();
        }

        // Verify no NaN / Infinity and probabilities sum to 1.0
        double probSum = 0.0;
        for (int j = 0; j < 22; j++) {
          final p = result.probabilitiesInClassOrder[j];
          expect(p.isFinite, isTrue, reason: 'Case ${c['id']} class $j non-finite');
          probSum += p;
          final err = (p - expectedProbs[j]).abs();
          if (err > maxProbError) maxProbError = err;
          expect(
            err,
            lessThanOrEqualTo(1e-6),
            reason: 'Case ${c['id']} class ${engine.classes[j]} prob diff $err > 1e-6',
          );
        }
        expect(probSum, closeTo(1.0, 1e-6));

        for (int f = 0; f < 7; f++) {
          final sErr = (result.scaledFeatures[f] - expectedScaled[f]).abs();
          if (sErr > maxScaledError) maxScaledError = sErr;
          expect(sErr, lessThanOrEqualTo(1e-6));
        }

        final confErr = (result.confidence - expectedConf).abs();
        if (confErr > maxConfError) maxConfError = confErr;
        expect(confErr, lessThanOrEqualTo(1e-6));

        if (result.predictedClass != expectedClass) classMismatches++;
        expect(result.predictedClass, equals(expectedClass), reason: 'Case ${c['id']}');

        if (result.top5Classes.join(',') != expectedTop5.join(',')) top5Mismatches++;
        expect(result.top5Classes, equals(expectedTop5), reason: 'Case ${c['id']} top-5');
      }

      // Measure repeated inference latency (500 cases)
      final swRepeat = Stopwatch()..start();
      for (final c in cases) {
        final rawMap = ((c as Map<String, dynamic>)['raw_input'] as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, (v as num).toDouble()));
        engine.predict(rawMap);
      }
      swRepeat.stop();

      // ignore: avoid_print
      print('Parity summary (${cases.length} cases): '
          'classMismatches=$classMismatches, top5Mismatches=$top5Mismatches, '
          'maxProbError=$maxProbError, maxConfError=$maxConfError, maxScaledError=$maxScaledError');
      // ignore: avoid_print
      print('First prediction: ${swFirst.elapsedMicroseconds} us | '
          'Avg repeated prediction: ${(swRepeat.elapsedMicroseconds / cases.length).toStringAsFixed(1)} us');

      expect(classMismatches, 0);
      expect(top5Mismatches, 0);
      expect(maxProbError, lessThanOrEqualTo(1e-6));
      expect(maxConfError, lessThanOrEqualTo(1e-6));
    });
  });

  group('Strict Input Validation Policy (No Silent Clamping)', () {
    const validBase = <String, double>{
      'N': 90.0,
      'P': 42.0,
      'K': 43.0,
      'temperature': 24.5,
      'humidity': 72.0,
      'ph': 6.5,
      'rainfall': 180.0,
    };

    test('Rejects missing features', () {
      final missing = Map<String, double>.from(validBase)..remove('rainfall');
      expect(() => engine.predict(missing), throwsA(isA<AgrismartValidationException>()));
    });

    test('Rejects NaN and Infinity values', () {
      final nanMap = Map<String, double>.from(validBase)..['N'] = double.nan;
      final infMap = Map<String, double>.from(validBase)..['ph'] = double.infinity;
      expect(() => engine.predict(nanMap), throwsA(isA<AgrismartValidationException>()));
      expect(() => engine.predict(infMap), throwsA(isA<AgrismartValidationException>()));
    });

    test('Rejects out-of-range values without silent clamping', () {
      final invalidCases = <Map<String, double>>[
        {...validBase, 'N': -0.1},
        {...validBase, 'N': 150.1},
        {...validBase, 'P': -1.0},
        {...validBase, 'P': 150.1},
        {...validBase, 'K': -1.0},
        {...validBase, 'K': 210.1},
        {...validBase, 'temperature': -5.1},
        {...validBase, 'temperature': 55.1},
        {...validBase, 'humidity': -0.1},
        {...validBase, 'humidity': 100.1},
        {...validBase, 'ph': -0.1},
        {...validBase, 'ph': 14.1},
        {...validBase, 'rainfall': -0.1},
        {...validBase, 'rainfall': 4000.1},
      ];
      for (final bad in invalidCases) {
        expect(() => engine.predict(bad), throwsA(isA<AgrismartValidationException>()));
      }
    });
  });
}

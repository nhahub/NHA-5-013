import 'dart:convert';
import 'dart:typed_data';

/// Exception thrown when input soil/climate features fail validation.
class AgrismartValidationException implements Exception {
  final List<String> errors;

  const AgrismartValidationException(this.errors);

  @override
  String toString() => 'AgrismartValidationException: ${errors.join('; ')}';
}

/// Exception thrown when the exported model JSON is malformed or incompatible.
class AgrismartModelFormatException implements Exception {
  final String message;

  const AgrismartModelFormatException(this.message);

  @override
  String toString() => 'AgrismartModelFormatException: $message';
}

/// Complete prediction output from the pure-Dart Random Forest engine.
class AgrismartPrediction {
  /// Predicted top-1 crop class key (e.g. 'rice', 'papaya').
  final String predictedClass;

  /// Top-1 class probability in [0.0, 1.0].
  final double confidence;

  /// Top-1 class confidence in [0.0, 100.0] percentage scale.
  double get confidencePercent => confidence * 100.0;

  /// All 22 class probabilities in [0.0, 1.0] in original model class order.
  final List<double> probabilitiesInClassOrder;

  /// All 22 class probabilities in [0.0, 1.0], sorted descending by probability.
  final Map<String, double> rankedProbabilities;

  /// All 22 class confidences in [0.0, 100.0], sorted descending by confidence.
  final Map<String, double> rankedPercentages;

  /// Top-5 ranked crop class keys (deterministic tie-breaking by class index).
  final List<String> top5Classes;

  /// Standardized (float64) input vector after StandardScaler.
  final List<double> scaledFeatures;

  const AgrismartPrediction({
    required this.predictedClass,
    required this.confidence,
    required this.probabilitiesInClassOrder,
    required this.rankedProbabilities,
    required this.rankedPercentages,
    required this.top5Classes,
    required this.scaledFeatures,
  });
}

class _LeafEntry {
  final Int32List classIndices;
  final Float64List probabilities;

  const _LeafEntry(this.classIndices, this.probabilities);
}

class _DecisionTree {
  final Int32List childrenLeft;
  final Int32List childrenRight;
  final Int32List feature;
  final Float64List threshold;
  final Map<int, _LeafEntry> leaves;

  const _DecisionTree({
    required this.childrenLeft,
    required this.childrenRight,
    required this.feature,
    required this.threshold,
    required this.leaves,
  });

  /// Traverse from root (node 0) to a leaf node using sklearn's exact
  /// `float32(x[f]) <= float64(threshold[node])` comparison rule.
  _LeafEntry evaluateLeaf(Float32List scaledF32) {
    int node = 0;
    while (childrenLeft[node] != -1) {
      final int f = feature[node];
      if (scaledF32[f] <= threshold[node]) {
        node = childrenLeft[node];
      } else {
        node = childrenRight[node];
      }
    }
    final leaf = leaves[node];
    if (leaf == null) {
      throw AgrismartModelFormatException('Missing leaf probability entry for node $node.');
    }
    return leaf;
  }
}

/// Pure-Dart offline inference engine reproducing scikit-learn's
/// `StandardScaler` + `RandomForestClassifier.predict_proba()` + `LabelEncoder`.
class AgrismartRandomForestEngine {
  static const List<String> expectedFeatureOrder = <String>[
    'N',
    'P',
    'K',
    'temperature',
    'humidity',
    'ph',
    'rainfall',
  ];

  static const Map<String, String> _flutterKeyAliases = <String, String>{
    'nitrogen': 'N',
    'phosphorus': 'P',
    'potassium': 'K',
    'temperature': 'temperature',
    'humidity': 'humidity',
    'ph': 'ph',
    'rainfall': 'rainfall',
  };

  final String formatVersion;
  final String payloadSha256;
  final List<String> featureNames;
  final List<String> classes;
  final Float64List scalerMean;
  final Float64List scalerScale;
  final Map<String, ({double min, double max})> validationRanges;
  final List<_DecisionTree> _trees;

  AgrismartRandomForestEngine._({
    required this.formatVersion,
    required this.payloadSha256,
    required this.featureNames,
    required this.classes,
    required this.scalerMean,
    required this.scalerScale,
    required this.validationRanges,
    required List<_DecisionTree> trees,
  }) : _trees = trees;

  int get treeCount => _trees.length;
  int get classCount => classes.length;

  /// Parse the exported JSON string into an immutable, typed in-memory forest.
  factory AgrismartRandomForestEngine.fromJsonString(String jsonContent) {
    final dynamic decoded = jsonDecode(jsonContent);
    if (decoded is! Map<String, dynamic>) {
      throw const AgrismartModelFormatException('Root JSON payload must be an object.');
    }
    return AgrismartRandomForestEngine.fromJsonMap(decoded);
  }

  factory AgrismartRandomForestEngine.fromJsonMap(Map<String, dynamic> data) {
    final formatVersion = (data['format_version'] ?? '').toString();
    final integrity = data['integrity'] as Map<String, dynamic>?;
    final payloadSha256 = (integrity?['payload_sha256'] ?? '').toString();

    final featureNames = (data['feature_names'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList(growable: false) ??
        const <String>[];
    if (featureNames.length != expectedFeatureOrder.length) {
      throw AgrismartModelFormatException(
        'Expected ${expectedFeatureOrder.length} features, found ${featureNames.length}.',
      );
    }
    for (int i = 0; i < expectedFeatureOrder.length; i++) {
      if (featureNames[i] != expectedFeatureOrder[i]) {
        throw AgrismartModelFormatException(
          'Feature order mismatch at index $i: expected ${expectedFeatureOrder[i]}, got ${featureNames[i]}.',
        );
      }
    }

    final classes = (data['classes'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList(growable: false) ??
        const <String>[];
    if (classes.isEmpty) {
      throw const AgrismartModelFormatException('Exported model contains no classes.');
    }

    final scalerMap = data['scaler'] as Map<String, dynamic>?;
    if (scalerMap == null) {
      throw const AgrismartModelFormatException('Missing scaler section in exported JSON.');
    }
    final meanList = (scalerMap['mean'] as List<dynamic>).map((e) => (e as num).toDouble()).toList();
    final scaleList = (scalerMap['scale'] as List<dynamic>).map((e) => (e as num).toDouble()).toList();
    if (meanList.length != featureNames.length || scaleList.length != featureNames.length) {
      throw const AgrismartModelFormatException('Scaler mean/scale length does not match feature count.');
    }

    final rangesRaw = data['validation_ranges'] as Map<String, dynamic>?;
    final Map<String, ({double min, double max})> validationRanges = {};
    if (rangesRaw != null) {
      for (final f in featureNames) {
        final r = rangesRaw[f] as Map<String, dynamic>?;
        if (r != null) {
          validationRanges[f] = (
            min: (r['min'] as num).toDouble(),
            max: (r['max'] as num).toDouble(),
          );
        }
      }
    }

    final treesRaw = data['trees'] as List<dynamic>?;
    if (treesRaw == null || treesRaw.isEmpty) {
      throw const AgrismartModelFormatException('Exported model contains no decision trees.');
    }

    final List<_DecisionTree> parsedTrees = List<_DecisionTree>.generate(
      treesRaw.length,
      (idx) {
        final t = treesRaw[idx] as Map<String, dynamic>;
        final cLeft = Int32List.fromList(
          (t['children_left'] as List<dynamic>).map((e) => (e as num).toInt()).toList(),
        );
        final cRight = Int32List.fromList(
          (t['children_right'] as List<dynamic>).map((e) => (e as num).toInt()).toList(),
        );
        final feat = Int32List.fromList(
          (t['feature'] as List<dynamic>).map((e) => (e as num).toInt()).toList(),
        );
        final thresh = Float64List.fromList(
          (t['threshold'] as List<dynamic>).map((e) => (e as num).toDouble()).toList(),
        );

        final leavesRaw = t['leaves'] as Map<String, dynamic>;
        final Map<int, _LeafEntry> leaves = <int, _LeafEntry>{};
        leavesRaw.forEach((nodeKey, pairs) {
          final nodeId = int.parse(nodeKey);
          final pairList = pairs as List<dynamic>;
          final clsIdx = Int32List(pairList.length);
          final probs = Float64List(pairList.length);
          for (int k = 0; k < pairList.length; k++) {
            final entry = pairList[k] as List<dynamic>;
            clsIdx[k] = (entry[0] as num).toInt();
            probs[k] = (entry[1] as num).toDouble();
          }
          leaves[nodeId] = _LeafEntry(clsIdx, probs);
        });

        return _DecisionTree(
          childrenLeft: cLeft,
          childrenRight: cRight,
          feature: feat,
          threshold: thresh,
          leaves: leaves,
        );
      },
      growable: false,
    );

    return AgrismartRandomForestEngine._(
      formatVersion: formatVersion,
      payloadSha256: payloadSha256,
      featureNames: featureNames,
      classes: classes,
      scalerMean: Float64List.fromList(meanList),
      scalerScale: Float64List.fromList(scaleList),
      validationRanges: validationRanges,
      trees: parsedTrees,
    );
  }

  /// Validate and extract the ordered 7-feature vector from either
  /// AgriSmart keys (`N, P, K, ...`) or Kouza Flutter keys (`nitrogen, phosphorus, potassium, ...`).
  /// Does NOT silently clamp out-of-range values; throws [AgrismartValidationException].
  List<double> validateAndExtractVector(Map<String, double> inputFeatures) {
    // Normalize aliases without mutating caller map
    final Map<String, double> canonical = <String, double>{};
    inputFeatures.forEach((key, value) {
      final mapped = _flutterKeyAliases[key] ?? key;
      canonical[mapped] = value;
    });

    final List<String> errors = <String>[];
    final List<double> ordered = List<double>.filled(featureNames.length, 0.0);

    for (int i = 0; i < featureNames.length; i++) {
      final name = featureNames[i];
      if (!canonical.containsKey(name)) {
        errors.add("Missing required feature '$name'.");
        continue;
      }
      final double value = canonical[name]!;
      if (value.isNaN || value.isInfinite) {
        errors.add("Feature '$name' must be a finite number (got $value).");
        continue;
      }
      final range = validationRanges[name];
      if (range != null && (value < range.min || value > range.max)) {
        errors.add(
          "Feature '$name' = $value is outside the valid range [${range.min}, ${range.max}].",
        );
        continue;
      }
      ordered[i] = value;
    }

    if (errors.isNotEmpty) {
      throw AgrismartValidationException(errors);
    }
    return ordered;
  }

  /// Execute StandardScaler + 200-tree Random Forest probability averaging.
  AgrismartPrediction predict(Map<String, double> inputFeatures) {
    final rawVector = validateAndExtractVector(inputFeatures);
    return predictFromOrderedVector(rawVector);
  }

  /// Execute prediction from an already-validated 7-element vector in exact feature order:
  /// `[N, P, K, temperature, humidity, ph, rainfall]`.
  AgrismartPrediction predictFromOrderedVector(List<double> rawVector) {
    if (rawVector.length != featureNames.length) {
      throw AgrismartValidationException(<String>[
        'Expected ${featureNames.length} features, got ${rawVector.length}.',
      ]);
    }

    // 1. Exact StandardScaler transformation in float64
    final List<double> scaledF64 = List<double>.filled(featureNames.length, 0.0);
    // 2. IEEE-754 float32 cast matching scikit-learn's internal DTYPE=np.float32
    final Float32List scaledF32 = Float32List(featureNames.length);
    for (int i = 0; i < featureNames.length; i++) {
      final double z = (rawVector[i] - scalerMean[i]) / scalerScale[i];
      if (z.isNaN || z.isInfinite) {
        throw AgrismartValidationException(<String>[
          "Scaled feature '${featureNames[i]}' produced non-finite value ($z).",
        ]);
      }
      scaledF64[i] = z;
      scaledF32[i] = z;
    }

    // 3. Traverse all 200 trees and accumulate class probabilities
    final int nClasses = classes.length;
    final int nTrees = _trees.length;
    final Float64List probSums = Float64List(nClasses);

    for (int t = 0; t < nTrees; t++) {
      final _LeafEntry leaf = _trees[t].evaluateLeaf(scaledF32);
      final Int32List idxs = leaf.classIndices;
      final Float64List vals = leaf.probabilities;
      for (int k = 0; k < idxs.length; k++) {
        probSums[idxs[k]] += vals[k];
      }
    }

    // 4. Average probabilities across all trees
    final List<double> avgProbs = List<double>.filled(nClasses, 0.0);
    for (int c = 0; c < nClasses; c++) {
      final double p = probSums[c] / nTrees;
      if (p.isNaN || p.isInfinite) {
        throw const AgrismartModelFormatException('Non-finite probability produced during inference.');
      }
      avgProbs[c] = p;
    }

    // 5. Deterministic descending sort (stable tie-break by lower class index, matching numpy argsort)
    final List<int> rankedIndices = List<int>.generate(nClasses, (i) => i);
    rankedIndices.sort((int a, int b) {
      final int cmp = avgProbs[b].compareTo(avgProbs[a]);
      return cmp != 0 ? cmp : a.compareTo(b);
    });

    final Map<String, double> rankedProbs = <String, double>{};
    final Map<String, double> rankedPct = <String, double>{};
    for (final int idx in rankedIndices) {
      final String label = classes[idx];
      rankedProbs[label] = avgProbs[idx];
      rankedPct[label] = avgProbs[idx] * 100.0;
    }

    final int bestIdx = rankedIndices.first;
    final List<String> top5 = rankedIndices
        .take(5)
        .map((idx) => classes[idx])
        .toList(growable: false);

    return AgrismartPrediction(
      predictedClass: classes[bestIdx],
      confidence: avgProbs[bestIdx],
      probabilitiesInClassOrder: avgProbs,
      rankedProbabilities: rankedProbs,
      rankedPercentages: rankedPct,
      top5Classes: top5,
      scaledFeatures: scaledF64,
    );
  }
}

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

/// What the model thinks a question is asking, most likely first.
class IntentGuess {
  final List<(String, double)> ranked;
  const IntentGuess(this.ranked);
  String get intent => ranked.first.$1;
  double get confidence => ranked.first.$2;
}

/// Works out what a question means in English, Setswana or a mix of both.
///
/// It is trained in the bbt-ai project (`python src/export.py` writes
/// assets/intent_model.json) and runs entirely on the phone. It only names the
/// kind of question; every figure still comes from the user's transactions.
///
/// Letter patterns (2–5 letters, within words) → TF-IDF → logistic regression.
/// test/intent_model_test.dart checks it agrees with the Python original.
class IntentModel {
  final int _min, _max;
  final List<String> labels;
  final Map<String, int> _vocab;
  final List<double> _idf, _bias, _scale;
  final Int8List _weights; // labels × vocabulary

  IntentModel._(this._min, this._max, this.labels, this._vocab, this._idf, this._bias, this._scale, this._weights);

  factory IntentModel.fromJson(Map<String, dynamic> j) {
    List<double> numbers(String key) => [for (final x in j[key] as List) (x as num).toDouble()];
    final vocab = (j['vocab'] as List).cast<String>();
    return IntentModel._(
      (j['ngrams'] as List)[0] as int,
      (j['ngrams'] as List)[1] as int,
      (j['labels'] as List).cast<String>(),
      {for (var i = 0; i < vocab.length; i++) vocab[i]: i},
      numbers('idf'),
      numbers('bias'),
      numbers('scale'),
      Int8List.sublistView(base64Decode(j['weights'] as String)),
    );
  }

  /// Null until loaded, or if the file can't be read. The assistant then
  /// falls back to its keyword rules.
  static IntentModel? instance;

  static Future<void> load() async {
    try {
      final raw = await rootBundle.loadString('assets/intent_model.json');
      instance = IntentModel.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('IntentModel: could not load ($e)');
    }
  }

  IntentGuess predict(String text) {
    final counts = <int, int>{};
    void add(String gram) {
      final i = _vocab[gram];
      if (i != null) counts[i] = (counts[i] ?? 0) + 1;
    }

    for (final word in text.toLowerCase().split(RegExp(r'\s+'))) {
      if (word.isEmpty) continue;
      final w = ' $word ';
      for (var n = _min; n <= _max; n++) {
        if (n >= w.length) {
          add(w); // a short word counts once, whole
          break;
        }
        for (var i = 0; i + n <= w.length; i++) {
          add(w.substring(i, i + n));
        }
      }
    }

    final values = {for (final e in counts.entries) e.key: (1 + math.log(e.value)) * _idf[e.key]};
    final norm = math.sqrt(values.values.fold(0.0, (a, v) => a + v * v));
    final scores = <double>[];
    for (var c = 0; c < labels.length; c++) {
      var dot = 0.0;
      for (final e in values.entries) {
        dot += e.value * _weights[c * _vocab.length + e.key];
      }
      scores.add(_bias[c] + (norm == 0 ? 0 : dot / norm * _scale[c]));
    }
    final top = scores.reduce(math.max);
    final exp = [for (final s in scores) math.exp(s - top)];
    final total = exp.fold(0.0, (a, b) => a + b);
    return IntentGuess([for (var c = 0; c < labels.length; c++) (labels[c], exp[c] / total)]
      ..sort((a, b) => b.$2.compareTo(a.$2)));
  }
}

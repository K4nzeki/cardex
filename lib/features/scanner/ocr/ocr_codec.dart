import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import '../scan_parser.dart';

/// Pure (no ONNX / Flutter) helpers for the neural title readers, so they can be unit-tested.

class TitleRead {
  final String text;
  final double confidence; // 0..1
  final String engine;
  const TitleRead(this.text, this.confidence, this.engine);

  @override
  String toString() => 'TitleRead($engine, "$text", ${confidence.toStringAsFixed(2)})';
}

/// True when the ML Kit name looks damaged by glare/foil, i.e. worth a second opinion.
/// Clean names ("Mewtwo VMAX", "Farfetch'd", "Porygon2") return false so the common case stays free.
bool isSuspiciousName(String? name) {
  if (name == null || name.trim().length < 3) return true;
  final n = name.trim();
  if (repairOcrName(n) != n) return true; // junk prefix, WMAX, glued suffix
  if (RegExp(r'[a-z][A-Z]').hasMatch(n)) return true; // "CentiskorchVMAX"
  if (RegExp(r'[A-Za-z]\d').hasMatch(n) && !RegExp(r'^[A-Za-z\-. ]+\d$').hasMatch(n)) return true; // digit inside a word
  if (RegExp(r'\d[A-Za-z]').hasMatch(n)) return true;
  return false;
}

// ---------------------------------------------------------------- PaddleOCR (PP-OCR rec, CTC)

/// PP-OCR charset: index 0 = CTC blank, then the dictionary lines, then a trailing space.
List<String> ppocrCharset(String dictText) {
  final lines = const LineSplitter().convert(dictText);
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  return ['', ...lines, ' '];
}

/// Greedy CTC decode of a [T x C] probability matrix.
TitleRead? ctcGreedyDecode(List<List<double>> probs, List<String> charset, {String engine = 'paddle'}) {
  final sb = StringBuffer();
  var last = -1;
  var sum = 0.0;
  var n = 0;
  for (final step in probs) {
    if (step.isEmpty) continue;
    var best = 0;
    var bestP = step[0];
    for (var i = 1; i < step.length; i++) {
      if (step[i] > bestP) {
        bestP = step[i];
        best = i;
      }
    }
    if (best != 0 && best != last && best < charset.length) {
      sb.write(charset[best]);
      sum += bestP;
      n++;
    }
    last = best;
  }
  final text = sb.toString().trim();
  if (n == 0 || text.isEmpty) return null;
  return TitleRead(text, sum / n, engine);
}

/// PP-OCR rec input: CHW float32, height 48, width follows the aspect ratio (48..320), (x/255-0.5)/0.5.
({Float32List data, int width}) paddleInput(img.Image crop) {
  const h = 48;
  final w = math.min(320, math.max(48, (h * crop.width / crop.height).ceil()));
  final resized = img.copyResize(crop, width: w, height: h, interpolation: img.Interpolation.linear);
  final data = Float32List(3 * h * w);
  final hw = h * w;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = resized.getPixel(x, y);
      final i = y * w + x;
      data[i] = (p.r / 255.0 - 0.5) / 0.5;
      data[hw + i] = (p.g / 255.0 - 0.5) / 0.5;
      data[2 * hw + i] = (p.b / 255.0 - 0.5) / 0.5;
    }
  }
  return (data: data, width: w);
}

// ---------------------------------------------------------------- TrOCR

/// TrOCR input: 384x384 CHW float32, mean 0.5 / std 0.5.
Float32List trocrInput(img.Image crop, {int size = 384}) {
  final resized = img.copyResize(crop, width: size, height: size, interpolation: img.Interpolation.linear);
  final hw = size * size;
  final data = Float32List(3 * hw);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final p = resized.getPixel(x, y);
      final i = y * size + x;
      data[i] = (p.r / 255.0 - 0.5) / 0.5;
      data[hw + i] = (p.g / 255.0 - 0.5) / 0.5;
      data[2 * hw + i] = (p.b / 255.0 - 0.5) / 0.5;
    }
  }
  return data;
}

Map<int, int> _gpt2ByteDecoder() {
  final bs = <int>[
    for (var b = 33; b <= 126; b++) b,
    for (var b = 161; b <= 172; b++) b,
    for (var b = 174; b <= 255; b++) b,
  ];
  final cs = List<int>.from(bs);
  var n = 0;
  for (var b = 0; b < 256; b++) {
    if (!bs.contains(b)) {
      bs.add(b);
      cs.add(256 + n);
      n++;
    }
  }
  return {for (var i = 0; i < bs.length; i++) cs[i]: bs[i]};
}

/// Turns generated token pieces into text. Handles sentencepiece ("▁word") and
/// GPT-2 byte-level BPE ("Ġword") vocabularies; special tokens like <s>, </s> are dropped.
String decodePieces(List<String> pieces) {
  final clean = pieces.where((p) => !(p.startsWith('<') && p.endsWith('>') && p.length > 2)).toList();
  final joined = clean.join();
  if (joined.contains('Ġ')) {
    final dec = _gpt2ByteDecoder();
    final bytes = <int>[for (final r in joined.runes) dec[r] ?? 63];
    return utf8.decode(bytes, allowMalformed: true).trim();
  }
  return joined.replaceAll('▁', ' ').trim();
}

/// Softmax probability of [index] within [logits].
double softmaxProb(List<double> logits, int index) {
  var maxV = logits[0];
  for (final v in logits) {
    if (v > maxV) maxV = v;
  }
  var denom = 0.0;
  for (final v in logits) {
    denom += math.exp(v - maxV);
  }
  return math.exp(logits[index] - maxV) / denom;
}

// ---------------------------------------------------------------- choosing between engines

/// Picks the most trustworthy read: repaired text, confidence >= [minConfidence], highest wins.
/// When two engines agree on the name, the pair is trusted even at lower confidence.
TitleRead? pickBestTitleRead(List<TitleRead> reads, {double minConfidence = 0.6}) {
  final repaired = [
    for (final r in reads)
      if (repairOcrName(r.text).length >= 3) TitleRead(repairOcrName(r.text), r.confidence, r.engine),
  ];
  if (repaired.isEmpty) return null;
  for (var i = 0; i < repaired.length; i++) {
    for (var j = i + 1; j < repaired.length; j++) {
      if (namesMatch(repaired[i].text, repaired[j].text)) {
        return repaired[i].confidence >= repaired[j].confidence ? repaired[i] : repaired[j];
      }
    }
  }
  repaired.sort((a, b) => b.confidence.compareTo(a.confidence));
  return repaired.first.confidence >= minConfidence ? repaired.first : null;
}

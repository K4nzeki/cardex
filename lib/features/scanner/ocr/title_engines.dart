import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:onnxruntime/onnxruntime.dart';
import 'ocr_codec.dart';

/// A recognizer for ONE cropped, single-line card title.
abstract class TitleOcrEngine {
  /// Null when the model files are missing or inference failed; callers just skip the engine.
  Future<TitleRead?> read(img.Image titleCrop);
  void dispose();
}

/// Flattens ONNX nested output ([1][T][C]) into T x C.
List<List<double>> _toMatrix(Object? value) {
  var v = value as List;
  while (v.length == 1 && v.first is List && (v.first as List).isNotEmpty && (v.first as List).first is List) {
    v = v.first as List;
  }
  return [
    for (final row in v) [for (final x in (row as List)) (x as num).toDouble()],
  ];
}

// ============================================================ PaddleOCR (PP-OCRv4 rec, English)

/// Fast engine (~10-40 ms on a mid-range phone): PP-OCRv4 recognition model on a pre-cropped title.
/// Detection is skipped on purpose: ML Kit already tells us where the title line is.
class PaddleRecEngine implements TitleOcrEngine {
  static const _modelAsset = 'assets/models/ppocr_rec.onnx';
  static const _dictAsset = 'assets/models/en_dict.txt';

  OrtSession? _session;
  List<String> _charset = const [];
  bool _failed = false;

  Future<bool> _ensure() async {
    if (_session != null) return true;
    if (_failed) return false;
    try {
      OrtEnv.instance.init();
      final model = await rootBundle.load(_modelAsset);
      _charset = ppocrCharset(await rootBundle.loadString(_dictAsset));
      final opts = OrtSessionOptions()..setIntraOpNumThreads(2);
      _session = OrtSession.fromBuffer(model.buffer.asUint8List(), opts);
      return true;
    } catch (e) {
      debugPrint('PaddleRecEngine unavailable (model missing?): $e');
      _failed = true;
      return false;
    }
  }

  @override
  Future<TitleRead?> read(img.Image titleCrop) async {
    if (!await _ensure()) return null;
    final input = paddleInput(titleCrop);
    final tensor = OrtValueTensor.createTensorWithDataList(input.data, [1, 3, 48, input.width]);
    final runOptions = OrtRunOptions();
    List<OrtValue?>? outputs;
    try {
      outputs = _session!.run(runOptions, {_session!.inputNames.first: tensor});
      final matrix = _toMatrix(outputs.first?.value);
      return ctcGreedyDecode(matrix, _charset);
    } catch (e) {
      debugPrint('PaddleRecEngine inference error: $e');
      return null;
    } finally {
      tensor.release();
      runOptions.release();
      outputs?.forEach((o) => o?.release());
    }
  }

  @override
  void dispose() {
    _session?.release();
    _session = null;
  }
}

// ============================================================ TrOCR (small, printed)

/// Accurate engine for stylized/foil titles. Heavier (hundreds of ms): use for tap-to-capture or as
/// a rate-limited second opinion, not on every frame. Greedy decoding without KV-cache, so it expects
/// the plain `decoder_model.onnx` that `optimum-cli export onnx` produces.
class TrOcrEngine implements TitleOcrEngine {
  static const _encoderAsset = 'assets/models/trocr/encoder_model.onnx';
  static const _decoderAsset = 'assets/models/trocr/decoder_model.onnx';
  static const _vocabAsset = 'assets/models/trocr/vocab.json'; // JSON array: index = token id

  static const _startId = 2; // </s> is the decoder start token
  static const _eosId = 2;
  static const _maxTokens = 16;

  OrtSession? _encoder;
  OrtSession? _decoder;
  List<String> _vocab = const [];
  bool _failed = false;

  Future<bool> _ensure() async {
    if (_encoder != null && _decoder != null) return true;
    if (_failed) return false;
    try {
      OrtEnv.instance.init();
      final opts = OrtSessionOptions()..setIntraOpNumThreads(2);
      final enc = await rootBundle.load(_encoderAsset);
      final dec = await rootBundle.load(_decoderAsset);
      _vocab = [for (final p in jsonDecode(await rootBundle.loadString(_vocabAsset)) as List) p.toString()];
      _encoder = OrtSession.fromBuffer(enc.buffer.asUint8List(), opts);
      _decoder = OrtSession.fromBuffer(dec.buffer.asUint8List(), opts);
      return true;
    } catch (e) {
      debugPrint('TrOcrEngine unavailable (model missing?): $e');
      _failed = true;
      return false;
    }
  }

  @override
  Future<TitleRead?> read(img.Image titleCrop) async {
    if (!await _ensure()) return null;
    final runOptions = OrtRunOptions();
    final pixel = OrtValueTensor.createTensorWithDataList(trocrInput(titleCrop), [1, 3, 384, 384]);
    List<OrtValue?>? encOut;
    try {
      encOut = await _encoder!.runAsync(runOptions, {_encoder!.inputNames.first: pixel});
      final hidden = encOut?.first;
      if (hidden == null) return null;

      final ids = <int>[_startId];
      final probs = <double>[];
      final decNames = _decoder!.inputNames;
      // Encoder sequence length, only needed when the decoder wants an attention mask (read once: .value copies).
      final encSeq = decNames.contains('encoder_attention_mask') ? ((hidden.value as List).first as List).length : 0;
      for (var step = 0; step < _maxTokens; step++) {
        final idTensor = OrtValueTensor.createTensorWithDataList(List<int>.from(ids), [1, ids.length]);
        final inputs = <String, OrtValue>{'input_ids': idTensor, 'encoder_hidden_states': hidden};
        OrtValueTensor? attn;
        if (decNames.contains('encoder_attention_mask')) {
          attn = OrtValueTensor.createTensorWithDataList(List<int>.filled(encSeq, 1), [1, encSeq]);
          inputs['encoder_attention_mask'] = attn;
        }
        final out = await _decoder!.runAsync(runOptions, inputs);
        idTensor.release();
        attn?.release();
        if (out == null || out.first == null) return null;
        // logits [1][L][V]: only the last position matters.
        final logits = ((out.first!.value as List).first as List).last as List;
        final row = [for (final x in logits) (x as num).toDouble()];
        for (final o in out) {
          o?.release();
        }

        var best = 0;
        for (var i = 1; i < row.length; i++) {
          if (row[i] > row[best]) best = i;
        }
        if (best == _eosId) break;
        ids.add(best);
        probs.add(softmaxProb(row, best));
      }

      if (probs.isEmpty) return null;
      final text = decodePieces([for (final id in ids.skip(1)) if (id < _vocab.length) _vocab[id]]);
      if (text.isEmpty) return null;
      return TitleRead(text, probs.reduce((a, b) => a + b) / probs.length, 'trocr');
    } catch (e) {
      debugPrint('TrOcrEngine inference error: $e');
      return null;
    } finally {
      pixel.release();
      runOptions.release();
      encOut?.forEach((o) => o?.release());
    }
  }

  @override
  void dispose() {
    _encoder?.release();
    _decoder?.release();
    _encoder = null;
    _decoder = null;
  }
}

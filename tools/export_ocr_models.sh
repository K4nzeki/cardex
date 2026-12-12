#!/usr/bin/env bash
# One-off: produce the ONNX model files the app expects. Run on a desktop with Python 3.10+.
# Output (copy into the Flutter project):
#   assets/models/ppocr_rec.onnx
#   assets/models/trocr/encoder_model.onnx, decoder_model.onnx, vocab.json
set -euo pipefail
WORK="${1:-ocr_models_work}"; mkdir -p "$WORK"; cd "$WORK"
python3 -m venv venv && source venv/bin/activate
pip install -q paddle2onnx paddlepaddle "optimum[exporters,onnxruntime]" transformers sentencepiece onnx onnxruntime

# --- PaddleOCR: PP-OCRv4 English recognition model -> ONNX (dynamic width) ---
curl -L -o en_rec.tar https://paddleocr.bj.bcebos.com/PP-OCRv4/english/en_PP-OCRv4_rec_infer.tar
tar xf en_rec.tar
paddle2onnx --model_dir en_PP-OCRv4_rec_infer \
  --model_filename inference.pdmodel --params_filename inference.pdiparams \
  --save_file ppocr_rec.onnx --opset_version 13 \
  --input_shape_dict "{'x':[-1,3,48,-1]}"

# --- TrOCR small printed -> ONNX (encoder + plain decoder, no KV cache) + int8 quantization ---
optimum-cli export onnx --model microsoft/trocr-small-printed --task image-to-text trocr_onnx/
python3 - <<'PY'
import json
from onnxruntime.quantization import quantize_dynamic, QuantType
from transformers import AutoTokenizer
for n in ("encoder_model", "decoder_model"):
    quantize_dynamic(f"trocr_onnx/{n}.onnx", f"trocr_onnx/{n}.int8.onnx", weight_type=QuantType.QInt8)
tok = AutoTokenizer.from_pretrained("microsoft/trocr-small-printed")
n = len(tok)
json.dump(tok.convert_ids_to_tokens(list(range(n))), open("trocr_onnx/vocab.json", "w"), ensure_ascii=False)
print("vocab size", n)
PY
echo
echo "Copy:  ppocr_rec.onnx -> assets/models/"
echo "       trocr_onnx/encoder_model.int8.onnx -> assets/models/trocr/encoder_model.onnx"
echo "       trocr_onnx/decoder_model.int8.onnx -> assets/models/trocr/decoder_model.onnx"
echo "       trocr_onnx/vocab.json              -> assets/models/trocr/vocab.json"

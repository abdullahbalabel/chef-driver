"""Turns talk into text with QwenCleo-ASR (Egyptian Arabic, Apache-2.0) for Chef Driver, on this PC only.
Started by Chef Driver and ended with it: one request on stdin (a JSON line, then the sound as 32-bit floats, 16,000 a
second), one JSON line back. No port, nothing written, nothing sent."""
import json, os, sys

os.environ["HF_HUB_OFFLINE"] = os.environ["TRANSFORMERS_OFFLINE"] = "1"
answers = os.fdopen(os.dup(1), "w", encoding="utf-8", newline="\n")
os.dup2(2, 1)  # what the libraries print is no answer
import numpy as np
import torch
from qwen_asr import Qwen3ASRModel
from qwen_asr.inference.utils import parse_asr_output


def tell(**what):
    answers.write(json.dumps(what, ensure_ascii=False) + "\n")
    answers.flush()


def hear(sound, language):
    """The words, and how sure the model is of them (0 to 1). In noise it makes words up, and is not sure of them."""
    if len(sound) < 8000:
        sound = np.concatenate([sound, np.zeros(8000 - len(sound), np.float32)])
    asks = model._build_text_prompt(context="", force_language=language)
    given = model.processor(text=[asks], audio=[sound], return_tensors="pt", padding=True).to(model.model.device).to(model.model.dtype)
    with torch.inference_mode():
        # Nobody says more than some eight pieces of words a second; without an end it would go round in circles.
        out = model.model.generate(**given, max_new_tokens=int(16 + 9 * len(sound) / 16000), output_scores=True, pad_token_id=151645)
    new = out.sequences[0, given["input_ids"].shape[1]:]
    sure = [torch.log_softmax(s[0].float(), -1)[t].item() for s, t in zip(out.scores, new) if t.item() not in (151645, 151643)]
    raw = model.processor.batch_decode(new[None], skip_special_tokens=True, clean_up_tokenization_spaces=False)[0]
    return parse_asr_output(raw, user_language=language)[1].strip(), float(np.exp(np.mean(sure))) if sure else 0.0


model = Qwen3ASRModel.from_pretrained(sys.argv[1], dtype=torch.bfloat16, device_map="cuda:0", attn_implementation="sdpa")
hear(np.zeros(16000, np.float32), "Arabic")  # the first run sets up the graphics card
tell(ready=True)
while line := sys.stdin.buffer.readline():
    ask = json.loads(line)
    sound = np.frombuffer(sys.stdin.buffer.read(ask["count"] * 4), "<f4").copy()
    try:
        text, sure = hear(sound, ask.get("language"))
        tell(text=text, sure=round(sure, 3))
    except Exception as e:
        tell(error=str(e)[:300])

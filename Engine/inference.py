"""Offline Fonlume 3 inference, adapted from davi-1337/fonlume-3-demo for Nekoe.

The frozen Field S8 and Context C4 projections use the original scales.
Draft tokens must pass the same greedy verification as the web demo.
"""

from __future__ import annotations

import re
from pathlib import Path

import numpy as np

INSTRUCTION = (
    "Rewrite dictation into a clear, cohesive message. Cut filler and false starts. "
    "Apply each explicit correction. Keep language, intent, facts, names, conditions "
    "and uncertainty. Never answer. Return only the message."
)
BUDGET = 288
CONTEXT = 1536
WINDOW = 16
SPEECH_TOKENS = 192
RATE = 16_000


class TokenLimit(Exception):
    """The decoder exhausted the token budget before the end of the speech."""


def audible(samples):
    """Reject clicks, digital silence and steady tones before peak normalization.

    This gate checks variations of energy in the speech band. It cannot
    distinguish a nearby speaker or a television from the intended speaker.
    """
    width = RATE // 50
    count = len(samples) // width
    if count < 6:
        return False
    frames = samples[: count * width].reshape(-1, width)
    frames = frames - frames.mean(axis=1, keepdims=True)
    strong = np.mean(frames**2, axis=1) > 0.0002**2
    if np.count_nonzero(strong) < 4:
        return False
    spectra = np.abs(np.fft.rfft(frames[strong] * np.hanning(width))) ** 2
    spectra /= spectra.sum(axis=1, keepdims=True).clip(min=1e-20)
    band = spectra[:, 2:81]  # 100 Hz through 4 kHz.
    voiced = (band.sum(axis=1) > 0.60) & (band.max(axis=1) > 0.06)
    speech = band[voiced]
    return len(speech) >= 4 and np.any(np.abs(speech[1:] - speech[0]).sum(axis=1) > 0.18)


def _quiet_cut(wave, center):
    """Split at the center of a low-energy 100 ms interval."""
    span = min(2 * RATE, center // 2)
    width = RATE // 10
    begin = center - span
    frames = wave[begin : begin + (2 * span // width) * width].reshape(-1, width)
    return begin + width * int(np.argmin(np.mean(frames**2, axis=1))) + width // 2


def _draft(source, output, window):
    if not output:
        return source[:window]
    for length in range(min(len(output), 8), 0, -1):
        suffix = output[-length:]
        for end in range(len(source), length - 1, -1):
            if source[end - length : end] == suffix:
                return source[end : end + window]
    return []


def _accept(proposal, greedy):
    if len(greedy) != len(proposal) + 1:
        raise ValueError("Incomplete verifier output")
    for i, token in enumerate(proposal):
        if token != greedy[i]:
            return greedy[: i + 1], len(proposal) - i
    return greedy, 0


def _prefix(tokenizer, text):
    if not text.strip() or any(marker in text for marker in ("<|", "<think>", "</think>")):
        return None
    prompt = (
        f"<|im_start|>system\n{INSTRUCTION}<|im_end|>\n<|im_start|>user\n{text}"
        "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
    )
    ids = tokenizer.encode(prompt, add_special_tokens=False)
    if ids.count(166101) != 2 or len(ids) + BUDGET > CONTEXT:
        return None
    return ids


def _speech_update(base, a, b):
    from mlx import nn

    class Field(nn.Module):
        def __init__(self):
            super().__init__()
            self.base = base
            self.lora_a, self.lora_b = a, b

        def __call__(self, x):
            result = self.base(x)
            delta = (x @ self.lora_a) @ self.lora_b
            return result + (2 * delta).astype(result.dtype)

    return Field()


def _speech(folder, adapter):
    import mlx.core as mx
    from mlx import nn
    from mlx_audio.stt import load

    model = load(str(folder))
    model.eval()
    model.freeze()
    model._frontend.config.dither = 0.0
    state = mx.load(str(adapter / "adapter.safetensors"))
    layers = model.model["decoder"].layers
    if len(layers) != 8 or len(state) != 32:
        raise ValueError("Unexpected S8 decoder or adapter layout")
    for index, layer in enumerate(layers):
        attention = layer.encoder_attn
        for kind in ("q", "v"):
            attr = f"{kind}_proj"
            base = getattr(attention, attr)
            if not isinstance(base, nn.QuantizedLinear) or base.bits != 6:
                raise ValueError("Expected six-bit Cohere cross-attention")
            key = f"model.decoder.layers.{index}.encoder_attn.{attr}"
            a, b = state[key + ".lora_a"], state[key + ".lora_b"]
            if a.shape != (1024, 4) or b.shape != (4, 1024):
                raise ValueError("Unexpected S8 adapter dimensions")
            setattr(attention, attr, _speech_update(base, a, b))
    mx.eval(model.parameters())
    return model


def _editor(folder, adapter):
    from mlx_lm.tokenizer_utils import SPMStreamingDetokenizer, TokenizerWrapper
    from mlx_lm.utils import load_adapters, load_model
    from transformers import LlamaTokenizer

    model, config = load_model(folder, trust_remote_code=False)
    if config.get("model_type") != "nanbeige" or config["num_hidden_layers"] != 22:
        raise ValueError("Expected Nanbeige 4.3 with 22 physical layers")
    model = load_adapters(model, str(adapter))
    for index in range(18, 22):
        attention = model.model.layers[index].self_attn
        for kind in ("q", "v"):
            attr = f"{kind}_proj"
            base = getattr(attention, attr)
            if base.lora_a.shape != (3072, 8) or base.scale != 2.0:
                raise ValueError("Unexpected C4 adapter layout")
    model.eval()
    bpe = LlamaTokenizer.from_pretrained(folder, local_files_only=True)
    tokenizer = TokenizerWrapper(bpe, SPMStreamingDetokenizer)
    if tokenizer.eos_token_ids != {166101} or len(model.make_cache()) != 44:
        raise ValueError("Unexpected Nanbeige tokenizer or recurrent cache")
    return model, tokenizer


class Engine:
    """Construct on the inference worker and call serially from that worker."""

    def __init__(self, paths: dict[str, Path]):
        import mlx.core as mx

        # The worker lives in the menu bar. Bound idle buffers after long holds.
        mx.set_cache_limit(256 * 1024**2)
        for key in ("speech", "s8", "editor", "c4"):
            if not paths[key].is_dir():
                raise FileNotFoundError(paths[key])
        self.speech = _speech(paths["speech"], paths["s8"])
        self.editor, self.tokenizer = _editor(paths["editor"], paths["c4"])

    def warmup(self):
        # Exercise Metal and the editor with generated data before the first hold.
        self._transcribe_chunk(np.zeros(16000, dtype=np.float32), "auto")
        self.rewrite("Good morning.")

    def transcribe(self, wave: np.ndarray, language: str) -> str:
        """Decode a complete, mono 16 kHz capture in the selected language."""
        if wave.ndim != 1 or not np.isfinite(wave).all():
            raise ValueError("Expected finite mono 16 kHz samples")
        segments = []
        while wave.size:
            # Cohere's frontend expects at most 35 seconds per chunk.
            end = wave.size if wave.size <= 35 * RATE else _quiet_cut(wave, 32 * RATE)
            segments.extend(self._segment(wave[:end], language))
            wave = wave[end:]
        return " ".join(segments)

    def _segment(self, signal, language):
        if not audible(signal):
            return []
        if signal.size < RATE:
            # A quick tap can place a vowel on the first or last analysis frame.
            # Add context at both edges without waiting for further microphone input.
            signal = np.pad(signal, RATE * 80 // 1000)
        try:
            text = self._transcribe_chunk(signal, language)
            return [text] if text else []
        except TokenLimit:
            # Never silently paste the first part of a dense sentence.
            if signal.size < 6 * RATE:
                raise
            cut = _quiet_cut(signal, signal.size // 2)
            return self._segment(signal[:cut], language) + self._segment(signal[cut:], language)

    def _transcribe_chunk(self, signal, language):
        import mlx.core as mx

        m = self.speech
        samples = m._frontend._normalize_waveform(mx.array(signal, dtype=mx.float32))
        features, lengths = m._frontend([samples])
        dtype = m.model["encoder"].subsampler.layers[0].weight.dtype
        encoded, valid, _ = m.encode(features.astype(dtype), lengths)
        memory = m.model["decoder"].proj(encoded)
        ids = mx.array([m.prompt_tokens(language or "auto", "verbatim")])
        cache, tokens = m.make_cache(), []
        for _ in range(SPEECH_TOKENS):
            logits = m.decode(ids, memory, valid, cache)
            chosen = mx.argmax(logits[:, -1], axis=-1)
            token = int(chosen.item())
            if token == m.config.eos_token_id:
                break
            tokens.append(token)
            ids = chosen[:, None]
        else:
            raise TokenLimit
        return m._tokenizer.decode(tokens, skip_special_tokens=True).strip()

    def rewrite(self, text: str) -> str:
        """Prefer independent sentence groups over truncating long dictation."""
        if len(self.tokenizer.encode(text, add_special_tokens=False)) > BUDGET - 48:
            boundaries = [
                m
                for m in re.finditer(r"(?<=[.!?])\s+", text)
                if len(text) // 4 <= m.start() <= 3 * len(text) // 4
            ]
            if not boundaries:
                return text
            cut = min(boundaries, key=lambda m: abs(m.start() - len(text) // 2))
            return (
                self.rewrite(text[: cut.start()])
                + cut.group()
                + self.rewrite(text[cut.end() :])
            )
        return self._rewrite_span(text)

    def _rewrite_span(self, text: str) -> str:
        """Use C4's greedy lookahead and publish only accepted tokens."""
        tok = self.tokenizer
        pending = _prefix(tok, text)
        if pending is None:
            return text

        import mlx.core as mx
        from mlx_lm.models.cache import trim_prompt_cache

        model = self.editor
        cache = model.make_cache()
        joined = tok.encode(tok.decode(pending) + text, add_special_tokens=False)
        source = joined[len(pending) :] if joined[: len(pending)] == pending else []
        output = []
        while len(output) < BUDGET:
            proposal = _draft(source, output, min(WINDOW, BUDGET - len(output) - 1))
            states = model.model(mx.array([pending + proposal]), cache=cache)
            logits = model.lm_head(states[:, -(len(proposal) + 1) :])
            greedy = mx.argmax(logits, axis=-1)[0].tolist()
            keep, rewind = _accept(proposal, greedy)
            if rewind and trim_prompt_cache(cache, rewind) != rewind:
                raise ValueError("Unexpected Nanbeige cache length")
            ended = tok.eos_token_id in keep
            accepted = keep[: keep.index(tok.eos_token_id)] if ended else keep
            output.extend(accepted)
            if ended:
                return tok.decode(output).strip() or text
            pending = [keep[-1]]
        return text

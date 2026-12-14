"""Nekoe's private stdin/stdout channel. Only the prepare command can download files."""

from __future__ import annotations

import argparse
import base64
import binascii
import json
import os
import re
import sys
import time
from collections import Counter
from pathlib import Path

import assets

CACHE = Path.home() / ".cache" / "fonlume-3"
PCM_BYTES = 90 * 16000 * 2
MAX_B64 = 4 * ((PCM_BYTES + 2) // 3)
# Foundation's JSONEncoder may escape every "/" in the base64 field.
MAX_LINE = 2 * MAX_B64 + 4096
ID = re.compile(r"[A-Za-z0-9._-]{1,96}")
NUMBERS = re.compile(r"[+-]?\d+(?:[.,:/-]\d+)*%?")
REPAIR = re.compile(
    r"\b(?:quer dizer|perdão|desculp[ae]|corrigindo|na verdade|melhor dizendo|"
    r"sorry|actually|i mean|make that|correction|rather|scratch that)\b",
    re.IGNORECASE,
)
NEGATIVE = re.compile(
    r"\b(?:não|nunca|jamais|sem|not|never|without|cannot)\b|n['’]t\b", re.IGNORECASE
)
CONDITIONAL = re.compile(r"\b(?:se|caso|talvez|if|unless|maybe)\b", re.IGNORECASE)
WORDS = re.compile(r"\w+")
CLOSING = re.compile(
    r"(?:^|(?<=[.!?])\s+)((?:muito )?obrigad[ao]|valeu|até mais|thanks|thank you)[.!]?$",
    re.IGNORECASE,
)


def numbers_preserved(source, draft):
    """Only an explicitly retracted number may disappear, with order preserved."""
    expected = iter(NUMBERS.findall(draft))
    next_value = next(expected, None)
    for token in NUMBERS.finditer(source):
        if token.group() == next_value:
            next_value = next(expected, None)
        else:
            following = source[token.end() : token.end() + 48]
            if not REPAIR.search(NUMBERS.split(following, maxsplit=1)[0]):
                return False
    return next_value is None


def checked_edit(raw: str, proposal: str) -> str:
    """Fall back to verbatim speech on warning signs, including novel numbers.

    This is intentionally conservative. It catches omissions and some changes
    of meaning but cannot prove factual or semantic equivalence.
    """
    text = proposal.strip()
    if not text or text == raw or any(m in text for m in ("<|", "<think>", "</think>")):
        return raw
    if any(ord(c) < 32 and c not in "\n\t" for c in text):
        return raw
    if not numbers_preserved(raw, text):
        return raw
    for pattern in (NEGATIVE, CONDITIONAL):
        if bool(pattern.search(raw)) != bool(pattern.search(text)):
            return raw
    closing = CLOSING.search(raw)
    if closing and not CLOSING.search(text):
        # C4 occasionally treats a final acknowledgment as a filler.
        if not closing.start() or closing[1].casefold() in text.casefold():
            return raw
        text += closing.group()
    source, draft = WORDS.findall(raw.casefold()), WORDS.findall(text.casefold())
    if not draft or len(draft) > 1.5 * len(source) + 1:
        return raw
    shared = sum((Counter(source) & Counter(draft)).values())
    if shared < len(draft) * 0.50 or (len(source) >= 9 and shared < len(source) * 0.45):
        return raw
    if len(source) >= 12 and not set(source[-4:]).intersection(draft[-6:]):
        return raw
    return text


def parse(request):
    import numpy as np

    audio = request["pcm"]
    language = request["language"]
    edit, preview = request.get("edit", True), request.get("preview", False)
    if (
        not isinstance(audio, str)
        or len(audio) > MAX_B64
        or language not in ("pt", "en", "auto")
        or type(edit) is not bool
        or type(preview) is not bool
    ):
        raise ValueError
    pcm = base64.b64decode(audio, validate=True)
    if len(pcm) % 2 or len(pcm) > PCM_BYTES:
        raise ValueError
    return np.frombuffer(pcm, "<i2").astype(np.float32) / 32768, language, edit, preview


def elapsed(start):
    return round((time.monotonic() - start) * 1000)


def handle(line, engine, send):
    """Release the recording and decoded strings as soon as this call returns."""
    identifier = ""
    try:
        request = json.loads(line)
        value = request["id"]
        if not isinstance(value, str) or not ID.fullmatch(value):
            raise ValueError
        identifier = value
        wave, language, edit, preview = parse(request)
    except (KeyError, TypeError, ValueError, binascii.Error, RecursionError):
        send({"type": "error", "id": identifier, "code": "input"})
        return

    start = time.monotonic()
    try:
        raw = engine.transcribe(wave, language).strip()
    except Exception:  # noqa: BLE001 - never forward decoder exceptions containing speech.
        send({"type": "error", "id": identifier, "code": "speech"})
        return
    speech_ms = elapsed(start)
    text, edit_ms = raw, 0
    if raw and edit and not preview:
        send({"type": "editing", "id": identifier, "raw": raw})
        start = time.monotonic()
        try:
            text = checked_edit(raw, engine.rewrite(raw))
        except Exception:  # noqa: BLE001 - preserve the transcript even on third-party errors.
            # An editor failure must never block or erase the user's transcript.
            text = raw
        edit_ms = elapsed(start)
    send(
        {
            "type": "result",
            "id": identifier,
            "raw": raw,
            "text": text,
            "preview": preview,
            "speechMS": speech_ms,
            "editMS": edit_ms,
        }
    )


def requests(stream, engine, send):
    while True:
        line = stream.readline(MAX_LINE + 1)
        if not line:
            return
        if len(line) > MAX_LINE:
            while line and not line.endswith(b"\n"):
                line = stream.readline(MAX_LINE + 1)
            send({"type": "error", "id": "", "code": "input"})
        else:
            handle(line, engine, send)
        del line


def offline(event, args):
    if event in ("socket.connect", "socket.getaddrinfo", "socket.sendto"):
        raise OSError("Offline dictation")


def serve():
    # Libraries, including native extensions, must never mix diagnostics with JSONL.
    output = os.fdopen(os.dup(sys.stdout.fileno()), "wb", buffering=0)
    with open(os.devnull, "wb") as sink:
        os.dup2(sink.fileno(), 1)
        os.dup2(sink.fileno(), 2)

    def send(event):
        output.write((json.dumps(event, ensure_ascii=False) + "\n").encode())

    os.environ.update(
        HF_HUB_OFFLINE="1",
        HF_HUB_DISABLE_TELEMETRY="1",
        HF_HUB_DISABLE_IMPLICIT_TOKEN="1",
        TRANSFORMERS_OFFLINE="1",
        DO_NOT_TRACK="1",
        TOKENIZERS_PARALLELISM="false",
    )
    sys.addaudithook(offline)
    try:
        paths = assets.prepare(CACHE, lambda _: None, offline=True)
    except (OSError, ValueError, KeyError, TypeError):
        send({"type": "fatal", "code": "weights"})
        return 1
    try:
        from inference import Engine

        engine = Engine(paths)
        engine.warmup()
    except Exception:  # noqa: BLE001 - isolate MLX, Metal and tokenizer startup failures.
        send({"type": "fatal", "code": "runtime"})
        return 1
    send({"type": "ready"})
    requests(sys.stdin.buffer, engine, send)
    return 0


def prepare(options):
    previous = -1

    def progress(event):
        nonlocal previous
        percent = 100 * event["done"] // event["total"]
        if percent != previous:
            print(f"\rFonlume 3   {percent:3}%", end="", file=sys.stderr, flush=True)
            previous = percent

    try:
        assets.prepare(
            CACHE, progress, offline=options.offline, materialize=options.materialize
        )
    except (OSError, ValueError) as exc:
        print(f"\nModel setup failed. {exc}", file=sys.stderr)
        return 1
    print("\nFonlume 3 verified.", file=sys.stderr)
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    setup = commands.add_parser("prepare")
    setup.add_argument("--offline", action="store_true")
    setup.add_argument("--materialize", action="store_true", help="Copy sibling files to cache")
    commands.add_parser("serve")
    options = parser.parse_args()
    try:
        return serve() if options.command == "serve" else prepare(options)
    except BrokenPipeError:
        return 0


if __name__ == "__main__":
    raise SystemExit(main())

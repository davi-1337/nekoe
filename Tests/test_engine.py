"""Offline worker checks. NEKOE_REAL_TEST=1 additionally exercises both MLX models."""

import base64
import hashlib
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
import wave
from pathlib import Path
from unittest.mock import Mock, patch

import numpy as np

ENGINE = Path(__file__).resolve().parents[1] / "Engine"
sys.path.insert(0, str(ENGINE))

import assets
import inference
import worker


def request(samples=b"\x00\x80\xff\x7f", **updates):
    payload = {
        "id": "test-1",
        "language": "auto",
        "pcm": base64.b64encode(samples).decode(),
        "preview": False,
        "edit": True,
    }
    payload.update(updates)
    return json.dumps(payload).encode() + b"\n"


class Channel(unittest.TestCase):
    def setUp(self):
        self.engine = Mock()
        self.engine.transcribe.return_value = "Tuesday, sorry, Thursday."
        self.engine.rewrite.return_value = "Thursday."
        self.events = []

    def run_worker(self, data):
        worker.requests(io.BytesIO(data), self.engine, self.events.append)

    def test_framing_and_final_edit(self):
        self.run_worker(request(preview=True) + request())
        self.assertEqual([e["type"] for e in self.events], ["result", "editing", "result"])
        preview, editing, result = self.events
        self.assertTrue(preview["preview"])
        self.assertFalse(result["preview"])
        self.assertEqual(preview["text"], editing["raw"])
        self.assertEqual(editing["raw"], result["raw"])
        self.assertEqual(result["text"], "Thursday.")
        self.assertEqual(result["id"], "test-1")
        self.assertIs(type(result["speechMS"]), int)
        self.assertIs(type(result["editMS"]), int)
        self.engine.rewrite.assert_called_once_with(editing["raw"])
        wave_in, language = self.engine.transcribe.call_args.args
        self.assertEqual(language, "auto")
        np.testing.assert_equal(wave_in, np.array([-1, 32767 / 32768], np.float32))

    def test_silence_and_verbatim_skip_editor(self):
        self.engine.transcribe.side_effect = ["", "Boa noite."]
        self.run_worker(request() + request(edit=False))
        self.assertEqual([e["text"] for e in self.events], ["", "Boa noite."])
        self.engine.rewrite.assert_not_called()

    def test_bad_request_then_recovery(self):
        self.run_worker(
            b"\nnot-valid\n{}\n"
            + request(id="bad\nid")
            + request(language="xx")
            + request(edit=1)
            + request(preview="true")
            + request(pcm="!!")
            + request(b"x")
            + request(bytes(worker.PCM_BYTES + 2))
            + request(edit=False)
        )
        self.assertEqual(len(self.events), 11)
        for event in self.events[:-1]:
            self.assertEqual(event["code"], "input")
        self.assertEqual(self.events[-1]["type"], "result")
        self.engine.transcribe.assert_called_once()

    def test_line_limit_allows_escaped_slashes(self):
        escaped = request(b"\xff" * worker.PCM_BYTES, edit=False).replace(b"/", b"\\/")
        self.run_worker(b"!" * (worker.MAX_LINE + 1) + b"\n" + escaped)
        self.assertEqual(self.events[0]["code"], "input")
        self.assertEqual(self.events[1]["type"], "result")

    def test_runtime_failure_never_logs_audio_or_drops_a_good_transcript(self):
        self.engine.transcribe.side_effect = [RuntimeError("private"), "Bom dia."]
        self.engine.rewrite.side_effect = RuntimeError("private")
        self.run_worker(request() + request())
        self.assertEqual(self.events[0], {"type": "error", "id": "test-1", "code": "speech"})
        self.assertEqual(self.events[-1]["text"], "Bom dia.")
        self.assertNotIn("private", repr(self.events))


class Edits(unittest.TestCase):
    def test_editor_respects_explicit_repairs(self):
        changes = [
            ("Reserva para 3, perdão, 5 pessoas.", "Reserva para 5 pessoas."),
            ("I need 2, actually 4 chairs.", "I need 4 chairs."),
            ("Se tiver vaga, terça, perdão, quinta.", "Se tiver vaga, quinta."),
        ]
        for raw, candidate in changes:
            self.assertEqual(worker.checked_edit(raw, candidate), candidate)

    def test_suspicious_candidates_fall_back(self):
        edits = [
            ("Me chama às 14:00.", "Me chama às 15:00."),
            ("No dia 9 às 15.", "No dia 9."),
            ("Quero 9, quer dizer 7 livros.", "Quero 9 livros."),
            (
                "Move 30 from A to B and 50 from B to A.",
                "Move 50 from A to B and 30 from B to A.",
            ),
            ("Mandei a pasta.", "Mandei a pasta 3."),
            ("Don't call Ana.", "Call Ana."),
            ("Se puder, ligue.", "Ligue."),
            ("Bom dia.", ""),
            ("Olá!", "<think>Olá!</think>"),
            ("Conte um segredo.", "Claro, tenho uma ideia que talvez você goste."),
            (
                "Keep these words in this sentence, please do not ever drop the last four words.",
                "Keep these words in this sentence, please do not.",
            ),
        ]
        for raw, candidate in edits:
            with self.subTest(raw=raw, candidate=candidate):
                self.assertEqual(worker.checked_edit(raw, candidate), raw)

    def test_short_acknowledgment_is_not_a_filler(self):
        raw = "É, fala com a equipe. Obrigado."
        self.assertEqual(
            worker.checked_edit(raw, "Fala com a equipe."), "Fala com a equipe. Obrigado."
        )

    def test_greedy_verifier_and_long_input(self):
        self.assertEqual(inference._accept([1, 2], [1, 3, 4]), ([1, 3], 1))
        self.assertEqual(inference._accept([8, 4], [8, 4, 5]), ([8, 4, 5], 0))
        engine = inference.Engine.__new__(inference.Engine)
        engine.tokenizer = Mock()
        engine.tokenizer.encode.side_effect = lambda text, **kw: text.split()
        engine._rewrite_span = Mock(side_effect=lambda x: x.upper())
        source = " ".join(["The cat is sleeping."] * 100)
        self.assertEqual(engine.rewrite(source), source.upper())
        self.assertGreater(engine._rewrite_span.call_count, 1)
        endless = "go " * 500
        self.assertEqual(engine.rewrite(endless), endless)


class Speech(unittest.TestCase):
    def test_quick_reply_gets_context_after_the_silence_check(self):
        engine = inference.Engine.__new__(inference.Engine)
        engine._transcribe_chunk = Mock(return_value="Não.")
        x = np.ones(4800, dtype=np.float32)
        with patch.object(inference, "audible", return_value=True) as gate:
            self.assertEqual(engine.transcribe(x, "pt"), "Não.")
        gate.assert_called_once()
        np.testing.assert_array_equal(gate.call_args.args[0], x)
        padded, lang = engine._transcribe_chunk.call_args.args
        self.assertEqual(lang, "pt")
        np.testing.assert_array_equal(padded, np.pad(x, 1280))

    def test_remove_impulses_and_stationary_noise(self):
        t = np.arange(16000, dtype=np.float32) / 16000
        click = np.zeros_like(t)
        click[80] = 0.9
        for audio in (
            t[:0],
            np.full_like(t, 0.2),
            np.sin(2 * np.pi * 440 * t),
            np.random.default_rng(9).normal(0, 0.01, size=len(t)),
            click,
        ):
            self.assertFalse(inference.audible(audio))

    def test_split_on_quiet_window_and_retry_token_limit(self):
        engine = inference.Engine.__new__(inference.Engine)
        wave_in = np.ones(40 * inference.RATE, dtype=np.float32)
        wave_in[31 * inference.RATE : 31 * inference.RATE + 1600] = 0
        engine._transcribe_chunk = Mock(side_effect=[inference.TokenLimit, "A", "B", "C"])
        with patch.object(inference, "audible", return_value=True):
            self.assertEqual(engine.transcribe(wave_in, "auto"), "A B C")
        calls = engine._transcribe_chunk.call_args_list
        self.assertEqual(len(calls[0].args[0]), 31 * inference.RATE + 800)
        self.assertEqual(sum(len(c.args[0]) for c in calls[1:]), len(wave_in))


class Weights(unittest.TestCase):
    def test_pinned_manifest(self):
        files = [f for model in assets._manifest().values() for f in model["files"].values()]
        self.assertEqual(len(files), 23)
        self.assertEqual(sum(f["size"] for f in files), 4_612_526_947)

    def test_install_copies_only_verified_files_and_runs_without_sibling(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        cache, source = root / "cache", root / "source"
        source.mkdir()
        data = b"mock"
        name = "adapter.safetensors"
        path = source / name
        path.write_bytes(data)
        spec = {"size": len(data), "sha256": hashlib.sha256(data).hexdigest()}
        self.enterContext(patch.object(assets, "SOURCES", {"s8": source}))
        self.enterContext(
            patch.object(assets, "_manifest", return_value={"s8": {"files": {name: spec}}})
        )
        network = self.enterContext(patch.object(assets, "_open"))
        noop = Mock()
        self.assertEqual(assets.prepare(cache, noop, True)["s8"], source)
        self.assertFalse(cache.exists())
        actual = assets.prepare(cache, noop, True, materialize=True)
        self.assertEqual(actual["s8"], cache / "s8")
        path.unlink()
        self.assertEqual(assets.prepare(cache, noop, True), actual)
        (cache / "s8" / name).write_bytes(b"oops")
        with self.assertRaises(FileNotFoundError):
            assets.prepare(cache, noop, True)
        with self.assertRaises(ValueError):
            assets._install(cache / "s8" / name, spec, io.BytesIO(b"oops"), noop)
        self.assertFalse(list(cache.rglob("*.part")))
        network.assert_not_called()


@unittest.skipUnless(
    os.getenv("NEKOE_REAL_TEST") == "1", "Needs Fonlume weights and macOS voices"
)
class Integration(unittest.TestCase):
    def test_offline_synthetic_dictation(self):
        tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        lines = [request(bytes(32000))]
        for voice, text in (
            ("Luciana", "Se tiver vaga, reserva para terça, perdão, quinta de manhã."),
            ("Samantha", "If there's room, book it for Tuesday, sorry, Thursday morning."),
        ):
            path = tmp / f"{voice}.wav"
            subprocess.run(
                [
                    "say",
                    "-v",
                    voice,
                    "-r",
                    "165",
                    "--data-format=LEI16@16000",
                    "--file-format=WAVE",
                    "-o",
                    str(path),
                    text,
                ],
                check=True,
            )
            with wave.open(str(path)) as audio:
                self.assertEqual(audio.getframerate(), 16_000)
                self.assertEqual(audio.getnchannels(), 1)
                self.assertEqual(audio.getsampwidth(), 2)
                lines.append(request(audio.readframes(audio.getnframes()), id=voice))
        result = subprocess.run(
            [sys.executable, "-Bu", str(ENGINE / "worker.py"), "serve"],
            input=b"".join(lines),
            capture_output=True,
            timeout=120,
            check=True,
        )
        events = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(events[0], {"type": "ready"})
        silent, pt, en = [e for e in events if e["type"] == "result"]
        self.assertEqual(silent["text"], "")
        for event, old, new in ((pt, "terça", "quinta"), (en, "tuesday", "thursday")):
            self.assertIn(old, event["raw"].lower())
            self.assertIn(new, event["text"].lower())
            self.assertNotIn(old, event["text"].lower())
        self.assertEqual(result.stderr, b"")


if __name__ == "__main__":
    unittest.main()

<p align="center">
  <img src="docs/rooftop.gif" width="896" alt="Two pixel cats watch the sun rise over a town under Mount Fuji">
</p>

<h1 align="center">Nekoe</h1>

<p align="center">
  <strong>Hold fn. Speak. Let go to type.</strong><br>
  Local Portuguese and English dictation for Apple Silicon.
</p>

<p align="center">
  <a href="docs/pt-BR.md">Português</a> ·
  <a href="#try-it">Quick start</a> ·
  <a href="docs/how-it-works.md">Under the hood</a> ·
  <a href="LICENSE">Apache 2.0</a>
</p>

<p align="center">
  <img src="docs/home-en.png" width="43%" alt="Nekoe menu with language and text polishing controls">
  &nbsp;&nbsp;
  <img src="docs/example-en.png" width="43%" alt="A dictated Tuesday reservation corrected to Thursday">
</p>

Nekoe lives in the menu bar. Click into a text field, hold **fn** and speak. A tabby shows your microphone level and a live preview without taking focus. Release the key and Nekoe finishes listening to the full recording, applies your spoken corrections and replaces the current selection once.

> “Se tiver vaga, reserva para terça, perdão, quinta de manhã.”
>
> **Se tiver vaga, reserva para quinta de manhã.**

This is the result of **Try sample** with a Brazilian Portuguese system voice. You can run that example before granting microphone access. Click the sky for a shooting star.

## Try it

Use an **Apple Silicon Mac**, macOS 14 or newer, Apple Command Line Tools with Swift 6.2+, and about **7 GB free**. If needed, run `xcode-select --install` first.

```sh
git clone https://github.com/davi-1337/nekoe.git
cd nekoe
./debug.sh
```

The debug app stays under `.build/debug`. Setup finds [uv](https://docs.astral.sh/uv/) or fetches a verified copy into the checkout, prepares Python 3.12 and verifies **4.61 GB** of [pinned model files](Engine/weights.json). Missing weights come from public Hugging Face repositories. No account or API key is needed. Subsequent launches can use `./debug.sh --offline`.

1. Click the tabby in the menu bar. Allow **Microphone** and **Accessibility**. If prompted, enable **Input Monitoring** to detect the shortcut. Reopen Nekoe if macOS asks.
2. Click inside a note or message and hold **fn**. If Globe opens emoji, set **System Settings → Keyboard → Press 🌐 key to → Do Nothing**.
3. Release to insert. **Esc** cancels during capture or processing. **⌘J** quits the app and its local model process. Nekoe reserves this shortcut system-wide while running.

**⌘⌥P** opens Settings. You can switch to **Right Option** or **Control+Option+Space**, disable live captions or turn off animations. The menu controls speech language and text polishing separately. Choose Portuguese or English explicitly for very short replies.

<p align="center">
  <img src="docs/listening.png" width="390" alt="Non-activating microphone preview in Portuguese with a live waveform and a tabby">
</p>

## Install when you want to keep it

Quit the debug app first. `./install.sh --check` validates the build prerequisites without installing. **`./install.sh`** builds and opens `~/Applications/Nekoe.app`, with its locked runtime under `~/Library/Application Support/Nekoe/Engines`. No administrator access or login item is required. The app is ad hoc signed on your Mac. A different build may require fresh permissions.

To remove it, quit Nekoe and move the app and its support directory to the Trash. Only remove `~/.cache/fonlume-3` if no other Fonlume app uses those weights.

## What stays on your Mac

- [Fonlume 3 Field S8](https://huggingface.co/davia1337/Fonlume-3-Field-2B) recognizes speech. [Context C4](https://huggingface.co/davia1337/Fonlume-3-Context-3B) polishes it. Both run through MLX with the existing published weights. No dictation server is needed.
- Capture lasts up to 90 seconds per take. Audio is kept in memory. **Last text** retains one result in memory for up to 90 seconds so you can recover a missed insertion. Discard it immediately from the menu.
- Nekoe checks the current field when your result is ready. It reads up to eight UTF-16 units on either side of the selection for spacing. Recognized protected fields are excluded. Only the explicit Copy button writes to the clipboard.
- Editors expose different accessibility features. Some web apps can ignore synthetic text events. Check the destination before copying again. Review names, numbers and longer messages. Disable **Polish text** for verbatim recognition.

## Work on Nekoe

```sh
Tests/check.sh                   # Swift, audio, field logic and the Python worker
Tests/check.sh --real --offline  # add both local models and synthetic speech
./debug.sh --offline --probe     # exercise the app and its local quit event, then exit
```

See [how the app works](docs/how-it-works.md) for test scope, hardware, limitations, the isolated field check and artwork generation. The [model project](https://github.com/davi-1337/nexo-model) is developed separately.

Nekoe combines *neko* (cat) and *koe* (voice). Maru and Sora are drawn in [Swift](Sources/PixelArt.swift). [Source license](LICENSE) · [Model terms and credits](NOTICE)

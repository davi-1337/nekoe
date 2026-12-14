# How Nekoe handles a take

The interaction follows [Wispr Flow’s hold and release gesture](https://docs.wisprflow.ai/articles/6409258247-starting-your-first-dictation) and the menu-bar approach of [OpenDictation](https://opendictation.org/). [Davi’s site](https://davi.fly/) inspired the interactive landscape. The two cats, icons, lighting and animation are drawn from integer grids in Swift.

<p align="center">
  <img src="setup.png" width="42%" alt="Permission controls">
  &nbsp;&nbsp;
  <img src="settings.png" width="42%" alt="Settings for the shortcut, interface language, preview and animation">
</p>

## From a key press to an edit

1. [Hotkeys](../Sources/Hotkeys.swift) registers the specific Carbon shortcuts and listens for physical transitions with a passive [event tap](https://developer.apple.com/documentation/coregraphics/cgevent/tapcreate%28tap%3Aplace%3Aoptions%3Aeventsofinterest%3Acallback%3Auserinfo%3A%29). Arrow keys carrying the function modifier cannot start a take. A missing modifier flag alone cannot end one. Esc invalidates the take and pending results. The app reserves ⌘J until exit.
2. [Microphone](../Sources/Microphone.swift) uses AVAudioEngine to feed a bounded queue and AVAudioConverter to produce 16 kHz mono signed PCM. The recording stops at 90 seconds. Device changes that invalidate a capture cancel it. The meter’s [nonactivating panel](https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/nonactivatingpanel) ignores clicks and cannot become key.
3. [Dictation](../Sources/Dictation.swift) gives each take and request a unique identifier. At most one inference request is in flight. While you speak, the optional preview uses up to the most recent nine seconds of audio. The full take goes next on release. A late preview, a duplicate result or a canceled job cannot insert. Short consecutive takes are serialized. A cold start can accept audio while weights load.
4. [LocalEngine](../Sources/Engine.swift) exchanges JSON lines with [worker.py](../Engine/worker.py) on private process pipes. The worker starts with offline settings, checks the model files and warms both models. Only the captured PCM goes to Python. A stalled or failed worker can be restarted from the panel. Quitting shuts down its child process.
5. [Inference](../Engine/inference.py) runs the published S8 adapter over six-bit Cohere Transcribe 2, then the C4 adapter over four-bit Nanbeige4.3-3B. Long recordings split near quiet intervals. A candidate edit with unfamiliar numbers, a changed negation or too little shared text can fall back to the raw transcript. These checks are heuristic. A long message can still lose information.
6. [Insertion](../Sources/Insertion.swift) resolves the currently focused field at delivery. It checks the owning app, security flags, editable state and selection, then rechecks focus before writing. Only a bounded slice around the selection is used to space the new text. The surrounding text is never sent to the models. In supported native controls, the app sets the AX selected text and checks the resulting range. For some web controls it sends Unicode key events to that process, preserving grapheme boundaries and rendering tabs or line breaks as spaces. It never presses Return. An ambiguous write is not retried.

## Scope and privacy

The application is a local, ad hoc signed build. It does not request administrator privileges, create a login item or modify the system’s Globe shortcut. Apple documents the [keyboard setting](https://support.apple.com/en-lk/guide/mac-help/-kbdm162/mac) and [microphone permission flow](https://developer.apple.com/documentation/bundleresources/requesting-authorization-for-media-capture-on-macos). Accessibility lets Nekoe update the target field. Input Monitoring may be needed to see key transitions. No general keystroke history is kept.

Nekoe intentionally does not collect a transcript archive. One recoverable phrase stays in memory for 90 seconds, or until replaced, discarded, screen lock, sleep or exit. The fixed sample uses `say` in a temporary directory that is removed after rendering. Downloaded weights and preferences persist. The destination app and the system clipboard retain what you explicitly send to them.

Some editors do not expose a reliable AX selection. A web editor can ignore Unicode events after accepting them. Check the destination before using **Last text**. There is no guarantee that a third-party app correctly identifies all protected fields. Avoid dictating secrets.

## Reproduce the checks

Run from the repository root on an Apple Silicon Mac. The first command sets up without opening the app. The later checks need both system voices, Luciana and Samantha.

```sh
./debug.sh --build
Tests/check.sh --offline --real
Tests/field.sh
./debug.sh --offline --probe
```

- `Tests/check.sh` type-checks both app configurations, verifies synthetic audio conversion and key transitions, tests AX policies on hidden controls and checks the Python worker. With `--real`, it runs the pinned models on synthetic speech in both languages.
- `Tests/field.sh` is optional. It exits with status 77 when the desktop is locked or the terminal lacks Accessibility permission. It creates its own invisible AppKit fixture, simulates the Fn transitions, changes selection after release and reads back both fields. It uses a test-only process resolver confined to the fixture. No permissions are requested. No global key events are posted.
- The debug probe brings up the real panel, runs a synthetic example and sends the app its own Carbon quit event. Close any running copy first. This checks registration and shutdown. Hardware Fn and microphone tests still need a person at the Mac.
- `Scripts/gallery.sh` regenerates the screenshots and banner. It also needs ffmpeg. The panel screenshots use a fixed animation frame and simulated permission states. Example text and timings come from the worker. The listening meter uses illustrative levels.

### Development measurements

On an M4 Pro Mac with macOS 26.7, a cold launch of the already-downloaded worker took about four to six seconds. In a local five-run check, median warm request time was 541 ms for a 4.52 s Portuguese clip and 457 ms for a 3.90 s English clip. These are synthetic, short examples and exclude microphone startup and field insertion.

In two separate end-to-end checks, release to verified field update took roughly 0.75 seconds, including an in-flight preview. The Portuguese input changed “terça, perdão, quinta” to “quinta” and retained the words and emoji on both sides of the selection. The integration check covers one type of isolated text view.

The published [weights and hashes](../Engine/weights.json) belong to the existing Fonlume 3 release. For model evaluations, see the [speech](https://huggingface.co/davia1337/Fonlume-3-Field-2B) and [editor](https://huggingface.co/davia1337/Fonlume-3-Context-3B) cards.

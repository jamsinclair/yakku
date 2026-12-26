<div align="center">

<img src="images/logo.png" width="128" alt="Yakku logo: a yak whose face is a speech bubble">

# Yakku

**Live translate for meetings, videos and more**, on your Mac.

[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
[![Platform: macOS 26 or later](https://img.shields.io/badge/platform-macOS%2026%2B-lightgrey?logo=apple)](#get-started)
[![Chip: Apple silicon](https://img.shields.io/badge/chip-Apple%20silicon-lightgrey)](#get-started)
[![Swift 6.2](https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white)](Package.swift)

</div>

Yakku is a free, open-source macOS app that transcribes and translates speech in real time, and shows it as live captions.
It works with any app that plays sound, such as Zoom, Microsoft Teams or YouTube in your browser. For a conversation in
the room, it can use your microphone. No bot joins your call.

**This is an early release**, so expect some rough edges. If something goes wrong, please
[open an issue](https://github.com/jamsinclair/yakku/issues).

![Live captions in English for a meeting in Japanese, with the original text and speaker labels](images/captions.jpg)

- Captions translated into 21 languages, with optional speaker labels for meetings that you can change to names
- Transcripts saved as plain text, in the original language and in yours
- No account, API key or subscription

## Privacy

Speech recognition and translation run on your Mac. Yakku does not keep audio, and saves transcripts in a folder on your
Mac. Yakku only needs the internet to download models, and to check GitHub for a new version once a day. You can turn the
check off in Settings. It sends nothing about you or what was said. Two translation options have exceptions:

- **Apple Translation** works on your Mac, but Apple
  [may collect usage data](https://developer.apple.com/documentation/translation/translationsession), such as the
  languages used. This does not include what was said.
- **Ollama cloud models** send the text to Ollama's servers. Local Ollama models do not.

## Get started

You need a Mac with Apple silicon and macOS 26 or later.

1. Download the DMG file from the [latest release](https://github.com/jamsinclair/yakku/releases/latest).
2. Open it and drag Yakku to the Applications folder. Then open Yakku from Applications. When macOS says it could not
   verify the app, click **Done**, not **Move to Trash**.
3. Open **System Settings > Privacy & Security** and scroll down to **Security**.
4. Next to the message about Yakku, click **Open Anyway**. The button is there for about an hour after you try to open
   the app.
5. Click **Open Anyway** again, and enter your password if asked.

macOS blocks Yakku the first time because it is free, and made without a paid Apple developer account, so Apple has not
checked it. You only need to do this once, because Yakku then updates itself. Only do it for a copy from this repository.

Setup recommends models for your languages and your Mac. Nothing downloads until you agree.
Then choose what to listen to and the languages, and click **Start Captions**.

![The start screen, with the app to listen to, the microphone and the languages](images/start.jpg)

### Building it yourself

You also need Xcode 26 or later.

```sh
./scripts/build-app.sh
open build/Yakku.app
```

A copy you build yourself does not update itself.

## Choosing models

Setup recommends models for your Mac. You can change them in Settings.

### Transcription

| Model | Languages | Download | |
|---|---|---|---|
| [Cohere Transcribe 2 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano) | 14, including Japanese, Chinese and Korean | 0.5 GB | The default. Fast and accurate |
| [Cohere Transcribe 2](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) | The same 14 | 4.3 GB | More accurate, but slower. Uses about 4 GB of memory |
| [NVIDIA Parakeet, European](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) | 25 European languages | 0.5 GB | Very fast |
| [NVIDIA Parakeet, English](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) | English | 0.5 GB | Very fast |
| [Apple](https://developer.apple.com/documentation/speech/speechtranscriber) | Many, one at a time | Managed by macOS | Fast. Less accurate than Cohere in Japanese |

### Translation

| Model | Download | Memory | |
|---|---|---|---|
| [Apple Translation](https://developer.apple.com/documentation/translation) | Managed by macOS | Very little | Fine for simple sentences |
| [PLaMo 2B](https://huggingface.co/pfnet/plamo-3-translate-2b) | 1.8 GB | 2 GB | Fast and small. You must accept its license, and register for work use |
| [Gemma E4B](https://huggingface.co/google/gemma-4-E4B-it) | 5.2 GB | 5 GB | Better at misheard words |
| [Gemma 12B](https://huggingface.co/google/gemma-4-12B-it) | 7 GB | 8 GB | Most accurate, but slower |

In our Japanese to English tests, PLaMo and Gemma were more accurate than Apple Translation.

### More models with Ollama

Yakku can also translate with models from [Ollama](https://ollama.com). Download one, for example with
`ollama pull gemma4:12b`, and keep Ollama running. Then choose it in Settings under **Translation model**.

Choose a general language model, such as Gemma or Qwen. Translation-only models, such as
[TranslateGemma](https://ollama.com/library/translategemma), need their own prompt format. Yakku supports that format
only for PLaMo 3 Translate.

### Removing models

To free up space, open **Settings > Models** and click **Remove…** next to **Unused models**. This removes the Cohere,
Gemma and PLaMo models you are not using. You can download them again later. The button is hidden during captions and
when there is nothing to remove.

Some models are kept elsewhere:

- **NVIDIA Parakeet** is in `~/Library/Application Support/FluidAudio/Models`, in the folders that start with
  `parakeet-tdt-0.6b`. Other apps can use them too, so only delete them in Finder if no other app needs them.
- **Apple's translation languages** are in **System Settings > General > Language & Region > Translation Languages**.
- **Ollama models** can be removed with `ollama rm` and the model's name.

### Uninstalling

1. Quit Yakku and move it to the Trash.
2. In Finder, choose **Go > Go to Folder**, open `~/Library/Application Support/Yakku` and delete the `Models` folder.
   Your transcripts are next to it, in `Transcripts`. Delete that too if you do not want to keep them.
3. If no other app uses them, also delete these from `~/Library/Application Support/FluidAudio/Models`: the folders that
   start with `parakeet-tdt-0.6b`, `nemotron-3-diarization` (speaker labels) and `silero-vad` (voice detection).

## Why "Yakku"?

In Japanese, *yaku* (訳) means translation, and *yaku* (ヤク) is also a yak. There are too many apps like this one, and all
the good names were taken. Hard yakka to find a name.

## License

Yakku is available under the [MIT License](LICENSE). The models have licenses of their own.

Yakku is built with [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT) and
[FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0). Their licenses are in
[Support/Licenses](Support/Licenses) and inside the app.

**Built with PLaMo.** PLaMo 3 Translate is by Preferred Networks, Inc. and is provided under the
[PLaMo Community License](https://plamo.preferredai.jp/info/plamo-community-license-en).

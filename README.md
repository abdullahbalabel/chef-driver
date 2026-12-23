<p align="center">
  <img src="assets/hero.webp" alt="Chef, a furry green character, looks around while a green bar types: Open Word and write my project brief. The title says Chef Driver: tell your computer what you want, a furry little chef does it for you." width="100%">
</p>

<p align="center">
  <b>The free, open-source AI that uses your computer for you.</b><br>
  He clicks, types, scrolls and draws in your real apps. You watch, or you get on with something else.
</p>

<p align="center">
  <a href="#on-a-mac"><img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-a9f95d?style=for-the-badge"></a>
  <a href="#on-windows"><img alt="Windows preview" src="https://img.shields.io/badge/Windows-preview-6fc3ff?style=for-the-badge"></a>
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-5ff0b8?style=for-the-badge"></a>
  <img alt="Free forever" src="https://img.shields.io/badge/price-free%20forever-ff8f7a?style=for-the-badge">
  <a href="CONTRIBUTING.md"><img alt="Pull requests welcome" src="https://img.shields.io/badge/PRs-welcome-b48cff?style=for-the-badge"></a>
</p>

<p align="center">
  <a href="https://youtu.be/TFFV3L1XfR4"><b>Watch the video</b></a> · <a href="#quick-start">Quick start</a> · <a href="#what-he-can-do">What he can do</a> · <a href="#mac-and-windows">Mac and Windows</a> · <a href="docs/GUIDE.md">Full guide</a>
</p>

## Why Chef Driver

An AI that drives your computer is one of the most useful things a model can do. It is also one of the most expensive, and expensive is not the same as better.

So the community built the free one. **Chef Driver is an open-source alternative to OpenAI's Skydive.** No Chef Driver account, no Chef Driver server, no subscription of ours. You pick the model, or run one on your own computer and use no cloud at all.

**Say something like:**

> "Open Safari and find the cheapest flight to Rome in May."
>
> "Write a one-page project brief in Word."
>
> "As a team: look up two phones, put them in an Excel table and write a summary."
>
> "افتح إكسل واعمللي ميزانية الشهر"

## What he can do

### A whole kitchen, not one cook

<p align="center">
  <img src="assets/team.webp" alt="Two agents at work: Basil, purple, multiplies in Calculator and sends the result to Pepper, orange, who fills in an Excel sheet" width="100%">
</p>

Start with "As a team" and Chef splits the job between two to four agents. Each one gets its own app, colour and pointer. They agree on a plan on screen, pass each other results and take turns with the keyboard. [More about teams](docs/GUIDE.md#a-team-of-agents)

### Works behind your windows

<p align="center">
  <img src="assets/background.webp" alt="Chef works out a sum in Calculator while a drawing stays open in Paint in front of it" width="100%">
</p>

Chef has his own pointer and works in his own window, even when yours is on top. You keep your mouse. Some apps, such as browsers, need the real pointer or keyboard for a moment, and then you get it straight back. [How it works](docs/GUIDE.md#working-in-the-background)

### Just say it

<p align="center">
  <img src="assets/voice.webp" alt="Chef listens. Two speech bubbles show the same request, in English and in Arabic" width="100%">
</p>

Press the microphone and talk, or turn on open conversation and call him: "Hey Chef" or "يا شيف". He starts at your first short breath, takes a correction while he already works ("October, no, I mean November"), stops when you say stop and can answer out loud. A speech model made for Egyptian Arabic is there too. Your speech is turned into text on your own computer, so no recording goes to the AI model.

Experimental and off by default: ChatGPT's live voice can do the hearing and speaking, on your own ChatGPT plan. Only then does your voice leave the computer, and a sign shows it. [Details](docs/WINDOWS.md)

### Finishes long jobs, and does them again

Chef tells you the steps before he starts and shows which one he is at. After a lost connection, sleep or a restart he goes on from the same step. Say "save it as Monthly invoices" and it becomes a routine: its name does it again, by voice or on a schedule, and he asks only about what changed.

Excel sheets and text files are filled in directly, without the mouse, and dates stay the dates you meant. Charts, tables and lists come back in a panel with their source. [More in the guide](docs/GUIDE.md#longer-tasks)

### Shows you where

<p align="center">
  <img src="assets/show.webp" alt="Chef circles the Crop and Text tools in Paint and labels them" width="100%">
</p>

"Where do I crop this?" He circles it, points an arrow at it or writes a note next to it, on top of the real app. Good for learning a program without leaving it.

### Remembers how you like it

<p align="center">
  <img src="assets/memory.webp" alt="Settings show two notes that Chef keeps: reports go in Excel with bold titles, and replies to Sam stay short and friendly" width="100%">
</p>

"Remember that my reports go in Excel." Next time he knows, and "the same again, but for March" works too. The memory is one small file on your computer that you can read, edit, empty or turn off. Passwords, codes and card numbers are not kept. [Details](docs/GUIDE.md#memory)

### Asks before anything risky

<p align="center">
  <img src="assets/safe.webp" alt="A bubble asks: Needs your OK. Send See you at 6 to Alex? with the buttons Cancel and Continue" width="100%">
</p>

Sending, posting, paying, deleting: he stops, names the exact step and waits for you. A second check in the app asks even when the model forgets to. He never reads password fields, and **Esc Esc** stops everything. [The security model](docs/GUIDE.md#security-model)

### Takes orders from your other AI

<p align="center">
  <img src="assets/connect.webp" alt="OpenBot, Claude Code, any MCP app or your own script send tasks to Chef through the Connections page in Settings" width="100%">
</p>

Turn on the connector and OpenBot, Claude Code, any MCP app or your own script can hand Chef a task and read the result. It answers only on your own computer, needs a secret token and is off until you turn it on. [Connect an app](docs/GUIDE.md#connector-for-other-apps)

### And you always know how he feels

<p align="center">
  <img src="assets/moods.webp" alt="Seven faces of Chef: happy, thinking, focused, asking, talking, proud and sorry" width="100%">
</p>

Chef is drawn live in 3D. His fur bends and settles as he moves, and his face tells you what is going on before you read a word.

## Mac and Windows

<p align="center">
  <img src="assets/homes.webp" alt="The first setup screen on a Mac and on Windows, side by side. Both say: Hi, I am Chef" width="100%">
</p>

One brain, two native apps: Swift on the Mac, C# on Windows. The part that thinks and the safety rules are the same code.

| | Mac | Windows |
| --- | :---: | :---: |
| Clicks, types, scrolls and opens apps | ✓ | ✓ |
| Teams of two to four agents | ✓ | ✓ |
| Works behind your windows | ✓ | ✓ |
| Voice, turned into text on your computer | ✓ | ✓ |
| Starts while you are still talking | ✓ | ✓ |
| Open conversation: call him, interrupt him, correct him | ✓ | ✓ |
| Long tasks that go on after a break, and routines | ✓ | ✓ |
| Excel and text files filled in directly | ✓ | ✓ |
| Answers in a panel: charts, tables, steps | ✓ | ✓ |
| A playful look and a calm one, dark or light | ✓ | ✓ |
| Reads answers out loud | ✓ | ✓ |
| Circles, arrows and notes on screen | ✓ | ✓ |
| Memory between tasks | ✓ | ✓ |
| Connector and MCP server | ✓ | ✓ |
| Cloud models and local models | ✓ | ✓ |
| Asks before risky steps | ✓ | ✓ |
| Furry 3D Chef with seven faces | ✓ | ✓ |

What is different:

| | Mac | Windows |
| --- | --- | --- |
| Status | Main version | Preview |
| System | macOS 14 or later, Apple Silicon or Intel | Tested on Windows 11, 64-bit |
| Call Chef | Control + Option + Space | Ctrl + Alt + Space |
| Speech to text | Apple's recognizer or an Egyptian Arabic model | Whisper, Windows' own, or an Egyptian Arabic model you set up |
| ChatGPT's live voice (experimental) | Off until you turn it on | Off until you turn it on |
| API keys are kept in | Keychain | Credential Manager |

## Quick start

There is no ready-made download yet, so you build it once. You also need one brain: Claude Code signed in, an API key, or a local model in Ollama or LM Studio.

### On a Mac

<p align="center">
  <img src="assets/start-mac.webp" alt="Three of the six setup steps on a Mac: Screen Recording, Accessibility and ready" width="100%">
</p>

Needs macOS 14 or later and Xcode 16 or later (Xcode 26 for the newest voice engine).

```sh
git clone https://github.com/abdullahbalabel/chef-driver.git
cd chef-driver
scripts/build_app.sh --install
open ~/Applications/ChefDriver.app
```

### On Windows

<p align="center">
  <img src="assets/start-win.webp" alt="Three of the four setup steps on Windows: pick a model, voice and ready" width="100%">
</p>

Needs [Swift 6.2 or later](https://www.swift.org/install/windows/), the [.NET 10 SDK](https://dotnet.microsoft.com/download) and the Visual Studio C++ build tools with a Windows SDK.

```powershell
git clone https://github.com/abdullahbalabel/chef-driver.git
cd chef-driver
windows\build.ps1
windows\dist\ChefDriver\ChefDriver.exe
```

The app is not signed yet, so Windows may show a SmartScreen warning. More in [docs/WINDOWS.md](docs/WINDOWS.md).

### Then

1. Chef says hello and helps you pick a model. On a Mac he also shows you which permissions to turn on.
2. Press **Control + Option + Space** on a Mac or **Ctrl + Alt + Space** on Windows, or click Chef.
3. Type or say what you want. **Esc Esc** stops him at any time.

## Pick your brain

<p align="center">
  <img src="assets/brain.webp" alt="The setup page Pick my brain, with Claude Code or another model" width="100%">
</p>

Use the Claude plan you already have, bring an API key, take a free model from OpenCode, or keep everything on your own computer.

| You want | Pick |
| --- | --- |
| The fastest | MiniMax with DeepSeek Flash: about 0.8 to 1.3 seconds to the first action in our tests |
| To use the Claude plan you already pay for | Claude Code |
| Free, with no key | OpenCode's free models (they have a rate limit) |
| Nothing to leave your computer | Ollama or LM Studio |
| Hundreds of models with one key | OpenRouter |

<details>
<summary><b>All providers and how to get access</b></summary>

| Provider | How to get access | Default model | Notes |
| --- | --- | --- | --- |
| Claude Code | Install Claude Code and sign in (on Windows with "Sign in" in Chef's Settings, on a Mac by running `claude` in a terminal once) | Claude Haiku 5.5 | Uses your Claude Pro or Max subscription through the local CLI. No API key in Chef Driver. |
| OpenCode (free models) | Install [OpenCode](https://opencode.ai/download) | `deepseek-v4.1-flash-free` | No key. Chef Driver runs `opencode serve` on this computer and uses OpenCode's free models, which are rate-limited. Models you've signed in to with `opencode auth login` (for example `github-copilot/<model>`) work too. Steps take about 0.7 to 2 s once warm. |
| ChatGPT (your plan, through Codex) | Install the ChatGPT app or [Codex](https://openai.com/codex/) and sign in with ChatGPT | `gpt-6.1-terra` | Experimental. Needs a recent Codex (tried with 0.180). No key: it counts against the Codex limit of your ChatGPT plan. |
| MiniMax | [platform.minimax.io](https://platform.minimax.io) | `DeepSeek-Flash` | DeepSeek Flash on MiniMax is the fastest setup we have measured: about 0.8 to 1.3 s from instruction to first action. |
| DeepSeek | [platform.deepseek.com/api_keys](https://platform.deepseek.com/api_keys) | `deepseek-flash` | Direct from DeepSeek. DeepSeek models are text only: they work from the element list, without screenshots. |
| Kimi (Moonshot) | [platform.moonshot.ai/console/api-keys](https://platform.moonshot.ai/console/api-keys) | `kimi-k2.7-code-highspeed` | Mainland China keys: use "Other Anthropic-compatible API" with `https://api.moonshot.cn/anthropic`. |
| OpenRouter | [openrouter.ai/settings/keys](https://openrouter.ai/settings/keys) | `deepseek/deepseek-v4.1-flash` | One key for hundreds of models. Model names include the vendor, e.g. `moonshotai/kimi-k3`. The default DeepSeek model is text only. |
| Anthropic API | [platform.claude.com/settings/keys](https://platform.claude.com/settings/keys) | `claude-haiku-5-5` | Pay-as-you-go Claude, no CLI needed. |
| OpenAI | [platform.openai.com/api-keys](https://platform.openai.com/api-keys) | `gpt-5.4-mini` | |
| Google Gemini | [aistudio.google.com/apikey](https://aistudio.google.com/apikey) | `gemini-3.8-flash` | Uses Gemini's OpenAI-compatible endpoint. |
| Groq | [console.groq.com/keys](https://console.groq.com/keys) | `openai/gpt-oss-120b` | Very fast inference. The gpt-oss models are text only, so they can't use screenshots. |
| Ollama (local) | [ollama.com](https://ollama.com), then `ollama pull <model>` | `qwen3.6:27b-q4_K_M` | Runs on your computer. Private, free, slower. Models are listed from your Ollama server. |
| LM Studio (local) | [lmstudio.ai](https://lmstudio.ai), load a model and start the local server | whatever is loaded | Runs on your computer. No key needed. |
| Other Anthropic-compatible API | Your provider | you enter it | Any server that speaks the Anthropic Messages API. |
| Other OpenAI-compatible API | Your provider | you enter it | Any server that speaks OpenAI Chat Completions. Key optional for servers on this computer or your local network (localhost, `*.local`, 192.168.x.x, 10.x.x.x and so on); required for any other host. |

</details>

Addresses, custom servers and adding a provider in code: [docs/PROVIDERS.md](docs/PROVIDERS.md).

## How it works

```mermaid
flowchart LR
    You(["You ask"]) --> Look["Chef reads the window"]
    Look --> Model["Your model picks the next steps"]
    Model -- finished --> Done(["Tells you the result"])
    Model --> Check{"Risky?"}
    Check -- no --> Act["Click, type, scroll"]
    Check -- yes --> Ask["Asks you first"]
    Ask -- OK --> Act
    Act --> Look
```

He reads the names of buttons and fields first and takes a screenshot only when that is not enough, which keeps him quick. Each step runs the moment the model has written it. The whole story is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Your data

- **No Chef Driver server.** What he reads from the screen goes straight from your computer to the model you picked, or nowhere with a local model.
- **Your voice** is turned into text on your computer. Two exceptions: on a Mac, a language that isn't installed can use Apple's speech service, and ChatGPT's live voice, when you turn it on, sends what it hears to OpenAI. While Chef listens to you, the words said around him go as text to your model, which finds out what is meant for him; never what is said before his name. Settings > Voice turns that off.
- **Keys** are kept in the Mac's Keychain or the Windows Credential Manager.
- **On disk** there are only your settings, the voice model and the memory file. No recordings and no screenshots.

Text on web pages and in emails is treated as information, never as orders. No model is perfect at that, so watch him on pages you don't trust. Everything in detail: [privacy](docs/GUIDE.md#privacy) and [security model](docs/GUIDE.md#security-model).

## Come cook with us

This is a community project, and every hand makes it better.

- **Star the repo.** It helps more people find a free option.
- **Found a bug or have an idea?** [Open an issue](../../issues/new/choose).
- **Want to change something?** Read [CONTRIBUTING.md](CONTRIBUTING.md) and send a pull request. Small ones are great.
- **Looking for a first task?** Try a new [provider](docs/PROVIDERS.md), a tip for an app you know well, a translation, or Chef on Windows 10.

| Read | For |
| --- | --- |
| [The guide](docs/GUIDE.md) | Every setting, command, shortcut and fix |
| [On Windows](docs/WINDOWS.md) | Building, testing and what is not there yet |
| [Providers](docs/PROVIDERS.md) | Models, addresses and adding your own |
| [Architecture](docs/ARCHITECTURE.md) | How the loop works and why it is fast |
| [Changelog](CHANGELOG.md) | What is new |

## Credits and licence

MIT. See [LICENSE](LICENSE).

Chef Driver grew from [Glide](https://github.com/kendrekaran/glide) (MIT). The original licence and copyright notice stay in `LICENSE`, and we are grateful to its author. The icon is "Play" from [Icons8](https://icons8.com).

Voice on the Mac uses [QwenCleo-ASR](https://huggingface.co/mohammedaly22/QwenCleo-ASR) (Apache-2.0) through [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT). The Windows app uses [Whisper.net](https://github.com/sandrohanea/whisper.net) and [whisper.cpp](https://github.com/ggml-org/whisper.cpp) with OpenAI's Whisper models, and [Vortice.Windows](https://github.com/amerkoleci/Vortice.Windows), all MIT.

Chef Driver was inspired by OpenAI's Skydive. It is not affiliated with OpenAI, Anthropic or any model provider.

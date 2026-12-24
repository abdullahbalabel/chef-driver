<h1 align="center">Chef Driver</h1>

<p align="center">
  <b>Say what you want. He does it on your own computer.</b><br>
  A free, open-source AI that clicks, types and scrolls in your real apps, and asks before anything risky.
</p>

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="assets/page/hero-still.webp">
    <img src="assets/page/hero.webp" alt="A dark Mac with a quiet bar around its notch. The bar hears: put the December invoices in a table and write the message to Accounts. It shows three steps, a grey hand gives a thumb up, the table and the message fill in, and the bar asks before it sends." width="100%">
  </picture>
</p>

<p align="center">
  <a href="#on-a-mac"><img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-a5dfae?style=flat-square&labelColor=1f2226"></a>
  <a href="#on-windows"><img alt="Windows preview" src="https://img.shields.io/badge/Windows-preview-9dbdf0?style=flat-square&labelColor=1f2226"></a>
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-a5dfae?style=flat-square&labelColor=1f2226"></a>
  <img alt="Free" src="https://img.shields.io/badge/price-free-a5dfae?style=flat-square&labelColor=1f2226">
  <a href="CONTRIBUTING.md"><img alt="Pull requests welcome" src="https://img.shields.io/badge/PRs-welcome-a5dfae?style=flat-square&labelColor=1f2226"></a>
</p>

<p align="center">
  <a href="https://abdullahbalabel.github.io/chef-driver/"><b>Website</b></a> · <a href="#what-he-can-do">What he can do</a> · <a href="#mac-and-windows">Mac and Windows</a> · <a href="#quick-start">Quick start</a> · <a href="docs/GUIDE.md">Full guide</a> · <a href="https://youtu.be/TFFV3L1XfR4">Video</a>
</p>

## Why Chef Driver

- **It works in the apps you already have.** Excel, Word, your browser, your mail. Nothing to move or connect first.
- **You choose the brain.** Your Claude plan, an API key, a free model, or a model on your own computer.
- **It is yours.** No account with us, no server of ours, no subscription. The code is open, under the MIT licence.

Say something like:

> "Find the cheapest flight to Rome in May." · "Write a one-page project brief in Word."
>
> "افتح إكسل واعمللي ميزانية الشهر"

## What he can do

### Talk to him, the way you talk

<p align="center">
  <img src="assets/page/voice.webp" alt="The bar around the notch says: I stopped to listen. Below it are the words: October, no, I mean November. A budget table is open behind it." width="100%">
</p>

Press the microphone, or turn on open conversation and call him: "Hey Chef" or "يا شيف". He begins at your first short breath. Correct him while he works ("October, no, I mean November") and he changes the rest and keeps what is done. Say "stop" and he stops.

He understands Arabic and English, and there is a speech model made for Egyptian Arabic. Your speech becomes text on your own computer; [two exceptions](#your-data) are listed below. [More about talking](docs/GUIDE.md#open-conversation)

### Your hand in place of the mouse

*On the Mac now, planned for Windows.*

<p align="center">
  <img src="assets/page/hand.webp" alt="A grey hand points with one finger beside a dark Mac. On its screen a green ring stands on the Slideshow button, which glows. A small hand sign beside the notch shows that this is on." width="100%">
</p>

Point at the screen from your chair. The camera of the Mac sees your hand, a green ring follows your finger, and the button under it lights up.

<table>
<tr>
<td width="33%" valign="top"><img src="assets/page/hands/point.webp" alt="A grey hand raises one finger and moves; cards on a small dark Mac light up where it points" width="100%"><br><b>Point</b><br>A finger up is the pointer. A ring on the screen follows it.</td>
<td width="33%" valign="top"><img src="assets/page/hands/click.webp" alt="Thumb and forefinger meet for a moment, and a button on the Mac is pressed" width="100%"><br><b>Click</b><br>Thumb and finger together, and open again.</td>
<td width="33%" valign="top"><img src="assets/page/hands/scroll.webp" alt="The hand holds a pinch and moves up; the page on the Mac scrolls" width="100%"><br><b>Scroll</b><br>Keep them together and move your hand up or down.</td>
</tr>
<tr>
<td width="33%" valign="top"><img src="assets/page/hands/drag.webp" alt="The hand pinches a file, carries it to a folder and opens to let it go" width="100%"><br><b>Take and carry</b><br>Pinch, hold half a second, move, and let go.</td>
<td width="33%" valign="top"><img src="assets/page/hands/palm.webp" alt="An open palm in front of the Mac; a ring fills and the running work stops" width="100%"><br><b>Stop</b><br>An open palm for half a second stops Chef.</td>
<td width="33%" valign="top"><img src="assets/page/hands/thumb.webp" alt="A thumb goes up and the question on the Mac becomes a green tick; a thumb down makes it a red cross" width="100%"><br><b>Yes or no</b><br>Thumb up or down, when he asks about his plan.</td>
</tr>
</table>

<details>
<summary><b>Ten more, for your hands and your head</b></summary>
<br>

<table>
<tr>
<td width="50%" valign="top"><img src="assets/page/hands/flick.webp" alt="An open hand is pushed up and the page on the Mac moves on" width="100%"><br><b>Turn the page</b><br>Push an open hand up or down.</td>
<td width="50%" valign="top"><img src="assets/page/hands/zoom.webp" alt="Two hands pinch and move apart; the page on the Mac grows" width="100%"><br><b>Zoom</b><br>Pinch with both hands, then move them apart.</td>
</tr>
<tr>
<td width="50%" valign="top"><img src="assets/page/hands/menu.webp" alt="A second finger goes up beside the first and a menu opens on the Mac" width="100%"><br><b>Open the menu</b><br>Stretch a second finger beside the first.</td>
<td width="50%" valign="top"><img src="assets/page/hands/maximize.webp" alt="A fist opens wide, a ring fills, and the window grows to the whole screen" width="100%"><br><b>Fill the screen</b><br>Open your fist wide and hold for a second.</td>
</tr>
<tr>
<td width="50%" valign="top"><img src="assets/page/hands/minimize.webp" alt="An open hand closes, a ring fills, and the window goes down to the Dock" width="100%"><br><b>Put the window away</b><br>Close your open hand and hold for a second.</td>
<td width="50%" valign="top"><img src="assets/page/hands/swipe.webp" alt="An open hand is pushed sideways and the slide on the Mac changes" width="100%"><br><b>Next slide</b><br>Push an open hand sideways while you present. It closes his card, too.</td>
</tr>
<tr>
<td width="50%" valign="top"><img src="assets/page/hands/nod.webp" alt="A grey head nods and the question on the Mac becomes a tick; it shakes and becomes a cross" width="100%"><br><b>Nod</b><br>Nod for yes or shake your head for no, for the same questions as the thumb.</td>
<td width="50%" valign="top"><img src="assets/page/hands/ear.webp" alt="A hand goes up beside the ear and the microphone on the Mac turns on" width="100%"><br><b>Hand at your ear</b><br>He starts to listen, as if you had said “Hey Chef”.</td>
</tr>
<tr>
<td width="50%" valign="top"><img src="assets/page/hands/lips.webp" alt="A finger goes to the lips and the sound of the Mac is turned off" width="100%"><br><b>Finger on your lips</b><br>The sound of the Mac goes off, and on again the next time.</td>
<td width="50%" valign="top"><img src="assets/page/hands/away.webp" alt="The person leaves while the Mac works; when they are back, a card shows the result" width="100%"><br><b>You left and came back</b><br>He tells you how far he is.</td>
</tr>
</table>

</details>

The films show the movements; the screens in them are simplified.

- **The camera is on only while you use it**, or while you try it in Settings > Hand. The picture is read on your Mac, and is never kept and never sent.
- **A gesture never approves a risky step.** A thumb or a nod can say yes to Chef's plan. When he asks about paying, sending or deleting, it can only refuse; yes takes your voice or the mouse.
- **Off until you turn it on:** Settings > Hand, the hand in Chef's bar, or Control + Option + H. Every extra gesture has its own switch.

[Every gesture in detail](docs/GUIDE.md#your-hand-in-place-of-the-mouse)

### He asks before anything risky

<p align="center">
  <img src="assets/page/ask.webp" alt="The bar asks: Send December invoices to Accounts? with the buttons Continue and Cancel, and: or say yes. The finished message is open below it." width="100%">
</p>

Sending, posting, paying, deleting: he stops, names the exact step and waits. A second check in the app asks even when the model forgets to. To pay or delete by voice you say a word that is shown on the screen, a different one each time. Passwords are never read, and **Esc Esc** stops everything. [The security model](docs/GUIDE.md#security-model)

### More he does for you

<table>
<tr>
<td width="50%" valign="top"><img src="assets/page/small/background.webp" alt="You write a holiday plan in front. Behind it, a small ring with the name Chef fills in a table of invoices." width="100%"><br><b>Works behind your windows</b><br>He has a pointer of his own and works in his own window while you go on in yours. Some apps, such as browsers, need the real one for a moment. <a href="docs/GUIDE.md#working-in-the-background">More</a></td>
<td width="50%" valign="top"><img src="assets/page/small/team.webp" alt="Three agents at work: Basil reads a page about a tower, Pepper fills in a table, Mango writes a sentence." width="100%"><br><b>A team, when one is not enough</b><br>Say "As a team" and two to four agents share the job, each in its own app and colour. They agree on a plan and pass each other what they find. <a href="docs/GUIDE.md#a-team-of-agents">More</a></td>
</tr>
<tr>
<td width="50%" valign="top"><img src="assets/page/small/long.webp" alt="A card says: Stopped at step 3 of 4, the connection was lost, with the buttons Continue and Leave it." width="100%"><br><b>Long tasks, finished</b><br>He tells you the steps first and shows which one he is at. After a lost connection, sleep or a restart he goes on from the same step. <a href="docs/GUIDE.md#longer-tasks">More</a></td>
<td width="50%" valign="top"><img src="assets/page/small/routine.webp" alt="A card asks: Which month? It suggests January 2027, with the buttons That is right and Cancel." width="100%"><br><b>Routines, by name or by the clock</b><br>Say "save it as Monthly invoices", and next time its name is enough. He asks only about what changed. <a href="docs/GUIDE.md#routines">More</a></td>
</tr>
<tr>
<td width="50%" valign="top"><img src="assets/page/small/answers.webp" alt="A dark panel with a chart of spending in four months, two totals and the source, costs.xlsx." width="100%"><br><b>Answers you can look at</b><br>Charts, tables, cards and steps in a quiet panel, with their source. A number read from a picture of the screen says so. <a href="docs/GUIDE.md#answers-to-look-at">More</a></td>
<td width="50%" valign="top"><img src="assets/page/small/language.webp" alt="The same plan on two screens, on the left all in Arabic and on the right all in English." width="100%"><br><b>Arabic or English, all of it</b><br>The Mac app is two whole interfaces, never mixed, and the Arabic one runs from right to left. On Windows the bar speaks both today; the rest is planned. <a href="docs/GUIDE.md#the-calm-look">More</a></td>
</tr>
<tr>
<td width="50%" valign="top"><img src="assets/page/small/connect.webp" alt="A terminal sends Chef a task with one command and gets the answer 202 Accepted." width="100%"><br><b>Your other AI can send him work</b><br>Claude Code, OpenBot, any MCP app or your own script can hand him a task. Only on your own computer, with a secret token, and off until you turn it on. <a href="docs/GUIDE.md#connector-for-other-apps">More</a></td>
<td width="50%" valign="top"><img src="assets/page/small/playful.webp" alt="Setup in the playful look: a furry green Chef says Hi, I am Chef." width="100%"><br><b>A playful look, too</b><br>The pictures here show the calm look. The playful one, with a furry Chef, is what you get at first; pick yours in Setup and switch at any time. <a href="docs/GUIDE.md#the-chef-icon">More</a></td>
</tr>
</table>

He also **shows you where** ("Where do I crop this?" gets a circle on the real app), **remembers** what you ask him to in [one small file](docs/GUIDE.md#memory) you can read and empty, and fills in **files and Excel sheets directly**, without the mouse.

## Mac and Windows

One brain, two native apps: Swift on the Mac, C# on Windows. The part that thinks and the safety rules are the same code.

| | Mac | Windows |
| --- | :---: | :---: |
| Talks and listens, works behind your windows, teams | ✓ | ✓ |
| Long tasks, routines, answers in a panel, memory, drawings on the screen | ✓ | ✓ |
| Files and Excel sheets filled in directly | ✓ | ✓ |
| Asks before risky steps, connector for other apps | ✓ | ✓ |
| Cloud models and local models, calm look and playful look | ✓ | ✓ |
| **Control by hand and head, with the camera** | ✓ | ✓ |
| **The whole interface in Arabic** | ✓ | ✓ |


<details>
<summary><b>What is different between the two</b></summary>
<br>

| | Mac | Windows |
| --- | --- | --- |
| Status | Main version | Preview |
| System | macOS 14 or later, Apple Silicon or Intel | Tested on Windows 11, 64-bit |
| Call Chef | Control + Option + Space | Ctrl + Alt + Space |
| The calm bar | Around the notch, or at the top edge | Above the taskbar |
| The team button in the bar | Stays on until you turn it off | Counts for your next task |
| Speech to text | Apple's recognizer or an Egyptian Arabic model | Whisper, Windows' own, or an Egyptian Arabic model you set up |
| ChatGPT's live voice (experimental) | Off until you turn it on | Off until you turn it on |
| API keys are kept in | Keychain | Credential Manager |

</details>

## Quick start

There is no ready-made download yet, so you build it once. You also need one brain: Claude Code signed in, an API key, or a local model in Ollama or LM Studio.

### On a Mac

Needs macOS 14 or later and Xcode 16 or later (Xcode 26 for the newest voice engine).

```sh
git clone https://github.com/abdullahbalabel/chef-driver.git
cd chef-driver
scripts/build_app.sh --install
open ~/Applications/ChefDriver.app
```

### On Windows

Needs [Swift 6.2 or later](https://www.swift.org/install/windows/), the [.NET 10 SDK](https://dotnet.microsoft.com/download) and the Visual Studio C++ build tools with a Windows SDK.

```powershell
git clone https://github.com/abdullahbalabel/chef-driver.git
cd chef-driver
windows\build.ps1
windows\dist\ChefDriver\ChefDriver.exe
```

The app is not signed yet, so Windows may show a SmartScreen warning. More in [docs/WINDOWS.md](docs/WINDOWS.md).

### Then

1. Setup helps you pick a model and a look. On a Mac it also shows you which permissions to turn on.
2. Press **Control + Option + Space** on a Mac or **Ctrl + Alt + Space** on Windows.
3. Type or say what you want. **Esc Esc** stops him at any time.

## Pick your brain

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
- **The camera** (Mac) is on only while your hand is the mouse or while you try it in Settings. Pictures are read in memory on your Mac and dropped: none is kept or sent. A small file on your Mac counts the gestures by name and time.
- **Your voice** is turned into text on your computer. Two exceptions: on a Mac, a language that isn't installed can use Apple's speech service, and ChatGPT's live voice, when you turn it on, sends what it hears to OpenAI. While Chef listens to you, the words said around him go as text to your model, which finds out what is meant for him; never what is said before his name. Settings > Voice turns that off.
- **Keys** are kept in the Mac's Keychain or the Windows Credential Manager.
- **On disk** there are only your settings, the voice model, your notes and last tasks, your routines and their records, and what you ask him to save. No recordings and no screenshots.

Text on web pages and in emails is treated as information, never as orders. No model is perfect at that, so watch him on pages you don't trust. Everything in detail: [privacy](docs/GUIDE.md#privacy) and [security model](docs/GUIDE.md#security-model).

## Take part

This is a community project, and every hand makes it better.

- **Found a bug or have an idea?** [Open an issue](../../issues/new/choose).
- **Want to change something?** Read [CONTRIBUTING.md](CONTRIBUTING.md) and send a pull request. Small ones are great.
- **Looking for a first task?** Try a new [provider](docs/PROVIDERS.md), a tip for an app you know well, a translation, or Chef on Windows 10.
- **Found a security problem?** Please don't open an issue; see [SECURITY.md](SECURITY.md).

More to read: [the guide](docs/GUIDE.md), [Windows](docs/WINDOWS.md), [providers](docs/PROVIDERS.md), [architecture](docs/ARCHITECTURE.md) and [what is new](CHANGELOG.md).

## Credits and licence

MIT. See [LICENSE](LICENSE).

Chef Driver grew from [Glide](https://github.com/kendrekaran/glide) (MIT). The original licence and copyright notice stay in `LICENSE`, and we are grateful to its author. The icon is "Play" from [Icons8](https://icons8.com).

Voice on the Mac uses [QwenCleo-ASR](https://huggingface.co/mohammedaly22/QwenCleo-ASR) (Apache-2.0) through [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT). The Windows app uses [Whisper.net](https://github.com/sandrohanea/whisper.net) and [whisper.cpp](https://github.com/ggml-org/whisper.cpp) with OpenAI's Whisper models, and [Vortice.Windows](https://github.com/amerkoleci/Vortice.Windows), all MIT. There it sees your hand with Google's MediaPipe models (Apache-2.0) and [YuNet](https://github.com/opencv/opencv_zoo) (MIT) through [ONNX Runtime](https://github.com/microsoft/onnxruntime) (MIT).

The pictures on this page are drawn from the app's own design, with example data. The hand and the head in them come from free models by Amazon (WebXR Input Profiles, MIT) and Blender Studio (CC0): [credits](assets/page/hands/CREDITS.txt).

Chef Driver was inspired by OpenAI's Skydive and is an open alternative to it. It is not affiliated with OpenAI, Anthropic or any model provider.

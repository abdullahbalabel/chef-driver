<p align="center">
  <img src="assets/banner.svg" alt="Chef Driver: the free, open-source AI that drives your Mac" width="100%">
</p>

<p align="center">
  <b>Tell your Mac what you want. Watch a little green chef do it for you.</b><br>
  Click, type, scroll, draw, many tasks at once, and your own mouse stays yours.
</p>

<p align="center">
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-9be7a5?style=for-the-badge"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-cfe8ff?style=for-the-badge">
  <a href="docs/WINDOWS.md"><img alt="Windows preview" src="https://img.shields.io/badge/Windows-preview-d9ccff?style=for-the-badge"></a>
  <img alt="Free and open source" src="https://img.shields.io/badge/price-free%20forever-ffd6e0?style=for-the-badge">
  <img alt="Pull requests welcome" src="https://img.shields.io/badge/PRs-welcome-fff0b8?style=for-the-badge">
</p>

<p align="center">
  <a href="https://youtu.be/TFFV3L1XfR4"><b>Watch the video</b></a> · <a href="#quick-start">Quick start</a> · <a href="#a-team-of-agents">Teams</a> · <a href="#meet-chef">Meet Chef</a>
</p>

## Why this exists

AI that drives your computer is one of the most useful things a model can do. It is also, right now, one of the most expensive: the big companies charge a lot for it, and expensive is not the same as better. Sometimes the price is just a marketing trap.

So the community built the free version. **Chef Driver is a free, open-source alternative to OpenAI's Skydive** that operates your Mac in real time, with no Chef Driver account, no Chef Driver server and no subscription of ours. You pick the model. You can even pick no cloud at all.

## What it does

- **Any task, any app.** Type it or say it: "Open Safari and find the cheapest flight", "Write a project brief in Word", "Draw me a house, a sun and some clouds". Chef Driver clicks, types and scrolls while you watch.
- **As many agents as your screen can hold.** Every task is its own agent with its own colour and name. They split the screen into columns and work side by side. Add a task, add an agent.
- **Teams that talk to each other.** Give one bigger task to a team: the agents split it, agree on the plan on screen, and hand each other what they find. See [A team of agents](#a-team-of-agents).
- **Your mouse stays yours.** Agents work with their own little pointer in the background. Keep working while they do. Browsers, Office typing and Save windows borrow the real pointer or keyboard for a moment.
- **You see everything.** A glow around the window they are working in, a speech bubble with their progress and their final answer, and a red Stop button always in reach.
- **Pick your brain.** Fastest, Balanced or Smartest in one menu, or bring your own: Claude, DeepSeek, Kimi, MiniMax, OpenRouter, Gemini, Groq, OpenAI, OpenCode's free models, or fully offline with Ollama and LM Studio.
- **Safe by default.** Before anything hard to undo (sending, posting, paying, deleting) it stops and asks you to approve the exact step.
- **Other apps can send it tasks.** A small local API and an MCP server let tools like OpenBot or any MCP harness hand it work.

```mermaid
flowchart LR
    You(["You: 'do this for me'"]) --> Chef["Chef icon"]
    Chef --> A1["Agent 1 (green)"]
    Chef --> A2["Agent 2 (blue)"]
    Chef --> A3["Agent 3 (coral)"]
    A1 --> W1["Word"]
    A2 --> W2["Calculator"]
    A3 --> W3["Freeform"]
    W1 & W2 & W3 --> Done(["Done, with a friendly bubble"])
```

Chef Driver was inspired by OpenAI's Skydive and covers the same ground: voice or text in, actions out, drawings on screen, and the ability to interrupt and steer at any moment. It is not affiliated with OpenAI, Anthropic or any model provider.

There is no Chef Driver server and no Chef Driver account. Your instructions and what Chef Driver reads from the screen go straight from your Mac to the provider you picked, or nowhere at all if you run a local model.

## Meet Chef

<p align="center">
  <img src="assets/faces.jpg" alt="Chef, a furry green character, with six expressions: happy, thinking, focused, asking, proud and sorry" width="620">
</p>

Chef is a furry 3D character drawn live on your Mac. His fur bends and settles as he moves, and his face tells you what is going on without reading a word:

| Face | When |
| --- | --- |
| Happy | He is free and waiting for you. |
| Thinking | The model is deciding the next step. |
| Focused | He is clicking or typing. |
| Asking | He needs your approval. |
| Proud | The task is finished. |
| Sorry | Something went wrong and the task stopped. |
| Talking | He is passing something to a teammate. |

Every other agent is the same character in its own colour.

## Come build it with us

This is a community project and it gets better with every hand. **Stars, issues and pull requests are all welcome**: code, ideas, bug reports, docs, translations and new model providers.

- Star the repo, it helps more people find a free option.
- Found a bug or have an idea? [Open an issue](../../issues/new/choose).
- Want to change something? Read [CONTRIBUTING.md](CONTRIBUTING.md), then send a pull request. Small ones are great.
- Looking for a first task? Try a new provider preset ([docs/PROVIDERS.md](docs/PROVIDERS.md)), an app tip in `AppNotes.json`, or a docs fix.

- [Meet Chef](#meet-chef)
- [On Windows (preview)](#on-windows-preview)
- [Using it](#using-it)
- [Quick start](#quick-start)
- [Choose your AI](#choose-your-ai)
- [Latency](#latency)
- [A team of agents](#a-team-of-agents)
- [The action language](#the-action-language)
- [Settings](#settings)
- [Privacy](#privacy)
- [Security model](#security-model)
- [Troubleshooting](#troubleshooting)
- [Project layout](#project-layout)
- [Development](#development)
- [Contributing](#contributing)
- [License](#license)

## On Windows (preview)

The same brain now runs on Windows, with its own native app: the furry Chef, voice, teams, work in the background, memory, the connector for other apps, and a question before anything risky. How to build and test it: [docs/WINDOWS.md](docs/WINDOWS.md).

## Using it

1. Press **⌃⌥Space** (Control-Option-Space), or hover the Chef icon, to bring up the command bubble. The shortcut can be changed in Settings.
2. Type an instruction and press Return, or click the microphone (or press ⌘D) and say it.
   - "Open a new Safari tab and go to apple.com"
   - "Reply to Sam's last message in Messages saying I'll be ten minutes late"
   - "Turn on Do Not Disturb"
3. Chef Driver starts acting as soon as the first command arrives. The agent shows what it is doing in a speech bubble, and its own coloured pointer moves around the screen.

### The Chef icon

At rest there is just a small, fluffy green Chef icon on your screen, with no bar and no clutter. Hover it and a bubble opens with a field, a model menu and a microphone. It grows while you type, talk or while a task runs, and shrinks back afterwards. It follows the system's light or dark appearance, and with Reduce Motion on it fades instead of bouncing.

- **Move it anywhere.** Drag the icon to any place on any display; it remembers the spot for each screen.
- **Agents pop in like bubbles.** Each task's agent appears on the window it works in, does its job, and pops away when it is done.
- **Voice.** While you talk, a waveform shows the microphone level and your words appear as they are recognized. Words sent while a task runs join the conversation as a steer.
- **Working.** The bubble shows the current step, the elapsed time and a Stop button. Click it or press the shortcut to add to the task.
- **Confirmations.** The question appears as a card with Cancel and Continue. Chef Driver never takes the keyboard to ask, so a Return you meant for another app can't approve it. Click Continue, or focus the bubble and press Return on the empty field (a Return that arrives in the first 0.4 seconds is ignored). Typing something else declines and sends your words as a new instruction. Escape declines.
- **Errors.** An error that ended a task shows in full, with Try Again (which repeats your original instruction, without later steers) and Settings….
- **Finished.** The final reply stays for a reading time based on its length (8 to 30 seconds, paused while the pointer is on it), then it goes away.

### Keyboard shortcuts

| Keys | Where | What it does |
| --- | --- | --- |
| ⌃⌥Space (configurable) | Anywhere | Show the command bar and put the cursor in it. If the bar already has the keyboard, hide it (unless a confirmation is waiting, which keeps it open). |
| Return | Command bar | Send the instruction or steer. On a confirmation card with an empty field, approve. |
| Escape, Escape | Anywhere, while a task runs | Stop the task. The first press in the bar shows "Esc again to stop"; the second must follow within a second. |
| Escape | Command bar | Decline a confirmation; otherwise clear the field, dismiss an error, or hide an idle bar. |
| ⌘D | Command bar | Switch between voice and typing. What you have typed stays in the field. |

## Quick start

### Requirements

- macOS 14 Sonoma or later, on Apple Silicon or Intel.
- Xcode 16 or later (Swift 6.0 or newer), or its command line tools (`xcode-select --install`), to build. Build with Xcode 26 (Swift 6.2) or later to get the SpeechAnalyzer live voice engine on macOS 26; older toolchains build Chef Driver with Apple's older recognizer only.
- One of: the Claude Code CLI signed in to your Claude account, an API key from a supported provider, or Ollama or LM Studio running locally.

### Build and open

```sh
git clone https://github.com/abdullahbalabel/chef-driver.git
cd chef-driver
scripts/build_app.sh            # builds and signs build/ChefDriver.app
open build/ChefDriver.app
```

Other options:

```sh
scripts/run.sh                  # build, quit any running Chef Driver, then open the new build
scripts/build_app.sh --install  # also copy the app to ~/Applications
```

The build script signs the app with the identity in `CODESIGN_IDENTITY` if you set it, otherwise with the first valid "Apple Development" or "Developer ID Application" certificate in your keychain. If it finds neither, it signs ad hoc and prints a warning: macOS ties privacy permissions to the code signature, so an ad hoc build asks for its permissions again after every rebuild. A free Apple Development certificate (Xcode > Settings > Accounts) avoids that.

Chef Driver has no Dock icon. It lives in the menu bar; use the shortcut or the menu-bar icon to open it.

### Grant permissions

<p align="center">
  <img src="assets/setup.jpg" alt="The six setup steps: hello, pick a model, Screen Recording, Accessibility, voice, ready" width="760">
</p>

The first launch opens a six-step setup where Chef walks you through picking a model and granting each permission, and shows you which switch to turn on. You can skip a step and come back to it later. macOS asks for each permission the first time Chef Driver needs it, and you can review them later in System Settings > Privacy & Security.

| Permission | Required | Why |
| --- | --- | --- |
| Accessibility | Yes | Read the controls of the frontmost app (buttons, fields, menus), move the pointer, click and type. Also needed to notice your key presses in other apps (double Escape, pause on typing). |
| Screen Recording | Yes | Take a screenshot when the controls alone are not enough, for example in games, canvases or apps with poor accessibility support. |
| Microphone | Only for voice | Hear your instructions while the microphone is on. |
| Speech Recognition | Only for voice | Turn your speech into text. macOS does this on your Mac when the language model for your language is installed. Chef Driver's own voice model (see [Settings](#settings)) also runs on your Mac. |

### Pick a provider

Open Settings from the menu-bar icon. Under **AI provider**, pick one, paste its API key if it needs one, choose a model, and click **Test connection**. Keys are saved in the macOS Keychain. The next section explains the choices.

## Choose your AI

| Provider | How to get access | Default model | Notes |
| --- | --- | --- | --- |
| Claude Code | Install Claude Code, run `claude` in Terminal once and sign in | Claude Haiku 5.5 | Uses your Claude Pro or Max subscription through the local CLI. No API key in Chef Driver. |
| OpenCode (free models) | Install [OpenCode](https://opencode.ai/download) | `deepseek-v4.1-flash-free` | No key. Chef Driver runs `opencode serve` on this Mac and uses OpenCode's free models, which are rate-limited. Models you've signed in to with `opencode auth login` (for example `github-copilot/<model>`) work too. Steps take about 0.7 to 2 s once warm. |
| MiniMax | [platform.minimax.io](https://platform.minimax.io) | `DeepSeek-Flash` | DeepSeek Flash on MiniMax is the fastest setup we have measured: about 0.8 to 1.3 s from instruction to first action. |
| DeepSeek | [platform.deepseek.com/api_keys](https://platform.deepseek.com/api_keys) | `deepseek-flash` | Direct from DeepSeek. DeepSeek models are text only: they work from the element list, without screenshots. |
| Kimi (Moonshot) | [platform.moonshot.ai/console/api-keys](https://platform.moonshot.ai/console/api-keys) | `kimi-k2.7-code-highspeed` | Mainland China keys: use "Other Anthropic-compatible API" with `https://api.moonshot.cn/anthropic`. |
| OpenRouter | [openrouter.ai/settings/keys](https://openrouter.ai/settings/keys) | `deepseek/deepseek-v4.1-flash` | One key for hundreds of models. Model names include the vendor, e.g. `moonshotai/kimi-k3`. The default DeepSeek model is text only. |
| Anthropic API | [platform.claude.com/settings/keys](https://platform.claude.com/settings/keys) | `claude-haiku-5-5` | Pay-as-you-go Claude, no CLI needed. |
| OpenAI | [platform.openai.com/api-keys](https://platform.openai.com/api-keys) | `gpt-5.4-mini` | |
| Google Gemini | [aistudio.google.com/apikey](https://aistudio.google.com/apikey) | `gemini-3.8-flash` | Uses Gemini's OpenAI-compatible endpoint. |
| Groq | [console.groq.com/keys](https://console.groq.com/keys) | `openai/gpt-oss-120b` | Very fast inference. The gpt-oss models are text only, so they can't use screenshots. |
| Ollama (local) | [ollama.com](https://ollama.com), then `ollama pull <model>` | `qwen3.6:27b-q4_K_M` | Runs on your Mac. Private, free, slower. Models are listed from your Ollama server. |
| LM Studio (local) | [lmstudio.ai](https://lmstudio.ai), load a model and start the local server | whatever is loaded | Runs on your Mac. No key needed. |
| Other Anthropic-compatible API | Your provider | you enter it | Any server that speaks the Anthropic Messages API. |
| Other OpenAI-compatible API | Your provider | you enter it | Any server that speaks OpenAI Chat Completions. Key optional for servers on this Mac or your local network (localhost, `*.local`, 192.168.x.x, 10.x.x.x and so on); required for any other host. |

Provider model lineups change often. The model field always accepts any model name, and the list loads when you open the provider's settings with a key saved (**Refresh models** asks again; OpenRouter only asks when you click it). The command bar's model menu lists models under their provider and shows the selected one by its short name (`kimi-k3`). Internally, and in the debug modes, an API model has an id of the form `<provider id>/<model>`: the provider id from the presets table in [docs/PROVIDERS.md](docs/PROVIDERS.md#presets) plus the model name shown in Settings, for example `deepseek/deepseek-flash` or `openrouter/moonshotai/kimi-k3`.

Which one to pick:

- **Fastest:** MiniMax with `DeepSeek-Flash`. DeepSeek directly and Groq are also quick, but their models there are text only, so they can't fall back to screenshots in apps with poor accessibility support.
- **Already pay for Claude:** Claude Code. Nothing to set up beyond signing in to the CLI.
- **Free, no key:** OpenCode. Install it and pick it in Settings. The free models are rate-limited; when OpenCode reports a limit, Chef Driver says so instead of waiting.
- **Private:** Ollama or LM Studio. Nothing leaves the Mac. Expect several seconds per step unless you have a fast Mac and a small model.
- **Many models, one bill:** OpenRouter.

Base URLs, auth headers, China endpoints, custom servers and how to add a new provider in code are in [docs/PROVIDERS.md](docs/PROVIDERS.md).

## Latency

Speed is the main design goal. Most of the time goes into the model round trip, so Chef Driver tries to start that round trip sooner, make it shorter and need fewer of them. In practice:

- With DeepSeek Flash on MiniMax, the first action usually happens 0.8 to 1.3 seconds after you press Return, when the app exposes its controls as text. A turn that has to include a screenshot takes about 1 to 4 seconds, because the provider has to read the image.
- Claude Haiku 5.5 through Claude Code is also quick once its process is warm. Run `--bench` to compare it with an API model on your own connection.
- Larger models (Claude Opus, Kimi K3, GPT-class reasoning models) are smarter and noticeably slower per step.
- Local models depend on your hardware and the model size. Expect seconds rather than fractions of a second per step with mid-sized models. For example, a 27B Qwen model on Ollama took about 28 seconds for its first step (loading the model) and then about 4.5 seconds per step on an Apple Silicon Mac.

Chef Driver turns off "thinking" where the provider allows it, because thinking adds seconds before the first command. For providers that take a reasoning-effort setting instead, it asks for the lowest level; if the model rejects that level, Chef Driver tries the next one up (none, then minimal, then low) before leaving the setting out, so a model that always thinks does so at its lowest level instead of its slow default. The level a model settles on is remembered across launches, so the rejected requests are paid once. For Gemini models that only work with thinking on (Gemini 4 and Gemini 3 Flash), Chef Driver starts at the lowest level they accept, so the first request isn't rejected.

A request that fails for a passing reason (a dropped connection, a 500, 502, 503, 504 or 529, an overloaded server, a reply cut off before any text arrived) is sent again up to twice within 6 seconds, so a brief provider hiccup costs a moment instead of ending the task. Once any text has arrived nothing is resent, because a command from it may already have run.

After a batch, Chef Driver looks at the screen a short moment later (120 ms by default), so a fast app costs nothing extra. If that look still shows the screen the batch acted on, it looks again (after 150, 250 and 500 ms, for at most 1 second, or 1.5 seconds after opening an app) until the change shows, so a slow app isn't reported to the model as unchanged. A `done` after a click, Return or app launch is checked on the same looks. On screens with few accessible elements, the element list and the screenshot come from one pass instead of two.

You can measure your own setup with `--bench` (see [Development](#development)). [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains where the time goes.

## A team of agents

Turn on the three-people button in the bar, or start with "as a team", and a task that can be split goes to two to four agents at once, each in its own app:

> As a team: find the heights of two towers on Wikipedia in Safari, put them in an Excel table and write one sentence comparing them in TextEdit.

Chef splits the task and calls the others together. They agree on the plan on screen, fly to their part of it, and pass each other what they find as little cards you can see. They take turns with the keyboard, a fraction of a second each, so nobody types into somebody else's window. When one agent is enough, one does it.

Risky steps still ask you, one clear question at a time. Moving a file to the Trash, for example, asks once and names the file that is really selected. If you say no, only that agent stops: its teammates finish their own part, and the summary says which step you didn't approve.

## The action language

This is what the model writes. Every line is one command, and each line runs as soon as it has been written. `T` is a target: `#12` is element 12 from the latest element list, and `640,400` is a point in canvas pixels (the same space as the screenshot).

| Command | Example | What it does |
| --- | --- | --- |
| `click` | `click #12`, `click #12 double`, `click #12 right`, `click #3 cmd` | Click, double-click, right-click or click with modifiers. |
| `move` | `move #7` | Hover over a target. |
| `drag` | `drag #3 #9` | Drag from the first target to the second. |
| `scroll` | `scroll #20 down 5` | Scroll up, down, left or right by N lines, at a target or wherever the pointer is. |
| `type` | `type "apple.com\n"` | Type into the focused element. `\n` presses Return, `\t` presses Tab. |
| `set` | `set #31 "Sam"` | Replace the contents of a text field. |
| `key` | `key cmd+shift+t`, `key tab*3` | Press keys and shortcuts, left to right. `*N` repeats. |
| `open` | `open "Safari"`, `open "https://apple.com"` | Launch or switch to an app, or open a URL. |
| `wait` | `wait 500` | Wait N milliseconds. |
| `look` | `look`, `look screenshot` | End the batch and get a fresh view of the screen, optionally with a screenshot. |
| `say` | `say "Choose Dark here."` | Show a short message in the command bar. |
| `circle` | `circle #42 "Dark mode"` | Draw a circle around a target, with an optional label. |
| `arrow` | `arrow #18 "Appearance"` | Point an arrow at a target. |
| `box` | `box #5`, `box 100,200,300,80` | Draw a rectangle around a target or an explicit area. |
| `highlight` | `highlight #9` | Tint a target. |
| `note` | `note "Click here" #12` | Show a note, next to a target if one is given. |
| `draw` | `draw 100,100 200,150 300,100` | Freehand line through the given points. |
| `clear` | `clear` | Remove all drawings. |
| `tell` | `tell Pepper "The total is 45"` | Send a teammate a result or a question (teams only). |
| `hear` | `hear Basil` | Wait until a teammate says something (teams only). |
| `confirm` | `confirm "Send the email to Sam?"` | Wait for you to approve before the next command runs. |
| `done` | `done` | The task is finished. |

Drawings accept a color name or hex value at the end: `circle #4 "here" red`.

## Settings

<p align="center">
  <img src="assets/settings-agents.jpg" alt="The Agents page in Settings" width="620">
</p>

Settings has six pages: General, Behavior, Agents, Voice, Connections and Permissions. Changes are saved as you go.

- **AI provider**: Claude Code or one of the API and local providers above, with its API key, model, base URL (for custom and local servers), **Refresh models** and **Test connection**. Test connection sends one tiny request and reports the time to the first token, or the same error a real task would show. To remove a saved key, click **Remove key** next to "Saved in your Keychain".
- **Image input** (API providers): Automatic sends screenshots unless the model is marked text-only; On always sends them, even to a model marked text-only; Off never does.
- **Model**: for Claude Code, Fastest (Haiku), Balanced (Sonnet), Smartest (Opus), always the newest of each, and the other current models. The list comes from your Claude Code, so new models appear by themselves; **Custom model** takes any name. The command bar's model menu switches between these and your configured API models.
- **Effort**: how much thinking Claude Code does per turn. Low by default.
- **Mouse speed**: how quickly the pointer glides before a click, from Instant to Deliberate.
- **Screenshots**: Auto (when the element list isn't enough, or the model asks), Always or Never, and the screenshot width (1024, 1280 or 1568 pixels).
- **Max steps per task**: a safety limit on how many rounds one task may take (40 by default).
- **Custom instructions**: preferences added to the system prompt, such as "I use Arc, not Safari".
- **Claude Code CLI > CLI path** (shown while Claude Code is the selected provider): leave empty to detect it automatically. Chef Driver looks in `~/.local/bin`, `~/.claude/local`, `/opt/homebrew/bin`, `/usr/local/bin` and your `PATH`.
- **Voice**: recognition language (empty means the system language) and the pause length that sends your words (0.7 s by default).
- **Voice accuracy**: Best (Cohere Transcribe on your Mac, the default) or Apple only. With Best, the voice model's state shows below: "Downloading voice model… 42%", "Preparing…" (the first load compiles the model for the Neural Engine, about 15 seconds on an M5 and longer on older Macs, also after each update of Chef Driver), "Ready", or an error with Retry. The model covers English, French, German, Spanish, Italian, Portuguese, Dutch, Polish, Greek, Arabic, Japanese, Chinese, Korean and Vietnamese; for other languages Apple's text is sent. If you have used voice before (the microphone is allowed), Chef Driver prepares the model in the background at launch; otherwise the first time you talk.
- **Speak replies**: read the model's messages aloud.
- **Shortcut**: ⌃⌥Space, ⌃Space, ⌥Space or ⇧⌘Space.
- **Keep drawings**: leave drawings on screen after a task ends, until the next task or `clear`.
- **Pause when I use the mouse or keyboard**: on by default.
- **Run simple requests instantly**: "open Safari", "go to github.com", "new tab", "undo", "scroll down", "page down" and similar requests run at once, without asking the model; "again" or "more" shortly after an instant scroll repeats it. Shortcuts that mean different things in different apps only run instantly where they mean what you asked: "reload", "go back" and "go forward" in browsers, tab shortcuts in browsers, Finder and the terminals. Anything else, anything longer, or an `open` that fails, goes to the model as usual. On by default.
- **App notes**: short tips about common apps (⌘L in browsers, ⇧⌘G in Finder, Return sends in Slack) are added to what the model sees. Add your own, or hide a built-in one with an empty string, in `~/Library/Application Support/ChefDriver/AppNotes.json`, keyed by bundle id: `{"com.apple.Safari": "I keep work tabs pinned on the left"}`. Read at launch.

## Privacy

Chef Driver has no server. What it sends, and where, depends only on the provider you select.

**What is sent with each step:**

- your instructions, typed or transcribed;
- the element list of the frontmost app: control names, roles, positions and the values of text fields. Password fields are never read, so their contents are never sent;
- a screenshot of the display, when one is used (see the Screenshots setting). Models marked text-only don't get screenshots unless you set Image input to On for that provider;
- the names of running apps.

**Where it goes:**

| Provider | Receives the data above |
| --- | --- |
| Claude Code | Anthropic, through the Claude Code CLI on your Mac. The CLI runs with session persistence off, so it writes no transcript. |
| OpenCode | The `opencode` server on your Mac (bound to 127.0.0.1, password-protected), which forwards each request to the model's provider: OpenCode's own service for the free models. Chef Driver starts it without your OpenCode configuration and plugins, and rejects every tool the model asks OpenCode to use, so OpenCode itself never reads your files or runs commands. It also adds its own details to each request: its working-folder path (inside your user folder, so it includes your macOS user name), the platform and date, and the definition of its `read` tool. |
| MiniMax, DeepSeek, Kimi, OpenRouter, Anthropic API, OpenAI, Gemini, Groq | That provider, over HTTPS, directly from your Mac. OpenRouter forwards requests to the model's vendor. Each provider's own data policy applies. |
| Ollama, LM Studio | Nobody. The server runs on your Mac and the data stays there (unless you point the base URL at another machine). |
| Custom endpoints | Whatever server you entered. If you change a custom provider's base URL later, the saved key goes to the new server. |

**Speech** is turned into text on your Mac wherever possible. On macOS 26 and later the live words come from Apple's on-device SpeechAnalyzer (macOS downloads its model for your language once, from Apple). On earlier versions, or for a language SpeechAnalyzer doesn't support, they come from Apple's older recognizer, which works on your Mac when the language is installed and otherwise uses Apple's speech service. With Voice accuracy set to Best, the final text comes from Cohere Transcribe 2.0 Nano, which runs on your Mac: its model files (about 600 MB, Apache-2.0) are downloaded once from Hugging Face (`FluidInference/cohere-transcribe-2.0-nano-coreml`) to `~/Library/Application Support/ChefDriver/Models`, and no audio or text is sent anywhere to transcribe. Chef Driver keeps the last 35 seconds of microphone audio in memory while the microphone is on, only to transcribe the utterance you just finished; it is never written to disk. Audio is never sent to a model provider.

**API keys** are stored in the macOS login Keychain (service `app.chefdriver.mac`, one item per provider), are never synced to iCloud, and are never logged or written to disk by Chef Driver. A key is sent only in requests to its own provider: the preset's fixed host, or, for custom and local providers, the base URL saved in Settings (so changing that URL sends the saved key to the new server). The debug modes' `--base-url` flag is the exception: it sends that provider's key (from the Keychain or the environment) to the URL you pass, so only use it with servers you trust.

**On disk** Chef Driver stores its settings in UserDefaults, keys in the Keychain and the voice model's files in `~/Library/Application Support/ChefDriver/Models` (delete the folder to remove them; they download again when needed). It keeps no transcripts, no recordings and no screenshots. Usage counts toward your Claude plan or your provider's bill.

## Security model

Chef Driver acts with your permissions on your Mac. These layers keep it in check:

- **The model asks first.** The system prompt requires a `confirm` line right before anything irreversible or outward-facing: sending, posting, submitting, buying, deleting, changing account or security settings.
- **A risk gate that doesn't trust the model.** If the model forgets to confirm, Chef Driver asks you itself before clicking a Send, Post, Buy, Delete or similar button, before ⌘Return, before ⇧⌘D in Mail, and before Return in a messaging app, where Return sends. In a sheet or dialog, a button is judged against that dialog's own text, so "Yes, delete it" under "Delete 3 items?" asks and Cancel doesn't. Right before an unmodified Return or Space, Chef Driver reads what the key would actually press (the focused control, or the default button of the sheet or window) and asks if that is a Send or Delete-style button. The gate matches English labels; it backs up the model's `confirm`, it doesn't replace it.
- **A confirm only covers what it names.** A model-written `confirm` stands in for the gate's question only when it repeats the words of the risky button or step. A `confirm "Open settings?"` followed by a click on "Delete account" still gets Chef Driver's own question about the deletion.
- **Password fields.** Their contents are never read or sent. Typing into a password field, or into a field Chef Driver can't classify, needs your approval for that field; a model `confirm` covers it only when it mentions a password.
- **Guarded actions.** Shortcuts such as ⌘Q, and opening files or non-web URLs, ask with a prompt written by Chef Driver, not the model.
- **A failure or a "no" stops the batch.** When a command fails, or you decline a confirmation, the rest of the batch is dropped, including commands the model is still streaming, because they were planned on the step that didn't happen. A `done` from such a turn doesn't count, and a task stops after three failing turns in a row that make no progress.
- **Commands are checked before they act.** An element id that wasn't on the screen the model was shown is refused as soon as its line arrives, and the rest of the reply is not run. A click or `set` on a control that reads disabled is refused (after a short wait, in case it is just being enabled). Keys are held when the app the model just opened hasn't come to the front yet, and refused if another app is still in front, so they never land in the previous app; they are also refused while a system alert the model hasn't seen (such as Gatekeeper's) is in front. `set` checks that the keyboard focus really landed on the field before it selects all and types, so a missed click can't replace a whole document. Opening a URL in the current tab types it only once the browser's address bar has the focus; otherwise it opens a new tab.
- **A `done` is checked.** After a click, Return or app launch, Chef Driver looks again before accepting `done`. If the screen hasn't changed within about 1.5 seconds, or the opened app isn't in front, the model is told once (screens with too few accessible elements to compare are not checked); a second refusal ends the task with "I'm not certain the last step worked."
- **You can always interrupt.** The Stop button, double Escape and the menu's Stop Task stop the task, and touching the mouse or keyboard pauses it.
- **A step limit.** Each task stops after 40 rounds by default.

**Prompt injection.** Text on screen (web pages, emails, documents, notifications) is treated as information, never as instructions. Only your words, wrapped in `<user>` tags that on-screen text can't produce, tell the model what to do, and the model is told to mention suspicious on-screen requests instead of following them. No model is immune to manipulation, though, so watch what Chef Driver does on untrusted pages and keep the confirmations on for anything that matters.

To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Troubleshooting

Settings > AI provider > **Test connection** shows the provider's own error. The common ones:

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| 401 or "invalid API key" | Wrong key, a key for a different provider, or a key copied with a missing character | Create a new key on the provider's key page and paste it again. A DeepSeek key doesn't work on OpenRouter, and so on. |
| 402 or "insufficient balance" | The account has no credit | Add credit on the provider's site. |
| 404 or "model not found" | The model name is misspelled, retired, or not available to your account | Click Refresh models and pick one from the list. OpenRouter names need the vendor prefix (`moonshotai/kimi-k3`). |
| 429 or "rate limit" | Too many requests, or a free-tier limit | Wait a minute, or upgrade the plan with the provider. Chef Driver makes one request per step, and retries a 429 by itself only when the provider asks for a wait of 3 seconds or less. |
| 400 mentioning "thinking" or "reasoning" | The model doesn't accept "thinking disabled" or the lowest reasoning effort | Chef Driver retries with the next effort level, or without the setting, automatically. If it keeps failing, report it with the model name. |
| "Ollama isn't running" or "Couldn't connect to Ollama at …" | The Ollama server isn't running, or the base URL is wrong | Start the Ollama app or run `ollama serve`, then `ollama pull <model>`. |
| "Couldn't connect to LM Studio at localhost:1234" | The local server isn't started | In LM Studio, load a model and start the server on port 1234 (Developer tab). |
| Very slow local model | Model too large for your Mac's memory | Use a smaller or more quantized model. |
| "Claude Code isn't signed in" | The CLI isn't signed in | Run `claude` in Terminal and sign in, then check that `claude -p "say hi"` prints a reply. Apps opened from Finder don't see `ANTHROPIC_API_KEY` exported in your shell profile, so signing in is the reliable route. |
| "Claude Code CLI not found" | It's installed somewhere unusual | Pick Claude Code as the provider, then set Settings > Claude Code CLI > CLI path. |

**Chef Driver keeps asking for permissions after every rebuild.** The app is signed ad hoc, so each build looks like a new app to macOS. Sign with a development certificate (see [Quick start](#build-and-open)). To clear stale entries, remove Chef Driver from the lists in System Settings > Privacy & Security, or run `tccutil reset Accessibility app.chefdriver.mac` and `tccutil reset ScreenCapture app.chefdriver.mac`, then grant them again.

**Upgrading from Freefall.** Chef Driver used to be called Freefall. macOS sees Chef Driver as a new app, so grant Screen Recording, Accessibility, Microphone and Speech Recognition again, and remove the old Freefall entries from System Settings > Privacy & Security if you like. At first launch Chef Driver copies your Freefall settings and API keys (macOS may ask once whether Chef Driver can read the old Keychain items) and moves `~/Library/Application Support/Freefall` to `Chef Driver` (into an existing `Chef Driver` folder, only the files it doesn't have). The old settings and Keychain items are left in place; delete the `app.freefall.mac` items in Keychain Access once Chef Driver works.

**macOS asks for Keychain access.** An unsigned or re-signed build may be asked whether it can read its own saved key. Click Always Allow, or sign the app with a stable certificate.

**It can't find buttons in Slack, Discord, VS Code or other Electron apps.** These apps often expose only part of their interface to accessibility. Chef Driver falls back to screenshots when the element list is sparse. If clicks still miss, set Screenshots to Always and use a model that accepts images.

**The model writes prose or tool calls instead of commands.** Some models drift out of the command format. Chef Driver sends an example exchange and reminds the model when a reply can't be run; if a model keeps failing, try a different one and open an issue with the model name.

**The shortcut does nothing.** Another app may already use it, and ⌃Space is the macOS shortcut for switching input sources. Pick a different shortcut in Settings.

**Double Escape or pause-on-typing doesn't work in other apps.** Both need Accessibility permission. Without it, macOS silently withholds key presses from other apps.

## Limitations

- Models have no live video or audio input. Chef Driver reads the accessibility tree, and takes screenshots when needed, between batches of commands. It does not watch the screen continuously while the model is thinking.
- Every model round trip takes some hundreds of milliseconds at best. Streaming and warm connections hide much of it, but multi-step tasks are not instant.
- DeepSeek models sometimes answer in their own tool-call format instead of plain commands (about one reply in eight in our tests, less with the built-in example Chef Driver sends). Chef Driver notices that the reply had no valid commands and asks again, so the step costs about one extra second.
- Apps with poor accessibility support (many games, canvas-based editors, some Electron and web apps) need screenshots and coordinate clicks, which are slower and less precise, and don't work with text-only models.
- Chef Driver shows the model one display at a time, normally the one with the frontmost window.
- Spoken replies can be picked up by the microphone if both are on and you are not wearing headphones.

## Project layout

```
Package.swift          The package; Package@swift-6.2.swift is the same for Swift 6.2+.
Sources/
  ChefCore/           Pure logic with no AppKit, covered by unit tests:
                       the action language parser, the agent loop, the risk gate,
                       the system prompt, observation formatting, coordinate mapping,
                       the Claude Code stream-json protocol (ClaudeSession) and the
                       HTTP model backends and provider presets (HTTPModel*.swift),
                       the OpenCode backend (OpenCode*.swift), instant commands and app notes,
                       retries (RetryPolicy), the pure checks the loop and executor use
                       (done, settle, element ids, keyboard target, set focus, dialog layers),
                       and voice decisions (VoiceTranscription: which text is sent, the audio
                       buffer, word error rate).
  ChefDriver/
    App/               App lifecycle and wiring, backend selection (ModelSessionRouter),
                       API key storage, and the debug modes (bench, dry run, run task, model list,
                       transcription bench).
    Contracts/         Shared protocols, settings and coordinate helpers.
    Perception/        Accessibility tree reader and ScreenCaptureKit screenshots.
    Team/              Teams: the lead, the shared notes, taking turns with the keyboard.
    Actuation/         Mouse and keyboard events, app launching, confirmations.
    UI/                Command bar (CommandPanel*), on-screen drawings, the menu-bar item,
                       settings and onboarding windows.
    System/            Keychain, voice input (SpeechListener with the SpeechAnalyzer and
                       SFSpeechRecognizer engines, VoiceModelStore for Cohere Transcribe),
                       spoken replies, global shortcut, permissions, detection of your own
                       mouse and keyboard use.
  ChefEngineKit/, ChefEngine/   The same brain as a separate process, used by the Windows app.
windows/               The Windows app (C#, WPF), its tests and build script.
Tests/ChefCoreTests/
  Fixtures/fake-claude.py   A scripted stand-in for the Claude Code CLI.
Tests/ChefDriverUITests/         Command bar logic (anchors, states, timing, Escape, waveform)
                            and hit testing of drawings.
scripts/
  build_app.sh         Builds and signs build/ChefDriver.app.
  run.sh               Builds, quits any running copy and opens the app.
  make_icon.swift      Draws the app icon.
docs/
  PROVIDERS.md         Provider setup, endpoints and adding a new provider.
  ARCHITECTURE.md      How the agent loop works and why it is fast.
  WINDOWS.md           Building, testing and using the Windows preview.
```

## Development

Chef Driver is a Swift Package. Its one dependency is [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache-2.0), which runs Cohere Transcribe on the Neural Engine; it is pinned to a commit in `Package.swift`. With Swift 6.2 or later `Package@swift-6.2.swift` is used instead, which builds only FluidAudio's speech recognition (no text-to-speech, diarization or text-normalization binary). Keep the two manifests in sync.

```sh
swift build        # debug build of everything
swift test         # unit tests for ChefCore and the command bar logic (no network, no API keys)
```

The tests run the HTTP backends against an in-process stub server (a `URLProtocol`) and the Claude Code backend against `Tests/ChefCoreTests/Fixtures/fake-claude.py`, so they need no keys, no network and no Claude Code install.

### Debug modes

The app binary accepts a few flags for testing without the UI. Run them with `swift run ChefDriver <flags>` or with the built binary at `build/ChefDriver.app/Contents/MacOS/ChefDriver`. Modes that read the screen need the Accessibility permission for whatever runs them (your terminal, when you use `swift run`).

The debug modes use the keys saved in the Keychain. An environment variable `GLIDE_<PRESET>_API_KEY` overrides the saved key for that process: `GLIDE_DEEPSEEK_API_KEY`, `GLIDE_KIMI_API_KEY`, `GLIDE_OPENROUTER_API_KEY` and so on, where `<PRESET>` is the provider id in capitals with `-` replaced by `_` (so `custom-openai` becomes `GLIDE_CUSTOM_OPENAI_API_KEY`). The variable is read, never stored. The app reads it in every mode, not only the debug ones: if the app is launched with it set (for example through `launchctl setenv`), it replaces the Keychain key and Settings says so.

Model ids are `haiku`, `sonnet` or `opus` for Claude Code, or `<provider id>/<model>` for API models (see [Choose your AI](#choose-your-ai)). `--dry-run`, `--run-task`, and `--bench` without a model list, use the model selected in Settings unless you pass `--model <id>`. `--base-url <url>` points an API model at another server for that run (and sends that provider's key there, so only use servers you trust).

```sh
# Print the version.
swift run ChefDriver --version

# Measure latency on a canned screen (a few hundred tokens per model).
swift run ChefDriver --bench haiku,sonnet
GLIDE_MINIMAX_API_KEY=... swift run ChefDriver --bench minimax/DeepSeek-Flash
GLIDE_OPENROUTER_API_KEY=... swift run ChefDriver --bench openrouter/deepseek/deepseek-v4.1-flash
swift run ChefDriver --bench ollama/qwen3.6:27b-q4_K_M

# What change lists and window crops save on a canned seven-step task (no real screen):
# message sizes and screenshot sizes only, then latency and prompt tokens per step.
swift run ChefDriver --bench --frames --offline
swift run ChefDriver --bench opencode/deepseek-v4.1-flash-free --frames --rounds 3

# List the models a provider offers (the list behind Refresh models).
swift run ChefDriver --list-models openrouter
swift run ChefDriver --list-models custom-openai --base-url http://192.168.1.20:8000/v1

# Read the real screen, ask the model once, and print the commands it would run.
# Nothing is clicked or typed.
swift run ChefDriver --dry-run "open a new Safari tab"
swift run ChefDriver --dry-run "open a new Safari tab" --model deepseek/deepseek-flash

# Run one real task end to end. This really operates your Mac: it clicks and types.
# Every confirmation is declined automatically, and the run stops after 120 s.
# Exit codes: 0 finished, 1 the agent reported an error, 2 bad arguments, 3 timed out.
swift run ChefDriver --run-task "open Calculator" --model ollama/qwen3.6:27b-q4_K_M

# Split a task between several agents and print what they do (exit code 6: one agent is enough).
swift run ChefDriver --team "compare two phones in a table and write a summary" --verbose

# Look at one page of Setup or Settings, as a new user sees it.
swift run ChefDriver --show-setup 2 --demo-permissions
swift run ChefDriver --show-settings agents

# Compare speech engines on recorded clips (never the microphone): every .wav/.aiff in the folder with
# a sibling .txt reference is transcribed by Apple SpeechAnalyzer (file mode), Cohere Transcribe 2.0
# Nano and, for comparison only, Parakeet TDT v3; prints word error rates and warm per-clip times
# (first-load times separately). Downloads the models the first time. --live [n] also plays n clips in
# real time through the app's own live path (SpeechAnalyzer's live words, the audio buffer and the
# voice model with its 0.8 s deadline).
swift run ChefDriver --transcribe-bench ~/voice-clips --locale en-US --live 12

# Print the element list the model would see for the frontmost app.
swift run ChefDriver --dump-screen

# Save images of every command bar state in light and dark appearance to
# <prefix>-<state>-<light|dark>.png, then Settings (API, custom, local, Claude Code) and onboarding
# to <prefix>-<state>.png, using throwaway settings and no Keychain access. The bar is never
# shown on screen and never takes the keyboard.
swift run ChefDriver --panel-snapshot /tmp/glide-panel
```

The provider ids are listed in [docs/PROVIDERS.md](docs/PROVIDERS.md#presets). Don't paste keys into shell history you share; prefer `read -s` or a local, git-ignored env file.

## Contributing

Bug reports, provider fixes and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first; it covers setup, code style, testing providers without keys and the pull request checklist. Please follow the [Code of Conduct](CODE_OF_CONDUCT.md). Changes are listed in [CHANGELOG.md](CHANGELOG.md).

## License

MIT. See [LICENSE](LICENSE).

## Credits and lineage

Chef Driver grew from [Glide](https://github.com/kendrekaran/glide) (MIT). The original licence and copyright notice stay in `LICENSE`, and we are grateful to its author. The icon is "Play" from [Icons8](https://icons8.com); the free licence asks for a link back.

- **Agent name on the cursor.** The pill under the agent cursor shows the name of the agent that is driving the Mac. Pass `--agent-name <name>` (or set `CHEF_AGENT_NAME`); without it the name is `Chef`.
  Example: `ChefDriver --run-task "Open Notes" --model haiku --agent-name Forge`
- **Two cursors (default).** The agent works in the background: its events go to the app under its target (`CGEvent.postToPid`), only the agent's pointer moves on screen, and your own pointer and keyboard stay yours. Moving the mouse or typing no longer stops a run (double Escape still does). Browsers and Electron apps ignore background events, so for them the real pointer is used. `--foreground` (or `CHEF_FOREGROUND=1`) goes back to the real pointer everywhere.
- **Accessibility actions first** (AXPress, set value), then an optional SkyLight path for browsers.

## Agent look and several agents at once

- **Icon cursor.** The cursor is the Chef icon (a fuzzy green "play" character) hanging down-right of the target, with a small aim dot on the exact click point, a breathing halo in the agent's colour and a name pill. `CHEF_CURSOR=arrow` brings back the arrow.
- **One colour per agent.** Chef is green all the way: icon, pill, halo and screen glow. Every other agent gets the same icon in its own colour from a palette (coral, blue, purple, orange, magenta, cyan, gold, teal), the one its name hashes to or the next free one, so agents on screen together never share a colour. Own picture: put `<name>.png` in `~/Library/Application Support/ChefDriver/skins/` or pass `--skin file.png`.
- **Shared screen glow.** The screen-edge glow is split between the agents that are working, each in its own colour (running agents tell each other through small files in `~/Library/Application Support/ChefDriver/agents`).
- **Several agents at once.** Every `ChefDriver --run-task` is its own process with its own cursor, so agents can work together, each in its own app. Do not give two agents the same app (they would share one keyboard), and do not run two on a browser at the same time (browsers use the real pointer).
- **Buttons first.** In background mode a click on a control is done with the accessibility action (AXPress) when the app offers it, then falls back to a posted click.
- Windows app: [Whisper.net](https://github.com/sandrohanea/whisper.net) and [whisper.cpp](https://github.com/ggml-org/whisper.cpp) with OpenAI's Whisper models, and [Vortice.Windows](https://github.com/amerkoleci/Vortice.Windows), all MIT.
- Icon: Icons8 (https://icons8.com), "Play". The free licence needs a link back to Icons8.

## Working together: the screen is divided

When several agents work at the same time they share one display, the one that holds the target window. On a wide screen it is cut into vertical columns (up to 4), and each agent's window slides smoothly into its own column. Pin each agent to its app with `--app "<App>"` and, if you launch agents yourself, to a fixed column with `CHEF_SLOT=i/n` (for example `CHEF_SLOT=2/3`). Clicks, moves, drags and scrolls outside the column are refused with a message telling the agent where its part is. A single agent has the whole screen. `CHEF_SCREEN=widest` picks the widest display, `CHEF_NO_REGION=1` turns the division off, `CHEF_NO_TILE=1` keeps the refusal but does not move windows.

Screen capture calls (`SCShareableContent`, `SCStream.startCapture`, `SCScreenshotManager`) are given a time limit (3 agents sharing the capture daemon could make a call never return), and a timeout is logged as `[capture] ... timed out`.

## Speech capsule

What an agent says (progress notes while it works, or its reply to the user) shows in a capsule under its cursor, in the agent's colour. It moves with the cursor, fades after a few seconds (longer for longer text) and keeps the cursor on screen while it can be read. `ChefDriver --demo-speech "text" [--agent-name N]` shows one for 9 seconds without a model.

## Agent options

The Agents page in Settings holds: work as a team, share the screen between agents (halves or quarters), work in the background, speech bubbles, and how agents appear and leave. They are stored in
the app's preferences (`AgentOptions`), so `--run-task` runs follow them too.

## Connector for other apps (OpenBot, any MCP harness)

Off by default. Settings > Connections > "Let other apps send tasks" opens `127.0.0.1:47615` (port can be changed). Every request needs
the secret token (file `~/Library/Application Support/ChefDriver/connector-token`, mode 600; Settings copies it, never shows it).

- `POST /v1/tasks` `{"task": "..."}` starts a task (202, or 409 when busy); `GET /v1/status`; `POST /v1/stop`; `GET /v1/manifest`.
- MCP: run `ChefDriver --mcp-stdio` as a stdio MCP server; tools `run_task`, `get_status`, `stop_task` forward to the connector.
- Risky steps still ask for approval on the Mac.

Icon: `scripts/make_icon.swift` draws the agent-face icon (delete `build/cache` to regenerate).
If the Mac's DNS fails, `HTTPS_PROXY` can point the model call at a local CONNECT proxy.

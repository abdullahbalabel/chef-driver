# Chef Driver on Windows

Status: preview. The brain is the same Swift code as on the Mac; the app around it is written in C#.

```
ChefDriver.exe  (C#, WPF, windows/ChefDriver)          chef-engine.exe  (Swift, Sources/ChefEngineKit + ChefCore)
reads the screen, moves, types, draws Chef   <-- JSON lines over stdin/stdout -->   talks to the model, decides, checks every step
```

All safety rules live in the engine: questions before risky buttons, keys and programs, password checks, live checks of a
target right before acting, and dropping the rest of a batch after a "no". The C# side only carries out single steps.

## Build

Needs Swift 6.2 or later for Windows, the .NET 10 SDK, and the Visual Studio C++ build tools with a Windows SDK.

```powershell
windows\build.ps1        # windows\dist\ChefDriver and ChefDriver-windows-x64.zip
windows\build.ps1 -Trial # windows\dist\ChefDriverTrial: a copy to try, with its own settings in %APPDATA%\Chef Driver trial
```

Tests:

```powershell
swift test                                             # the shared brain and the engine
$env:CHEF_ENGINE = '<path to chef-engine.exe>'
dotnet test windows\ChefDriver.Tests                   # the desktop side, and the real engine with a fake model
```

`CHEF_RENDER=<folder>` makes the tests save pictures of the windows. `ChefDriver.exe --run-task "…" --log <file>` runs one task
and exits; questions still need a click.

`CHEF_LIVE=1` adds a test with the real Claude Code and real files behind a pretend screen. `ChefDriver.exe --wake-bench <folder>
--log <file>` listens to every recording in a folder (WAV, 16 kHz, one channel) and writes down which ones called Chef.
`ChefDriver.exe --ears <folder>` hears `next.wav` in that folder instead of the microphone, each time one is put there.

## Using it

Click the icon, or press Ctrl+Alt+Space (Settings has other shortcuts). Press Esc twice to stop. Setup and Settings look and work
like on the Mac.

- **Two looks.** Playful, or a calm bar above the taskbar: Setup or Settings > Look, at any time. See [the guide](GUIDE.md#the-calm-look).
- **In the background.** Chef works in his own window, also behind yours, and borrows the keyboard and pointer only for a moment, when
  your hands are still. Then your window and pointer go back to where you had them. Browsers stop drawing a page nobody can see, so a
  fully covered browser comes to the front for a moment when Chef needs a picture of it. With Settings > Agents > Work in the
  background off, he uses the window in front and waits while you use the mouse or keyboard.
- **Teams.** "As a team: …", or the button in the bubble for the next task. Each agent has its own engine, app, colour and pointer;
  they share the screen in columns and pass results with `tell` and `hear`.
- **Voice.** The microphone button. Whisper runs on this PC (Whisper.net, with Vulkan when there is a graphics card), and the model is
  downloaded once to `%LOCALAPPDATA%\Chef Driver\voice` and checked. No audio leaves the PC, unless you choose the live voice below. Replies can be read out with the voices of
  Windows. `ChefDriver.exe --hear <file.wav>` (16 kHz, one channel) tests it without a microphone.
- **Live voice (experimental).** Settings > Voice > "ChatGPT live voice". Off until you choose it, and then the one case in which audio
  leaves the PC: while the red line in his bar says so, the voice of everybody in the room and the text of what Chef says go to OpenAI,
  through your own Codex and ChatGPT plan. It opens after his name or a click, and to say an answer; for an answer alone nobody in the room is
  heard through it. `live-log.txt` beside the settings says when it opened and why it ended, without any words. The ears on the PC go on beside it: his name, the short
  orders and every approval are heard there only. Files: `Live*.cs`, `SpokenCheck.cs`, `SpokenNumbers.cs`, `CodexLink.cs`, `Live\`.
- **Open conversation.** Settings > Voice > Listen > "Always, for “Hey Chef”", or the tray menu. Off until you turn it on. See
  [the guide](GUIDE.md#open-conversation).
- **The short way.** Files, Office documents and Excel sheets without the mouse. Deleting means the Recycle Bin, on fixed drives only.
  Excel files are changed by Excel itself, out of sight; a workbook you have open is changed in front of you and not saved.
- **Longer tasks, routines and answers in a panel.** See [the guide](GUIDE.md#longer-tasks). The files are in `%APPDATA%\Chef Driver`.
- **Memory.** "Remember that my reports go in Excel." Notes and the last tasks are in `%APPDATA%\Chef Driver\memory.json`; Settings >
  Behavior shows, removes or turns them off. Text that looks like a password, code or card number is not kept.
- **Other apps.** Settings > Connections opens a door on 127.0.0.1 that needs a secret token: the same addresses as on the Mac, and
  `ChefDriver.exe --mcp-stdio` for apps that speak MCP.

API keys are kept in the Windows Credential Manager. The app is not signed yet, so Windows SmartScreen warns about it.

Not there yet: apps that run as administrator, and working behind the lock screen
(Chef refuses, so that nothing is ever typed into the PIN field).

## The protocol

One JSON object per line, UTF-8. Coordinates are physical pixels of the desktop.

App to engine: `configure` (`provider`, `model`, `baseURL`, `apiKey`, `effort`, `maxSteps`, `screenshots`, `customInstructions`,
`claudePath`, `instantCommands`, `shortWay`, `screenshotWidth`, `teamRules`, `teamName`, `memoryFile`, `goesOnAlone`, `visualAnswers`, `placeFile`, `routinesFolder`), `submit` (`text`, `voice`, `frontBundle`), `stop`, `newConversation`, `prewarm`, `userTookOver`,
`userResumed`, `providers`, `test`, `models`, `claudeStatus`, `plan` (`text`, `screen`, `goesOn`), `stopPlanning`, `told` (`from`, `text`), `teamTold` (`from`, `to`, `text`), `teamDone` (`name`, `said`), `teamWindow` (`name`, `window`), `teamLeft` (`why` or `problem`), `teamFinished` (`text`, `result`, `ok`), `route` (`id`, `text`), `goOn`, `forgetPlace`, `sleep` (`why`), `woke`, `panelClosed`, `routines`, `editRoutine` (`routine`), `removeRoutine`, `runRoutine` (`routine`, `rest`, `bySchedule`), `talk` (`what`, see below), `shutdown`, and `reply` (`id`, then `result` or `error`). Closing stdin ends the engine.

Engine to app: `{"type":"event","event":…,"params":…}` with `ready`, `phase`, `activity`, `said`, `error`, `taskStarted`, `metrics`,
`providers`, `testResult`, `models`, `claudeStatus`, `plan`, `annotate`, `clearAnnotations`, `cancelInput`, `named`, `approval`, `order`, `hints`, `place`, `panel`, `progress`, `routed`, `routines`, `routineDue`, `notStarted`, `log`; and `{"type":"call","id":…,"method":…,"params":…}`,
which must always be answered:

| Method | Asks for |
| --- | --- |
| `observe` | the front window's controls, and a JPEG of the display when `screenshot` is true |
| `resolve` | where an element is now, whether it is enabled, and what covers it |
| `click`, `move`, `drag`, `scroll`, `type`, `press` | one input step |
| `focusedField`, `focusElement` | the control that gets the keys, and whether it is a password field (`secure` missing = unknown) |
| `keyTarget` | what Return, Space or Delete would act on; in File Explorer also the names that are `selected` |
| `frontApp`, `open` | the app in front; open a link, a path or an app |
| `tell`, `hear` | pass a teammate something, or wait for one; answers with `problem` or `note` when that can't be |
| `trash`, `documentText` | put a file in the Recycle Bin; the text of a docx, xlsx or pptx file |
| `readCells`, `writeCells` | cells of an Excel workbook, by tabs and lines; `onlyCount` tells how many filled cells would be replaced |
| `askValue` | one value for a routine (`question`, `suggestion`); answered with `text`, or nothing when the user doesn't want to |
| `frontApp` | also says `fresh` when the window was opened for an agent and is still empty: his first page needs no new tab |
| `confirm` | the user's yes or no; anything but `approved: true` is a no |

`activity` and `confirm` carry their `text`, and `arabic` with the same in Arabic when the engine has words for it.

A team's task has a place too. The lead's engine keeps who has finished and what was told; each agent's engine (`teamName`) keeps what
it did in `task-<name>.json` beside it. `teamGoesOn` (`text`) asks the host to start the team again: it sends `plan` with `goesOn`, and
`plan` comes back without asking a model, with the unfinished `members` (each with `told` and its old `window`) and the `finished` ones.

`route` asks what the user's words are for before a task starts; `routed` answers with `kind`: `task`, `goOn`, `routine` (with `routine`, `name`, `rest`),
`progress` or `handled`. While he or a team works it is asked only for `progress`, and for "save it as…" (`handled`; it is saved at the end): "how far are you?" is answered with the event `progress` (`text`), without a turn of the model. `place` has the `steps` (`text`, `done`, `note`), `at`, the `task`, what to say `aloud`, and after a break `interrupted` (`connection`, `sleep`, `closed`,
`limit`, `failed`, `stopped`) and `goesOn`; without steps there is nothing to show. `panel` carries the checked data of an answer in `panel`, or `close` or `keep`. `routineDue`
comes again until the app starts it.

Controls use the Mac's accessibility role names (`AXButton`, `AXTextField`, …) because the shared rules are written with them.

### The conversation

The app turns speech into text; the engine decides what the text means. App to engine, all as `talk`:

| `what` | Says |
| --- | --- |
| `mode` (`always`) | whether he waits for his name; answered with `hints`, the words the speech model should expect (`name`, `orders`, `words`, `start`, `break`, each in Arabic and English) |
| `head` (`id`, `text`, `chefSays`) | the first moments of something said while he waits; answered with `named` (`id`, `called`, and `near` when a second look is worth it) |
| `pause` (`id`, `text`, `spokenFor`, `setting`, `early`, `goesOn`) | how many seconds of silence are the end of these words: a breath after something to start with, longer in the middle of a thought; answered with `named` (`id`, `pause`) |
| `value` (`asks`) | he asks for a value, so a "no" is an answer too |
| `called`, `quiet`, `sleep` | called by a click; done speaking, so the user may go on; back to waiting |
| `heard` (`text`, `called`, `open`, `chefSays`, `justSaid`, `gap`) | a finished phrase, and the seconds of silence since the one before: within one breath it still belongs to it, also when a question came up in between; answered with `order` |
| `asks` (`id`, `text`), `answered` | a question is on the screen; answered with `approval` (`id`, and `arabic` and `english` when it takes a word) |
| `busy`, `hold`, `goOn` | a team works; stand still between two steps; go on from there |

`order` is `ask` (with `text`), `listen`, `stop`, `goOn`, `approve`, `decline`, `tryAgain` (`clickOnly` after three wrong words), `unclear` (heard while a question is open, but no answer: show that) or
`ignore`, with `awake` and `awakeFor` in seconds. `chefSays` is what Chef is saying aloud, and `justSaid` what he said until a moment ago, so that his own voice isn't taken for yours.

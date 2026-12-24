# Chef Driver on Windows

Status: preview. The brain is the same Swift code as on the Mac; the app around it is written in C#.

```
ChefDriver.exe  (C#, WPF, windows/ChefDriver)          chef-engine.exe  (Swift, Sources/ChefEngineKit + ChefCore)
reads the screen, moves, types, draws Chef   <-- JSON lines over stdin/stdout -->   talks to the model, decides, checks every step

                                                       chef-hands.exe   (Swift, Sources/ChefHandsKit + HandCore)
sees a hand in the camera, does what it means <-- JSON lines, numbers only -->      says what the hand means; only while it is on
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
$env:CHEF_HANDS = '<path to chef-hands.exe>'
dotnet test windows\ChefDriver.Tests                   # the desktop side, and the real engine with a fake model
```

The tests of the hand need no camera: `Tests/ChefHandsTests/Films` has rendered films as numbers, and `Pictures` a few rendered hands
for the models. Some of the C# tests show windows for a moment; run them on a desktop of their own when somebody uses the PC.

`CHEF_RENDER=<folder>` makes the tests save pictures of the windows. `ChefDriver.exe --run-task "…" --log <file>` runs one task
and exits; questions still need a click.

`CHEF_LIVE=1` adds a test with the real Claude Code and real files behind a pretend screen. `ChefDriver.exe --wake-bench <folder>
--log <file>` listens to every recording in a folder (WAV, 16 kHz, one channel) and writes down which ones called Chef.
`ChefDriver.exe --ears <folder>` hears `next.wav` in that folder instead of the microphone, each time one is put there.

## Using it

Click the icon, or press Ctrl+Alt+Space (Settings has other shortcuts). Press Esc twice to stop. Setup and Settings look and work
like on the Mac.

- **Two looks.** Playful, or a calm bar above the taskbar: Setup or Settings > Look & language, at any time. See [the guide](GUIDE.md#the-calm-look).
- **Two languages.** Everything is in Arabic, from right to left, or in English, and never in both: Setup or Settings > Look & language.
  Texts are written as `L("English", "Arabic")` (`Words.cs`), and the engine sends its messages in both.
- **Your hand in place of the mouse.** Settings > Hand, the hand in the bar, the tray menu or Ctrl+Alt+H. See [below](#the-hand) and
  [the guide](GUIDE.md#your-hand-in-place-of-the-mouse).
- **In the background.** Chef works in his own window, also behind yours, and borrows the keyboard and pointer only for a moment, when
  your hands are still. Then your window and pointer go back to where you had them. Browsers stop drawing a page nobody can see, so a
  fully covered browser comes to the front for a moment when Chef needs a picture of it. With Settings > Agents > Work in the
  background off, he uses the window in front and waits while you use the mouse or keyboard.
- **Teams.** "As a team: …", or the button in the bar, which is the same switch as Settings > Agents > "Work as a team". Each agent has its own engine, app, colour and pointer;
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

## The hand

`Hands\HandCamera.cs` opens the camera (Media Foundation through WinRT, pictures in memory only) and `HandLooker.cs` finds the hands and
the face in each picture with ONNX Runtime, on the processor: about 7 ms for a picture with one hand, 14 ms when the head counts too. A hand that seems closed is looked at once more from a little
further away, because the tip of a finger that points out of a fist is near the edge of the first look.
What they mean is decided by `HandCore`, the same Swift code with the same times and distances as on the Mac, in `chef-hands.exe`. It is a
process of its own, so that a palm stops Chef also while the engine is busy or starts again, and it gets numbers, never a picture.
`HandControl.cs` does what comes back: pointer, clicks, windows, sound, Chef. For Chef that is the user's own mouse: he waits while the hand clicks,
drags or scrolls (Settings > Behavior), and while his own mouse or keyboard works only the open palm counts.

| Model (`windows/ChefDriver/Hands/models`) | From | Licence | Size |
| --- | --- | --- | --- |
| `palm.onnx`, `hand.onnx`: where a hand is, and its 21 joints | MediaPipe Hands, "Full" | Apache-2.0 | 7.4 MB |
| `mesh.onnx`: which way the head looks, for the nod | MediaPipe Face Mesh | Apache-2.0 | 2.3 MB |
| `face.onnx`: whether there is a face, and where the mouth is | YuNet | MIT | 0.2 MB |

`scripts/hand_models.py` writes Google's files down as ONNX with the same weights and says where they come from. `CREDITS.txt` beside them has
the addresses and checksums, and the licences are there too, with those of ONNX Runtime.

- The camera is on only while the hand is used or tried, never because of a setting: after a restart it is off. The hand in the bar turns
  green, Chef's icon and the tray icon get a green point, and the light of the camera is on too.
- It is watched along with other apps, so a video call can use it at the same time. Only a camera whose pictures are smaller than 640 by 480 or fewer than 24 a second
  as it is set is taken by Chef alone; the page of the hand says so then, and the hand has to be off for a call.
- It rests while the PC is locked or sleeps, and is off with Ctrl+Alt+H. Esc twice ends whatever the hand is doing, and Chef's work.
- `%APPDATA%\Chef Driver\Hands` keeps times and names of gestures, to count the wrong ones. No picture, no place of a hand.
- A click by hand never approves something risky, not even on the button itself; a thumb and a nod answer only his plan.
- A push down from the wrist that the camera sees far from the side can be read as one up.

One JSON object a line, one answer with the same `id`: `rules`, `see` (`at`, `width`, `hands`, `face`, `turn`, `busy`, `stops`), `reset`, and the
smaller ones that `Sources/ChefHandsKit/HandLine.swift` lists.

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

`activity`, `confirm`, `error`, `testResult`, `claudeStatus`, `models` and `plan` (when something went wrong) carry their text, and `arabic` with the same in Arabic when the engine has words for it.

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

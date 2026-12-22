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
```

Tests:

```powershell
swift test                                             # the shared brain and the engine
$env:CHEF_ENGINE = '<path to chef-engine.exe>'
dotnet test windows\ChefDriver.Tests                   # the desktop side, and the real engine with a fake model
```

`CHEF_RENDER=<folder>` makes the tests save pictures of the windows. `ChefDriver.exe --run-task "…" --log <file>` runs one task
and exits; questions still need a click.

## Using it

Click the icon, or press Ctrl+Alt+Space (Settings has other shortcuts). Press Esc twice to stop. Setup and Settings look and work
like on the Mac.

- **In the background.** Chef works in his own window, also behind yours, and borrows the keyboard and pointer only for a moment, when
  your hands are still. Then your window and pointer go back to where you had them. Browsers stop drawing a page nobody can see, so a
  fully covered browser comes to the front for a moment when Chef needs a picture of it. With Settings > Agents > Work in the
  background off, he uses the window in front and waits while you use the mouse or keyboard.
- **Teams.** "As a team: …", the button in the bubble, or Settings > Agents. Each agent has its own engine, app, colour and pointer;
  they share the screen in columns and pass results with `tell` and `hear`.
- **Voice.** The microphone button. Whisper runs on this PC (Whisper.net, with Vulkan when there is a graphics card), and the model is
  downloaded once to `%LOCALAPPDATA%\Chef Driver\voice` and checked. No audio leaves the PC. Replies can be read out with the voices of
  Windows. `ChefDriver.exe --hear <file.wav>` (16 kHz, one channel) tests it without a microphone.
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
`claudePath`, `instantCommands`, `screenshotWidth`, `teamRules`, `memoryFile`), `submit` (`text`, `voice`, `frontBundle`), `stop`, `newConversation`, `prewarm`, `userTookOver`,
`userResumed`, `providers`, `test`, `models`, `claudeStatus`, `plan` (`text`, `screen`), `stopPlanning`, `told` (`from`, `text`), `teamFinished` (`text`, `result`), `shutdown`, and `reply` (`id`, then `result` or `error`). Closing stdin ends the engine.

Engine to app: `{"type":"event","event":…,"params":…}` with `ready`, `phase`, `activity`, `said`, `error`, `taskStarted`, `metrics`,
`providers`, `testResult`, `models`, `claudeStatus`, `plan`, `annotate`, `clearAnnotations`, `cancelInput`, `log`; and `{"type":"call","id":…,"method":…,"params":…}`,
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
| `confirm` | the user's yes or no; anything but `approved: true` is a no |

Controls use the Mac's accessibility role names (`AXButton`, `AXTextField`, …) because the shared rules are written with them.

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

Click the icon, or press Ctrl+Alt+Space. Press Esc twice to stop. Chef waits while you use the mouse or keyboard.
API keys are kept in the Windows Credential Manager. The app is not signed yet, so Windows SmartScreen warns about it.

Not there yet: voice, several agents side by side, apps that run as administrator, and working behind the lock screen
(Chef refuses, so that nothing is ever typed into the PIN field).

## The protocol

One JSON object per line, UTF-8. Coordinates are physical pixels of the desktop.

App to engine: `configure` (`provider`, `model`, `baseURL`, `apiKey`, `effort`, `maxSteps`, `screenshots`, `customInstructions`,
`claudePath`, `instantCommands`), `submit` (`text`, `voice`, `frontBundle`), `stop`, `newConversation`, `prewarm`, `userTookOver`,
`userResumed`, `providers`, `test`, `models`, `shutdown`, and `reply` (`id`, then `result` or `error`). Closing stdin ends the engine.

Engine to app: `{"type":"event","event":…,"params":…}` with `ready`, `phase`, `activity`, `said`, `error`, `taskStarted`, `metrics`,
`providers`, `testResult`, `models`, `annotate`, `clearAnnotations`, `cancelInput`, `log`; and `{"type":"call","id":…,"method":…,"params":…}`,
which must always be answered:

| Method | Asks for |
| --- | --- |
| `observe` | the front window's controls, and a JPEG of the display when `screenshot` is true |
| `resolve` | where an element is now, whether it is enabled, and what covers it |
| `click`, `move`, `drag`, `scroll`, `type`, `press` | one input step |
| `focusedField`, `focusElement` | the control that gets the keys, and whether it is a password field (`secure` missing = unknown) |
| `keyTarget` | what Return, Space or Delete would act on; in File Explorer also the names that are `selected` |
| `frontApp`, `open` | the app in front; open a link, a path or an app |
| `confirm` | the user's yes or no; anything but `approved: true` is a no |

Controls use the Mac's accessibility role names (`AXButton`, `AXTextField`, …) because the shared rules are written with them.

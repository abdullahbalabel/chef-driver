# Changelog

All notable changes to Chef Driver are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## Unreleased

### Added

- Windows: your hand in front of the camera in place of the mouse, with the same gestures, times and safety as on the Mac (Settings > Hand, the hand in Chef's bar, the tray menu, or Ctrl+Alt+H). Pointing, clicking, scrolling, taking along, stopping with the palm, answering his plan with a thumb or a nod (never paying or deleting), filling the screen with a window or putting it down, turning pages and the rest; each extra one has its own switch. Seeing the hand happens on this PC, on the processor, with small free models that come with the app (10 MB). The camera is on only while you use or try it, a sign shows it, and no picture is kept or sent. Off until you turn it on. For Chef the hand is your own mouse: he waits while it clicks, drags or scrolls. A video call can use the same camera, unless its pictures are too small as it is set; the page says so then.
- Mac and Windows: an open hand that was held up for a moment can still be pushed sideways.
- Windows: short films show every gesture (Settings > Hand > "Show me how").
- Windows: two whole interfaces, Arabic from right to left and English, for Setup, Settings, both looks, menus, questions, errors and hints, and never both at once. It was only the bar.
- Windows: the three-people button in the bar and "Work as a team" in Settings are one switch now, which stays as you leave it.
- The connector on Windows knows the addresses for answering a question, listening and closing the card, as on the Mac.
- Mac: two whole interfaces, one in Arabic, from right to left, and one in English (Settings > Look & language, or Setup). Windows, menus, both bars, questions, errors and hints are in the one you choose, and never in both.
- Mac: the three-people button in the bar and "Work as a team" in Settings are one switch now. One could be on while the other was off.
- Mac: your hand in front of the camera in place of the mouse (Settings > Hand, the hand in Chef's bar, or Control+Option+H). A finger points, thumb and finger click, scroll and take things along, an open palm stops Chef, a thumb up says yes to his plan (never to paying or deleting). A fist that opens wide fills the screen with the window, an open hand that closes puts it down to the Dock; both take one second, and going back within it is no. An open hand pushed up or down turns the page. The camera is on only while you use it or try it on that page; the picture is never kept and stays on the Mac.
- Mac: a short film of every gesture, with a hand beside a little Mac (Settings > Hand > Show me how).
- Mac: Chef no longer stands still for good when the hand points close to one of his own windows.
- Mac: a push up or down from the wrist, with only the fingers going over, turns the page like one of the whole arm.
- Mac: small and quick pushes of the open hand up or down turn the page too, also down right after up, and when the hand leaves the picture at the top.
- The live voice is a line in Chef's own bar, in both looks: a red point while your voice leaves the computer, and the time used today. It was a window of its own that covered the bar.
- The live voice reads a little slower, without getting deeper.
- Addresses are not read aloud: they stay on the screen. The live voice spelled one, and the voice of the computer said the rest. When it does say something else than it was given, it gets a new line and says it again; the other voice comes only when that goes wrong as well.
- One voice from the first word to the last while ChatGPT's live voice is on. A sentence with a time in words ("عشرة ونص") was taken for a mistake, and the voice of the computer said it again and the next ones too. When something does go wrong in the middle, the live voice itself says the rest once more; the other one speaks only when it can't. The line opens again for an answer after a long task or a written one, without hearing anybody.
- Mac: the live voice speaks. Its page has to be in a window for macOS to let it make any sound, and it was in none, so the line never opened. `ChefDriver --live-check "<line>"` tries it from a terminal.
- ChatGPT's models answer sooner: the first answer of every conversation took 4 to 20 seconds, so it is asked for before you want anything (one short message of your plan for each new conversation). What you say is weighed by the quickest of them, whichever does the work. How long the model thinks is in Settings for ChatGPT too.
- Windows: "Sign in" for Claude in Setup and Settings, without a terminal. A sign-in that Claude had ended was still shown as one.
- Windows: the program has its own icon in the Start menu, on the desktop and in the taskbar.
- Windows and Mac, experimental, off by default: ChatGPT's live voice can hear and speak for Chef (Settings > Voice), through the Codex or ChatGPT app you have and your own plan. It opens after his name or a click, a sign shows when your voice leaves the computer, it closes after a silence and has a limit for each day. His name, "stop", "wait", "no", "go on" and every approval are still heard on the computer only, and he says nothing that isn't his. When anything goes wrong, he goes on with the voice of the computer.
- Experimental: ChatGPT's models as another brain, through the same Codex. No key; it counts against the Codex limit of your ChatGPT plan. Claude stays the one he begins with. It needs a recent Codex (tried with 0.180); an older one says that it has to be updated.
- Mac: a speech model made for Egyptian Arabic (QwenCleo-ASR) reads what you said, on this Mac only (Settings > Voice > Listens with: Egyptian, or Apple). It takes the place of Cohere Transcribe. A sentence takes 0.2 to 0.7 seconds on an M6. Download it once in Settings (2.5 GB).
- Mac: the answer card stays 30 seconds, 1 or 3 minutes or until you close it, small, medium or large, on the left, in the middle or on the right, and is as see-through as the calm bar. Drawings on the screen can be turned off, or stay 10 or 30 seconds or until you clear them (“Clear the Card and Drawings” in the menu).
- What you say is understood instead of looked up in lists of words: while Chef listens, a small session of its own decides what is for him, from the words and from what he is doing. Talk in the room after an answer is no task any more, "wait" said to somebody else doesn't keep him standing, and only the value itself goes into the field he asks about. His name, a clear "wait", "stop", "yes" and "no", and everything about paying and deleting stay on the computer. Without internet the rules from before decide. Settings > Voice turns it off.
- Open conversation: "Hey Chef" or "يا شيف" starts it, and you can interrupt, change the task and approve by voice. Paying and deleting take a word shown on the screen. Off until you turn it on in Settings > Voice; what is said before his name never leaves the computer.
- Talk to him while he works, the way people talk: a new condition or a correction in the same breath ("October, no, I mean November") changes the rest and keeps what is done, "um…" makes him wait for the rest, "no no wait" holds him, "never mind" ends it, and "how far are you?" is answered without disturbing the work. Talk in the room without his name does nothing.
- A long sentence with breaths in it reaches him whole: he stands still while you go on, and when his plan is on the screen already, it is told again with the rest. When he hears something while a question is open and can't make sense of it, he says so on the screen.
- Mac: a word after a long noise is no longer lost, he listens in Arabic for whoever uses Arabic with him (unless a language is chosen in Settings), and "ابدأ", "أيوه", "لا" and "كمل" are expected while he asks.
- With spoken replies off he is silent in everything, also after a task given by voice, and no chime when he asks.
- Dates in a sheet are real dates now and never another one: "05/10/2026" used to become 10 May on some computers. They go in as year-month-day, the other dates of the column show which number is the day, and when nothing shows it, nothing is written and he asks.
- When you no longer want what his plan is for, saying so in any words ends it; the plan isn't asked about again and again.
- A question in between ("what time is it?") no longer ends the task, and a changed plan is always asked about again before anything is done.
- Windows: where the Egyptian speech model (QwenCleo-ASR) is set up, it reads what was said (Settings > Voice > Accuracy: Egyptian). It runs on this PC only.
- Short words are heard better: "لا" and "أيوه" in a tenth of a second, only in Arabic or English, and without words nobody said. "إبداع" counts as "ابدأ" for his plan, never for paying or deleting.
- "لا لا استنى" and "خلاص سيبك منها" are a no to any question and use up no try; "استنى" makes him stand still while he works, also without his name.
- He fills in a sheet or a text file he made himself in the same task again without asking, as long as nobody else changed it.
- "Save it as…" names the task it saved, and talk after the work ("تمام، ماشي") isn't what is saved. "Which month?" takes a month and nothing else.
- "Save it as…" works without the "يا" before his name, and while he still works: he saves it once he is done.
- The short way: files and Excel sheets are worked on directly, and the mouse is only for the rest. New commands `file` and `excel`. A line in the bubble says what Chef is doing, or not (Settings > Behavior).
- Buttons and warnings in Arabic (إرسال, ادفع, حذف…) are asked about like the English ones.
- A second, calm look beside the playful one: a quiet bar above the taskbar on Windows and around the notch on the Mac, in Arabic (right to left) or English, dark or light, with agents as a ring, a coloured pointer or Chef himself. Pick it in Setup or Settings > Look and switch at any time, also while Chef works. The playful look stays as it was and is still the default.
- Longer tasks: Chef tells you the steps, shows which one he is at, and after a lost connection, sleep or a restart goes on from the same step instead of starting over. A team does so too: only the unfinished parts come back. He asks first, or goes on alone (Settings > Behavior). New commands `plan` and `finished`.
- Routines: "save it as Monthly invoices" (احفظها باسم فواتير الشهر) keeps a task, and its name does it again, by voice or on a schedule. He asks only about what changed. Settings > Routines has their steps, times, limits for sending and paying, and records.
- Answers in a panel: charts, tables, cards, steps and drawings, with checked numbers and their source. New command `show`.
- On the Mac, teams, the answer panel and single tasks have been tried in the running app. Open conversation and routines pass their tests there, but have not been tried with a real voice yet.
- Windows: `build.ps1 -Trial` makes a copy to try beside the installed app.
- Memory between tasks: "remember that…" keeps a note, and the last tasks with their results are there for "the same again". It is a small file on your computer; Settings > Behavior shows it, removes single notes, empties it or turns it off. Passwords, codes and card numbers are not kept. New commands `remember` and `forget`.
- Start while you are still talking: a short breath is enough for Chef to begin, and what you say next is added to the task (Settings > Voice).
- Windows: Chef's real fur and faces, the new bubble, Setup and Settings, voice in and out on the PC, teams, work behind your own windows, and the connector (`--mcp-stdio`, `/v1/…`).
- New Claude models show up by themselves: the model menus read Claude Code's own list (Opus 5.6 and Sonnet 5.6 today). "Smartest" and "Balanced" always mean the newest Opus and Sonnet, even with a Claude Code from before their release, and any model name can be typed in Settings.
- With an API key saved, a provider's model list loads as soon as its settings are shown.
- Teams: a task that can be split goes to two to four agents, each in its own app. They agree on the plan on screen, pass each other results as cards, and take turns with the keyboard. "As a team" in the request, or the button in the bar, turns it on. New commands `tell` and `hear`, and `--team` for the command line.
- Chef as a furry 3D character with six moods and a mouth that moves when he talks. His fur bends with the motion.
- A new six-step setup and a redesigned Settings window.
- Windows preview: the same brain with a native Windows app. See [docs/WINDOWS.md](docs/WINDOWS.md).
- Head start: the first app a task names opens before the model's first look. Built-in notes for Word, Excel and Finder.
- A website, https://abdullahbalabel.github.io/chef-driver/, in English and Arabic, and a new README in the calm look, with films of the gestures, a picture for every feature and a quick start for Mac and Windows. Settings, commands, privacy and fixes moved to [docs/GUIDE.md](docs/GUIDE.md).

- Change lists: in the same window, a screen lists only the elements that changed since the last full list the model saw (`changed:`, `added:`, `removed: #ids`), instead of every element again. Element ids now stay the same from look to look while an element stays on screen. The full list still goes out for a new task or instruction, another window, after a failed or refused step, every 8 screens, when the change list would be more than 60% of the full list, and whenever the model might no longer see the earlier full list.
- Screenshots of a task in one window show only that window, at the same scale: the canvas becomes the front window (0,0 at its top-left corner), so clicks by coordinate still land exactly. A screen with a menu or popover over the window's edge keeps the whole display, and so does a screenshot the model asks for (`look screenshot`), which may need the Dock or a menu bar extra. Turn it off with `defaults write app.chefdriver.mac cropScreenshotsToWindow -bool NO`.
- `--bench … --frames` measures both on a canned multi-step task (no real screen): message and screenshot sizes, and per-step latency and prompt tokens for each model.
- More accurate voice input. When a pause sends your words, Chef Driver transcribes that audio again with Cohere Transcribe 2.0 Nano (Apache-2.0) on your Mac's Neural Engine, through [FluidAudio](https://github.com/FluidInference/FluidAudio), in its clean mode, which drops fillers and repeats. On the bundled test set (40 synthetic voice commands, Indian, US and UK English voices) its word error rate was 0% against 2% for Apple's recognizer, and 1.2% against 10.3% with noise added, at about 0.2 s per command on an M5. Apple's text is still sent when the model isn't ready, takes longer than 0.8 s, returns something implausible (repeated words or phrases, far too many or too few words), the utterance is longer than 35 s, or the language isn't one of the model's 14. Nothing leaves your Mac: the model is a one-time download of about 600 MB from Hugging Face to `~/Library/Application Support/ChefDriver/Models`, and audio is only kept in memory (the last 35 s, while the microphone is on).
- Settings > Voice accuracy: Best (Cohere Transcribe on your Mac, the default) or Apple only, with the model's state ("Downloading voice model… 42%", "Preparing…", "Ready", or an error with Retry). People who use voice get the model downloaded, compiled for the Neural Engine and warmed up in the background at launch; otherwise it happens the first time they talk. Listening never waits for it.
- `--transcribe-bench <dir>` (debug builds): word error rate and per-clip time of Apple SpeechAnalyzer, Cohere Transcribe 2.0 Nano and, for comparison, Parakeet TDT v3 on recorded clips with reference transcripts, and with `--live` the app's own live path played in real time. It never uses the microphone.
- OpenCode provider: free models such as DeepSeek V4.1 Flash with no API key, through a local `opencode serve` process with an isolated agent: its one tool, `read`, must ask, and Chef Driver rejects every request (OpenCode's free models refuse requests that offer no tools). Signed-in OpenCode providers (`github-copilot/<model>`) work too.
- Commands written as DeepSeek tool-call markup are read and run.
- Instant commands: "open Safari", "go to github.com", "new tab", "scroll down" and similar requests run without a model call (Settings > Run simple requests instantly).
- App notes: tips for common apps in what the model sees, plus your own in `AppNotes.json`.
- Progress checks: the model is told when its commands changed nothing, and a task that repeats the same commands without effect stops.
- Settings has a Done button, and Escape closes it.
- A redesigned command bar. At rest it is a small "Ask Chef Driver" capsule at the top of the screen with a microphone button; it grows downward for typing, voice, work in progress, steering, confirmations, errors and the conversation. It follows the system's light or dark appearance and respects Reduce Motion.
- The bar can be dragged to the left, center or right of the top of the screen, and remembers where it was put.
- A red Stop button and the elapsed time while a task runs. The first Escape in the bar shows "Esc again to stop".
- A Stop Task item in the menu-bar menu, and a menu-bar icon that changes to a pointer with motion lines while a task runs.
- ⌘D in the command bar switches between voice and typing, keeping what was typed.
- A waveform of the microphone level while you talk, and spoken words shown dimmed until the task picks them up.
- Resting the pointer on the bar shows an X that minimizes it; a running task keeps going. A minimized bar comes back by itself only for a confirmation, an error that ended the task, or the final reply.
- Confirmations appear as a card with Cancel and Continue. Typing in the field below the card declines it and sends your words as a new instruction.
- Resting the pointer on a drawing shows an X that removes it. The agent's own clicks never do.
- The done check: a `done` after a click, Return or app launch is accepted only when the screen shows a change within about 1.5 seconds (and the opened app is in front). Screens with too few accessible elements to compare are not checked. The model is told once; a second refusal ends the task with "I'm not certain the last step worked."
- Sheets, dialogs, popovers and menus are recognized as layers: their controls are listed first and tagged `(in sheet)` and the like, and the screen shows the sheet's or dialog's text.
- Right before Return or Space, Chef Driver checks what the key would press in the live app and asks first if that is a Send or Delete-style button.
- Retries for transient provider failures (dropped connections, HTTP 500, 502, 503, 504 and 529, overload errors, cut-off streams, and 429 when the provider asks for a wait of 3 seconds or less): up to two within 6 seconds, only before any text has arrived.
- "page up", "page down", and "again" or "more" after an instant scroll, as instant commands.
- `--panel-snapshot` renders every command bar state in light and dark appearance. A new `ChefDriverUITests` test target covers the bar's logic.

### Changed

- The calm bar lets a little of what is behind it show through. Settings > Look: off, a little or more.
- One agent does a task unless you ask for a team in words or with the three-people button, which now counts for the next task only. The old switch could stay on for good and sent every task to several agents; it is replaced by Settings > Agents > "Split work without asking", off. "فريق" in an ordinary request (لفريق المبيعات) no longer starts a team.
- All browsers count as one app, so a web search is never split between Chrome and Edge. Links open in the browser that is open, in a new tab, instead of the default browser, and an agent of a team stays in its one window. Empty windows a team opened and never used are closed at the end.
- While Chef speaks, a short yes or no to the plan he is reading out counts, and “Hey Chef, …” is heard to its end. Before, the words were lost. Paying and deleting still need the word on the screen.
- A routine is saved from the last real work, not from a question in between, and never says “the same way as before”.
- Words heard wrong while Chef works are answered in one line, the work goes on from the same step, and they are no longer kept with the task. A task that was ended in the middle comes back with "go on".
- After a break he goes on with what he had read, unless a file has changed. What looks like a password or a card number is not kept.
- "Save it as…" keeps the folders and files the task needs, too.
- The frame around the window Chef works in, and the glow around the Mac's screen, no longer cover his bar or an answer panel.
- The screenshot's long edge is capped at the screenshot width, so a portrait display no longer gets a picture taller than wide.
- Live words come from Apple's SpeechAnalyzer and SpeechTranscriber on macOS 26 and later: on device, with no one-minute limit per recognition task, and a fresh analyzer for each utterance. Chef Driver downloads the language's model through the system if it is missing (and uses the older recognizer until it is there). `SFSpeechRecognizer` is still used on macOS 14 and 15, when SpeechAnalyzer doesn't support the language, and if it fails mid-session.
- Building Chef Driver needs Swift 6.0 (Xcode 16) or later, for FluidAudio; Swift 6.2 (Xcode 26) or later for the SpeechAnalyzer engine.
- Renamed Freefall to Chef Driver. The app is now `ChefDriver.app` with bundle id `app.chefdriver.mac`, the Swift targets are `Chef Driver` and `ChefCore`, the repository is `kendrekaran/glide`, and the debug key variables are `GLIDE_<PRESET>_API_KEY`. macOS treats it as a new app, so Screen Recording, Accessibility, Microphone and Speech Recognition have to be granted again (and the old Freefall entries can be removed in System Settings). At first launch Chef Driver copies your settings (from `app.freefall.mac`), your API keys (from the Keychain service `app.freefall.mac` to `app.chefdriver.mac`, which may ask once for Keychain access) and `~/Library/Application Support/Freefall` (moved to `Chef Driver`; if a `Chef Driver` folder already exists, only the files it lacks are moved). Nothing already set under the new name is overwritten, and the old settings and Keychain items are left in place.
- The risk gate also asks before OK or Yes in a warning dialog, Return or Space on a focused Send or Delete button, dragging onto the Trash, and typing destructive shell commands.
- Before a click, the target is checked again: a changed role, a label that became risky, or a covering window or dialog cancels the click.
- A failed command drops the rest of its batch, including lines still streaming, and the next screen lists what was skipped. A `done` in that turn is refused, and a task stops after three failing turns in a row that make no progress.
- Element ids that weren't on screen, `type` and `set` lines with an unclosed quote, and invalid lines after commands are refused before they run. Lines after `done` or `look` are ignored.
- A model-written `confirm` waives the risk gate's question only when it repeats the risky step's words, and covers a password-field prompt only when it mentions a password.
- In a sheet or dialog, the risk gate judges a button against that dialog's text instead of the whole screen.
- Clicks and `set` on a control that reads disabled are refused, after a short wait in case it is being enabled.
- Instant shortcuts depend on the app in front: "reload", "go back" and "go forward" run instantly only in browsers, tab shortcuts only in browsers, Finder and the terminals. In other apps those requests go to the model, so ⌘R is no longer pressed in Mail (Reply) or ⌘T in Mail (the Fonts panel).
- After a batch, the screen is looked at again while it still matches the old one (up to 1 s, 1.5 s after opening an app), so slow apps are not reported as unchanged. Fast apps cost nothing extra.
- Sparse screens are read in one pass together with their screenshot instead of two.
- A rejected `reasoning_effort` steps from none to minimal to low before the field is dropped, and the level is remembered across launches. Gemini 4 and Gemini 3 Flash models, which only work with thinking on, start at the lowest level they accept.
- Starting voice input also warms the provider connection.
- The model prompt: use only listed ids, a disabled control may be clicked right after the command that enables it, commands stay in English while typed text follows your language, and `wait` after `open` is rarely needed.
- Steers show in the command bar's conversation. Try Again repeats the original instruction without them.
- A confirmation is approved only by a click, or by Return on an empty field after the bar was focused and the card has been up for 0.4 seconds. The shortcut focuses the bar instead of hiding it while a confirmation waits.
- The finished state stays for a reading time based on the reply (8 to 30 seconds) and pauses while the bar is hovered or focused.

### Fixed

- A routine that may pay within a limit asks whenever the currency isn't certain. "جنيه إسترليني" counted as Egyptian pounds and "ريال عماني" as Saudi riyals, one of several totals was enough, and dinars were not seen as money when he was asked to send them.
- Teams: every agent has a part of the screen that fits it (halves, a half and two quarters, quarters or columns), and his window stays there. One that is maximized, minimized, moved or made full screen goes back, unless you did that yourself. On the Mac the tiling of macOS does it; keys that move windows or go to another desktop are refused.
- Teams on Windows: with several windows of one browser, what an agent typed could end up in a teammate's window.
- Teams on the Mac: with any model but Claude the agents didn't know that they were a team, and looked for each other in WhatsApp. An agent also stays in his own program now.
- ChatGPT's models: a pause that ChatGPT asks for (so many requests a minute) no longer ends the work, and Chef says what he waits for.
- Text with quotes inside (`say "The heading is "Example""`) is no longer cut off at the second quote.
- An agent of a team that waits for a teammate can no longer finish before it has read the answer.
- The menus in Setup and Settings (provider, model, language and others) can be used again: their entries were all greyed out.
- A reply that goes on with a made-up screen is cut off there: nothing after it runs, and its "done" is not believed.
- Windows: Delete is the Delete key, not Backspace. In File Explorer it asks once and names what is selected.
- Windows: tabbing through Excel cells no longer asks about a possible password field, and renaming a file keeps its ending right.
- Moving a file to the Trash asks one question instead of two, and names the file that is really selected.
- A step you decline is reported as declined, and Chef no longer looks proud afterwards.
- English text typed into Word while an Arabic keyboard is active is no longer laid out from right to left.
- Arabic text in speech bubbles reads from the right.
- The command bar cut its conversation, error messages included, down to a one-pixel sliver. Errors now show in full, with Try Again and Settings… buttons.
- Invisible characters (zero-width spaces, direction marks) in on-screen labels could hide a Send or Delete button from the risk gate. They are now removed.
- An approved `confirm` with unrelated text could cover a risky click that followed it (for example a `confirm "Open settings?"` before a click on "Delete account").
- After `open` gave up waiting for a slow app, the next `type` or `key` could land in the previous app. Keys now wait up to 500 ms for the opened app and are refused if another app is still in front. They are also refused while an unseen Gatekeeper or notification alert is in front.
- `set` could press ⌘A and type into a whole document or page when its click missed the field. It now refuses targets that can't take text and checks the focus before selecting.
- Opening a URL in the current tab could type it into a web page's field. It is now typed only when the address bar has the focus, and opens a new tab otherwise.
- The default Gemini preset paid for a rejected request on its first turn.

## 0.1.0 - 2026-12-15

First public release.

### Added

- Menu-bar app with a command bar (⌃⌥Space by default) for typed and spoken instructions.
- Real-time agent loop: observe the frontmost app, send it to the model, and run each command the moment its line arrives while the reply is still streaming.
- Line-based action language: `click`, `move`, `drag`, `scroll`, `type`, `set`, `key`, `open`, `wait`, `look`, `say`, `confirm`, `done`, and on-screen drawings (`circle`, `arrow`, `box`, `highlight`, `note`, `draw`, `clear`).
- Steering mid-task, double-Escape stop, and automatic pause when you use the mouse or keyboard.
- "Show me" answers with drawings on screen instead of clicks.
- Perception from the accessibility tree, with screenshots from a warm ScreenCaptureKit stream when the element list isn't enough.
- Voice input that sends at each short pause, and optional spoken replies.
- Model backends:
  - Claude Code CLI, using your Claude subscription, with a warm process and a standby.
  - Anthropic Messages API format: MiniMax, DeepSeek, Kimi (Moonshot), OpenRouter, Anthropic API and any other Anthropic-compatible endpoint.
  - OpenAI Chat Completions format: OpenAI, Google Gemini, Groq, LM Studio and any other OpenAI-compatible endpoint.
  - Ollama's native API for local models.
- Settings for the AI provider: API key, model, base URL, Refresh models and Test connection.
- Model menu in the command bar listing Claude Code models and configured API models.
- API keys stored in the macOS Keychain, never logged.
- Thinking turned off where providers allow it, with an automatic fallback for models that reject the setting.
- Safety layers: model-written `confirm`, a model-independent risk gate for send, buy and delete actions, approval for password fields and guarded shortcuts, password fields never read, and on-screen text treated as data.
- Debug modes: `--bench`, `--dry-run`, `--run-task` (one real task with confirmations declined and a 120 s timeout), `--list-models`, `--dump-screen`, `--panel-snapshot` and `--version`, with `--model <id>` and `--base-url <url>` options and `GLIDE_<PRESET>_API_KEY` key overrides.
- Unit tests for the core logic, with a stub HTTP server and a fake Claude Code CLI, so tests need no network or keys.
- Build and signing scripts, CI, and project documentation.

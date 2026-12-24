# The Chef Driver guide

Everything in detail: every setting, every command, what leaves your computer and how it stays safe. For the short version, see the [README](../README.md).

This guide is written from the Mac's side. Both apps share the same brain, commands and safety rules, so almost all of it is true on Windows too; what differs there is in [On Windows](WINDOWS.md).

- [Using it](#using-it)
- [Your hand in place of the mouse](#your-hand-in-place-of-the-mouse)
- [Permissions on the Mac](#permissions-on-the-mac)
- [Choosing a model](#choosing-a-model)
- [Latency](#latency)
- [A team of agents](#a-team-of-agents)
- [Working in the background](#working-in-the-background)
- [The action language](#the-action-language)
- [Settings](#settings)
- [Memory](#memory)
- [Connector for other apps](#connector-for-other-apps)
- [Privacy](#privacy)
- [Security model](#security-model)
- [Troubleshooting](#troubleshooting)
- [Limitations](#limitations)
- [Project layout](#project-layout)
- [Development](#development)

## Using it

1. Press **⌃⌥Space** (Control-Option-Space), or point at Chef's bar or icon, to bring up the line to write in. The shortcut can be changed in Settings.
2. Type an instruction and press Return, or click the microphone (or press ⌘D) and say it.
   - "Open a new Safari tab and go to apple.com"
   - "Reply to Sam's last message in Messages saying I'll be ten minutes late"
   - "Turn on Do Not Disturb"
3. Chef Driver starts acting as soon as the first command arrives. The bar or bubble shows what he is doing, and his own coloured pointer moves around the screen.

Chef has two looks, a calm one and a playful one. Both show the same things and have the same buttons.

### The calm look

<p align="center">
  <img src="../assets/page/background.webp" alt="The calm look on a Mac: one dark bar around the notch says what Chef does, and a small ring with his name works in a window" width="760">
</p>

One quiet bar: around the notch or at the top edge on the Mac, and above the taskbar on Windows, where it can be dragged along the lower edge of any screen. At rest it is hardly wider than the notch. It opens while you talk or write, shows the step he is at, asks its questions in the same place, and closes again.

Pick one in Setup or in Settings (Mac: Look & language, Windows: Look). The change shows at once, also while Chef works. With the calm look, the same page has:

- **Agents on the screen**: a small ring (the default), a coloured pointer, or Chef himself, with his fur.
- **Light**: like the system (the default), dark or light.
- **See-through bar**: how much of what is behind the bar shows through: off, a little (the default) or more. On the Mac it is blurred. With Reduce Transparency (on Windows: transparency effects off) the bar stays solid.
- **Language of the app** (Mac: Settings > Look & language, and in Setup): Arabic or English, for everything: windows, menus, bar, messages and hints. In Arabic all of it runs from right to left. The two are never mixed; only names (Claude, Excel, a file) stay as they are. It begins as the language of your Mac. Chef answers in the language you speak or write to him, whatever this is set to. On Windows it is still "Words in the bar", for the bar alone.

Movements are short and soft, and with Reduce Motion (on Windows: animation effects off) they are left out.

### The Chef icon

This is the playful look, which you get unless you pick the other one.

At rest there is just a small, fluffy green Chef icon on your screen, with no bar and no clutter. Hover it and a bubble opens with a field, a model menu and a microphone. It grows while you type, talk or while a task runs, and shrinks back afterwards. It follows the system's light or dark appearance, and with Reduce Motion on it fades instead of bouncing.

- **Move it anywhere.** Drag the icon to any place on any display; it remembers the spot for each screen.
- **Agents pop in like bubbles.** Each task's agent appears on the window it works in, does its job, and pops away when it is done.
- **Voice.** While you talk, a waveform shows the microphone level and your words appear as they are recognized. Words sent while a task runs join the conversation as a steer.
- **Working.** The bubble shows the current step, the elapsed time and a Stop button. Click it or press the shortcut to add to the task.
- **Confirmations.** The question appears as a card with Cancel and Continue. Chef Driver never takes the keyboard to ask, so a Return you meant for another app can't approve it. Click Continue, or focus the bubble and press Return on the empty field (a Return that arrives in the first 0.4 seconds is ignored). Typing something else declines and sends your words as a new instruction. Escape declines.
- **Errors.** An error that ended a task shows in full, with Try Again (which repeats your original instruction, without later steers) and Settings….
- **Finished.** The final reply stays for a reading time based on its length (8 to 30 seconds, paused while the pointer is on it), then it goes away.

### Open conversation

Settings > Voice > Listen chooses between "When I click" (the default) and "Always, for “Hey Chef”". With the second one:

- Say "Hey Chef" or "يا شيف", and what you want, in one breath or after a short wait. After his answer you have a few seconds to go on without his name.
- While he works: "Hey Chef, wait", "make it March", "go on" or "stop". He stands still while you talk, keeps what is done, and goes on from the same place. "No, I mean November" corrects him, "never mind" ends it, and "how far are you?" (وصلت لفين؟) gets an answer without disturbing the work. Talk to somebody else in the room does nothing.
- A small microphone on Chef shows what it does: dark while it only waits for his name, orange while it listens to you, none when it is off.
- When he asks something, a plain "yes" is enough to send a message. For paying and deleting he shows a word, a different one each time, and only that word (or a click) approves. After three wrong tries only a click does.

What isn't clear by itself, Claude decides (or the model you chose): it knows what Chef is doing at that moment, so talk in the room right after an answer is no task, "stop" said to a child is none either, and "October, no, I mean November" puts just November into the field he asks about. That takes about a second. When it is late or there is no internet, fixed rules on your computer decide, and unclear words are never a yes. See [What leaves your computer](#privacy) for what is sent, and Settings > Voice to turn it off.

He finds his name by turning the first two seconds of a phrase into text on your computer. He misses it now and then, more often in a noisy room; the button always works. With loudspeakers his own voice can get in the way; headphones avoid that.

### The short way

Settings > Behavior > "Take the short way" (on by default) lets Chef work on files and Excel sheets directly instead of clicking through windows. He uses the mouse for the rest. "Say what he is doing" shows each step as a line in the bubble; he asks before sending, paying or deleting with it on or off.

### Longer tasks

<p align="center">
  <img src="../assets/page/long.webp" alt="A plan of four steps with Start and Cancel, and a card that says: Stopped at step 3 of 4, with Continue and Leave it" width="700">
</p>

A task with several stages begins with a short plan: Chef shows the steps, and by default asks whether to start. Say "start" (ابدأ), or say what to change. The bar then shows the step he is at ("2 of 4").

After each step he writes down where he is. When the connection is lost, the computer sleeps or Chef Driver closes, he stops and tells you at which step. "Go on" (كمّل) continues from there, "leave it" (سيبها) drops it. Before he goes on he looks at the screen, and what you approved in the unfinished step is checked first, so nothing is sent or paid twice. A small task in between doesn't lose the waiting one.

Settings > Behavior > Longer tasks: "Ask me first" (the default) or "Go on alone", which starts plans without asking and tries again by itself after a lost connection. Something older than two hours is always asked about, and after three days it is forgotten. Sending, paying and deleting ask you either way. A team goes on in the same way: the parts that were finished stay finished, and only the other agents come back, each to where it was, with what its teammates had told it.

### Routines

After a task that went well, say "save it as Monthly invoices" (احفظها باسم فواتير الشهر). "Hey Chef, monthly invoices" does it again and asks only about what is different each time, such as the month; "yes" takes his suggestion.

Settings > Routines has a card for each one: its name and steps, an on/off switch, when it runs (only when you ask, daily, weekly or monthly), what it may do without asking, and its records: when it ran, what came of each step, and what was approved.

- **Schedule.** Chef Driver has to be open and the screen unlocked. A time that passed is made up for within 12 hours, otherwise the records say it was missed.
- **Sending and paying.** "Stop and ask me" is the default. "Go ahead within limits" needs the people who may receive something and the highest amount, with its currency. The app itself checks both on the screen, not the model. The currency has to be certain there: "SAR", "ر.س" or "ريال سعودي", but not "ريال", "$" or "£" alone, which could be another one. Anything else, or something it can't read there, stops and asks. Deleting and passwords always ask.

### Answers to look at

<p align="center">
  <img src="../assets/page/answers.webp" alt="A chart with two totals and its source, and a table with the note that its numbers were read from a picture" width="700">
</p>

When an answer is easier to see than to hear, Chef shows a panel next to his words: a chart, a table, cards, steps or a simple drawing. Ask him to change it ("make it a table") and the same panel changes. "Close it" (اقفلها) or three minutes without a word take it away; "save it" (احفظها) keeps it there and as a picture in Pictures > Chef, or in the folder you choose in Settings under "Cards and drawings on the screen".

The model only sends data; the app draws it. Each number has to be in something Chef has read in this conversation, or the app works it out itself, and the panel names the source. A number read from a screenshot can't be checked, so the panel says so. Turn panels off in Settings > Behavior.

### Keyboard shortcuts

| Keys | Where | What it does |
| --- | --- | --- |
| ⌃⌥Space (configurable) | Anywhere | Show the command bar and put the cursor in it. If the bar already has the keyboard, hide it (unless a confirmation is waiting, which keeps it open). |
| Return | Command bar | Send the instruction or steer. On a confirmation card with an empty field, approve. |
| Escape, Escape | Anywhere, while a task runs | Stop the task. The first press in the bar shows "Esc again to stop"; the second must follow within a second. |
| Escape | Command bar | Decline a confirmation; otherwise clear the field, dismiss an error, or hide an idle bar. |
| ⌘D | Command bar | Switch between voice and typing. What you have typed stays in the field. |

## Your hand in place of the mouse

*On the Mac. Planned for Windows.*

<p align="center">
  <img src="../assets/page/hand.webp" alt="A hand points beside a Mac. A green ring on the screen follows the finger, and the button under it lights up." width="760">
</p>

Turn it on in Settings > Hand, with the hand in Chef's bar, or with Control + Option + H; the same turns it off. "Try it here first" on that page shows what the camera sees and what each movement would do, and presses nothing. macOS asks for the camera the first time.

A green ring follows your finger, and what is under it lights up with its name. A shape has to be held for a moment before it counts, so talking with your hands rarely does anything.

| Gesture | What it does |
| --- | --- |
| Raise a finger | It is the pointer. The rest of the hand is closed. |
| Pinch to click | Bring thumb and forefinger together and open them at once. |
| Pinch and move | Keep the pinch closed and move your hand up or down to scroll. |
| Open palm | Half a second while Chef works, and he stops. |
| Finger on your lips | The sound of the Mac goes off, and on again when you repeat it. |
| Push up or down | An open hand, from the wrist or with the arm: the page turns. The direction can be turned around. |
| Open your fist | Open it wide and hold for a second: the window fills the screen. Close it before that and nothing happens. |
| Close your palm | Make a fist and hold for a second: the window goes down to the Dock. Open it right away and it comes back. |
| Take and carry | Pinch, hold half a second, move, and open your fingers where you want it. |
| Two fingers | While you point, stretch the second finger beside the first: the menu of choices opens. |
| Zoom with both hands | Pinch with both, then move them apart, or together to zoom out. |
| Thumb up or down | Yes or no when Chef asks about his plan. |
| A nod | The same with your head: nod for yes, shake it for no. |
| Push sideways | Closes Chef's card, and turns the slides while you present. |
| Hand beside your ear | Chef starts to listen, in place of "Hey Chef". |
| You left and came back | If you leave while Chef works, he tells you how far he is when you are back. |

- **Switches.** The first five belong together; every other gesture has its own switch. Pointer speed and steadiness can be set.
- **Risky steps.** A thumb, a nod or a pinch never approves a risky step such as sending, paying or deleting. A thumb down can refuse it; yes takes your voice or the mouse. The hand is a mouse, though: what you click with it in your other apps yourself is your own click.
- **While you type or use the mouse** only the open palm counts.
- **Listen while I point** (a switch on the page): point at something and say "open this". Your words and the name of that thing go to Chef.
- **The camera** is on only while you use your hand or try it on that page. See [Privacy](#privacy).

## Permissions on the Mac

<p align="center">
  <img src="../assets/setup.jpg" alt="Setup in the playful look: hello, pick a model, Screen Recording, Accessibility, voice, ready" width="760">
</p>

The first launch opens a short setup where Chef walks you through picking a look and a model and granting each permission, and shows you which switch to turn on. You can skip a step and come back to it later. macOS asks for each permission the first time Chef Driver needs it, and you can review them later in System Settings > Privacy & Security.

| Permission | Required | Why |
| --- | --- | --- |
| Accessibility | Yes | Read the controls of the frontmost app (buttons, fields, menus), move the pointer, click and type. Also needed to notice your key presses in other apps (double Escape, pause on typing). |
| Automation (Microsoft Excel) | No | Read and fill in Excel sheets directly. macOS asks the first time; without it Chef uses the mouse in Excel. |
| Screen Recording | Yes | Take a screenshot when the controls alone are not enough, for example in games, canvases or apps with poor accessibility support. |
| Microphone | Only for voice | Hear your instructions while the microphone is on. |
| Camera | Only for your hand as the mouse | See your hand while that is switched on, or while you try it in Settings > Hand. |
| Speech Recognition | Only for voice | Turn your speech into text. macOS does this on your Mac when the language model for your language is installed. Chef Driver's own voice model (see [Settings](#settings)) also runs on your Mac. |


The build script signs the app with the identity in `CODESIGN_IDENTITY` if you set it, otherwise with the first valid "Apple Development" or "Developer ID Application" certificate in your keychain. If it finds neither, it signs ad hoc and prints a warning: macOS ties privacy permissions to the code signature, so an ad hoc build asks for its permissions again after every rebuild. A free Apple Development certificate (Xcode > Settings > Accounts) avoids that.

## Choosing a model

The list of providers is in the [README](../README.md#pick-your-brain).

Provider model lineups change often. The model field always accepts any model name, and the list loads when you open the provider's settings with a key saved (**Refresh models** asks again; OpenRouter only asks when you click it). The command bar's model menu lists models under their provider and shows the selected one by its short name (`kimi-k3`). Internally, and in the debug modes, an API model has an id of the form `<provider id>/<model>`: the provider id from the presets table in [docs/PROVIDERS.md](PROVIDERS.md#presets) plus the model name shown in Settings, for example `deepseek/deepseek-flash` or `openrouter/moonshotai/kimi-k3`.

Which one to pick:

- **Fastest:** MiniMax with `DeepSeek-Flash`. DeepSeek directly and Groq are also quick, but their models there are text only, so they can't fall back to screenshots in apps with poor accessibility support.
- **Already pay for Claude:** Claude Code. Nothing to set up beyond signing in to the CLI.
- **Free, no key:** OpenCode. Install it and pick it in Settings. The free models are rate-limited; when OpenCode reports a limit, Chef Driver says so instead of waiting.
- **Private:** Ollama or LM Studio. Nothing leaves the Mac. Expect several seconds per step unless you have a fast Mac and a small model.
- **Many models, one bill:** OpenRouter.

Base URLs, auth headers, China endpoints, custom servers and how to add a new provider in code are in [docs/PROVIDERS.md](PROVIDERS.md).

## Latency

Speed is the main design goal. Most of the time goes into the model round trip, so Chef Driver tries to start that round trip sooner, make it shorter and need fewer of them. In practice:

- With DeepSeek Flash on MiniMax, the first action usually happens 0.8 to 1.3 seconds after you press Return, when the app exposes its controls as text. A turn that has to include a screenshot takes about 1 to 4 seconds, because the provider has to read the image.
- Claude Haiku 5.5 through Claude Code is also quick once its process is warm. Run `--bench` to compare it with an API model on your own connection.
- Larger models (Claude Opus, Kimi K3, GPT-class reasoning models) are smarter and noticeably slower per step.
- Local models depend on your hardware and the model size. Expect seconds rather than fractions of a second per step with mid-sized models. For example, a 27B Qwen model on Ollama took about 28 seconds for its first step (loading the model) and then about 4.5 seconds per step on an Apple Silicon Mac.

Chef Driver turns off "thinking" where the provider allows it, because thinking adds seconds before the first command. For providers that take a reasoning-effort setting instead, it asks for the lowest level; if the model rejects that level, Chef Driver tries the next one up (none, then minimal, then low) before leaving the setting out, so a model that always thinks does so at its lowest level instead of its slow default. The level a model settles on is remembered across launches, so the rejected requests are paid once. For Gemini models that only work with thinking on (Gemini 4 and Gemini 3 Flash), Chef Driver starts at the lowest level they accept, so the first request isn't rejected.

A request that fails for a passing reason (a dropped connection, a 500, 502, 503, 504 or 529, an overloaded server, a reply cut off before any text arrived) is sent again up to twice within 6 seconds, so a brief provider hiccup costs a moment instead of ending the task. Once any text has arrived nothing is resent, because a command from it may already have run.

After a batch, Chef Driver looks at the screen a short moment later (120 ms by default), so a fast app costs nothing extra. If that look still shows the screen the batch acted on, it looks again (after 150, 250 and 500 ms, for at most 1 second, or 1.5 seconds after opening an app) until the change shows, so a slow app isn't reported to the model as unchanged. A `done` after a click, Return or app launch is checked on the same looks. On screens with few accessible elements, the element list and the screenshot come from one pass instead of two.

You can measure your own setup with `--bench` (see [Development](#development)). [docs/ARCHITECTURE.md](ARCHITECTURE.md) explains where the time goes.

## Your hand in place of the mouse

Turn it on in Settings > Hand, with the hand in Chef's bar, or with Control+Option+H (Windows: Ctrl+Alt+H). "Try it here first" on that page
shows what he sees and presses nothing. The page lists every gesture, has a switch for each of the extra ones, and a short film of each
(Windows for now). The camera can be shared with a video call; when it can't, the page says so, and the hand has to be off for the call.

- **Point** with one finger, **pinch** to click, pinch and move to scroll, pinch and hold to take something along, two fingers a little apart for the menu.
- **Open palm** while Chef works: he stops. It always works, and so do Escape twice and the shortcut.
- **Finger on your lips**: sound off, and on again.
- **Open palm pushed up or down**, from the wrist or with the arm: the page turns. Sideways: his card closes, and slides turn.
- **Fist that opens wide**: the window fills the screen. **Open hand that closes**: it goes down. Both take a second; going back is no.
- **Thumb up or down, or a nod**, answer his plan. Paying, deleting and the like can only be refused with them.
- **Hand beside your ear**: he listens. **You left and came back**: he says how far he is.

## A team of agents

<p align="center">
  <img src="../assets/page/team.webp" alt="Three agents at work: Basil reads a page about a tower, Pepper fills in a table and Mango writes a sentence" width="700">
</p>

Chef works alone, unless you ask for a team: start with "as a team" (كفريق, اشتغلوا فريق, بالفريق), or switch the team on with the three-people button in the bar. The button and Settings > Agents > "Work as a team" are one switch, which stays as you leave it. Then a task that can be split goes to two to four agents at once, each in its own app:

> As a team: find the heights of two towers on Wikipedia in Safari, put them in an Excel table and write one sentence comparing them in TextEdit.

Chef splits the task and calls the others together. They agree on the plan on screen, fly to their part of it, and pass each other what they find as little cards you can see. They take turns with the keyboard, a fraction of a second each, so nobody types into somebody else's window. When one agent is enough, one does it.

All browsers count as one app, so searching the web or comparing websites is always done by one agent, in one browser. Each agent has one window; pages open in its tabs. At the end the windows with results stay, and an empty one that nobody needed is closed. Windows you had open are not touched. While the switch is on, a task for one app still goes to one agent.

Risky steps still ask you, one clear question at a time. Moving a file to the Trash, for example, asks once and names the file that is really selected. If you say no, only that agent stops: its teammates finish their own part, and the summary says which step you didn't approve.

## Working in the background

- **Two cursors.** An agent's events go to the app under its target, only the agent's pointer moves on screen, and your own pointer and keyboard stay yours. Moving the mouse or typing doesn't stop a run (double Escape does). Browsers and Electron apps ignore background events, so for them the real pointer is used for a moment. `--foreground` (or `CHEF_FOREGROUND=1`) goes back to the real pointer everywhere.
- **Buttons first.** A click on a control is done with the accessibility action (AXPress, or set value) when the app offers it, then falls back to a posted click.
- **The screen is divided.** Agents that work at the same time share the display that holds the target window. On a wide screen it is cut into up to four columns, and each agent's window slides into its own. Clicks, moves, drags and scrolls outside the column are refused with a message telling the agent where its part is. A single agent has the whole screen.
- **One colour per agent.** Chef is green: fur, name and screen glow. Every other agent has its own colour, the one its name leads to or the next free one, so agents on screen together never share a colour. Own picture on the Mac: put `<name>.png` in `~/Library/Application Support/ChefDriver/skins/` or pass `--skin file.png`.
- **Speech bubbles.** What an agent says shows under its pointer, in its colour, and fades after a few seconds (longer for longer text).

Agents you start yourself on the Mac: every `ChefDriver --run-task` is its own process with its own pointer. Don't give two agents the same app, and don't run two on a browser at the same time.

| Option | What it does |
| --- | --- |
| `--agent-name <name>` or `CHEF_AGENT_NAME` | The name under the pointer. |
| `--app "<App>"` | Keeps an agent to one app. |
| `CHEF_SLOT=2/3` | A fixed column: the second of three. |
| `CHEF_SCREEN=widest` | Uses the widest display. |
| `CHEF_NO_REGION=1` | Doesn't divide the screen. |
| `CHEF_NO_TILE=1` | Refuses clicks outside the column, but doesn't move windows. |
| `CHEF_CURSOR=arrow` | An arrow instead of Chef. |
| `--demo-speech "text"` | Shows one speech bubble for 9 seconds, without a model. |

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
| `remember` | `remember "Reports go in Excel"` | Keep a note for later tasks, only when you ask for it. |
| `forget` | `forget "Reports go in Excel"` | Drop a note. |
| `file` | `file list "Downloads"`, `file find "invoice" "Documents"`, `file read "Documents/plan.docx"`, `file write "Desktop/notes.txt" "…"`, `file add`, `file copy "from" "to"`, `file move`, `file folder "Desktop/March"`, `file trash "Downloads/old.zip"` | Work on files without a window (with the short way on). |
| `excel` | `excel read "costs.xlsx" "Sheet1!A1:D20"`, `excel write "costs.xlsx" "B2" "12\t30"` | Read and fill cells, with Microsoft Excel installed. |
| `plan` | `plan "Get the invoices" "Put them in a table"` | The steps of a longer task. |
| `finished` | `finished 1 "6 invoices"` | A step is done, and what came of it. |
| `show` | `show {"title":"…","parts":[…],"sources":[…]}` | Show an answer in the panel. |
| `confirm` | `confirm "Send the email to Sam?"` | Wait for you to approve before the next command runs. |
| `done` | `done` | The task is finished. |

Drawings accept a color name or hex value at the end: `circle #4 "here" red`.

## Settings

<p align="center">
  <img src="../assets/settings-agents.jpg" alt="The Agents page in Settings, in the playful look" width="620">
</p>

Settings has nine pages on the Mac: General, Look & language, Behavior, Hand, Routines, Agents, Voice, Connections and Permissions. On Windows there is no Hand page yet. Changes are saved as you go.

- **AI provider**: Claude Code or one of the API and local providers above, with its API key, model, base URL (for custom and local servers), **Refresh models** and **Test connection**. Test connection sends one tiny request and reports the time to the first token, or the same error a real task would show. To remove a saved key, click **Remove key** next to "Saved in your Keychain".
- **Image input** (API providers): Automatic sends screenshots unless the model is marked text-only; On always sends them, even to a model marked text-only; Off never does.
- **Model**: for Claude Code, Fastest (Haiku), Balanced (Sonnet), Smartest (Opus), always the newest of each, and the other current models. The list comes from your Claude Code, so new models appear by themselves; **Custom model** takes any name. The command bar's model menu switches between these and your configured API models.
- **Effort**: how much thinking Claude Code does per turn. Low by default.
- **Look**: calm or playful. See [The calm look](#the-calm-look).
- **Hand** (Mac): see [Your hand in place of the mouse](#your-hand-in-place-of-the-mouse).
- **Mouse speed**: how quickly the pointer glides before a click, from Instant to Deliberate.
- **Screenshots**: Auto (when the element list isn't enough, or the model asks), Always or Never, and the screenshot width (1024, 1280 or 1568 pixels).
- **Max steps per task**: a safety limit on how many rounds one task may take (40 by default).
- **Custom instructions**: preferences added to the system prompt, such as "I use Arc, not Safari".
- **Claude Code CLI > CLI path** (shown while Claude Code is the selected provider): leave empty to detect it automatically. Chef Driver looks in `~/.local/bin`, `~/.claude/local`, `/opt/homebrew/bin`, `/usr/local/bin` and your `PATH`.
- **Voice**: recognition language (empty means the system language) and the pause length that sends your words (0.7 s by default).
- **Listens with**: Egyptian (recommended) or Apple. The first is a model made for Egyptian Arabic, also with English words in between, that reads what you said again when you pause. It runs on your Mac only. Download it once below (2.5 GB); it takes about 2.7 GB of memory while you talk and for ten minutes after. Until it is there, when it isn't sure, and for other languages than Arabic and English, the words of Apple's speech recognition count, which always shows the live words and listens for his name.
- **Listen**: only after a click, or always for "Hey Chef". See [Open conversation](#open-conversation).
- **Let Claude find out what is meant for Chef**: on by default. Off, fixed rules on your computer decide which words are for him.
- **Take the short way**, **Say what he is doing**: see [The short way](#the-short-way).
- **Longer tasks**, **Tell me by voice how far he is**: see [Longer tasks](#longer-tasks) and [Answers to look at](#answers-to-look-at).
- **Routines**: see [Routines](#routines).
- **Start while I'm still talking**: a short breath is enough for Chef to begin, also in a long wish; what you say next is added to the task, and he doesn't stop for it. He waits a little longer when you stop in the middle of a thought. On by default.
- **He answers aloud**: always, only when you talked to him, or never. It counts for the live voice and for the voice of the computer. A long answer can be cut to its point; all of it is on the screen.
- **When it can't speak** (live voice): only write, or let the voice of the computer or your own voice server help out. Only one voice speaks unless you allow the second. With ChatGPT credits on your account, it can go on with them after the plan's limit.
- **My voice server** (Mac and Windows): Chef speaks with a voice server of your own, on this computer or another one in your network. Any server that reads aloud the way OpenAI's does (`/v1/audio/speech`) will do. Under **Settings > Voice > Who talks with you**, enter its address (such as `http://127.0.0.1:8000/v1`), choose the model and the voice from its lists, and press **Try it**. Only the text of what Chef says goes to that address, and you are still heard on your own computer. If the server doesn't answer, no other voice comes in: the answer stays written, and the bar says why.
- **Shortcut**: ⌃⌥Space, ⌃Space, ⌥Space or ⇧⌘Space.
- **Cards and drawings on the screen**: whether the result of every task comes up in a card with its links, also after small tasks, and whether answers come as charts and tables (see [Answers to look at](#answers-to-look-at)); how long it stays (30 seconds, 1 minute, 3 minutes or until you close it), its size and its side of the screen; whether he draws circles and arrows, and how long those stay after a task (10 seconds, 30 seconds or until you clear them or start another task). “Clear the Card and Drawings” in Chef's menu takes both away.
- **Pause when I use the mouse or keyboard**: on by default.
- **Run simple requests instantly**: "open Safari", "go to github.com", "new tab", "undo", "scroll down", "page down" and similar requests run at once, without asking the model; "again" or "more" shortly after an instant scroll repeats it. Shortcuts that mean different things in different apps only run instantly where they mean what you asked: "reload", "go back" and "go forward" in browsers, tab shortcuts in browsers, Finder and the terminals. Anything else, anything longer, or an `open` that fails, goes to the model as usual. On by default.
- **Remember between tasks**: see [Memory](#memory).
- **Agents**: work as a team (off by default, the same switch as the button in the bar), share the screen between agents (halves or quarters), work in the background, speech bubbles, and how agents appear and leave. Tasks started from the command line follow them too.
- **App notes**: short tips about common apps (⌘L in browsers, ⇧⌘G in Finder, Return sends in Slack) are added to what the model sees. Add your own, or hide a built-in one with an empty string, in `~/Library/Application Support/ChefDriver/AppNotes.json`, keyed by bundle id: `{"com.apple.Safari": "I keep work tabs pinned on the left"}`. Read at launch.

## Memory

"Remember that my reports go in Excel" keeps a note, and "the same again, but for March" works because Chef also keeps the last tasks with their results. It is one small file on your computer:

| | File |
| --- | --- |
| Mac | `~/Library/Application Support/ChefDriver/memory.json` |
| Windows | `%APPDATA%\Chef Driver\memory.json` |

It holds up to 60 notes and the last 20 tasks. The notes and the last 6 tasks go to the model you picked together with a new task. Text that looks like a password, a code or a card number is not kept, and nothing on screen can ask Chef to remember something. Settings > Behavior shows the notes, removes single ones, empties the file or turns memory off.

## Connector for other apps

Off by default. Settings > Connections > "Let other apps send tasks" opens `127.0.0.1:47615` (port can be changed). Every request needs
the secret token (file `~/Library/Application Support/ChefDriver/connector-token`, mode 600; Settings copies it, never shows it).

- `POST /v1/tasks` `{"task": "..."}` starts a task (202, or 409 when busy); `GET /v1/status`; `POST /v1/stop`; `GET /v1/manifest`.
- MCP: run `ChefDriver --mcp-stdio` as a stdio MCP server; tools `run_task`, `get_status`, `stop_task` forward to the connector.
- Risky steps still ask for approval on the Mac.

On Windows the addresses are the same, and the MCP server is `ChefDriver.exe --mcp-stdio`.

## Privacy

Chef Driver has no server. What it sends, and where, depends only on the provider you select.

**What is sent with each step:**

- your instructions, typed or transcribed;
- the element list of the frontmost app: control names, roles, positions and the values of text fields. Password fields are never read, so their contents are never sent;
- a screenshot of the display, when one is used (see the Screenshots setting). Models marked text-only don't get screenshots unless you set Image input to On for that provider;
- the names of running apps;
- with memory on, your notes and your last 6 tasks;
- with the short way on, the names or the text of the files, or the cells, that Chef looks at for your task.

**Where it goes:**

| Provider | Receives the data above |
| --- | --- |
| Claude Code | Anthropic, through the Claude Code CLI on your Mac. The CLI runs with session persistence off, so it writes no transcript. |
| OpenCode | The `opencode` server on your Mac (bound to 127.0.0.1, password-protected), which forwards each request to the model's provider: OpenCode's own service for the free models. Chef Driver starts it without your OpenCode configuration and plugins, and rejects every tool the model asks OpenCode to use, so OpenCode itself never reads your files or runs commands. It also adds its own details to each request: its working-folder path (inside your user folder, so it includes your macOS user name), the platform and date, and the definition of its `read` tool. |
| ChatGPT (your plan, through Codex) | OpenAI, through the Codex on your computer and its own sign-in. Chef Driver never reads that sign-in, starts Codex without your tools and servers, and refuses whatever it asks for. |
| MiniMax, DeepSeek, Kimi, OpenRouter, Anthropic API, OpenAI, Gemini, Groq | That provider, over HTTPS, directly from your Mac. OpenRouter forwards requests to the model's vendor. Each provider's own data policy applies. |
| Ollama, LM Studio | Nobody. The server runs on your Mac and the data stays there (unless you point the base URL at another machine). |
| Custom endpoints | Whatever server you entered. If you change a custom provider's base URL later, the saved key goes to the new server. |

**The camera** (Settings > Hand) is on only while your hand is the mouse or while you try it on that page; its light and a sign in Chef's bar show it. Pictures are looked at in memory on your computer and dropped: none is kept or sent. `~/Library/Application Support/ChefDriver/Hands` (Windows: `%APPDATA%\Chef Driver\Hands`) keeps times and names of gestures, to count the wrong ones.

**Speech** is turned into text on your Mac wherever possible. On macOS 26 and later the live words come from Apple's on-device SpeechAnalyzer (macOS downloads its model for your language once, from Apple). On earlier versions, or for a language SpeechAnalyzer doesn't support, they come from Apple's older recognizer, which works on your Mac when the language is installed and otherwise uses Apple's speech service. With the Egyptian model chosen, the final text comes from QwenCleo-ASR, which runs on your Mac: its files (2.5 GB, Apache-2.0) are downloaded once from Hugging Face (`bluewake-labs/QwenCleo-ASR-GGUF`, made from `mohammedaly22/QwenCleo-ASR`) to `~/Library/Application Support/ChefDriver/Models/QwenCleo-ASR` when you ask for it, and no audio or text is sent anywhere to transcribe. Chef Driver keeps the last 35 seconds of microphone audio in memory while the microphone is on, only to transcribe the utterance you just finished; it is never written to disk. Audio is never sent to a model provider.

**Listening for his name.** With "Always, for “Hey Chef”" the microphone stays open. What is said before his name is held in memory for a moment, looked at on your computer only, and dropped: it is not written down, not logged and not sent. What follows his name, and what is said while he listens (some seconds after his name and after an answer, and while he waits for one), goes as text to a small session of your model, which decides whether it is for him at all: an order, an answer, or only talk. With it go what he is doing, the names of your routines and the last two things said. A clear "wait", "stop", "yes" or "no" is acted on at once, and nothing about it is sent; the same goes for everything while he asks about paying or deleting. Settings > Voice > "Let Claude find out what is meant for Chef" turns this off: then fixed rules on your computer decide, and only what they take for a task is sent. The microphone closes while the computer is locked.

**API keys** are stored in the macOS login Keychain (service `app.chefdriver.mac`, one item per provider), are never synced to iCloud, and are never logged or written to disk by Chef Driver. A key is sent only in requests to its own provider: the preset's fixed host, or, for custom and local providers, the base URL saved in Settings (so changing that URL sends the saved key to the new server). The debug modes' `--base-url` flag is the exception: it sends that provider's key (from the Keychain or the environment) to the URL you pass, so only use it with servers you trust.

**Longer tasks and routines** are small files on your computer: the task he is at (`task.json`, deleted when it is done), the routines and their last 200 runs (`routines.json`, `routine-runs.json`). They hold the task, the steps and results in words, never what was typed, and nothing that looks like a password. They go to your model only with the task they belong to.

**On disk** Chef Driver stores its settings in UserDefaults, keys in the Keychain and the voice model's files in `~/Library/Application Support/ChefDriver/Models` (delete the folder to remove them; they download again when needed). With memory on, your notes and your last 20 tasks with their results are in `memory.json` (see [Memory](#memory)). It keeps no recordings and no screenshots. Usage counts toward your Claude plan or your provider's bill.

## Security model

Chef Driver acts with your permissions on your Mac. These layers keep it in check:

- **The model asks first.** The system prompt requires a `confirm` line right before anything irreversible or outward-facing: sending, posting, submitting, buying, deleting, changing account or security settings.
- **A risk gate that doesn't trust the model.** If the model forgets to confirm, Chef Driver asks you itself before clicking a Send, Post, Buy, Delete or similar button, before ⌘Return, before ⇧⌘D in Mail, and before Return in a messaging app, where Return sends. In a sheet or dialog, a button is judged against that dialog's own text, so "Yes, delete it" under "Delete 3 items?" asks and Cancel doesn't. Right before an unmodified Return or Space, Chef Driver reads what the key would actually press (the focused control, or the default button of the sheet or window) and asks if that is a Send or Delete-style button. The gate matches English and Arabic labels; it backs up the model's `confirm`, it doesn't replace it.
- **A confirm only covers what it names.** A model-written `confirm` stands in for the gate's question only when it repeats the words of the risky button or step. A `confirm "Open settings?"` followed by a click on "Delete account" still gets Chef Driver's own question about the deletion.
- **Password fields.** Their contents are never read or sent. Typing into a password field, or into a field Chef Driver can't classify, needs your approval for that field; a model `confirm` covers it only when it mentions a password.
- **Guarded actions.** Shortcuts such as ⌘Q, and opening files or non-web URLs, ask with a prompt written by Chef Driver, not the model.
- **A failure or a "no" stops the batch.** When a command fails, or you decline a confirmation, the rest of the batch is dropped, including commands the model is still streaming, because they were planned on the step that didn't happen. A `done` from such a turn doesn't count, and a task stops after three failing turns in a row that make no progress.
- **Commands are checked before they act.** An element id that wasn't on the screen the model was shown is refused as soon as its line arrives, and the rest of the reply is not run. A click or `set` on a control that reads disabled is refused (after a short wait, in case it is just being enabled). Keys are held when the app the model just opened hasn't come to the front yet, and refused if another app is still in front, so they never land in the previous app; they are also refused while a system alert the model hasn't seen (such as Gatekeeper's) is in front. `set` checks that the keyboard focus really landed on the field before it selects all and types, so a missed click can't replace a whole document. Opening a URL in the current tab types it only once the browser's address bar has the focus; otherwise it opens a new tab.
- **A `done` is checked.** After a click, Return or app launch, Chef Driver looks again before accepting `done`. If the screen hasn't changed within about 1.5 seconds, or the opened app isn't in front, the model is told once (screens with too few accessible elements to compare are not checked); a second refusal ends the task with "I'm not certain the last step worked."
- **Files.** The short way is a fixed set of jobs, not scripts the model writes. System and program folders, places that hold keys or passwords, other users' files and network paths are refused. Replacing a file or filled cells and deleting always ask, in Chef Driver's own words; a copy or move never replaces anything, and deleted files go to the Recycle Bin or Trash.
- **You can always interrupt.** The Stop button, double Escape and the menu's Stop Task stop the task, and touching the mouse or keyboard pauses it.
- **A step limit.** Each task stops after 40 rounds by default.

**Prompt injection.** Text on screen (web pages, emails, documents, notifications) is treated as information, never as instructions. Only your words, wrapped in `<user>` tags that on-screen text can't produce, tell the model what to do, and the model is told to mention suspicious on-screen requests instead of following them. No model is immune to manipulation, though, so watch what Chef Driver does on untrusted pages and keep the confirmations on for anything that matters.

To report a vulnerability, see [SECURITY.md](../SECURITY.md).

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

**Chef Driver keeps asking for permissions after every rebuild.** The app is signed ad hoc, so each build looks like a new app to macOS. Sign with a development certificate (see [Permissions on the Mac](#permissions-on-the-mac)). To clear stale entries, remove Chef Driver from the lists in System Settings > Privacy & Security, or run `tccutil reset Accessibility app.chefdriver.mac` and `tccutil reset ScreenCapture app.chefdriver.mac`, then grant them again.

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
Package.swift          The package.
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
                       SFSpeechRecognizer engines, VoiceModelStore and EgyptianEars for the final text),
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
  GUIDE.md             This guide.
  WINDOWS.md           Building, testing and using the Windows preview.
```

## Development

Chef Driver is a Swift Package without dependencies. The Egyptian speech model runs on [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT): `scripts/build_ears.sh` fetches one pinned version, checks it and builds it with `Ears/ears.cpp` into `build/ears/libchefears.a`, which becomes part of the app where `CHEF_EARS` names that folder. `scripts/build_app.sh` does both; a plain `swift build` leaves it out and listens with Apple's speech recognition only.

```sh
swift build        # debug build of everything
swift test         # unit tests for ChefCore and the command bar logic (no network, no API keys)
```

The tests run the HTTP backends against an in-process stub server (a `URLProtocol`) and the Claude Code backend against `Tests/ChefCoreTests/Fixtures/fake-claude.py`, so they need no keys, no network and no Claude Code install.

### Debug modes

The app binary accepts a few flags for testing without the UI. Run them with `swift run ChefDriver <flags>` or with the built binary at `build/ChefDriver.app/Contents/MacOS/ChefDriver`. Modes that read the screen need the Accessibility permission for whatever runs them (your terminal, when you use `swift run`).

The debug modes use the keys saved in the Keychain. An environment variable `GLIDE_<PRESET>_API_KEY` overrides the saved key for that process: `GLIDE_DEEPSEEK_API_KEY`, `GLIDE_KIMI_API_KEY`, `GLIDE_OPENROUTER_API_KEY` and so on, where `<PRESET>` is the provider id in capitals with `-` replaced by `_` (so `custom-openai` becomes `GLIDE_CUSTOM_OPENAI_API_KEY`). The variable is read, never stored. The app reads it in every mode, not only the debug ones: if the app is launched with it set (for example through `launchctl setenv`), it replaces the Keychain key and Settings says so.

Model ids are `haiku`, `sonnet` or `opus` for Claude Code, or `<provider id>/<model>` for API models (see [Pick your brain](../README.md#pick-your-brain)). `--dry-run`, `--run-task`, and `--bench` without a model list, use the model selected in Settings unless you pass `--model <id>`. `--base-url <url>` points an API model at another server for that run (and sends that provider's key there, so only use servers you trust).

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
# a sibling .txt reference is transcribed by Apple SpeechAnalyzer (file mode) and the Egyptian model; prints word error rates,
# warm per-clip times and how sure the model is. Downloads nothing. --live [n] also plays n clips in
# real time through the app's own live path (SpeechAnalyzer's live words, the audio buffer and the
# voice model with its time limit).
scripts/build_ears.sh && CHEF_EARS="$PWD/build/ears" swift run ChefDriver --transcribe-bench ~/voice-clips --locale ar-EG --live 12

# Print the element list the model would see for the frontmost app.
swift run ChefDriver --dump-screen

# Save images of every command bar state in light and dark appearance to
# <prefix>-<state>-<light|dark>.png, then Settings (API, custom, local, Claude Code) and onboarding
# to <prefix>-<state>.png, using throwaway settings and no Keychain access. The bar is never
# shown on screen and never takes the keyboard.
swift run ChefDriver --panel-snapshot /tmp/glide-panel
# Only the calm look, with the Look page and its step in Setup:
swift run ChefDriver --panel-snapshot /tmp/glide-calm --calm-only
```

The provider ids are listed in [docs/PROVIDERS.md](PROVIDERS.md#presets). Don't paste keys into shell history you share; prefer `read -s` or a local, git-ignored env file.

Other notes: `scripts/make_icon.swift` draws the app icon (delete `build/cache` to regenerate it). If the Mac's DNS fails, `HTTPS_PROXY` can point the model call at a local CONNECT proxy. Screen capture calls have a time limit, and a timeout is logged as `[capture] ... timed out`.

The pictures in the README (`assets/page`) are drawn from the measures and colours in `CalmLook.swift` and `AnswerPanelView.swift`, with example data. Pictures of the real windows come from `--panel-snapshot` on the Mac, and from `CHEF_ART=<folder> dotnet test windows\ChefDriver.Tests`, which draws the playful Chef frame by frame.

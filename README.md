<div align="center">

<img src="assets/logo/honeyguide-icon.png" width="128" alt="Honeyguide app icon: a low-poly bird with a yellow lightning bolt on its wing">

# Honeyguide

**Ask about any app on your Mac. Honeyguide points at the answer, right on your screen.**

**Runs on the Claude or ChatGPT plan you already have, or on a free model on your Mac. No new subscription, no API key.**

[Download for macOS](../../releases/latest) · [Get started](#get-started) · [Your data](#your-data) · [Give feedback](../../issues/new/choose)

Free and open source · macOS 15 or later on Apple Silicon

Not checked by Apple yet, so macOS warns you the first time. [Here's why, and how to check the code yourself.](#why-macos-blocks-honeyguide-the-first-time)

</div>

![Honeyguide in VS Code: the question “Why does the last line crash, and how do I fix it?” at the top right, an explanation card, an arrow from the empty list on line 38 to the division on line 14, and a note “0 readings → divide by 0”](assets/screenshots/01-vscode.png)

<p align="center"><sub>VS Code: “Why does the last line crash, and how do I fix it?” Honeyguide follows the empty list from line 38 to the division on line 14 and explains, step by step. Answer by Claude Opus 5.5.</sub></p>

Honeyguide is a small Mac app for people who teach themselves software. Press **Control twice** in any app and type your question. Honeyguide looks at the app you're in and answers right there: it circles the button, draws an arrow to the line, underlines the error, and explains in a few sentences. Or it guides you through a whole task, one step at a time, and checks each step before it shows the next.

It's not a course and not a tutor. You decide what you learn; Honeyguide shows you where things are and how they work.

It's not another AI wrapper that wants a new subscription: Honeyguide has no AI of its own and runs on the plan you already pay for, or on a free model on your Mac.

I'm one person. I had an idea, turned it into a system, and this is the first version I'm sharing. It's a hobby project, early but working. If you know the problem, try it, and please [tell me how it went](#feedback): what worked, what didn't, what you'd change.

<sub>The name: the honeyguide is a bird that leads people to wild bees' nests.</sub>

## Works in the apps you already use

No plugins, no setup per app. Honeyguide looks at the screen like you do and reads the names macOS gives to buttons and menus.

<table>
  <tr>
    <td width="50%" valign="top">
      <a href="assets/screenshots/02-blender.jpg"><img src="assets/screenshots/02-blender.jpg" alt="Honeyguide in Blender: a ring on the Object menu and a card that explains Shade Smooth, with a tip about the Subdivision Surface modifier"></a>
      <br><b>Blender</b>: “How do I make the cube look smooth instead of blocky?”
      <br><sub>Answer by Claude Sonnet 5.5</sub>
    </td>
    <td width="50%" valign="top">
      <a href="assets/screenshots/03-davinci-resolve.png"><img src="assets/screenshots/03-davinci-resolve.png" alt="Honeyguide in DaVinci Resolve: a ring on the Import Media button and a short explanation"></a>
      <br><b>DaVinci Resolve</b>: “How do I get my video clips into this project?”
      <br><sub>Answer by GPT-6.3-Astra (ChatGPT)</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <a href="assets/screenshots/04-pages.png"><img src="assets/screenshots/04-pages.png" alt="Honeyguide in Pages: a ring on the Media button in the toolbar and an explanation of how to add a photo"></a>
      <br><b>Pages</b>: “How do I add a photo of the rain barrels to this newsletter?”
      <br><sub>Answer by Claude Haiku 5.5</sub>
    </td>
    <td width="50%" valign="top">
      <a href="assets/screenshots/05-terminal.jpg"><img src="assets/screenshots/05-terminal.jpg" alt="Honeyguide in Terminal: the git command to run is framed, with a card that explains what it does"></a>
      <br><b>Terminal</b>: “What does this error mean, and how do I fix it?”
      <br><sub>Answer by GPT-6.2-Astra (ChatGPT)</sub>
    </td>
  </tr>
</table>

<sub>Every picture shows a real question and the real answer of the model named, drawn by Honeyguide's own code on a recording of the app. The projects in them are made up.</sub>

## How it works

<p align="center"><img src="assets/explainer/call-settings-hide.gif" width="720" alt="Animation: pressing Control twice opens the question field, the bird in the menu bar opens Settings, pressing Option twice hides everything"></p>

1. **Ask.** Press Control twice in any app. A small field opens, and your app stays in front. Ask in any language; answers come in the language you ask in.
2. **See.** Honeyguide takes a picture of the app and reads what's on screen: the names and places of buttons and menus (as macOS reports them) and the text in the picture.
3. **Answer.** Your model gets the question, the picture and these facts. Its answer appears where it belongs: rings, arrows, underlines and short notes, with a few sentences of explanation. Longer answers come as steps you click through.
4. **Guide.** Press **⌘↩** instead of Enter, and Honeyguide walks you through the whole task. It shows one step, waits for your click or typing, compares the screen before and after, and only then shows the next step. You can ask in between at any time.

| Shortcut | What it does |
|---|---|
| Control twice | ask a question |
| ⌘↩ in the field | guide me through the whole task |
| Esc | close the field |
| Option twice | hide everything, and bring it back |

Click the bird in the menu bar for **Settings**: the model, the colour of the marks, light or dark, your own shortcuts, the language (English or German), and how much Honeyguide has used.

## Bring your own model

Honeyguide has no AI of its own and no server. It uses the model you already have.

| Model | How Honeyguide reaches it | What you need |
|---|---|---|
| **Claude** | the `claude` command-line tool, on your own Claude plan | [Claude Code](https://github.com/anthropics/claude-code) installed and signed in |
| **ChatGPT** | the `codex` command-line tool, on your own ChatGPT plan | [Codex CLI](https://github.com/openai/codex) installed and signed in |
| **A model on your Mac** | directly, through Ollama, LM Studio, llama.cpp, Jan, GPT4All, KoboldCpp, Docker Model Runner, or any address you enter | a model that can see pictures, and a Mac strong enough to run it |

<p align="center"><img src="assets/screenshots/06-settings-model.png" width="520" alt="The Model section of Honeyguide's settings: Claude Opus 5.5 chosen, a Thinking slider set to Automatic, and “claude found”"></p>

Choose the model in Settings. The lists come from `claude`, `codex` and the programs on your Mac, so new models show up by themselves. A slider sets how long the model thinks; **Automatic** keeps it short for quick questions and longer for guiding.

**Models differ.** How well Honeyguide points and explains depends on the model you choose. I tested it with Claude (Opus, Sonnet, Haiku) and ChatGPT (GPT-6.2-Astra, GPT-6.3-Astra). Switching takes a few seconds, so try more than one.

**Local models are not tested with a real model yet.** My own Mac is too limited to run one properly, so I could only test this part with simulated programs. If your Mac can run a local model that sees pictures, please try it and [tell me how it went](../../issues/new?template=local-model.yml): which program, which model, which Mac, and what worked or didn't.

**Cost.** Each question counts against your Claude or ChatGPT plan, like any other message. Honeyguide sends more than your words (the picture, its instructions for the model, the list of what's on screen); Settings show how much more, counted from the log on your Mac.

## Get started

You need a Mac with Apple Silicon and macOS 15 or later. I've only tested it on macOS 27.

1. **Download** `Honeyguide.zip` from the [latest release](../../releases/latest) and open it. Drag **Honeyguide** into your **Applications** folder **before you start it**, and start it from there: after you allow screen recording, it has to restart itself. Started from Downloads, macOS asks whether Honeyguide may access that folder.
2. **Open it.** macOS blocks it the first time. [Here's why, and how to open it anyway.](#why-macos-blocks-honeyguide-the-first-time)
3. **Allow two permissions.** Honeyguide opens a small window next to System Settings and walks you through both. [Why it needs them.](#why-honeyguide-needs-two-permissions)
4. **Connect a model.** Install and sign in to `claude` or `codex`, or start a program for local models ([see above](#bring-your-own-model)). Settings show what Honeyguide found.
5. **Ask.** Press Control twice in any app and type your question.

**Using VS Code?** Also download `honeyguide-bridge.vsix` from the release. In VS Code, open the Extensions view, click **…**, choose **Install from VSIX…** and pick the file. With the bridge, Honeyguide points at exact lines and characters, and it also sees the open file and the last commands in VS Code's terminal.

### Why macOS blocks Honeyguide the first time

Honeyguide is a hobby project. I built it on my own, I want to see how people like it, and I don't want to spend money on it yet. Apple only checks apps from developers who pay for its developer program (99 USD a year), so macOS blocks Honeyguide the first time you open it and warns that it could harm your Mac or your privacy.

I know that warning is off-putting. If you're unsure, read the code first: all of it is here, and [Your data](#your-data) shows what leaves your Mac and where in the code to check it. Once Honeyguide has real users and a community, I'll pay for the developer account, so Apple checks it and the warning goes away.

To open it anyway:

1. Double-click Honeyguide. macOS says it can't check the app. Click **Done**.
2. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Honeyguide. Confirm with your password.

### Why Honeyguide needs two permissions

- **Screen Recording**, to take a picture of the app you ask about. It takes pictures only after you ask: for the answer, and while a guided task runs, to check each step.
- **Accessibility**, to read the names and places of buttons and menus (more exact than a picture alone), to hear your shortcut in every app, and while guiding, to notice that you clicked or typed. It notices *that* you typed, never *what*: the only keys it tells apart are Enter and the arrow and page keys, and it stores none of them.

## Your data

**What leaves your Mac**: only when you ask, and only to the model you chose.

- your question, and a reference picture if you add one yourself
- a picture of the app you're asking about
- what's on screen as text: the app and window name, the names and places of buttons and menus, and the text recognized in the picture
- in VS Code with the bridge: the name of the open file, the lines you see, and the last commands in VS Code's terminal
- while guiding: a new picture after each step, to check that it worked

With Claude or ChatGPT, this goes through `claude` or `codex` on your own account, under Anthropic's or OpenAI's terms. With a model on your Mac, nothing leaves your Mac.

**What goes nowhere else.** There's no Honeyguide server, no account, no analytics, no tracking. `claude` runs without tools, in an empty folder, and keeps no transcript; `codex` runs without tools and with its history off. So the model can't open your files, and neither tool stores the conversation on your Mac. You can check all of this in the code: [`ClaudeVerbindung.swift`](Sources/Honeyguide/ClaudeVerbindung.swift) and [`CodexKanal.swift`](Sources/Honeyguide/CodexKanal.swift) start the two tools. [`LocalChannel.swift`](Sources/Honeyguide/LocalChannel.swift) and [`ModelCatalog.swift`](Sources/Honeyguide/ModelCatalog.swift) hold the only network code, which talks to the program for local models at the address in Settings. [`Bruecke.swift`](Sources/Honeyguide/Bruecke.swift) talks to VS Code through a file on your Mac, not over the network.

**What stays on your Mac**, in `~/Library/Application Support/Honeyguide/`, a folder only your user account can open:

- `protokoll/`: a log, one file per day, with your questions, the answers, how long they took and how many tokens they used. Settings read it to show what Honeyguide has used.
- `journal/`: for each guided task, its steps and small pieces of the screen around your clicks (48 × 48 points).
- the key for the connection to the VS Code bridge.

Delete the folder whenever you like. To keep Honeyguide out of an app completely, bring that app to the front, click the bird in the menu bar and choose **Stop looking into …** in the menu. From then on, no picture and no text of that app is sent.

## Status and known issues

Honeyguide is an early prototype, built and tested by one person on one Mac. Things I know about:

- Local models are untested with a real model (see above).
- In full-screen apps the menu bar is hidden, but Honeyguide still tells the model about its menus, so sometimes it points at a menu you can't see.
- Smaller models slip more often. In the Pages picture above, Claude Haiku labelled its mark in German (“Klick”).
- In VS Code without the bridge, marks inside the code can go missing.
- Long questions are shown cut off in the field.
- Apple hasn't checked the app (see [above](#why-macos-blocks-honeyguide-the-first-time)).

## Feedback

I'd love to hear from you: what worked, what didn't, ideas, advice, anything. Each link opens a short form.

- [Tell me how it went](../../issues/new?template=experience.yml)
- [Report a problem](../../issues/new?template=bug.yml)
- [Suggest an idea](../../issues/new?template=idea.yml)
- [Report on a local model](../../issues/new?template=local-model.yml)

## License

[MIT](LICENSE). Use it, change it, share it.

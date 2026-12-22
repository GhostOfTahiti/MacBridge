<div align="center">

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/film-still.png">
  <img src="docs/film.webp" width="100%" alt="A short film. Somebody types into a chat: Fix budget.xlsx on my Mac. The answer is: I can't open files on your Mac. A purple gate appears in front of the moon, over dark water, with the words MacBridge, now your AI can use your real Mac. Agents walk through the gate. Ada opens budget.xlsx, repairs the total and saves it on the Mac. A phone shows that only risky things ask first. The last lines read: ChatGPT, Claude, Grok, and any AI with MCP. One Mac. Give your AI a Mac. One touch lets them in.">
</picture>

# MacBridge

**Your AI, on your real Mac.**

[Download](https://github.com/GhostOfTahiti/MacBridge/releases/latest/download/MacBridge.zip) &nbsp;·&nbsp; [Start in three steps](#start-in-three-steps) &nbsp;·&nbsp; [Connect the AI in your browser](#connect-the-ai-in-your-browser) &nbsp;·&nbsp; [Safety](#you-stay-in-charge) &nbsp;·&nbsp; [Questions](#questions)

[![Tests](https://github.com/GhostOfTahiti/MacBridge/actions/workflows/tests.yml/badge.svg)](https://github.com/GhostOfTahiti/MacBridge/actions/workflows/tests.yml)
[![Release](https://img.shields.io/github/v/release/GhostOfTahiti/MacBridge?style=flat&label=release&labelColor=110E19&color=6A35D6)](https://github.com/GhostOfTahiti/MacBridge/releases/latest)
![macOS 15 or later](https://img.shields.io/badge/macOS-15_or_later-6A35D6?style=flat&logo=apple&logoColor=white&labelColor=110E19)
![Swift, no packages](https://img.shields.io/badge/Swift-no_packages-6A35D6?style=flat&logo=swift&logoColor=white&labelColor=110E19)
[![MIT licence](https://img.shields.io/badge/licence-MIT-6A35D6?style=flat&labelColor=110E19)](LICENSE)

</div>

The AI in your browser is brilliant, but by itself it can't open one file on your Mac. So you upload, paste, download, and do it all again.

With MacBridge you ask in the chat, and it happens on your Mac. In your own folders, your own apps and your own Terminal, on the real files instead of copies. It works with ChatGPT, Claude and Grok on the web, with Codex, Claude and Cursor on your Mac, and with any other AI that can add its own [MCP](https://modelcontextprotocol.io) server.

| You ask | The AI in your browser, by itself | With MacBridge |
|---|---|---|
| "Fix the total in budget.xlsx" | You upload it, then download a new copy | Opens the real file, fixes it, saves it |
| "Sort my Downloads" | Tells you how to do it | Does it |
| "Run the tests and fix what fails" | You carry every error back to the chat | Runs them, reads the errors, tries again |
| "Sum up the PDFs in this folder" | You attach them one by one | Reads the folder |
| "Put this in Notes" | You copy and paste | Opens Notes and writes it, behind what you're doing |

## See it work

<table>
<tr>
<td width="50%" valign="top">
<picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/cards/yes-still.svg"><img src="docs/cards/yes.svg" width="100%" alt="Kepler wants to come in. A finger on the sensor lifts the bar, and Kepler walks through the gate."></picture>
<br><b>One touch lets them in.</b> Each agent needs your finger once. MacBridge then knows its app by the maker's digital signature, so there's no password or key to copy or lose.
</td>
<td width="50%" valign="top">
<picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/cards/turns-still.svg"><img src="docs/cards/turns.svg" width="100%" alt="Ada writes in Notes while Juno waits. When Ada is done, they swap."></picture>
<br><b>Many agents, one Mac.</b> They take turns in each app, and hear when somebody else just changed the same file. You keep your keyboard, and see who's doing what.
</td>
</tr>
<tr>
<td width="50%" valign="top">
<picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/cards/safe-still.svg"><img src="docs/cards/safe.svg" width="100%" alt="An agent deletes a file. It lands in the trash folder, and the owner puts it back."></picture>
<br><b>Nothing gets lost.</b> Whatever an agent deletes or replaces goes to your trash folder, ready to put back. Before a command changes files, MacBridge takes an instant copy of the project.
</td>
<td width="50%" valign="top">
<picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/cards/wall-still.svg"><img src="docs/cards/wall.svg" width="100%" alt="Ada tries to leave its project for the Documents folder. The wall stops it, and it carries on inside."></picture>
<br><b>Work stays in its project.</b> Commands run in Apple's own sandbox, made by macOS. They change the project they're in, and leave the rest of your Mac alone.
</td>
</tr>
</table>

## Start in three steps

You need an Apple silicon Mac with macOS 15 or later, and Touch ID.

**1. Download [MacBridge.zip](https://github.com/GhostOfTahiti/MacBridge/releases/latest/download/MacBridge.zip) and open MacBridge.** Safari unpacks it by itself. In other browsers, open the zip first. macOS says it can't check the app. Press **Done**, not the blue **Move to Trash**.

**2. Allow it once.** Open **System Settings**, **Privacy & Security**, and scroll down to **Security**. Press **Open Anyway** next to MacBridge, and confirm. MacBridge then offers to move itself into Applications. Press **Move**.

<p align="center"><img src="docs/open-anyway.png" width="520" alt="System Settings, Privacy & Security. MacBridge.app was blocked to protect your Mac, with an Open Anyway button beside it."></p>

You see this because MacBridge isn't registered with Apple, which costs $99 a year. [Apple explains the warning here](https://support.apple.com/102445). If you'd rather trust the code than the download, [build it yourself](#build-it-yourself).

**3. Let your first agent in.** Give it a name and press the app it lives in: Codex, Claude, Claude Code or Antigravity. Quit that app, open it again, and tell the agent to use MacBridge. The first time it knocks, you touch the sensor. That's it.

In **Setup**, press **Add a folder** for every place your agents may work freely. For another app on your Mac, use this in its MCP settings:

```
/Applications/MacBridge.app/Contents/MacOS/MacBridge connect <agent's name>
```

To update, download the new version and open it. It offers to replace the old one and keeps your team, folders and history.

## Connect the AI in your browser

ChatGPT, Claude and Grok on the web run on their makers' computers, so they need an address to find your Mac. You set it up once, and it's yours.

**You need**
- A domain on a free [Cloudflare](https://www.cloudflare.com) account, and [Node.js](https://nodejs.org) on your Mac.
- An AI account that can add its own connector. Claude can on [every plan](https://support.claude.com/en/articles/11175166), including the free one. In ChatGPT it depends on your plan, so look for **Add custom MCP server** under [Plugins](https://chatgpt.com/plugins). In Grok it's under [Connectors](https://grok.com/connectors), **New Connector**, **Custom**. Any other AI that takes a custom MCP server works the same way.

**1. Put your address online.** It opens Cloudflare in your browser to sign in.

```sh
git clone https://github.com/GhostOfTahiti/MacBridge && cd MacBridge
scripts/address.sh macbridge.example.com
```

**2. Tell MacBridge.** Open **Setup**, type the address and press **Use it**.

**3. Let your AI in.** Press **Connect an agent** and paste the link it shows into your AI's connector settings. For ten minutes, and only then, new apps may ask. The page and your Mac show the same number, and your finger lets it in.

Your Mac has to be on and awake while they work. What an agent reads or sends goes through your address, encrypted on the way. The address keeps no files and no messages. Whoever controls your Cloudflare account could speak as your agents, so turn on two-step sign-in there.

## A look inside

<p align="center"><img src="docs/gate.png" width="100%" alt="The main window. On the left, Kepler, Ada and Juno with what each is doing. On the right, the gate and the moon over water, with a line of light for every five minutes of work."></p>

**The gate.** Who's here, what they're doing, and an hour of work as light on the water. An agent that finishes something walks through.

<table>
<tr>
<td width="56%" valign="top"><img src="docs/team.png" width="100%" alt="The Team page: seven agents, each with a coloured ring, a job, and whether they have a way in."><br><b>Your team.</b> Give every agent a name, a job and a photo, and choose what each one can use.</td>
<td width="44%" valign="top"><img src="docs/ask.png" width="100%" alt="A request: Ada wants to change your Agents rules. Touch to allow, or press Don't allow."><br><b>A request.</b> What will happen, in plain words. The agent's own reason is marked as its own.</td>
</tr>
</table>

Everyone in these pictures is made up.

## How it works

```mermaid
sequenceDiagram
    participant Y as You
    participant C as Your AI,<br/>in the browser
    participant G as MacBridge
    participant M as Your real Mac
    Y->>C: Fix the total in budget.xlsx
    C->>G: Open it, repair it, save it
    G->>M: Works in the folders you chose
    M-->>G: The real file, saved
    G-->>C: Done
    C-->>Y: Fixed. The total is 26,900
```

<details>
<summary><b>What agents can use</b></summary>
<br>

| Power | Tools |
|---|---|
| Files | `read` `find` `write` `edit` `move` `delete` |
| Terminal | `run` |
| Apps | `look` `use` |
| Chrome | `chrome` |
| Always | `team` (who's working where), `wait` (pick up a slow answer) |

You can switch each power off for each agent. Reading pages in Chrome still needs trying on a real Mac.

</details>

<details>
<summary><b>The way a request travels</b></summary>
<br>

```mermaid
flowchart LR
    A["Apps on your Mac<br/>Claude, Codex, Cursor"] -- "signature checked" --> G{{"The gate"}}
    W["Agents on the web<br/>ChatGPT, Claude, Grok"] -- "your own address" --> G
    G -- "in its folders" --> S["The wall<br/>Apple's sandbox"]
    G -- "risky" --> Y(["Your finger,<br/>or your phone"])
    Y -- "yes" --> M[("Your Mac")]
    Y -- "no" --> N["Nothing changes"]
    S --> M
    S -. "copy first" .-> T["Trash folder"]
    classDef agent fill:#1B1629,stroke:#5B9DFF,color:#F1EDFB
    classDef gate fill:#6A35D6,stroke:#CDBBFF,color:#FFFFFF
    classDef safe fill:#110E19,stroke:#A366FF,color:#F1EDFB
    classDef you fill:#E4D9FF,stroke:#6A35D6,color:#1A0B38
    classDef no fill:#110E19,stroke:#F0AE55,color:#F1EDFB
    class A,W agent
    class G gate
    class S,M,T safe
    class Y you
    class N no
```

</details>

## You stay in charge

Agents work freely in the folders you choose. Only risky things ask first: sending code to GitHub, deleting for good, installing for the whole Mac, changing a folder you guard, using a new app. You answer with Touch ID, or [with your phone](#say-yes-from-your-phone) when you're out. **Shut the gate** stops every agent at once.

The facts in a request come from MacBridge, never from the agent. If something can't be read or checked, the gate stays shut.

<details>
<summary><b>A risky request, from knock to answer</b></summary>
<br>

```mermaid
sequenceDiagram
    participant A as Ada
    participant G as MacBridge
    participant Y as You
    participant M as Your Mac
    A->>G: Delete ~/Documents, outside my folders
    G->>G: Is this really Ada's app? Is the gate open?
    G->>Y: Ada wants to delete things outside its folders
    alt Touch ID, or Face ID on your phone
        Y->>G: Yes, this once
        G->>M: Runs the command
        G->>A: Done
    else Don't allow, or no answer
        Y->>G: No
        G->>A: Not allowed. Nothing changed
    end
```

</details>

### Say yes from your phone

<details>
<summary><b>How it works, and what you need</b></summary>
<br>

<img src="docs/phone.png" alt="The same request on a phone, answered with Face ID" width="240" align="right">

You need your own address first, see above. Then press **Add a phone** in **Setup** and point its camera at the square. Your phone buzzes when an agent needs a yes and you're away from the Mac, or haven't answered there. You allow it with Face ID or your fingerprint.

The key stays in your phone, and MacBridge checks its signature on every yes, so neither the address nor anyone on the way can say yes for you. Notifications are sealed for your phone and go straight from your Mac to Apple or Google. The page itself comes from your address, so whoever controls your Cloudflare account could show you a wrong request.

It needs iOS 16.4 or newer, or Chrome on Android. New apps can only be let in at the Mac.

<br clear="right">

</details>

### Good to know

> [!IMPORTANT]
> MacBridge guards what goes **through** it. An AI app's own terminal and file tools aren't covered, so switch those off in the app if you want everything to pass the gate.

- Inside the wall, an agent can read ordinary files and may go online. Private files such as keys are blocked, but don't keep secrets in ordinary documents.
- Once you allow an agent to use an app, it can do what you can do there. Buttons that send, pay or delete still ask, as long as their name says so.

Found a way around the gate? Please report it privately, see [SECURITY.md](SECURITY.md).

## What leaves your Mac

No account, no tracking, and nothing is sent to the maker of MacBridge. Only this goes out:

- When an agent installs a package, its name goes to [OSV.dev](https://osv.dev) to check it against known malware.
- If you set up an address, what your web agents ask for and get goes through it.
- If you add a phone, sealed notifications go through Apple or Google.

MacBridge doesn't look for updates by itself. To hear about them, press **Watch**, **Custom**, **Releases** at the top of this page.

## Questions

<details>
<summary><b>Doesn't ChatGPT or Claude already do this?</b></summary>
<br>
Their own desktop apps can work on your computer, each for its own AI. MacBridge gives all your agents one place: the ones in your browser and the ones in apps, from different makers, with one team, one trash folder and one gate.
</details>

<details>
<summary><b>Is it free?</b></summary>
<br>
Yes, and the code is open. Only agents on the web need something extra: a domain of your own, on a free Cloudflare account.
</details>

<details>
<summary><b>Which apps have been tried?</b></summary>
<br>
Agents in Codex, Claude, ChatGPT, Grok and Cursor have worked through it. Claude Code and Antigravity have their own button but haven't been tried for real yet, and neither have other AIs that take a custom MCP server, such as Perplexity or Le Chat. If you try one, please say how it went.
</details>

<details>
<summary><b>What happens if I don't answer?</b></summary>
<br>
At your Mac, no answer within two minutes counts as a no, or within five when it also asked your phone. When you're away, the request waits until you're back. Nothing risky runs without you.
</details>

<details>
<summary><b>Can an agent press the button for me?</b></summary>
<br>
No. A yes needs your finger, your Mac's password, or your phone's own key. The tests try eleven ways to fake a yes from a phone, and none may work.
</details>

<details>
<summary><b>What if my Mac has no Touch ID?</b></summary>
<br>
MacBridge then asks for your Mac's password. That hasn't been tried on a Mac without a sensor yet. Macs with an Intel processor aren't supported.
</details>

<details>
<summary><b>How do I remove it?</b></summary>
<br>
Choose <b>Stop MacBridge and every agent</b> in its menu, move it from Applications to the Trash, and take the <code>macbridge</code> entry out of your AI apps' MCP settings. Its own data is in <code>~/Library/Application Support/MacBridge</code>.
</details>

## Build it yourself

You need Apple's developer tools (`xcode-select --install`).

```sh
git clone https://github.com/GhostOfTahiti/MacBridge && cd MacBridge
scripts/signing.sh         # once: a private signature, so macOS remembers your permissions
scripts/build.sh install   # builds the app and opens it
```

`scripts/build.sh test` runs the tests, which include more than 30 break-in attempts on a pretend Mac. They pass on macOS 27, 26 and 15. The windows and Touch ID have only been used on 27.

It's Swift, with no outside packages. The address is one JavaScript file and one page, because that's what Cloudflare runs.

<details>
<summary><b>Where everything is</b></summary>
<br>

```
Sources/Bridge      the engine, no windows
  Door, Connect     how agents get in: a private socket and a small helper
  Identity          which app is really calling
  Gate              the team, open or shut, requests, history
  Places            where an agent may read and write
  Wall              the macOS sandbox around commands
  Keep              safety copies and the trash folder
  Tools, Files      what agents can do
  Outside           the line to your own web address
  Phone             saying yes from a phone: joining, checking its signature, buzzing it
  Plain             commands in plain words, and the malware check
  Home              moving a download into Applications
Sources/MacBridge   the app: windows, Touch ID, live water, using other apps
relay               the address: one small program for Cloudflare
Tests               break-in attempts, run on a pretend Mac
```

With `WRANGLER=<path to wrangler>` the tests also cover the address, and `node --test relay/test.mjs` tries to break into it. `MacBridge demo` opens the app with made-up agents, `MacBridge demo fresh` as a new owner sees it. The switches in Setup are real even there. Settings for one Mac, such as `MACBRIDGE_BUILD`, can go in `.local.env`, which stays out of Git. `scripts/knock.py` talks to a running MacBridge the way an agent does.

</details>

## Help build it

Bug reports, ideas and code are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) says how, and [HANDOVER.md](HANDOVER.md) lists what still needs trying. If MacBridge is useful to you, a star helps others find it.

## Credits

- The water uses the wave and reflection maths from [gokayfem/shader-skills](https://github.com/gokayfem/shader-skills) (MIT).
- Type: [Zen Kaku Gothic New](https://github.com/googlefonts/zen-kakugothic) (SIL Open Font License, in `Resources/Fonts/OFL.txt`), cut down to Latin letters.
- Known malware list: [OSV.dev](https://osv.dev).
- Logo, icon, brushwork and film: made for MacBridge. The film shows the app's demo team, and its water is the app's own.

MIT licence, see [LICENSE](LICENSE).

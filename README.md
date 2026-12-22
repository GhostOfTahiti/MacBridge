# MacBridge

[![Tests](https://github.com/GhostOfTahiti/MacBridge/actions/workflows/tests.yml/badge.svg)](https://github.com/GhostOfTahiti/MacBridge/actions/workflows/tests.yml)

**A gate between your AI agents and your Mac.** They work freely in the folders you choose. For anything risky, MacBridge asks you, and only your finger says yes.

![MacBridge's window: three agents at work, and the gate reflected in the water](docs/gate.png)

AI agents are most useful when they can touch your real files, apps and Terminal. That's also when one bad command hurts. MacBridge lets Claude, ChatGPT, Codex, Grok and any other app that speaks [MCP](https://modelcontextprotocol.io) work on your Mac, and keeps you in charge.

## What it does

- **One yes per agent.** You approve each agent once with Touch ID. MacBridge recognises its app by the maker's digital signature, so there's no password or key to copy or lose.
- **A wall made by macOS.** Commands run in Apple's own sandbox. They can't change files outside their project, open your private files or control apps, and they only get the internet when they ask for it.
- **Nothing is lost.** Before a command changes files, MacBridge takes an instant copy of the project. Whatever gets deleted or replaced goes to your trash folder, however it was done.
- **Risky things ask first,** in plain words: sending code to GitHub, deleting for good, installing for the whole Mac, changing a folder you guard, using a new app.
- **You're away? It waits,** or asks your phone. Nothing risky runs without you.
- **Agents share the Mac.** One at a time per app, and a warning when somebody else just changed the same file.

![An agent wants to change a file you guard. Touch to allow, or press Don't allow](docs/ask.png)

## Install

You need an Apple silicon Mac with macOS 15 or later, and Touch ID. It's in daily use on macOS 27, and its tests also pass on 15 and 26.

1. Download **[MacBridge.zip](https://github.com/GhostOfTahiti/MacBridge/releases/latest/download/MacBridge.zip)**. Safari unpacks it by itself. In other browsers, open the zip.
2. Open **MacBridge** in your Downloads. macOS says it can't check the app. Press **Done**, not the blue **Move to Trash**.
3. Open **System Settings**, **Privacy & Security**, and scroll down to **Security**. Press **Open Anyway** next to MacBridge, and confirm.
4. MacBridge offers to move itself into Applications. Press **Move**.

<img src="docs/open-anyway.png" alt="System Settings, Privacy & Security: MacBridge.app was blocked to protect your Mac, with the Open Anyway button" width="560">

Step 3 is needed once, because MacBridge isn't registered with Apple, which costs $99 a year. [Apple explains the warning here](https://support.apple.com/102445). If you'd rather trust the code than the download, [build it yourself](#build-it-yourself).

To update, download the new version and open it. It offers to replace the old one and keeps your team, folders and history.

## Let your first agent in

MacBridge starts empty. Press **Let your first agent in**, give the agent a name, and press the app it lives in: Codex, Claude, Claude Code or Antigravity. Quit that app, open it again, and tell the agent to use MacBridge. The first time it knocks, you touch the sensor.

For any other app that speaks MCP, use this command:

```
/Applications/MacBridge.app/Contents/MacOS/MacBridge connect <agent's name>
```

![Your team: every agent with its own colour, and who has a way in](docs/team.png)

### Agents from the internet

ChatGPT, Claude and Grok on the web run on their makers' computers, so they need an address to find your Mac. You run it yourself, on a free Cloudflare account that holds your domain. You need [Node.js](https://nodejs.org) and this repository on your Mac.

```sh
git clone https://github.com/GhostOfTahiti/MacBridge && cd MacBridge
scripts/address.sh macbridge.example.com   # signs in to Cloudflare, puts it online
```

Then open **Setup**, type the address and press **Use it**. To let an app in, press **Connect an agent** and paste the link it shows into the app's connector settings. For ten minutes, and only then, new apps may ask. The page and your Mac show the same number, and your finger lets it in.

What an agent reads or sends goes through this address, encrypted on the way. The address keeps no files and no messages. Whoever controls your Cloudflare account could speak as your agents, so turn on two-step sign-in there. Risky things still need your finger.

### Saying yes from your phone

<img src="docs/phone.png" alt="The same request on a phone, answered with Face ID" width="260" align="right">

In **Setup**, press **Add a phone** and point its camera at the square. Your phone buzzes when an agent needs a yes and you're away from the Mac, or haven't answered there. You allow it with Face ID or your fingerprint.

The key stays in your phone, and MacBridge checks its signature on every yes, so neither the address nor anyone on the way can say yes for you. Notifications are sealed for your phone and go straight from your Mac to Apple or Google. The page itself comes from your address, so whoever controls your Cloudflare account could show you a wrong request.

It needs iOS 16.4 or newer, or Chrome on Android. New apps can only be let in at the Mac.

<br clear="right">

## What agents can use

| Power | Tools |
|---|---|
| Files | `read` `find` `write` `edit` `move` `delete` |
| Terminal | `run` |
| Apps | `look` `use` |
| Chrome | `chrome` |
| Always | `team` (who's working where), `wait` (pick up a slow answer) |

You can switch each power off for each agent.

## What leaves your Mac

No account, no tracking, and nothing is sent to the maker of MacBridge. Only this goes out:

- When an agent installs a package, its name goes to [OSV.dev](https://osv.dev) to check it against known malware.
- If you set up an address, what your web agents ask for and get goes through it.
- If you add a phone, sealed notifications go through Apple or Google.

MacBridge doesn't look for updates by itself. To hear about them, press **Watch**, **Custom**, **Releases** at the top of this page.

## What it can't do

- It guards what goes **through** MacBridge. An AI app's own terminal and file tools aren't covered, so switch those off in the app if you want everything to pass the gate.
- Inside the wall, an agent can read ordinary files and may go online. Private files are blocked, but don't keep secrets in ordinary documents.
- Once you allow an agent to use an app, it can do what you can do there. Buttons that send, pay or delete still ask, as long as their name says so.

Found a way around the gate? Please report it privately, see [SECURITY.md](SECURITY.md).

## Build it yourself

You need Apple's developer tools (`xcode-select --install`).

```sh
git clone https://github.com/GhostOfTahiti/MacBridge && cd MacBridge
scripts/signing.sh         # once: a private signature, so macOS remembers your permissions
scripts/build.sh install   # builds the app and opens it
```

It's Swift, with no outside packages. The address is one JavaScript file and one page, because that's what Cloudflare runs.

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

`scripts/build.sh test` runs the tests. With `WRANGLER=<path to wrangler>` they also cover the address, and `node --test relay/test.mjs` tries to break into it. `MacBridge demo` opens the app with made-up agents, `MacBridge demo fresh` as a new owner sees it. Settings for one Mac, such as `MACBRIDGE_BUILD`, can go in `.local.env`, which stays out of Git. `scripts/knock.py` talks to a running MacBridge the way an agent does.

## Credits

- The water uses the wave and reflection maths from [gokayfem/shader-skills](https://github.com/gokayfem/shader-skills) (MIT).
- Type: [Zen Kaku Gothic New](https://github.com/googlefonts/zen-kakugothic) (SIL Open Font License, in `Resources/Fonts/OFL.txt`), cut down to Latin letters.
- Known malware list: [OSV.dev](https://osv.dev).
- Logo, icon and brushwork: made for MacBridge.

MIT licence, see [LICENSE](LICENSE).

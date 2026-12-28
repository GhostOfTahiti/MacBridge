# The MacBridge guide

[Install](#install) &nbsp;·&nbsp; [Connect the AI in your browser](#connect-the-ai-in-your-browser) &nbsp;·&nbsp; [Say yes from your phone](#say-yes-from-your-phone) &nbsp;·&nbsp; [How it works](#how-it-works) &nbsp;·&nbsp; [Good to know](#good-to-know) &nbsp;·&nbsp; [Build it yourself](#build-it-yourself)

## Install

You need an Apple silicon Mac with macOS 26 or later, and Touch ID.

1. Download [MacBridge.zip](https://github.com/GhostOfTahiti/MacBridge/releases/latest/download/MacBridge.zip). Safari unpacks it by itself. In other browsers, open the zip.
2. Open MacBridge. macOS says it can't check the app. Press **Done**, not the blue **Move to Trash**.
3. Open **System Settings**, **Privacy & Security**, and scroll down to **Security**. Press **Open Anyway** next to MacBridge, and confirm. You see this because MacBridge isn't registered with Apple, which costs $99 a year. [Apple explains the warning here](https://support.apple.com/102445).
4. MacBridge offers to move itself into Applications. Press **Move**.

**Your first agent.** Press **Let your first agent in**, give it a name and press the app it lives in: Codex, Claude or Antigravity. The Claude button covers chats and code in the Claude app, or Claude Code in the Terminal when you don't have the app. Quit that app, open it again, and tell the agent to use MacBridge. The first time it knocks, you touch the sensor.

**Another app that speaks MCP.** Use this in its MCP settings:

```
/Applications/MacBridge.app/Contents/MacOS/MacBridge connect <agent's name>
```

**Your folders.** In **Setup**, press **Add a folder** for every place your agents may work freely, and **Guard a folder** for the ones that should always ask. You can also type a path: `[their name]` stands for each agent's own folder, and `[app]` for one folder per AI app, as in `~/Work/[app]/[their name]`. Setup says when a folder in your lists has moved. Replaced and deleted files go to the Trash, where MacBridge clears its own things after 30 days, or to a folder you pick.

**Your team.** Drag people and groups to where you want them. Put agents that work on MacBridge itself in a group called **Developers**: they need one Touch ID, and nobody else gets into the folders under **Only for developers** in Setup. They can also ask to change MacBridge's settings, with your finger on the Mac and Face ID on your phone for each change. For an hour, the **trump card** on an agent's card lets it in too. That takes your finger on the Mac and then Face ID on your phone.

**Updating.** Setup says when there's a newer version. Press **Update** and touch the sensor. Your team, folders and history stay. You can also download it and open it.

**Going back.** Press **Go back to** in Setup. MacBridge keeps the last few versions on your Mac for that. Every version also stays on the [releases page](https://github.com/GhostOfTahiti/MacBridge/releases): close MacBridge from its menu, drag the older one into Applications and press **Replace**.

**Removing it.** Choose <b>Stop MacBridge and every agent</b> in its menu, move it from Applications to the Trash, and take the <code>macbridge</code> entry out of your AI apps' MCP settings. Its own data is in <code>~/Library/Application Support/MacBridge</code>.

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

**3. Let your AI in.** Your agent connects at `/mcp` on your address. Keep that path when you add a website at the root. Press **Connect an agent** and paste the link it shows into your AI's connector settings. For ten minutes, and only then, new apps may ask. The page and your Mac show the same number, and your finger lets it in.

Your Mac has to be on and awake while they work. What an agent reads or sends goes through your address, encrypted on the way. The address keeps no files and no messages. Whoever controls your Cloudflare account could speak as your agents, so turn on two-step sign-in there.

## Say yes from your phone

<img src="phone.png" alt="The same request on a phone, answered with Face ID" width="240" align="right">

You need your own address first, see [Connect the AI in your browser](#connect-the-ai-in-your-browser). Then press **Add a phone** in **Setup** and point its camera at the square. Your phone buzzes when an agent needs a yes and you're away from the Mac, or haven't answered there. You allow it with Face ID or your fingerprint.

The key stays in your phone, and MacBridge checks its signature on every yes, so neither the address nor anyone on the way can say yes for you. Notifications are sealed for your phone and go straight from your Mac to Apple or Google. The page itself comes from your address, so whoever controls your Cloudflare account could show you a wrong request.

When nothing needs you, the page shows who's working and what they're on, and you can shut the gate there. It opens again only at the Mac.

It needs iOS 16.4 or newer, or Chrome on Android. New apps can only be let in at the Mac.

<br clear="right">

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

And inside MacBridge:

```mermaid
flowchart LR
    A["Apps on your Mac<br/>Claude, Codex, Cursor"] -- "signature checked" --> G{{"The gate"}}
    W["Agents on the web<br/>ChatGPT, Claude, Grok"] -- "your own address" --> G
    G -- "in its folders" --> S["The wall<br/>Apple's sandbox"]
    G -- "risky" --> Y(["Your finger,<br/>or your phone"])
    Y -- "yes" --> M[("Your Mac")]
    Y -- "no" --> N["Nothing changes"]
    S --> M
    S -. "copy first" .-> T["The Trash"]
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

### What agents can use

| Power | Tools |
|---|---|
| Files | `read` `find` `write` `edit` `createFiles` `fileHour` `move` `delete` |
| Terminal | `run` |
| Apps | `open` `look` `use` |
| Chrome | `chrome` |
| Always | `team` (who's working where), `wait` (pick up a slow answer) |

You can switch each power off for each agent.

### A risky request, from knock to answer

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

When a request appears while you're typing, your keyboard stays with the app you're using. Review the request, click the moon when you're ready, then touch the sensor. Choose **Don't allow** to say no.

At your Mac, no answer within five minutes counts as a no. When you're away, the request waits until you're back. Nothing risky runs without you.

## Reviewing files and websites in 1.2.0

**Review new files together.** An agent can send one list of new text files for a single folder. Select a name in the separate reader to see all the text. Your usual Touch ID card answers the request. To reopen the reader, choose **MacBridge → Request details**. In History you can review each waiting request before deciding.

**Give an hour.** One agent can create and edit ordinary files directly in one folder through the connection shown. Subfolders, private or protected files, commands, moves and deletions stay outside that permission. Pause the agent or shut the gate to end the hour early.

**Protect a file or folder.** Choose **MacBridge → Permissions → Files and folders**. For a file, **Always ask** covers changes and **Private** also covers reading. For a folder, choose who can make changes and whether other agents may read ordinary files. A recognised move waits for you to accept the new location.

**Share a site.** Choose **MacBridge → Permissions → Websites**, select the agent and enter the address. The first approval for an ordinary site is remembered. Choose **Ask** for a decision each time or **Never** to block it. Sensitive sites always require a decision unless blocked. A different subdomain or port can have its own rule.

**Keep your place.** Agents open apps in the background. If a step needs the keyboard, MacBridge asks you to click the app. The notice takes no focus. Click the right window or field when you’re ready and ask the agent to retry the paused step.

**Use Chrome.** macOS may ask to let MacBridge control Chrome under Automation. For page controls, enable **Press buttons in apps** in Setup. MacBridge uses the page controls Chrome shares with macOS. In a focused tab an agent can move forward or back with Tab or Shift-Tab. It checks the selected control before using it. It needs neither a browser extension nor Chrome’s JavaScript from Apple Events switch. A field without a usable identifier can be readable even when MacBridge declines to type into it. If Chrome does not confirm a change, check the result before retrying. Finish sign-ins and verification yourself, then ask the agent to continue.

While Chrome is in the background, MacBridge can briefly select a tab to work in it. It returns to the previous tab if it’s still there and you haven’t taken over. If Chrome is in front, select the tab yourself.

Chrome profiles cannot be separated reliably. Website rules cover MacBridge’s direct actions. A page can change itself or redirect, and some sensitive steps can be hard to recognise. Keep sites you don’t want to share set to **Never**.

Versions before 1.2.0 don’t understand website rules. If one saves your team, MacBridge may no longer know which rules belong to which cards when you upgrade again. Each affected card gets all the unclaimed **Never** and **Ask** rules. Previously shared sites need fresh approval.

## Good to know

- Agents in Codex, Claude, ChatGPT, Grok and Cursor have worked through it. Antigravity has its own button but hasn't been tried for real yet, and neither have other AIs that take a custom MCP server, such as Perplexity or Le Chat. If you try one, please say how it went.
- Chrome was tested with a local form. Results on other sites depend on which controls they make accessible.
- Mac approvals need Touch ID. If the reader misses your finger, press the moon to try again on the same card. You can still use your paired phone for requests that offer it. Macs with an Intel processor aren't supported.
- What MacBridge protects, and what it can't: see [SECURITY.md](../SECURITY.md).

## Build it yourself

You need Apple's developer tools (`xcode-select --install`).

```sh
git clone https://github.com/GhostOfTahiti/MacBridge && cd MacBridge
scripts/signing.sh         # once: a private signature, so macOS remembers your permissions
scripts/build.sh install   # builds the app and opens it
```

`scripts/build.sh test` runs the tests, which include more than 30 break-in attempts on a pretend Mac. They pass on macOS 27 and 26. The windows and Touch ID have only been used on 27.

It's Swift, with no outside packages. The address is one JavaScript file and one page, because that's what Cloudflare runs.

<details>
<summary><b>Where everything is</b></summary>
<br>

```
Sources/Bridge      the engine, no windows
  Door, Connect     how agents get in: a private socket and a small helper
  Workshop          what developers of MacBridge may see, and who counts as one
  Change            what they may change, with the finger and the face together
  Identity          which app is really calling
  Gate              the team, open or shut, requests, history
  Places            where an agent may read and write
  Wall              the macOS sandbox around commands
  Team              the order of the cards, merging two, old ways in, the trump card
  Keep              safety copies, the Trash, and 30 days
  Tools, Files      what agents can do
  Workbook          reading saved Excel values without changing the file
  Outside           the line to your own web address
  Phone             saying yes from a phone: joining, checking its signature, buzzing it
  Explain           what a command does, in plain words, without AI
  Plain             titles for requests, and the malware check
  Front             was it the owner or an agent who brought an app to the front
  Home, Release     moving a download into Applications, updating and going back
Sources/MacBridge   the app: windows, Touch ID, live water, using other apps
relay               the address: one small program for Cloudflare
Tests               break-in attempts, run on a pretend Mac
```

Set `WRANGLER` to the Wrangler executable for both `scripts/build.sh test` and `node --test relay/test.mjs` to include the address checks. GitHub runs both suites and verifies a separate release build. All three checks must pass.

`MacBridge check 1.1.5` downloads the release and checks whether Update would accept it without installing it. `MacBridge demo` opens the app with made-up agents. `MacBridge demo fresh` shows it as a new owner sees it. The switches in Setup are real even there.

See [release preparation](releasing.md) before using an existing signing identity. Settings for one Mac, such as `MACBRIDGE_BUILD` and `MACBRIDGE_SIGNING`, can go in `.local.env`, which stays out of Git.

</details>

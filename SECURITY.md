# How MacBridge protects your Mac

Agents work freely in the folders you choose. Only risky things ask first: sending code to GitHub, deleting for good, installing for the whole Mac, changing a folder you guard, using a new app. You answer with Touch ID, or from your phone.

- **The wall.** Commands run in Apple's own sandbox. They can't change files outside their project, open your private files or control apps, and they only get the internet when they ask for it.
- **Known agents.** MacBridge knows an agent's app by the maker's digital signature, and every new agent needs your finger.
- **Nothing is lost.** Before a command changes files, MacBridge takes an instant copy of the project. Whatever gets deleted or replaced goes to the Trash, and stays there for 30 days.
- **Honest requests.** The facts in a request come from MacBridge, never from the agent, and are made from exactly what will be done. The card shows a long one in short. Rest the pointer on its text, or tap it on the phone, to read all of it: the whole command, every file, every changed line. If something can't be read or checked, the gate stays shut.
- **Its own code is closed.** Only agents in your group Developers can open the folders with MacBridge's code, each after one Touch ID. Anybody else needs the trump card: your finger on the Mac and your face on the phone, for one hour. A developer can ask to change MacBridge's settings, and each change takes both, the finger and the face, about the very same words. Nobody can open its keys, not even a developer.
- **Plain words that can't fool you.** What a command does is told by MacBridge itself, from a list of commands it knows down to each option. If any part isn't on the list, you see the command instead. A script it can't look into is only called a script. The same goes for what git would start by itself: hooks and settings in the project that name a program are named in the request.
- **Shut means shut.** Shutting the gate stops every agent and cancels whatever waited for a yes.

## What it can't do

> [!IMPORTANT]
> MacBridge guards what goes **through** it. An AI app's own terminal and file tools aren't covered, so switch those off in the app if you want everything to pass the gate. Setup shows which apps have them, and how to switch them off.

- Inside the wall, an agent can read ordinary files and may go online. Private files such as keys are blocked, but don't keep secrets in ordinary documents.
- To tell your click from an agent's, MacBridge notices when you click, let go of Command or press Return. It never looks at what you type.
- Once you allow an agent to use an app, it can do what you can do there. Buttons that send, pay or delete still ask, as long as their name says so.

## How it's checked

- **Proved.** A solver looks for any case at all that breaks a rule, and finds none: a yes never outlives a shut gate or something that was taken back, for any number of agents and in any order. And in the very text that macOS gets as the wall, no path there is leads to a private file, or lets a command write outside its project. Run it with `Tests/proofs.py`.
- **Tried against the real thing.** Thousands of made-up commands are read by MacBridge and by zsh, and both must understand the same. Every spelling of a file name is held against what the disk says, the wall against what macOS answers, and what a request says about git against what git really starts.
- **Every mistake becomes a rule.** A test doesn't repeat the one case that went wrong. It makes up new ones each time, so the whole family of that mistake stays out.

## What leaves your Mac

No account, no tracking, and nothing is sent to the maker of MacBridge. Only this goes out:

- When an agent installs a package, its name goes to [OSV.dev](https://osv.dev) to check it against known malware.
- If you set up an address, what your web agents ask for and get goes through it.
- If you add a phone, sealed notifications go through Apple or Google.
- When you open Setup, MacBridge asks GitHub whether there's a newer version. An update is only taken when it carries MacBridge's own signature.

## Reporting a weak spot

MacBridge stands between AI agents and somebody's Mac, so a way around it matters.

Please don't open a public issue. On this repository, open **Security** and press **Report a vulnerability**. Only the maintainer can read it. Say what you did, what you expected and what happened. A small example helps most.

The newest version gets fixes.

### What counts

- An agent changes, deletes or reads something it shouldn't, without a yes.
- Somebody comes in as an agent they aren't.
- A yes that didn't come from the owner's finger or phone.
- A request in plain words that leaves out something the command does.
- The address lets something through that MacBridge didn't approve.
- A request that says something else than what will happen.

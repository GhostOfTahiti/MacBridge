# How MacBridge protects your Mac

Agents work freely in the folders you choose. Only risky things ask first: sending code to GitHub, deleting for good, installing for the whole Mac, changing a folder you guard, using a new app. You answer with Touch ID, or from your phone.

- **The wall.** Commands run in Apple's own sandbox. They can't change files outside their project, open your private files or control apps, and they only get the internet when they ask for it.
- **Known agents.** MacBridge knows an agent's app by the maker's digital signature, and every new agent needs your finger.
- **Nothing is lost.** Before a command changes files, MacBridge takes an instant copy of the project. Whatever gets deleted or replaced goes to your trash folder.
- **Honest requests.** The facts in a request come from MacBridge, never from the agent, and are made from exactly what will be done. The card shows a long one in short. Rest the pointer on its text, or tap it on the phone, to read all of it: the whole command, every file, every changed line. If something can't be read or checked, the gate stays shut.
- **Shut means shut.** Shutting the gate stops every agent and cancels whatever waited for a yes.

## What it can't do

> [!IMPORTANT]
> MacBridge guards what goes **through** it. An AI app's own terminal and file tools aren't covered, so switch those off in the app if you want everything to pass the gate.

- Inside the wall, an agent can read ordinary files and may go online. Private files such as keys are blocked, but don't keep secrets in ordinary documents.
- Once you allow an agent to use an app, it can do what you can do there. Buttons that send, pay or delete still ask, as long as their name says so.

## What leaves your Mac

No account, no tracking, and nothing is sent to the maker of MacBridge. Only this goes out:

- When an agent installs a package, its name goes to [OSV.dev](https://osv.dev) to check it against known malware.
- If you set up an address, what your web agents ask for and get goes through it.
- If you add a phone, sealed notifications go through Apple or Google.

## Reporting a weak spot

MacBridge stands between AI agents and somebody's Mac, so a way around it matters.

Please don't open a public issue. On this repository, open **Security** and press **Report a vulnerability**. Only the maintainer can read it. Say what you did, what you expected and what happened. A small example helps most.

The newest version gets fixes.

### What counts

- An agent changes, deletes or reads something it shouldn't, without a yes.
- Somebody comes in as an agent they aren't.
- A yes that didn't come from the owner's finger or phone.
- The address lets something through that MacBridge didn't approve.
- A request that says something else than what will happen.

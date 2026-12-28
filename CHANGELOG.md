# Changelog

## [1.2.0](https://github.com/GhostOfTahiti/MacBridge/releases/tag/v1.2.0), 28-12-2026
- Keep typing when a request appears and approve directly with Touch ID. Retries stay on the same MacBridge card.
- Guide agents to their work folders. Review related new files together or give one connection an hour in one folder. Changes to another agent no longer interrupt that decision.
- Choose **MacBridge → Permissions** to protect a file, reserve a folder, review a moved folder or set website rules per agent.
- Keep app windows behind your work. If a step needs the keyboard, a small notice asks you to click the app.
- Read and use accessible Chrome pages through macOS. After working in a background tab, MacBridge returns to your tab unless you take over. Agents can move between controls with Tab and Shift-Tab. Sensitive steps go back to you.
- Keep stricter website rules and recent connections when merging cards. Skip merge suggestions for agents with reserved folders. A replacement agent must read a file before overwriting it.
- Keep website blocks if an older version loses track of which card they belong to. Ask again before giving access.
- Match app screenshots to their controls by window title and position. Decline a picture if the match is uncertain.
- Check a clean test run, signing identity and ZIP before preparing a release. The MacBridge signing helper uses the same Touch ID card and app icon.

## [1.1.5](https://github.com/GhostOfTahiti/MacBridge/releases/tag/v1.1.5), 28-12-2026
- Copied screenshot and screen recording names work with different spaces before AM and PM. Reading, moving and sending to the Trash require one clear match. Deleting for good still needs the exact name.
- Read saved values in ordinary Excel workbooks. MacBridge shows the sheet, cell addresses and any cached formula results. The text tools cannot overwrite an existing workbook.
- Long text keeps the last complete letter that fits. Malformed text at the limit no longer risks a crash.
- GitHub runs the Swift tests, relay tests and release build in parallel. All three must pass. Packaging uses the original artwork explicitly.

## 1.1.1, 24-12-2026
- **Developers can do everything now, except see a secret.** An agent in your group Developers can ask to change MacBridge's own settings and the cards in your team. You read every line that goes and every line that comes. Then it takes **both**: your finger on the Mac, and after that your face on the phone. One without the other changes nothing.
- Keys, phones, ways in and your address can't be changed that way, because your yes rests on them. They stay in Setup.
- **Changing a photo or picking a folder can't freeze MacBridge any more.** macOS's window for that could open out of sight, and MacBridge kept waiting for it.
- Nothing looks different.

## 1.1.0, 24-12-2026
**Fixed**
- **Click an app an agent is using, and it comes to the front.** MacBridge used to push it back, also when it was you. Now your click, Command-Tab, Dock, Spotlight and swipe always win.

**Your team**
- An agent's card has a name above each box: Name, Platform, Group. **One Claude button** covers the Claude app, for chats and for code.
- Every way in has its own line with its own Remove. One that nobody used for 30 days is taken back by itself.
- Drag people and groups to where you want them.
- Two cards that come in through the same app can become one. The old name keeps working.
- **Every agent has its own look:** a line of neon sand that flows by in its colour.

**Developers**
- Who may work on MacBridge itself is now decided by the group: put an agent in **Developers**, and it asks for one Touch ID. What it's called doesn't count any more.
- **The trump card** lets any other agent in for one hour. It takes your finger on the Mac and then your face on the phone. What always asks still asks.
- Setup shows the folders that are only for developers.

**Requests**
- A command that leaves the wall is told in plain words, without any AI. MacBridge only does that when it knows every part of the command. Otherwise you see the command, like before. **Show the command** is one press away.
- You have five minutes to answer.

**History and Setup**
- Pick any day, one agent, or search all of it.
- Replaced and deleted files go to **the Mac's own Trash**, and what MacBridge put there is cleared after 30 days. You can still pick a folder. Your old trash folder stays as it is.
- Type or change a folder's path, or pick it in Finder. Write `[app]/[their name]` when you keep one folder per AI app and one per agent inside it.
- **Setup tells you when a folder in your lists was moved or renamed.** Before, a guarded folder that had moved stood in the list as if nothing had happened, and nothing was guarded.
- **Setup shows which AI apps can also go around MacBridge** with a terminal of their own, and how to stop that. MacBridge reads this from the app's own settings and changes nothing there.
- **Update** and **Go back** are in Setup now. MacBridge only takes a version with its own signature.

**Phone**
- See who's working, with big pictures, and shut the gate from anywhere. Put your address online again with `scripts/address.sh` to get the new page.

**Safer**
- A private file, and even MacBridge's own data, could be opened by writing its path in an unusual way. That's closed. So are key files with capitals in their name, and a private folder that's really somewhere else.
- A file that was moved and then written over keeps its old version too.
- An agent could leave a program in a project's git settings that started by itself when you allowed a push. Now the request names every one of them, and a push says which project on GitHub it goes to.
- Links that go in a circle, and paths without an end, can't stop MacBridge any more.
- The rules of the gate and the wall are proved now, not just tried. [SECURITY.md](SECURITY.md) says how.

**Faster**
- **Ask an agent for an app, and it's there.** Opening one is a single quick step now. It opens behind your windows, and comes to the front only when you ask for that. It used to take an agent several tries, and it waited up to 20 seconds when another agent had just used that app.
- A command in a project with 40,000 files waits 0.16 seconds instead of 8. A message of 16 MB takes 0.05 seconds instead of 50. Searching 90 full days of History takes 0.07 seconds instead of 1.3.

**Look**
- Text and pictures are a little bigger. Things that look like buttons are buttons now. Opening the gate, and everything else you do by hand with your finger, uses MacBridge's own card instead of the grey one from macOS. The gate, the moon, the water, the Touch ID card and the purple stay.

## 1.0.6, 24-12-2026
- **MacBridge's own code is closed to agents.** Only a developer can open, change, move or run anything in the folders with MacBridge's code and builds. A developer is an agent whose role on its card says Developer, and that you let in once with Touch ID on this Mac. The yes counts for one app. Change the role or take the app back, and it's over.
- **Developers can find out what's wrong.** The new tool `workshop` shows the settings, the team, what was refused lately, any day's history and crash reports. It never shows keys, and it can't change what an agent may do. That stays with you.
- Nothing looks different.

## 1.0.5, 23-12-2026
- **No copies left behind.** Before a command changes a project, MacBridge makes a quick copy of it and removes it afterwards. If MacBridge stopped in the middle, that copy used to stay on your Mac for good. Now it's cleared the next time MacBridge opens.
- What such a command replaced or deleted still goes to the trash folder. Copies that 1.0.4 or older left behind go there too, under "MacBridge", so you can look before you delete them.
- Nothing looks different.

## 1.0.4, 22-12-2026
- **The design is back to 1.0.0, everywhere.** The small Touch ID card, the request in the window, History, the phone page and the window buttons look exactly as they did. Everything technical since then stays: shut means shut, Touch ID and Face ID work right away, and every action checks once more before it happens.
- You can still read all of a long request. Rest the pointer on its text, or tap it on the phone.
- The photo and its ring stay still when you answer. On long requests the photo jumped down and the ring slid after it.

## 1.0.3, 22-12-2026
- **Touch ID works right away, also on long requests.** You no longer have to scroll to the end first. The whole text is still there to scroll, and the card says how many more lines are below.
- **The same on your phone.** Face ID works right away, and a danger now stands on top of the request. The app stays the same. If you use a phone, put your address online again with `scripts/address.sh`.
- **Needs macOS 26 or later.** On macOS 15, stay with 1.0.2.

## 1.0.2, 22-12-2026
- **Shut means shut.** Shutting the gate cancels everything that waits for a yes, and a yes that wasn't used yet stops counting, even if the gate opens again. The same goes when you pause or remove an agent, or take something back from it. Every action checks once more in the last instant before it happens.
- **You see all of it.** A request shows the whole command, every file and folder, every changed line and every step in an app. Long ones scroll, and you can allow them once you've reached the end. What's too long to read can't be allowed.
- Hidden characters are written out, and a command that leaves the wall says so in amber.
- History shows the full request too, and so does the phone page. If you use a phone, put your address online again with `scripts/address.sh`. Until then, long requests ask for your yes on the Mac.

## 1.0.1, 22-12-2026
- Opening a second copy of the version you already have opens the one in Applications. It used to offer to replace it with itself.

## 1.0.0, 22-12-2026
The first public version.

- Agents get in with one Touch ID, and are recognised by their app's signature.
- Commands run inside Apple's sandbox, with a safety copy before every change.
- Risky requests ask first, in plain words, on the Mac or on your phone.
- Files, Terminal, Mac apps and Chrome, each with its own switch per agent.
- Agents on the web come in through your own address.
- Opened from Downloads, MacBridge moves itself into Applications, or replaces an older version there.

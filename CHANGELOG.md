# Changelog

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

# Where MacBridge stands

**Version** 1.0.1. **Updated** 22-12-2026.

## Tested
- 43 test groups on macOS 27.3, 15 and 26 (the last two on GitHub's own Macs, after every change), with over 30 break-in attempts on a pretend Mac and eleven ways to fake a yes from a phone.
- In daily use on a MacBook Air M4: agents in Codex, Claude, ChatGPT, Grok and Cursor; risky requests answered by Touch ID; reading, searching, writing, deleting and commands through the real door.
- Saying yes from a real iPhone: joined from the Home Screen, buzzed, and allowed with Face ID.
- The real download on macOS 27.3: Open Anyway, then replacing 0.9.0 with 1.0.0. The team, approvals, address and phone stayed.
- Using a Mac app's buttons in the background, without taking the owner's focus.

## Not tested yet
- The windows, Touch ID and using apps on macOS 15 and 26. Only the engine is tested there.
- Antigravity and Claude Code connecting for real.
- Reading pages in Chrome. It needs View, Developer, "Allow JavaScript from Apple Events", once in each Chrome profile. MacBridge can't tell Chrome profiles apart.
- Android phones.
- Typing through a pop-up, and Chrome opening in the background, outside the tests.

## Next
- A separate app for several agents using the screen at once. A Chrome extension belongs there: it reads pages without opening Chrome to other apps, and keeps to one profile.

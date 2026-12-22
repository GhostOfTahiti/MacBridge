# For agents working on MacBridge

Read `README.md` for what it is and `HANDOVER.md` for where it stands.

- Swift only, no packages (`relay/worker.js` is the one exception). Every line must earn its place. If a rule can be enforced by macOS, don't write a pattern for it.
- MacBridge ships empty: no agents, photos, folders or address. Nothing personal in the code: names, photos, folders and rules live in `~/Library/Application Support/MacBridge`.
- **Tightening is free, loosening needs a finger.** Anything that gives an agent more goes through `Desk.loosen` or `Gate.ask`.
- If something can't be read or checked, it stays shut.
- Facts in a request come from MacBridge. An agent's own words are shown as its own words.
- Text in the app is for people who don't code: short, plain, no jargon.
- A change to `Places`, `Wall`, `Keep`, `Identity`, `Gate`, `Outside` or `relay` needs a test that tries to break it.
- Build output goes in `$MACBRIDGE_BUILD`, never in the project. Take pictures with `MacBridge demo <page> <file.png>` before and after a change you can see.
- Commit as the owner, small and clear. Don't push or publish without the owner's yes.

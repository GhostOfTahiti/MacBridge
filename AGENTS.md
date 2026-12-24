# For agents working on MacBridge

Read `README.md` for what it is and `HANDOVER.md` for where it stands.

- Swift only, no packages (`relay/worker.js` is the one exception). Every line must earn its place. If a rule can be enforced by macOS, don't write a pattern for it.
- MacBridge ships empty: no agents, photos, folders or address. Nothing personal in the code: names, photos, folders and rules live in `~/Library/Application Support/MacBridge`.
- **Tightening is free, loosening needs a finger.** Anything that gives an agent more goes through `Desk.loosen` or `Gate.ask`.
- If something can't be read or checked, it stays shut.
- Facts in a request come from MacBridge. An agent's own words are shown as its own words.
- **The design is locked at 1.1.0.** An update changes how MacBridge works, never how it looks: no new sizes, places, colours, fonts or lines on a screen. The gate, the moon, the water, the Touch ID card and the purple never change. Only the owner unlocks the rest, by asking for that change. If a fix can't be made without touching the look, stop and ask first. Compare every page with its 1.1.0 picture before a release.
- **Not every remark is an update.** Collect small things in a list. Build when the owner asks, publish only when the owner says publish, and only after the owner saw a picture of every changed screen and used it on their own Mac.
- Never take a feature away that an earlier version added.
- Text in the app is for people who don't code: short, plain, no jargon.
- A change to `Places`, `Wall`, `Keep`, `Identity`, `Gate`, `Outside` or `relay` needs a test that tries to break it. A mistake that was found becomes a rule in `Tests/BridgeTests/Rules.swift` that makes up its own cases, not one example. A failed one prints its seed: `MACBRIDGE_SEED=<seed>` plays it again, `MACBRIDGE_ROUNDS=20` looks longer.
- If the wall or the way a yes is counted changes, run `Tests/proofs.py` again. Its first lines say how.
- No test may wait for a time to pass. Use the pretend clock, or wait until something is so.
- Working on MacBridge needs the group Developers and one yes from the owner, or the trump card for an hour. Start with the tool `workshop`: `status` says how it's set up and what was refused, `history` and `crashes` say what happened. `change` asks for new settings, and only the owner's finger and face together make them real. Nothing in `workshop` may ever show a key, and nothing else in it may let an agent do more.
- Build output goes in `$MACBRIDGE_BUILD`, never in the project. Take pictures with `MacBridge demo <page> <file.png>` before and after a change you can see.
- Commit as the owner, small and clear. Don't push or publish without the owner's yes.

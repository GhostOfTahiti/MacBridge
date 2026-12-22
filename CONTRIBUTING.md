# Helping with MacBridge

Thanks for looking. Small, clear changes are the easiest to accept.

## Something doesn't work
Open an issue with your macOS version, the AI app, what you did and what happened. Leave out names, addresses and file names you want to keep private.

A way around the gate is different. Please report it privately, see [SECURITY.md](SECURITY.md).

## Changing the code
1. Run `scripts/build.sh test` before you start, so you know it works on your Mac.
2. Make one change. No outside packages, and nothing personal in the code.
3. If you touch `Places`, `Wall`, `Keep`, `Identity`, `Gate`, `Outside`, `Phone` or `relay`, add a test that tries to break it.
4. If people can see the change, add a picture from before and after. `MacBridge demo <page>` shows the app with made-up agents.
5. Open a pull request and say what it does for the person using MacBridge.

[AGENTS.md](AGENTS.md) holds the short list of rules the code follows. The most important one: making the gate tighter is free, making it looser needs a finger.

# Reporting a weak spot

MacBridge stands between AI agents and somebody's Mac, so a way around it matters.

Please don't open a public issue. On this repository, open **Security** and press **Report a vulnerability**. Only the maintainer can read it. Say what you did, what you expected and what happened. A small example helps most.

The newest version gets fixes.

## What counts

- An agent changes, deletes or reads something it shouldn't, without a yes.
- Somebody comes in as an agent they aren't.
- A yes that didn't come from the owner's finger or phone.
- The address lets something through that MacBridge didn't approve.
- A request that says something else than what will happen.

## What's known

These limits are described in the README under "What it can't do": an AI app's own tools don't pass through MacBridge, ordinary documents can be read, and buttons with misleading names in other apps can't be recognised.

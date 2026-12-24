import AppKit
import Bridge

// The same program is the app and the small helper that AI apps start: MacBridge connect Ada
let words = CommandLine.arguments
if words.count > 2, words[1] == "connect" { Connect.run(as: words[2]) }

if words.count == 2, words[1] == "key" { print(Proof.publicKey() ?? "This Mac has no security chip."); exit(0) }     // for scripts/address.sh

if words.count == 3, words[1] == "check" { let v = words[2]; Task.detached { print(await Release.check(v)); exit(0) }; dispatchMain() }     // for trying a release. No `await` in this file: it would keep the app's windows waiting

let app = NSApplication.shared
let isDemo = words.count > 1 && words[1] == "demo"
let delegate = AppDelegate(demo: isDemo ? (words.count > 2 ? words[2] : "gate") : nil, picture: isDemo && words.count > 3 ? words[3] : nil)
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

import Foundation

/// Says what a command does in plain words. No AI and no internet: it's a list of commands that MacBridge knows.
/// It only speaks when it knows every single part, down to each option. Otherwise it says nothing, and the owner sees the command itself.
enum Explain {
    /// `here` tells whether a folder is the one the command runs in, because the request says that already.
    static func say(_ command: String, here: (String) -> Bool = { _ in false }) -> String? {
        guard command.count < 4000, let parts = split(command) else { return nil }
        var steps: [String] = [], at = "", moved = false      // `moved`: the folder may not be the one it says
        for (i, p) in parts.enumerated() {
            guard let first = p.words.first else { return nil }
            // Only at the start, so it's said once. After "cd x ;" the rest also runs when x isn't there, so a short name could mean another file.
            if first == "cd" { guard i == 0, p.words.count == 2, p.file == nil, let n = name(p.words[1]) else { return nil }; at = here(p.words[1]) ? "" : "In \(n): "; moved = parts.count > 1 && parts[1].how != "&&"; continue }
            if p.how == "|" { guard p.file == nil, isFilter(p.words) else { return nil }; continue }
            guard let step = step(p.words, moved: moved) else { return nil }
            if !step.isEmpty { guard p.how != "||" else { return nil }; if steps.last != step { steps.append(step) } }
            if let f = p.file { guard let n = name(f.path), !moved || isWhole(f.path) else { return nil }; steps.append(f.adds ? "adds the result to \(n)" : "puts the result in \(n)") }
        }
        guard !steps.isEmpty, steps.count <= 6 else { return nil }
        let all = steps.count == 1 ? steps[0] : steps.dropLast().joined(separator: ", ") + ", then " + steps.last!
        return all.count > 170 ? nil : at + (at.isEmpty ? all.prefix(1).uppercased() + all.dropFirst() : all) + "."
    }
    private static func isWhole(_ p: String) -> Bool { p.hasPrefix("/") || p.hasPrefix("~") }

    // MARK: Taking it apart

    struct Part: Equatable { var how = "", words: [String] = []; var file: File? }
    struct File: Equatable { var path: String, adds: Bool }

    /// The commands one after another, or nil when there's anything in it that could turn into something else: a variable, a command inside a command, a loop.
    static func split(_ s: String) -> [Part]? {
        var out: [Part] = [], now = Part(), word = "", has = false, bare = true, into: String?       // `into`: the arrow that waits for its file. `bare`: nothing in the word was in quotes
        let c = Array(s); var i = 0
        func end() -> Bool {
            guard has else { return true }
            defer { word = ""; has = false; bare = true }
            if let arrow = into {
                into = nil
                if word == "/dev/null" { return true }
                guard now.file == nil, !arrow.hasPrefix("2"), !arrow.hasPrefix("&") else { return false }
                now.file = File(path: word, adds: arrow.hasSuffix(">>")); return true
            }
            now.words.append(word); return true
        }
        func close(_ how: String) -> Bool {
            guard end(), into == nil else { return false }
            if now.words.isEmpty { return now.file == nil && (how == "\n" || how.isEmpty && ["", ";"].contains(now.how)) }      // an empty line, or a line that goes on after "&&"
            out.append(now); now = Part(how: how == "\n" ? ";" : how); return true
        }
        while i < c.count {
            let x = c[i], next = i + 1 < c.count ? c[i + 1] : " "
            switch x {
            case "'":
                guard let e = c[(i + 1)...].firstIndex(of: "'") else { return nil }
                guard has || c[i + 1] != "~" else { return nil }      // in quotes it isn't the home folder
                word += String(c[(i + 1)..<e]); has = true; bare = false; i = e
            case "\"":
                i += 1; let open = i, first = !has; has = true; bare = false
                while i < c.count, c[i] != "\"" {
                    if i == open, first { if c[i] == "~" { return nil }; if String(c[i...].prefix(6)) == "$HOME/" { word = "~"; i += 5; continue } }
                    if c[i] == "$" || c[i] == "`" { return nil }
                    if c[i] == "\\" { i += 1; guard i < c.count, "\"\\$`".contains(c[i]) else { return nil } }
                    word.append(c[i]); i += 1
                }
                guard i < c.count else { return nil }
            case "\\":
                if next == "\n" { i += 1 } else { guard i + 1 < c.count, " '\"\\".contains(next) else { return nil }; word.append(next); has = true; bare = false; i += 1 }
            case "$":
                guard String(c[i...].prefix(5)) == "$HOME", !has, i + 5 >= c.count || "/ \t\n;&|".contains(c[i + 5]) else { return nil }
                word += "~"; has = true; i += 4
            case "`", "(", ")", "{", "}", "[", "]", "<", "!", "^": return nil
            case "=" where word.isEmpty: return nil
            case "~" where has ? word.last != "/" : !"/ \t\n;&|>".contains(next): return nil       // ~name is somebody else's home folder
            case "#" where !has: while i + 1 < c.count, c[i + 1] != "\n" { i += 1 }
            case " ", "\t": guard end() else { return nil }
            case "\n": guard close("\n") else { return nil }
            case ";": guard !";&|".contains(next), close(";") else { return nil }
            case "|": if next == "|" { guard close("||") else { return nil }; i += 1 } else { guard next != "&", close("|") else { return nil } }
            case "&", ">":
                // A number right before an arrow says what goes there: 1 is what a command says, 2 its complaints. Any other number, or one after another arrow, is too odd.
                let number = has && bare && word.count == 1 && word.first!.isNumber && (x == ">" || next == ">")
                if number, x == "&" || into != nil || word != "1" && word != "2" { return nil }
                if x == ">" {
                    if number {
                        let n = word; word = ""; has = false
                        if next == "&" {
                            guard i + 2 < c.count, "12".contains(c[i + 2]) else { return nil }
                            let rest = c[(i + 3)...]
                            // zsh accepts 2>&1&& but rejects an adjacent 2>&1&> redirect.
                            if let first = rest.first, !" \t\n;|".contains(first), !rest.starts(with: "&&") { return nil }
                            i += 2; break
                        }
                        into = n == "2" ? "2>" : ">"
                    }
                    else { guard end(), into == nil else { return nil }; into = ">" }
                    if next == ">" { into! += ">"; i += 1 }
                }
                else if next == "&" { guard close("&&") else { return nil }; i += 1 }
                else if next == ">" { guard end(), into == nil else { return nil }; into = "&>"; i += 1 }
                else { return nil }
            default: guard x.isASCII || x.isLetter else { return nil }; guard !x.isNewline, x.asciiValue.map({ $0 >= 32 }) ?? true else { return nil }; word.append(x); has = true
            }
            i += 1
        }
        guard close(""), !out.isEmpty else { return nil }
        return out
    }

    /// The app, when all that a command does is open it: `open -a Notes`, `open /Applications/Notes.app`, or the same by script.
    static func opens(_ command: String) -> String? {
        guard let parts = split(command.trimmingCharacters(in: .whitespacesAndNewlines)), parts.count == 1, parts[0].file == nil else { return nil }; var w = parts[0].words
        if w.count == 3, w[0] == "osascript", w[1] == "-e", let m = w[2].wholeMatch(of: /(?:tell (?:application|app) "([^"\/]+)" to (?:activate|launch|open|run)|activate (?:application|app) "([^"\/]+)")/.ignoresCase()) { return String(m.1 ?? m.2 ?? "") }
        guard ["open", "/usr/bin/open"].contains(w.removeFirst()) else { return nil }; w.removeAll { ["-g", "-F", "-n"].contains($0) }
        let named = w.count == 2 && w[0] == "-a"; guard named || w.count == 1, var app = w.last, !app.hasPrefix("-") else { return nil }
        for f in ["/Applications/", "/System/Applications/", "/System/Applications/Utilities/", "~/Applications/"] where app.hasPrefix(f) && app.hasSuffix(".app") { app = String(app.dropFirst(f.count)); if !app.contains("/") { return String(app.dropLast(4)) } }
        return named && !app.contains("/") ? app.hasSuffix(".app") ? String(app.dropLast(4)) : app : nil
    }

    // MARK: What each one does

    /// A file or folder, as typed. Nil when it's too long or odd to be read properly.
    private static func name(_ p: String) -> String? {
        guard !p.isEmpty, p.count <= 70, !p.hasPrefix("-"), Plain.shown(p) == p, !p.contains("\n") else { return nil }
        return ["/": "the whole disk", "~": "your home folder", "~/": "your home folder", ".": "this folder", "./": "this folder", "..": "the folder above", "*": "everything here", "./*": "everything here"][p] ?? p
    }
    private static func names(_ p: [String]) -> String? {
        let n = p.compactMap(name); guard !n.isEmpty, n.count == p.count, n.count <= 3 else { return nil }
        return n.count == 1 ? n[0] : n.dropLast().joined(separator: ", ") + " and " + n.last!
    }
    private static func quote(_ s: String) -> String { "“\(Plain.clean(s, 50))”" }

    /// The words without options, or nil when there's an option that isn't on the list. `with`: options that take the next word.
    private static func plain(_ w: ArraySlice<String>, _ known: Set<String>, with: Set<String> = []) -> (rest: [String], on: [String: String])? {
        var rest: [String] = [], on: [String: String] = [:], i = w.startIndex
        while i < w.endIndex {
            let x = w[i]
            if x.hasPrefix("-"), x.count > 1 {
                if known.contains(x) { on[x] = "" }
                else if with.contains(x) { guard i + 1 < w.endIndex else { return nil }; i += 1; on[x] = w[i] }
                else if let e = x.firstIndex(of: "="), with.contains(String(x[..<e])) { on[String(x[..<e])] = String(x[x.index(after: e)...]) }
                else if !x.hasPrefix("--"), x.count > 2, x.dropFirst().allSatisfy({ known.contains("-\($0)") }) { x.dropFirst().forEach { on["-\($0)"] = "" } }
                else { return nil }
            } else { rest.append(x) }
            i += 1
        }
        return (rest, on)
    }

    /// Tools that only choose or shorten what's shown, when they get no file of their own: options, options with a value, and how many words they take.
    private static let filters: [String: (Set<String>, Set<String>, Int)] = ["cat": ([], [], 0), "head": ([], ["-n", "-c"], 0), "tail": ([], ["-n", "-c"], 0), "wc": (["-l", "-w", "-c", "-m"], [], 0), "sort": (["-n", "-r", "-u", "-h", "-f", "-V"], ["-k", "-t"], 0),
        "grep": (["-i", "-v", "-c", "-n", "-E", "-F", "-o", "-w", "-x", "-q", "-h", "-a"], ["-A", "-B", "-C", "-m"], 1), "cut": ([], ["-d", "-f", "-c"], 0), "tr": (["-d", "-s", "-c"], [], 2)]
    private static func isFilter(_ w: [String]) -> Bool {
        guard let (known, with, most) = filters[w[0]], let (rest, _) = plain(w.dropFirst().filter { Int($0.dropFirst()) == nil || !$0.hasPrefix("-") }[...], known, with: with) else { return false }
        return rest.count <= most
    }

    /// One command a line, or a few that do the same: their words | options | options with a value | how many things | what it does. $1 and $2 are the things, $* all of them.
    /// A "!" after the number: the things have to be written in full once the folder isn't sure. A ":" in a thing sends it somewhere else, so then nothing is said.
    private static let known: [String: (options: Set<String>, with: Set<String>, few: Int, most: Int, sure: Bool, say: String)] = {
        var out: [String: (Set<String>, Set<String>, Int, Int, Bool, String)] = [:]
        for l in """
            mkdir|-p||1-3|makes the folder $*
            touch|||1-3|makes the file $*
            cp|-R -r -a -p -c -n||2-2!|copies $1 to $2
            ditto|||2-2!|copies $1 to $2
            mv|-n||2-2!|moves $1 to $2
            rm|-r -R -f||1-3!|deletes $* for good
            rmdir|||1-3!|deletes $* for good
            zip|-q -r -y||2-99|packs files into $1
            killall,pkill|||1-1|closes $1 by force
            defaults read|||0-9|reads a setting
            defaults write|-bool -int -float -string||3-4|changes the setting $2 of $1
            defaults delete|||2-2|removes the setting $2 of $1
            brew list,brew info,brew search|||0-3|looks at what's installed
            brew update|--quiet -q||0-0|refreshes the list of apps
            brew install,brew reinstall|--cask --quiet -q||1-3|installs $* for your whole Mac
            brew upgrade|--cask --quiet -q||1-3|updates $* for your whole Mac
            brew uninstall|--cask --quiet -q||1-3|removes $* for your whole Mac
            npm publish,pnpm publish,yarn publish|||0-0|puts this package online for everyone
            npm test,pnpm test,yarn test|||0-0|tests the project
            npm ci|--no-audit --no-fund --silent||0-0|gets what the project needs
            swift build|--quiet|-c --scratch-path --cache-path|0-0|builds the project
            swift test|--quiet|-c --scratch-path --cache-path|0-0|tests the project
            git status,git rev-parse,git describe,git diff|-s --short -b --branch --porcelain --abbrev-ref --show-toplevel --tags --always --long --stat --cached --staged --name-only||0-9|looks at the project's versions
            git log,git show|--oneline --stat --graph --all --name-only -p -1 -2 -3 -5 -10|-n --format --pretty --since|0-9|looks at the project's versions
            git remote,git branch|-v -a -vv --list||0-0|looks at the project's versions
            git add|-A --all -u||0-99|picks the changes
            git pull|--rebase --ff-only -q --quiet||0-2|gets the newest code from GitHub
            git fetch|-q --quiet --tags --all --prune||0-2|looks for newer code on GitHub
            git switch|-c -q||1-1|switches to $1
            git merge|--ff-only --no-ff --no-edit||1-1|brings in $1
            git clean|-f -d -x||0-0|deletes files that aren't part of the project
            gh auth status,gh repo list,gh repo view,gh release list,gh release view,gh run list,gh run view,gh run watch,gh pr list,gh pr view,gh pr status,gh pr checks,gh issue list,gh issue view|--log --log-failed --exit-status --comments --watch|--repo -R -L --limit|0-1|looks at GitHub
            gh run rerun|--failed|--repo -R|0-1|runs the tests on GitHub again
            gh repo delete|--yes||1-1|deletes the whole project $1 on GitHub
            gh release delete|--yes -y --cleanup-tag|--repo -R|1-1|deletes version $1 on GitHub
            gh pr create|--fill --draft|--title -t --body -b --base --head|0-0|proposes the changes on GitHub
            """.split(separator: "\n") {
            let p = l.split(separator: "|", omittingEmptySubsequences: false).map(String.init), n = p[3].replacingOccurrences(of: "!", with: "").split(separator: "-").compactMap { Int($0) }
            for c in p[0].split(separator: ",") { out[String(c)] = (Set(p[1].split(separator: " ").map(String.init)), Set(p[2].split(separator: " ").map(String.init)), n[0], n[1], p[3].hasSuffix("!"), p[4]) }
        }
        return out
    }()

    /// One command. Empty when it's nothing worth telling, nil when MacBridge doesn't know it.
    private static func step(_ words: [String], moved: Bool) -> String? {
        var words = words, at = ""
        if words.count > 3, words[0] == "git", words[1] == "-C" { guard let n = name(words[2]) else { return nil }; at = ", in \(n)"; words.removeSubrange(1...2) }      // another folder than the one it seems to be in
        guard let say = one(words, moved: moved) else { return nil }
        return say.isEmpty ? say : say + at
    }
    private static func one(_ words: [String], moved: Bool) -> String? {
        let tool = words[0], w = words.dropFirst(), sub = w.first ?? "", r = w.dropFirst()
        if tool.contains("/") { return script(tool, w) }
        for n in [3, 2, 1] where words.count >= n {
            guard let k = known[words[..<n].joined(separator: " ")] else { continue }
            guard let (rest, _) = plain(words[n...], k.options, with: k.with), rest.count >= k.few, rest.count <= k.most, !k.sure || !moved || rest.allSatisfy(isWhole), tool != "git" || !rest.contains(where: { $0.contains(":") }) else { return nil }
            var say = k.say; if say.contains("$*") { guard let all = names(rest) else { return nil }; say = say.replacingOccurrences(of: "$*", with: all) }
            for (i, x) in rest.prefix(2).enumerated() where say.contains("$\(i + 1)") { guard let n = name(x) else { return nil }; say = say.replacingOccurrences(of: "$\(i + 1)", with: n) }
            return say
        }
        switch (tool, sub) {
        case ("echo", _), ("print", _), ("printf", _), ("pwd", _), ("date", _), ("true", _), ("whoami", _), ("which", _), ("sw_vers", _), ("exit", _), ("sleep", _): return ""
        case ("set", _): return w.allSatisfy { ["-e", "-u", "-eu", "-euo", "-o", "pipefail"].contains($0) } ? "" : nil
        case ("ls", _), ("du", _), ("df", _), ("stat", _), ("file", _): return "reads a few files"
        case ("cat", _), ("head", _), ("tail", _), ("wc", _):
            guard let f = filters[tool], let (files, _) = plain(w.filter { Int($0.dropFirst()) == nil || !$0.hasPrefix("-") }[...], f.0, with: f.1) else { return nil }
            return files.isEmpty ? "reads a few files" : names(files).map { "reads \($0)" }
        case ("zsh", _), ("bash", _), ("sh", _), ("python3", _), ("python", _), ("node", _), ("ruby", _): return sub.isEmpty || sub.hasPrefix("-") ? nil : script(sub, r)
        case ("chmod", "+x"): return w.count == 2 ? name(w.last!).map { "lets \($0) run as a program" } : nil
        case ("unzip", _):
            guard let (x, on) = plain(w, ["-q", "-o"], with: ["-d"]), x.count == 1, let n = name(x[0]), on["-d"].map({ name($0) != nil }) ?? true else { return nil }; return "unpacks \(n)" + (on["-d"].map { " into \($0)" } ?? "")
        case ("open", _):
            guard let (x, on) = plain(w, ["-g", "-n"], with: ["-a"]) else { return nil }
            guard let a = on["-a"] else { return names(x).map { "opens \($0)" } }
            guard let n = name(a), x.count <= 1, x.allSatisfy({ name($0) != nil }) else { return nil }; return "opens \(x.first.map { $0 + " with " } ?? "")\(n)"
        case ("curl", _):
            guard let (x, on) = plain(w, ["-f", "-s", "-S", "-L", "-O", "--fail", "--silent", "--location"], with: ["-o", "--output", "-m"]), x.count == 1, let u = URL(string: x[0]), ["https", "http"].contains(u.scheme), let h = u.host() else { return nil }
            guard let to = on["-o"] ?? on["--output"] ?? (on["-O"] != nil ? u.lastPathComponent : nil) else { return "reads a page on \(h)" }
            return to == "/dev/null" ? "checks \(h)" : name(to).map { "downloads \($0) from \(h)" }
        case ("npm", "run"), ("pnpm", "run"), ("yarn", "run"): return w.count == 2 ? name(w.last!).map { "runs the project's own step \(quote($0))" } : nil
        case ("npm", "install"), ("npm", "i"), ("npm", "add"), ("pnpm", "install"), ("pnpm", "i"), ("pnpm", "add"), ("yarn", "install"), ("yarn", "add"):
            guard let (x, on) = plain(r, ["-g", "--global", "-D", "--save-dev", "--no-audit", "--no-fund", "--silent"]) else { return nil }
            return x.isEmpty ? "gets what the project needs" : names(x).map { on["-g"] != nil || on["--global"] != nil ? "installs \($0) for your whole Mac" : "adds \($0) to the project" }
        case ("codesign", _):
            guard let (x, on) = plain(w, ["--verify", "--strict", "--deep", "-d", "-v", "-vv", "--display"]), on["--verify"] != nil || on["-d"] != nil || on["--display"] != nil else { return nil }; return names(x).map { "checks who made \($0)" }
        case ("git", "commit"):
            // "-am" and "-qm", with the message after it.
            guard let (x, on) = plain(r, ["-a", "-q", "--quiet", "--amend", "--no-edit"], with: ["-m", "--message"]) ?? (["-am", "-qm", "-aqm", "-qam"].contains(r.first) && r.count == 2 ? ([], ["-m": r.last!]) : nil), x.isEmpty else { return nil }
            return on["--amend"] != nil ? "changes the last version" : (on["-m"] ?? on["--message"]).map { "saves a version called \(quote($0.components(separatedBy: "\n")[0]))" }
        case ("git", "push"):
            guard let (x, on) = plain(r, ["-u", "--set-upstream", "-q", "--quiet", "--tags", "--follow-tags", "-f", "--force", "--force-with-lease", "--delete", "-d"]), x.count <= 4, x.first ?? "origin" == "origin", x.dropFirst().allSatisfy({ name($0) != nil }) else { return nil }
            let what = Array(x.dropFirst()), gone = on["--delete"] != nil || on["-d"] != nil ? what : what.filter { $0.hasPrefix(":") }.map { String($0.dropFirst()) }
            if !gone.isEmpty || on["--delete"] != nil || on["-d"] != nil { return gone.count == what.count ? names(gone).map { "deletes \($0) on GitHub" } : nil }
            return on["-f"] != nil || on["--force"] != nil || on["--force-with-lease"] != nil || what.contains { $0.hasPrefix("+") } ? "replaces the history on GitHub" : "sends the code to GitHub"
        case ("git", "clone"):
            guard let (x, _) = plain(r, ["-q", "--quiet"], with: ["--depth", "--branch", "-b"]), let f = x.first, x.count <= 2, let u = URL(string: f), u.scheme == "https", let h = u.host(), x.count == 1 || name(x[1]) != nil else { return nil }
            return "gets a copy of \(u.path().split(separator: "/").joined(separator: "/")) from \(h)"
        case ("git", "tag"):
            guard let (x, on) = plain(r, ["-a", "-d", "-l", "-f"], with: ["-m"]), x.count <= 2 else { return nil }
            if x.isEmpty || on["-l"] != nil { return "looks at the project's versions" }
            return name(x[0]).map { on["-d"] != nil ? "takes away the mark \($0)" : "marks this version as \($0)" }
        case ("git", "checkout"):      // without -b it could just as well be a file, and then it throws your changes to it away
            guard let (x, on) = plain(r, ["-b", "-q"]), on["-b"] != nil, x.count == 1 else { return nil }; return name(x[0]).map { "switches to \($0)" }
        case ("git", "reset"): guard let (x, on) = plain(r, ["--hard", "-q"]), x.count <= 1, x.allSatisfy({ name($0) != nil }), on["--hard"] != nil else { return nil }; return "throws away changes that aren't saved" + (x.first.map { $0 == "HEAD" ? "" : ", back to \($0)" } ?? "")
        case ("gh", "release"):
            guard ["create", "upload"].contains(r.first), let (x, on) = plain(r.dropFirst(), ["--draft", "-d", "--latest", "--prerelease", "-p", "--clobber", "--verify-tag", "--generate-notes"], with: ["--title", "-t", "--notes", "-n", "--notes-file", "-F", "--repo", "-R", "--target"]), let tag = x.first, let n = name(tag), x.count <= 4 else { return nil }
            let files = x.dropFirst().map { (($0.split(separator: "#").first.map(String.init) ?? $0) as NSString).lastPathComponent }, to = "version \(n)" + ((on["--repo"] ?? on["-R"]).map { " of \($0)" } ?? "") + " on GitHub"
            if r.first == "upload" { return names(files).map { "adds \($0) to \(to)" } }
            let how = on["--draft"] != nil || on["-d"] != nil ? "prepares" : "publishes"; return files.isEmpty ? "\(how) \(to)" : names(files).map { "\(how) \(to), with \($0)" }
        case ("gh", "repo"):
            guard r.first == "create", let (x, on) = plain(r.dropFirst(), ["--public", "--private", "--push"], with: ["--source", "--description", "-d", "--remote"]), x.count == 1, on["--public"] != nil || on["--private"] != nil else { return nil }
            return name(x[0]).map { "makes a \(on["--public"] != nil ? "public" : "private") project called \($0) on GitHub" }
        default: return nil
        }
    }

    /// A file with commands of its own. What's inside it isn't known, so this only says that it runs, and from where.
    private static func script(_ f: String, _ more: ArraySlice<String>) -> String? {
        guard let n = name(f), more.count <= 6, more.allSatisfy({ $0.count <= 60 && Plain.shown($0) == $0 }) else { return nil }
        return "runs \(n)" + (more.isEmpty ? "" : " with \(quote(more.joined(separator: " ")))")
    }
}

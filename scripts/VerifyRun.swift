import Foundation

struct Run: Decodable {
    let head_sha, head_branch, event, status, conclusion, path: String
    let repository, head_repository: Repo
    struct Repo: Decodable { let full_name: String }

    func accepts(_ commit: String) -> Bool {
        repository.full_name == "GhostOfTahiti/MacBridge" && head_repository.full_name == repository.full_name &&
        path == ".github/workflows/tests.yml" && event == "workflow_dispatch" && head_branch == "main" &&
        head_sha == commit && status == "completed" && conclusion == "success"
    }
}

guard CommandLine.arguments.count == 2,
      let run = try? JSONDecoder().decode(Run.self, from: FileHandle.standardInput.readDataToEndOfFile()),
      run.accepts(CommandLine.arguments[1]) else {
    fputs("This commit needs a successful manual Tests run on main.\n", stderr)
    exit(1)
}

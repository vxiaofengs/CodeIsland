//
//  HighRiskCommand.swift
//  CodeIslandCore
//
//  Created by huangxiaofeng on 2026/09/03.
//

import Foundation

/// The carve-out for session-wide "always allow".
///
/// Once a session is trusted for the rest of its life, CodeIsland answers its
/// approvals itself and the user stops seeing cards — which is the point, and
/// also the risk. These are the operations that keep asking anyway: the ones
/// whose damage is immediate and cannot be undone by re-running something.
///
/// Deliberately conservative in scope, not in matching: it is a keyword list,
/// so an obfuscated command (a variable holding "rm -rf", a base64 pipe) will
/// pass. Session-wide allow is a convenience for a session you are supervising,
/// never a sandbox.
public enum HighRiskCommand {
    /// Only Bash carries a command string worth screening; the other tools edit
    /// files inside the project the agent was already trusted with.
    public static func isHighRisk(toolName: String?, toolInput: [String: Any]?) -> Bool {
        guard let toolName, toolName == "Bash" || toolName == "bash" else { return false }
        guard let command = toolInput?["command"] as? String else { return false }
        return isHighRisk(command: command)
    }

    public static func isHighRisk(command: String) -> Bool {
        let normalized = command.lowercased()

        // Elevation: whatever follows runs outside the user's own blast radius.
        if containsWord(normalized, "sudo") || containsWord(normalized, "doas") { return true }

        // Recursive force delete of something whole: the disk, the home folder
        // or a folder straight under it, a system folder, the working folder.
        // Deleting a file or folder inside a project is the agent's work.
        if deletesSomethingWhole(normalized) { return true }

        // Whole-disk and filesystem writes.
        for token in ["mkfs", "diskutil erase", "newfs_", "fdisk"] where normalized.contains(token) {
            return true
        }
        if containsWord(normalized, "dd"), normalized.contains("of=") { return true }
        if normalized.contains("> /dev/disk") || normalized.contains("of=/dev/") { return true }

        // Git operations that discard work or rewrite what others have pulled.
        if normalized.contains("git push") && (hasFlag(normalized, "f") || normalized.contains("--force")) {
            return true
        }
        if normalized.contains("git reset") && normalized.contains("--hard") { return true }
        if normalized.contains("git clean"), hasFlag(normalized, "f") { return true }

        // Piping a download straight into a shell.
        if normalized.contains("curl") || normalized.contains("wget") {
            for shell in ["| sh", "|sh", "| bash", "|bash", "| zsh", "|zsh"] where normalized.contains(shell) {
                return true
            }
        }

        // Permission changes on system locations, or the blanket 777.
        if containsWord(normalized, "chmod") || containsWord(normalized, "chown") {
            if normalized.contains("777") { return true }
            for path in [" /system", " /usr", " /etc", " /library", " /bin", " /var"]
            where normalized.contains(path) {
                return true
            }
        }

        // Fork bomb.
        if normalized.replacingOccurrences(of: " ", with: "").contains(":(){") { return true }

        return false
    }

    /// Whole-word match, so `format` never reads as `mkfs` and a path segment
    /// named "sudoku" never reads as `sudo`.
    private static func containsWord(_ text: String, _ word: String) -> Bool {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" })
            .contains { $0 == Substring(word) }
    }

    // MARK: - rm

    /// Whether any `rm` in `command` is recursive and forced, in any flag
    /// order (`-rf`, `-fr`, `-r -f`, `--recursive --force`), and names a
    /// target that is something whole. A target only known at run time — a
    /// variable such as `"$p"`, a list piped into `xargs rm -rf` — cannot be
    /// judged here and is let through: the carve-out catches the deletes a
    /// glance at the command shows to be catastrophic, not every delete.
    static func deletesSomethingWhole(_ command: String) -> Bool {
        for invocation in rmInvocations(in: command) {
            let flags = invocation.filter { $0.hasPrefix("-") }
            let recursive = flags.contains { flag in
                flag == "--recursive" || (!flag.hasPrefix("--") && (flag.contains("r") || flag.contains("R")))
            }
            let forced = flags.contains { flag in
                flag == "--force" || (!flag.hasPrefix("--") && flag.contains("f"))
            }
            guard recursive, forced else { continue }
            if invocation.contains(where: { !$0.hasPrefix("-") && isWholeTarget($0) }) { return true }
        }
        return false
    }

    /// Each `rm`'s arguments, from a rough shell split: quotes are dropped
    /// from words, and `;`, `&`, `|`, newlines, parentheses and backticks end
    /// a command. Good enough to read targets written in the command itself.
    private static func rmInvocations(in command: String) -> [[String]] {
        var commands: [[String]] = []
        var words: [String] = []
        var word = ""
        var quote: Character?
        func endWord() {
            if !word.isEmpty { words.append(word) }
            word = ""
        }
        func endCommand() {
            endWord()
            if !words.isEmpty { commands.append(words) }
            words = []
        }
        for character in command {
            if let open = quote {
                if character == open { quote = nil } else { word.append(character) }
                continue
            }
            switch character {
            case "\"", "'": quote = character
            case " ", "\t": endWord()
            case ";", "&", "|", "\n", "(", ")", "`": endCommand()
            default: word.append(character)
            }
        }
        endCommand()
        return commands.compactMap { words in
            guard let index = words.firstIndex(where: { $0 == "rm" || $0.hasSuffix("/rm") }) else { return nil }
            return Array(words[(index + 1)...])
        }
    }

    /// Top-level folders whose contents are the system, not the user's work.
    private static let systemFolders: Set<String> = [
        "system", "usr", "etc", "library", "bin", "sbin", "var", "private",
        "applications", "opt", "cores", "volumes",
    ]

    /// A target that is the whole of something (`command` is lowercased).
    private static func isWholeTarget(_ raw: String) -> Bool {
        var target = raw
        while target.count > 1, target.hasSuffix("/") { target.removeLast() }
        // Everything in a folder is the folder.
        if target.hasSuffix("/*") { target = String(target.dropLast(2)); if target.isEmpty { target = "/" } }
        if ["*", ".", "..", "./", "../", ".*", "~"].contains(target) { return true }

        // The home folder, and any folder straight under it.
        for home in ["~", "$home", "${home}"] {
            if target == home { return true }
            if target.hasPrefix(home + "/") {
                return target.dropFirst(home.count + 1).split(separator: "/").count <= 1
            }
        }

        guard target.hasPrefix("/") else { return false }
        let parts = target.split(separator: "/").map(String.init)
        guard let top = parts.first else { return true } // "/"
        if parts.count == 1 { return true }               // "/foo"
        // Scratch space, under /private and /var on macOS.
        let path = "/" + parts.joined(separator: "/")
        if path.hasPrefix("/private/tmp/") { return false }
        for root in ["/private/var/folders/", "/var/folders/"] where path.hasPrefix(root) {
            // Below the per-user temporary roots ($TMPDIR is /var/folders/xx/…/T).
            return path.dropFirst(root.count).split(separator: "/").count <= 1
        }
        if systemFolders.contains(top) { return true }
        // /Users/<name> and the folders straight under it.
        if top == "users" { return parts.count <= 3 }
        return false
    }

    /// Whether a short flag is set, in any grouping: `-rf`, `-fr`, `-r -f`.
    private static func hasFlag(_ text: String, _ flag: Character) -> Bool {
        for token in text.split(separator: " ") where token.hasPrefix("-") && !token.hasPrefix("--") {
            if token.dropFirst().contains(flag) { return true }
        }
        return false
    }
}

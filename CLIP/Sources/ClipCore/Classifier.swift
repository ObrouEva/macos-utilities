import Foundation

/// Decides how something is shown. It never changes what is kept.
public enum Classifier {
    public static func isLink(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.utf8.count < 8192, t.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return false }
        return t.range(of: "^(https?|ftp|sftp|ssh|smb|git|file|vscode|obsidian|notion)://[^/\\s]*[^\\s]|^mailto:\\S+@|^www\\.[^\\s.]+\\.[^\\s]+", options: [.regularExpression, .caseInsensitive]) != nil
    }

    public static func kind(of text: String) -> Kind {
        if isLink(text) { return .link }
        return isCode(text) ? .code : .text
    }

    private static let commands: Set<String> = Set("""
        sudo git ssh scp sftp rsync curl wget cd ls cat grep egrep rg sed awk find chmod chown mkdir rm cp mv ln tar zip unzip gzip brew apt apt-get dnf yum \
        pip pip3 python python3 node npm npx yarn pnpm cargo rustc swift swiftc xcodebuild go make cmake gcc clang docker docker-compose podman kubectl helm \
        terraform ansible ansible-playbook aws az gcloud nmap ping traceroute tcpdump tshark netstat ss ip ifconfig dig nslookup host whois openssl nc netcat \
        systemctl journalctl iptables ufw nft arp route export echo source vim nano tail head less ps kill launchctl defaults diskutil hashcat hydra gobuster \
        ffuf sqlmap msfconsole mysql psql sqlite3 redis-cli vagrant
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static let strong = regex(#"^\s*(#!/|#include\s*[<"]|import\s+[\w.{*]+(\s+from\s+['"]|\s+as\s+\w+\s*$|;?\s*$)|from\s+[\w.]+\s+import\s|def\s+\w+\s*\(.*:|class\s+\w+.*[:{]\s*$|(export\s+|async\s+|public\s+|private\s+|static\s+|final\s+)*(func|fn|function)\s+\w+.*\(|(const|let|var)\s+\w+(\s*:\s*[^=]+)?\s*=\s*\S|(if|for|while|switch|else if|elif)\b.*(\{|:|then|do)\s*$|resource\s+"\w+"|<\?(php|xml)|</?[a-z][\w-]*(\s+[\w-]+=("|').*)?/?>\s*$|SELECT\s.+\sFROM\s|INSERT\s+INTO\s|CREATE\s+TABLE\s|FROM\s+\S+:\S+$|(interface|router|hostname|vlan|access-list)\s+\S*\d)"#)
    private static let weak = regex(#"([;{}]\s*$|^\s*[}\])]+[;,]?\s*$|=>|->|::|\w+\([^)]*\)\s*[;{]|^\s*(//|/\*|\*/)|^\s*"[\w-]+"\s*:|^\s*[\w-]+:\s*$|^\s*return\b.*;?$|&&|\|\||[!=]=)"#)
    private static func regex(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.anchorsMatchLines]) }

    static func isCode(_ text: String) -> Bool {
        // The beginning says enough.
        let lines = text.prefix(6000).split(whereSeparator: \.isNewline).filter { !Words.isBlank(String($0)) }.prefix(60).map(String.init)
        guard !lines.isEmpty else { return false }
        func hits(_ r: NSRegularExpression) -> Int { lines.filter { r.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }.count }
        let begin = hits(strong)
        if begin > 0 && (lines.count <= 3 || begin * 12 >= lines.count) { return true }
        if hits(weak) * 3 >= lines.count && (lines.count > 1 || lines[0].hasSuffix(";") || lines[0].hasSuffix("{")) { return true }
        return lines.count <= 12 && isCommand(lines[0])
    }

    /// A known command with something that looks like an argument: "find the answer" is a sentence.
    private static func isCommand(_ line: String) -> Bool {
        var words = line.split(separator: " ").map(String.init)
        var prompted = false
        if let first = words.first, ["$", "%", "#", ">"].contains(first) || first.hasSuffix("$") {
            words.removeFirst()
            prompted = first != "#" && first != ">"
        }
        guard let command = words.first else { return false }
        if command.hasPrefix("./") || prompted { return true }
        guard commands.contains(command) else { return false }
        if words.count == 1 { return prompted }
        if ["git", "brew", "npm", "docker", "kubectl", "cargo", "sudo", "terraform", "systemctl", "pip", "pip3"].contains(command) && words.count <= 4 { return true }
        return words.dropFirst().contains { $0.hasPrefix("-") || $0.contains("/") || $0.contains("|") || $0.contains("=") || $0.contains("@") || $0.contains("*") || $0.hasPrefix("$") || $0.hasPrefix("~")
            || $0.range(of: #"^[\w-]+\.[\w.-]*\w$"#, options: .regularExpression) != nil }
    }
}

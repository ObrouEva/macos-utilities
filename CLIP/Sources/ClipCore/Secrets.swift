import Foundation

/// Recognises common forms of credentials. It is a net with holes: a password
/// on its own looks like any other word, and text in a picture is not read.
public enum Secrets {
    private struct Rule {
        let name: String
        /// One of these has to be there before the expression is tried.
        let hints: [String]
        let expression: NSRegularExpression
        /// The group with the value, for rules that also match harmless code.
        let value: Int?
        init(_ name: String, _ hints: [String], _ pattern: String, value: Int? = nil) {
            self.name = name
            self.hints = hints
            self.value = value
            expression = try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        }
    }

    private static let rules = [
        Rule("a private key", ["PRIVATE KEY", "PuTTY-User-Key", "AGE-SECRET-KEY"],
             #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY( BLOCK)?-----|PuTTY-User-Key-File-\d|AGE-SECRET-KEY-1[0-9A-Z]{20,}"#),
        Rule("an access token", ["gh", "glpat-", "xox", "xapp-", "npm_", "pypi-", "hf_", "dckr_pat_", "dop_v1_", "hvs.", "tskey-", "shp", "ops_"],
             #"\b(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_\w{30,}|glpat-[\w-]{18,}|xox[abeoprs]-[\w-]{10,}|xapp-[\w-]{10,}|npm_[A-Za-z0-9]{30,}|pypi-[\w-]{40,}|hf_[A-Za-z0-9]{30,}|dckr_pat_[\w-]{20,}|dop_v1_[a-f0-9]{40,}|hvs\.[\w-]{20,}|tskey-[a-z]+-[\w-]{10,}|shp(at|ca|pa|ss)_[a-fA-F0-9]{30,}|ops_[\w-]{40,})"#),
        Rule("a cloud key", ["AKIA", "ASIA", "AIza", "GOCSPX-", "ya29.", "AccountKey", "SharedAccessKey", "sig="],
             #"\b(AKIA|ASIA)[A-Z0-9]{16}\b|\bAIza[\w-]{35}|\bGOCSPX-[\w-]{20,}|\bya29\.[\w-]{20,}|(AccountKey|SharedAccessKey)=[A-Za-z0-9+/=]{20,}|[?&]sig=[\w%+/=-]{20,}"#),
        Rule("an API key", ["sk-", "sk_", "rk_", "SG.", "whsec_"],
             #"\bsk-[\w-]{20,}|\b[sr]k_(live|test)_[A-Za-z0-9]{16,}|\bSG\.[\w-]{16,}\.[\w-]{16,}|\bwhsec_[A-Za-z0-9+/=]{20,}"#),
        Rule("a web token", ["eyJ"], #"\beyJ[\w-]{8,}\.eyJ[\w-]{8,}\.[\w-]*"#),
        Rule("a private address", ["hooks.slack.com", "api/webhooks", "otpauth://"],
             #"hooks\.slack\.com/services/\w+/\w+/\w+|discord(app)?\.com/api/webhooks/\d+/[\w-]+|otpauth://\w+/\S*secret="#),
        Rule("a login in an address", ["://"], #"\b[A-Za-z][\w+.-]*://[^\s/:@"'<>]*:([^\s/@"'<>]{3,})@[\w\[]"#, value: 1),
        Rule("a password hash", ["$"], #"(^|[\s:'"])\$(1|5|6|7|y|2[abxy]|argon2(id|i|d))\$[./A-Za-z0-9$=,+]{16,}"#),
        Rule("an authorisation", ["bearer", "basic", "authorization"],
             #"(?i)\b(bearer\s+[\w.~+/=-]{20,}|authorization["']?\s*[:=]\s*["']?(basic|token)\s+[\w.~+/=-]{8,})"#),
        Rule("a device password", ["secret", "password", "pre-shared-key", "key-string", "community"],
             #"(?i)^\s*(enable\s+(secret|password)\s+(\d\s+)?\S{4,}|username\s+\S+\s+(privilege\s+\d+\s+)?(secret|password)\s+(\d\s+)?\S{4,}|(password|secret)\s+[057-9]\s+\S{4,}|.*pre-shared-key\s+(\S+\s+)?\S{6,}|key-string\s+(\d\s+)?\S{4,}|snmp-server\s+community\s+\S{3,})"#),
        Rule("a password", ["--pass", "--token", "sshpass", "curl"],
             #"(?i)(--(password|passwd|pass|token|api-key)[= ]|\bsshpass\s+-p\s*|\bcurl\s.*(-u|--user)[ =]?["']?[^\s:"']+:)["']?([^\s"']{4,})"#, value: 4),
    ]

    /// name = value, in the shapes of configuration files, shells, JSON and code.
    private static let assignment = Rule("a password or key", ["pass", "pwd", "secret", "token", "key"],
        #"(?i)(password|passwd|passphrase|\bpwd|_pwd|secret|api[_-]?key|access[_-]?key|private[_-]?key|account[_-]?key|encryption[_-]?key|client[_-]?key[_-]?data|auth[_-]?key|token)[\w.-]*["']?\s*(?:=>|:=|=|:)[ \t]*(["'`]?)([^\s"'`,;<>]{6,})"#)

    /// What it looks like, or nil. The text itself is never part of the answer.
    public static func find(in text: String) -> String? {
        guard text.utf8.count >= 8 else { return nil }
        let folded = text.lowercased()
        let range = NSRange(location: 0, length: (text as NSString).length)
        for rule in rules where rule.hints.contains(where: { folded.contains($0.lowercased()) }) {
            var found = false
            rule.expression.enumerateMatches(in: text, range: range) { match, _, stop in
                guard let match else { return }
                if let v = rule.value, isPlaceholder(part(text, match, v)) { return }
                found = true
                stop.pointee = true
            }
            if found { return rule.name }
        }
        guard assignment.hints.contains(where: folded.contains) else { return nil }
        var found = false
        assignment.expression.enumerateMatches(in: text, range: range) { match, _, stop in
            guard let match else { return }
            let quoted = !part(text, match, 2).isEmpty, value = part(text, match, 3)
            guard !isPlaceholder(value), quoted || isRandom(value) else { return }
            found = true
            stop.pointee = true
        }
        return found ? assignment.name : nil
    }

    public static func find(in items: [[Format]]) -> String? { Words.all(items).lazy.compactMap { find(in: $0) }.first }

    private static func part(_ text: String, _ m: NSTextCheckingResult, _ i: Int) -> String {
        m.range(at: i).location == NSNotFound ? "" : (text as NSString).substring(with: m.range(at: i))
    }

    /// Without quotes a value could be a variable or an ordinary word.
    private static func isRandom(_ v: String) -> Bool {
        guard v.range(of: #"[(\[{]"#, options: .regularExpression) == nil else { return false }
        return v.contains(where: \.isNumber) || v.range(of: #"[!@#$%^&*+/=?~]"#, options: .regularExpression) != nil
    }

    private static func isPlaceholder(_ v: String) -> Bool {
        let l = v.lowercased()
        if l.isEmpty || l.hasPrefix("$") || l.hasPrefix("%") || l.hasPrefix("{") || l.hasPrefix("[") || l.hasPrefix("<") { return true }
        if Set(l).count <= 2 { return true }
        return ["your", "example", "placeholder", "changeme", "redacted", "process.env", "os.environ", "getenv", "string", "password", "undefined", "required", "optional", "boolean"]
            .contains { l.hasPrefix($0) }
    }
}

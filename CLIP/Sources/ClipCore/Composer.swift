import Foundation

/// The message boxes that CLIP may add text to. Everything that is not known here is
/// left alone: a wrong guess could put text into a terminal or a password field.
public enum Composer {
    /// What an app tells assistive programs about one of its fields. Never its contents.
    public struct Field {
        let role: String, subrole: String, classes: [String], label: String
        public init(role: String, subrole: String = "", classes: [String] = [], label: String = "") { (self.role, self.subrole, self.classes, self.label) = (role, subrole, classes, label) }
    }

    private static let apps: [String: (name: String, isBox: (Field) -> Bool)] = [
        // "Ask ChatGPT", "Ask for changes" and the like.
        "com.openai.codex": ("ChatGPT", { $0.classes.contains("ProseMirror") && $0.label.hasPrefix("Ask") }),
        // Not the prompt of its code view, which can also take shell commands.
        "com.anthropic.claudefordesktop": ("Claude", { $0.label.hasSuffix("Write your prompt to Claude") }),
    ]
    public static var supported: Set<String> { Set(apps.keys) }
    public static func name(_ app: String) -> String? { apps[app]?.name }

    public static func accepts(_ f: Field, in app: String) -> Bool {
        guard let known = apps[app], f.role == "AXTextArea", f.subrole != "AXSecureTextField" else { return false }
        let about = (f.classes + [f.label]).joined(separator: " ").lowercased()
        return !["terminal", "xterm", "shell", "password", "command"].contains { about.contains($0) } && known.isBox(f)
    }

    /// Whether the text is there. Apps draw line breaks and spaces in their own ways.
    public static func holds(_ value: String, _ text: String) -> Bool {
        func bare(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0) && $0 != "\u{fffc}" && $0 != "\u{feff}" })) }
        let wanted = bare(text)
        return !wanted.isEmpty && bare(value).contains(wanted)
    }
}

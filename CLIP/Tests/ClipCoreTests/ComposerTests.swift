@testable import ClipCore
import Testing

@Suite struct ComposerTests {
    private let chat = "com.openai.codex", claude = "com.anthropic.claudefordesktop"
    private func box(_ label: String, role: String = "AXTextArea", subrole: String = "", _ classes: [String] = ["ProseMirror"]) -> Composer.Field { .init(role: role, subrole: subrole, classes: classes, label: label) }

    @Test func knowsTheTwoApps() {
        #expect(Composer.supported == [chat, claude])
        #expect(Composer.accepts(box("Ask ChatGPT"), in: chat) && Composer.accepts(box("Ask for changes"), in: chat))
        #expect(Composer.accepts(box("Write your prompt to Claude"), in: claude) && Composer.accepts(box("Incognito chat. Write your prompt to Claude"), in: claude))
    }
    @Test func refusesEverythingElse() {
        for app in ["com.apple.Terminal", "com.googlecode.iterm2", "com.apple.Safari", "com.google.Chrome", "com.1password.1password", ""] { #expect(!Composer.accepts(box("Ask ChatGPT"), in: app)) }
        for app in [chat, claude] {
            #expect(!Composer.accepts(box("Terminal input", ["xterm-helper-textarea"]), in: app))
            #expect(!Composer.accepts(box("Ask ChatGPT", ["ProseMirror", "xterm"]), in: app))
            #expect(!Composer.accepts(box(""), in: app) && !Composer.accepts(box("Search"), in: app))
            #expect(!Composer.accepts(box("Enter a shell command"), in: app) && !Composer.accepts(box("Prompt"), in: app))
        }
        #expect(!Composer.accepts(box("Ask for a password"), in: chat))
        #expect(!Composer.accepts(box("Ask ChatGPT", role: "AXTextField"), in: chat))
        #expect(!Composer.accepts(box("Ask ChatGPT", subrole: "AXSecureTextField"), in: chat))
        #expect(!Composer.accepts(box("Ask ChatGPT", []), in: chat))
    }
    @Test func findsTextHoweverItIsDrawn() {
        #expect(Composer.holds("draft one\ntwo\u{a0}three\u{fffc}", "one\n\ntwo three"))
        #expect(!Composer.holds("one", "one two") && !Composer.holds("", "one"))
        #expect(!Composer.holds("anything", " \n"))
    }
}

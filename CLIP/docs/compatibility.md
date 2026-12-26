# Where dragging and copying work

Checked on 26 December 2026 with CLIP 1.0.0 (build 6) on macOS 15.6.1, with made-up contents: two images, a plain text, a formatted text, a link and two lines of code, selected together in mixed order.

The drops into TextEdit, Finder, Terminal and VS Code were made with build 5. What CLIP offers in a drag has not changed since.

## Who decides

**CLIP controls** what it offers, in which order and quality; that all texts are in one piece, in the order of selection; that the selection stays; and what it says afterwards.

**The receiving app controls** what it accepts, where it puts it, and whether it keeps formatting. macOS tells CLIP that a drop was accepted and which formats were asked for, but not what the app did with them. So CLIP can say "the text was left" when nobody asked for it, and otherwise only "if the text is missing".

## Verified in tests

Real drops into real windows: everything together, the four texts alone, and the two images alone.

| Receiver | Text and images in one drag | Several texts | Several images | If something is missing |
|---|---|---|---|---|
| TextEdit, rich text | **complete**: images byte for byte, all text in order | inserted | inserted, byte for byte | nothing is |
| Rich text field of macOS that takes images | **complete** | inserted | inserted, byte for byte | nothing is |
| Rich text field without images | text | inserted | their paths, as text | Drag Images elsewhere |
| TextEdit, plain text; plain and one-line fields | text | inserted | their paths, as text | Drag Images elsewhere |
| Finder | both images as files | Drag Text File makes a `.txt` | files | Drag Text File |
| Terminal | the text, with `\` before each line break, and the paths of the images | inserted, no line break at the end | paths | Copy Text, `⌘V` |
| VS Code, text editor | differs from drop to drop: an image opened, or nothing visible; no text | inserted in two of three tests | opens them | Copy Text, `⌘V` |
| Chrome: chat box that takes files | both images attached; the page can also read the text, and may ignore it | up to the page | attached | `⌘V`: the text is ready |
| Chrome: editable area | **complete** | inserted | **opens an image in place of the page**, like any file dropped there | Drag them to where files are accepted |
| Chrome: text field | text | inserted | not tested | Drag Images elsewhere |
| Safari's engine: page that takes files | both images attached; the text is hidden from the page | not tested | attached | `⌘V`: the text is ready |
| Safari's engine: editable area that does not take files | **nothing**, although the drop is accepted | inserted | nothing | `⌘V`: the text is ready |

Paths point to private copies that CLIP removes an hour after the drop.

A Terminal treats line breaks inside a text like Return if the program in it does not support bracketed paste. Look at a text of several lines before dropping or pasting it at a prompt.

## Verified in daily use

By hand, in the real app, with build 6 and **Add text after a mixed drop** turned on.

| App | One or several images | One or several texts | Text and images in one drag |
|---|---|---|---|
| ChatGPT, desktop app (26.1218) | attached | inserted | **complete**: images attached, then the text added by CLIP |
| Notion | not reported | **does not work** | not reported |

With the setting off, ChatGPT attaches the images of a mixed drag and leaves out the text; `⌘V` adds it.

For Notion, use Copy Text and `⌘V`, which has not been checked there. This is a known limitation: CLIP is made for the message boxes of AI apps first.

## Adding the text after a mixed drop

A setting that is off at first. See the [README](../README.md#adding-the-text-after-a-mixed-drop).

**Verified in tests**, with made-up chats of our own, one made with Safari's engine and one with Chrome's:

- a chat that takes only the files gets the text too, once; a second drop does not double it; a draft stays;
- a chat that takes the text itself gets it once;
- nothing is pasted into a terminal inside a known app, a password field, an app that is unknown or excluded, or Terminal; nor with two message boxes, or while an app protects the keyboard;
- a key, a click, another app in front or a new copy after the drop stops it;
- Return is never pressed;
- if a chat asks for only some of the images, CLIP still adds the text, and says how many images were not taken.

**What CLIP cannot know:** macOS tells it that a drop was accepted and which images the app asked for, not whether they were attached or uploaded. Many apps ask for all images while the drag is still over them, and can then leave some out, for example because of a limit. CLIP notices a missing image only if the app never asked for it. So CLIP says "Check the images" and never that they arrived. It does look whether the text is in the message. It does not wait for uploads or previews: if an app rebuilds its message box meanwhile, the text can be missing, and `⌘V` adds it.

**Seen in the real apps:**

| App | How it takes a drop | Its message box |
|---|---|---|
| ChatGPT, desktop app (26.1218) | made with Chrome's engine; takes the files and stops there, so the text never reaches the message box | found, with the name and kind that CLIP looks for |
| Claude, desktop app (20.3155) | made with Chrome's engine | its name is known from the app itself; not yet found in the open window |

**Verified in daily use:** ChatGPT, as above.

**Expected, not verified:** that the text arrives in the message box of the Claude desktop app. Only a real drop there can show it. A browser is no proof for a desktop app, and neither is a made-up chat.

## Expected, not tested

Testing these would have put contents into personal accounts. The middle column is what the engine they use did above. It is not a result for the app. CLIP does not add text by itself here.

| App | What to expect | Way to do it |
|---|---|---|
| ChatGPT and Claude, in a browser | like a chat box that takes files | one drag, then `⌘V` |
| Claude Code in Terminal | gets what Terminal gets: text, and paths of the images | Drag Images, then Copy Text and `⌘V` |
| Gmail: subject | text only | Copy Text, `⌘V` |
| Gmail: body and attachments | Gmail decides whether images are inline or attached | one drag, then `⌘V` if the text is missing; Drag Text File to attach it |
| Google Docs | draws its own page and reads drops in its own way | Copy Text, `⌘V`, then Drag Images |
| Apple Mail, Notes, Messages | not known | one drag, then `⌘V` or Drag Images |
| WhatsApp | not tested | one drag, then `⌘V` |

## Copying instead of dragging

| Action | On the clipboard | Sidebar |
|---|---|---|
| Copy Text | all selected texts as one, in order, with formatting | stays, and so does the selection |
| Return, one item | exactly what was copied | closes |
| Return, several texts | one text, in order | closes |
| Return, text and images | everything; many apps paste only the first part, and CLIP says so | closes |

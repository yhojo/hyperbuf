# Interaction model (window / frame / reference history / input)

The mechanisms for displaying and moving between buffers: windows, frames, reference history and input. This is a logical model independent of the UI and of implementation technology, and the Web core (`core/`) implements it.

Related documents:

- Definition of a buffer (the document itself), its name, the base directory, and buffers per frame: [buffer-model.md](buffer-model.md)
- List of key bindings (generated): [keybindings.md](../user/keybindings.md)
- Session restore: [session-restore.md](session-restore.md)
- UI language and conventions: [ui-conventions.md](ui-conventions.md)

## 1. Terms and model

| Concept | Definition                                                                                                                                                      |
| ------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Buffer  | An open document. It holds no view position ([buffer-model.md](buffer-model.md)). There are also **virtual buffers** that have no file (§5).                    |
| Window  | A leaf of the split tree. It **shows one buffer** and holds the viewing position (scroll, anchor) and the **reference history**.                                |
| Frame   | Corresponds to one macOS window. An independent workspace with a list of buffers, a split tree and a "selected window" ([buffer-model.md](buffer-model.md) §7). |

Relationships:

```
Frame* ─┬─ Buffer* (one per open document)
        └─ split tree ── Window* ──→ Buffer (reference)
                           └─ viewing position + reference history (per window)
```

- The same buffer can be shown in multiple windows. The viewing position is independent per window.
- Viewing involves no editing, so there is no point / mark / modified state like an Emacs buffer has.
- Candidates for `C-x b` are ordered by most recently used (MRU). This order is managed separately from the reference history.

## 2. Window splitting and size

- A node of the split tree is either a "split (direction, ratio, children)" or a "window (leaf)".
- `C-x 2` / `C-x 3` replace a leaf with a split, and `C-x 0` / `C-x 1` remove leaves. `C-x o` moves to the next window.
- The size of a window (the split ratio) is changed in one of two ways.
  - `C-x ^` (enlarge vertically), `C-x }` (enlarge horizontally), `C-x {` (shrink horizontally), `C-x -` (`shrink-window-if-larger-than-buffer`: shrinks a window that is larger than its document to the height that just fits the document; does nothing if the document is larger). One operation changes the size by 48px vertically and 80px horizontally; prefix arguments are not supported.
  - Dragging the mode line (the body drags the boundary below it (vertical only), and the right edge drags the boundary on the right (horizontal only), as in Emacs).
- The ratio is saved in the session ([session-restore.md](session-restore.md)).
- When a window is split, the reference history of the original window is copied to the new window (§4.3).

## 3. Viewing position

A window represents its position in one of the following ways.

- **Anchor**: a semantic position in the document, such as a heading ID. `path#heading`, `path#line:N` (line anchor; §5).
- **Scroll offset**: a position relative to an anchor.

When a document is re-rendered because the file was updated, the viewing position is kept relative to an element with an id near the top edge of the screen and the offset from it ([buffer-model.md](buffer-model.md) §8).

When an `open` with a position from an external integration (CLI, Emacs) points to the document already shown, it does not push onto the reference history and only replaces the position (the same as Emacs `goto-line`). If it points to a different document, it is pushed onto the history as usual. The mode line shows only the buffer name (not the anchor).

## 4. Reference history (Back / Forward)

Back / Forward move backward and forward through the reference history. A buffer switch is also pushed onto the history as a reference.

### 4.1 Structure

- Each **window** has a "list + current position", like a browser history.
- An entry is `{buffer, anchor, scroll offset}`.
- If a new reference is made after Back, the entries beyond the current position are discarded (as in a browser).
- A reference identical to the current entry (the same anchor of the same document) is not pushed again.
- The history is saved in the session up to 100 entries per window (when there are more, it is cut on the older side, keeping the newer side that includes the current position).

### 4.2 Operations that push an entry

| Operation                                                 | Pushed onto history                                       |
| --------------------------------------------------------- | --------------------------------------------------------- |
| Following an in-document or cross-document link           | Pushed                                                    |
| Jumping to a heading chosen with `C-c j` (`goto-heading`) | Pushed                                                    |
| Moving between headings, such as `C-c C-n`                | Not pushed (only the current entry's position is updated) |
| Opening from a full-text search result                    | Pushed                                                    |
| Showing another buffer with `C-x b` / `C-x C-f`           | Pushed                                                    |
| Normal scrolling                                          | Not pushed (only the current entry's position is updated) |
| In-document search (`C-s`)                                | Not pushed                                                |

#### 4.2.1 Principle: moving around inside one document does not disturb the history

The history records **references** (a link followed, a heading or line chosen by name, a buffer shown), not **reading movements**. Scrolling, `C-s` / `C-r`, and heading movement with `C-c C-n` and friends can be done freely inside a document, in any amount, and the history stays exactly as it was: no entry is added, the entries after the current one are not discarded, and `[History N/M]` does not change.

This is a deliberate part of the model, because it makes Back / Forward simple to predict:

- One `C-b` always means "return to the previous reference", no matter how far the reader scrolled or how many searches were made in between.
- Searching a long document for a word is safe: it cannot bury the reference the reader came from, or throw away the entries they could go Forward to.
- The reader only has to know one rule to know what is in the history: **a place the document itself pointed to, or the reader named, is an entry; everything else is just reading.**

Anything that would record positions inside a document (a second, finer tier of history) breaks this simplicity, and was considered and not adopted ([two-tier-history-considered.md](../history/two-tier-history-considered.md)). New navigation features should follow the same principle: if a movement is a continuous reading action within the current document, it does not push an entry.

### 4.3 When a window is split

The history of the original window is copied to the new window (similar to duplicating a browser tab). After that, the history is independent per window.

### 4.4 Back / Forward keys

- **`C-b` / `C-f`** are Back / Forward. Just as `C-f` / `C-b` in editing move through the "flow of characters", HyperBuf reuses them to move through the "flow of references".
- **`C-a` / `C-e`** move to the first / last entry of the history (`beginning-of-history` / `end-of-history`). They extend `C-b` / `C-f` the way beginning / end of line extend them; if already at the first / last entry, the minibuffer says so.
- `Cmd+[` / `Cmd+]` are also available as macOS aliases.
- The cursor keys `←` / `→` are also assigned as aliases (for users unfamiliar with Emacs; combinations with modifier keys are not assigned).
- **Gestures** (`gestureNavigation`, default on): a two-finger horizontal swipe (right = Back, left = Forward) and the mouse back / forward buttons run the same `back` / `forward` commands on the window under the pointer. They are implemented in the Web core (`core/src/ui/gesture.ts`) from `wheel` / `mouseup` events, not with WebKit's `allowsBackForwardNavigationGestures`, because the reference history is the Web core's. Only the last 250 ms of movement is judged, and vertical movement in it counts against the swipe (a tilted vertical scroll does not navigate). A swipe fires once: its inertia tail stays locked until the wheel events stop (200 ms), unless the movement speeds up again (at least 150 ms after the previous move, so the uneven speed of one long swipe is not split) or turns around inside the tail, which is taken as a new swipe (so swipes can be repeated quickly to walk through the history; a long swipe may still move several steps). A swipe that starts over horizontally scrollable content is left to that content. The direction assumes "Natural scrolling"; JS cannot see the system setting.
- Vertical movement (`C-n` / `C-p` / `C-v` / `M-v`) is within the document (space), and `C-f` / `C-b` is the flow of references (time).
- The `C-c` prefix is assigned to markdown-mode's outline-mode-style heading movement (`C-c C-n` / `C-c C-p` / `C-c C-f` / `C-c C-b` / `C-c C-u`), and is not used for Back / Forward.
- **`M-f` / `M-b` are intentionally unassigned.** A two-tier history (`C-f` / `C-b` for positions inside a document, `M-f` / `M-b` for references) was considered and not adopted, because the model became too complex for readers to predict ([two-tier-history-considered.md](../history/two-tier-history-considered.md)).

## 5. Virtual buffers and line anchors

### 5.1 Virtual buffers

- **Buffers that do not correspond to a file.** The content is generated by the app. The name is `*…*` (the same convention as Emacs `*grep*` and `*Help*`). Examples: search results `*search: query*`, help `*Help: …*`.
- Treated like normal buffers. They can be shown in a window, are pushed onto the reference history, can be moved through with Back / Forward, and appear in the `C-x b` candidates (MRU). Links in the content can jump to real files.
- Not watched as files. Regenerating with the same name replaces the content (a re-search). Not saved in the session.
- The goal is to fit result screens into the existing interaction model, without building a dedicated mechanism for them.

### 5.2 Line anchors

- `path#line:N` points to line N of the original Markdown (the nearest block at or before it). It is opened through the same route as a heading anchor (`path#heading`).
- In a source buffer ([buffer-model.md](buffer-model.md) §2.3) it points to exactly that line (a line past the end is the last line). There, GitHub's forms `path#L10`, `path#L10-L20` and `path#L10-20` are also accepted and point to the first line of the range, because links written for GitHub use them. In a Markdown document `#L10` stays an ordinary heading anchor.
- It is used for jumping to the matching line from search results, and for "open with a file and line" in the CLI / Emacs integration ([integration-protocol.md](integration-protocol.md)).

## 6. Input and commands

- Every operation is defined as a **named command**, and a keymap is a mapping from key sequences to commands. `M-x` runs a command by name.
- Prefixes (such as `C-x`) are handled by a state machine. While waiting for input, the intermediate state is shown on screen.
- Input for search, `C-x b` candidate selection, `M-x` and the like is done **in the minibuffer at the bottom of the frame, without showing a dialog**.
- When the minibuffer has focus, its input keymap takes priority. `C-f` / `C-b` and the like go back to character movement, so command keys do not conflict with text input (the same behavior as the Emacs minibuffer). The keys are listed in §6.3.
- Users can change the keymap (`keybindings` in `config.json`; [configuration.md](../user/configuration.md)).

### 6.1 The minibuffer and Japanese input (IME)

Notes for using incremental search while converting Japanese in a WKWebView input field (`<input>`). These cannot be reproduced with synthetic events in automated tests and were found on a real device.

- **The confirming Enter arrives with `keyCode 229`** (in WebKit, it comes after the composition has been committed). Treating it as `RET` makes confirmation and exit happen at once. In the minibuffer, Enter / ESC with `isComposing` or `keyCode 229` is ignored (except with Ctrl, Meta or Alt). An Enter during conversion only confirms, and the next Enter exits.
- **On confirmation, the input arrives twice, as "empty → confirmed string"**. If the memory of the "current match" is tied to the search term, it is lost at the empty moment and returns to the first match. The base position for searching again is kept separately from the search term.
- **During composition input (`InputEvent.isComposing`), the base position is not moved.** If it were dragged by the match for an intermediate "さ" in the middle of romaji input, the converted word would be searched from after that position.
- **Option + key starts a conversion that `preventDefault` cannot stop.** Option is Meta, but macOS also types with it: dead keys (`M-n` is `˜`, `M-e` is `´`) and, with a Japanese input source, every Option + letter (`M-b` holds `∫`). The minibuffer cancels such a conversion and puts the line back as it was. The events arrive in either order: `keydown` then `compositionstart` (the key has already been handled), or `compositionstart` then a `keydown` marked as composing (`keyCode 229`; the key is delivered again as a plain one after the cancellation).
- **A text field does not scroll to a cursor moved by script.** After a line-editing key (§6.3) the minibuffer measures the cursor position and scrolls the field itself.
- **Creating or clearing a selection in the document takes focus away from the input field** (WKWebView). The highlight during input is drawn only with the CSS Custom Highlight API, and the selection is made after confirmation.

### 6.2 `count-words` (`M-=`)

Shows the number of lines, words and characters of the selection (the whole document if there is none) in the echo area.

- Example: `Region has 3 lines, 42 words, 210 characters (180 without whitespace)` (without a selection, `Buffer has …`).
- **What is counted is the displayed text (after rendering)**, not the original Markdown. As a viewer, appearance takes priority. Markdown symbols, URLs, images and diagrams (SVG) are not counted; code blocks, table cells, link text and math are counted. To measure the original Markdown, use Emacs `count-words`.
- Lines are the number of non-empty lines (a paragraph, a list item, a table row and a line of code each count as one line). Words follow `Intl.Segmenter` word segmentation (dictionary-based for Japanese and similar). Characters are the number of code points, including one newline for each line break between lines and excluding blank lines. The number in parentheses counts the characters with all whitespace (newlines included) removed.
- **Showing the character count of the selection in the mode line in real time is not implemented.** This follows the Emacs culture that a minimal UI is enough. Count with `M-=` when needed.

### 6.3 Line editing in the minibuffer

HyperBuf has no editing mode: documents are never edited, and a buffer has no cursor. **The one place where text is edited is the single line typed into the minibuffer** (a command name, a file name, a search term). This is not an exception to the non-goal "Markdown editing"; it is the scope of that non-goal made explicit.

- **Scope:** the minibuffer's input line only. No line-editing key acts on a buffer or a window.
- **Not commands:** the line-editing keys are a fixed input keymap. They are not named commands, do not appear in `M-x` or `C-h b`, and cannot be changed with `keybindings` in `config.json`. This keeps one meaning per key in the global keymap (`C-f` is `forward` there, and character movement only in the input line).
- **Keys:**

  | Key             | Operation                                                                            |
  | --------------- | ------------------------------------------------------------------------------------ |
  | `C-a` / `C-e`   | Beginning / end of the line                                                          |
  | `C-f` / `C-b`   | Forward / backward one character                                                     |
  | `M-f` / `M-b`   | Forward / backward one word                                                          |
  | `C-d`           | Delete the next character (or the selection); not a kill                             |
  | `M-d` / `M-DEL` | Kill the next / previous word                                                        |
  | `C-k`           | Kill to the end of the line                                                          |
  | `C-u`           | Kill to the beginning of the line                                                    |
  | `C-w`           | Kill the text selected in the input line                                             |
  | `M-w`           | Copy the text selected in the input line                                             |
  | `C-y`           | Yank                                                                                 |
  | `M-y`           | Replace the text just yanked with the previous kill (only right after `C-y` / `M-y`) |

- **Words** are runs of letters and digits (Unicode). Everything else separates words, so `M-DEL` in a path deletes back to the previous `/`.
- **Kill ring:** one ring for all minibuffer input in a frame, kept in memory only (not saved in the session), up to 20 entries. Consecutive kills are joined into one entry, as in Emacs.
- **Clipboard:** as in Emacs.app, a kill or copy also writes the system clipboard, and `C-y` first takes the clipboard's text into the ring when another application changed it. The Web core reads and writes the clipboard only through the host contract ([architecture.md](architecture.md) §4). Only the first non-empty line of clipboard text is used, because the input is a single line.
- **No undo and no mark:** `C-/` and `C-SPC` are not provided. The region for `C-w` / `M-w` is the selection made with Shift + arrow keys or the mouse; without a selection they do nothing. `Cmd-C` / `Cmd-V` / `Cmd-X` / `Cmd-Z` keep their macOS behavior.
- **IME:** no line-editing key is handled while a conversion is in progress (§6.1).
- **Incremental search** uses the same keys, except that `C-w` has the isearch meaning there (§6.4).
- Implementation: `core/src/lineedit.ts` (no DOM; the keys, the kill ring) and `core/src/ui/minibuffer.ts` (applies the result to the input field).

### 6.4 Incremental search (`C-s` / `C-r`)

Searches the document shown in the selected window while the search term is typed in the minibuffer.

**The search term is a line that is edited**, unlike Emacs isearch, where editing keys leave the search. A text field is needed for Japanese input, and a buffer has no cursor to return to, so the model is the one of the other minibuffer input: type and edit the term, and the matches follow.

- **What is searched:** the displayed text (after rendering), not the original Markdown. The MathML copy of math and diagrams (SVG) are skipped. A match never spans blocks (paragraphs, list items, headings, table cells, …).
- **Matching:** the term as a literal string. It is case-sensitive only when it contains an uppercase letter.
- **Where the search starts:** the first text visible at the top of the window. Each change of the term selects the first match at or after the current match (or the start position).
- **Display:** the count as `[3/12]`, `Wrapped` after passing an end, `Failing` when nothing matches. All matches are highlighted (up to 2000), the current one distinctly.
- **Ending:** `RET` stays there and leaves the match selected (it becomes the target of "edit in editor"). `C-g` / `ESC` return to the position where the search started.
- **The reference history is not touched** (§4.2.1).
- **Keys:**

  | Key           | Operation                                                                               |
  | ------------- | --------------------------------------------------------------------------------------- |
  | `C-s` / `C-r` | Next / previous match (wraps at the ends). With an empty term, recalls the previous one |
  | `M-<` / `M->` | First / last match                                                                      |
  | `C-w`         | Add the word that follows the current match to the term                                 |
  | `M-p` / `M-n` | Recall earlier / later search terms                                                     |
  | `RET`         | End the search at the match                                                             |
  | `C-g` / `ESC` | Cancel and return to the start                                                          |

  The line-editing keys of §6.3 apply to the term, except `C-w`. Search keys take priority over line-editing keys.

- **`C-w`** extends the term with the document text from the end of the current match to the end of the next word (with an empty term, from the start position). Words follow `Intl.Segmenter` word segmentation, as in `count-words` (§6.2), so Japanese text is taken a word at a time. It stops at the end of the block and does nothing when the search is failing. The added text is lowercased unless the term already contains an uppercase letter, so adding a word does not turn the search case-sensitive. It does not use the kill ring; to remove part of the term use `C-k`, `C-u`, `M-DEL` or `Cmd-X`.
- **`C-y`** inserts the newest kill or the clipboard's text into the term (§6.3), which is how a word copied in another application is searched for.
- **History:** search terms are kept like other minibuffer input history (50 entries, in memory, not saved in the session). A term is remembered when the search ends, by `RET` or by `C-g`.
- Implementation: `core/src/isearch.ts` (matching, stepping; no DOM) and `core/src/ui/isearch-dom.ts` (text index, highlighting, scrolling).

### 6.5 Printing (`print-buffer`, `Cmd-P`)

`print-buffer` prints **the document of the selected window, in full** (not the visible part, not the frame as it looks on screen) through the macOS print dialog, which also saves a PDF. It has no Emacs-style key by default; `File > Print…` (`Cmd-P`) runs the same command, and it can be bound in `keybindings`.

- **What is printed is decided by the print style sheet** (`@media print` in `core/src/ui/style.css`): the other windows, mode lines, the minibuffer and the echo area are hidden, and the selected window's document flows over the pages. Long code lines wrap (nothing scrolls on paper), headings stay with the text that follows, and table rows, code blocks, images and diagrams are not cut where avoidable. Search highlights and the link focus are not printed. Any buffer can be printed, virtual ones (search results, help) included. Without a buffer the command only says `No document to print`.
- **Paper is light whatever the appearance.** WebKit lays the page out as light for print media, so documents, code and math follow by CSS. Mermaid diagrams have their colors fixed at render time: when they were drawn dark, the selected window's diagrams are drawn again in the light theme before printing and put back afterwards, in place (the document is not rendered again, so reading positions and selections stay). The theme is pinned meanwhile, so the appearance change WebKit reports during printing does not start a second re-render.
- **While the minibuffer is open** (`Cmd-P` during a prompt or an incremental search), the document of the selected window is printed all the same and **the prompt is left as it is**: its input, candidates and focus are untouched, and it goes on after the dialog closes. The command neither reads nor closes the minibuffer. (Emacs would print the minibuffer's own buffer; there is nothing useful to print there.)
- **The shell only runs the dialog** (`hyperbufHost.print`; macOS: `Printing.swift`, `WKWebView.printOperation` as a sheet of the frame, one at a time per frame). Printing reads no file and uses no network: it draws the DOM that is already rendered. A host without `print` falls back to `window.print()` (the dev server).
- **The print job is named after the buffer**: the file name without its extension (`README.md` → `README`), or a virtual buffer's name without the asterisks, so the dialog's "Save as PDF" proposes `README.pdf` rather than `HyperBuf.pdf`. The Web core sends the name (`printTitle` in `core/src/paths.ts`) and the shell makes it safe as a file name (`PrintJobTitle`: `/` and `:` become `-`, no leading dot, at most 100 characters).
- Not implemented: printing only the selection, headers / footers, and settings for margins.
- Check: `scripts/integration-test-print.sh` (the print job is written to a PDF instead of showing the dialog; [debug-environment.md](debug-environment.md)). The dialog itself and the native `Cmd-P` key path are checked by hand.

### 6.6 Open File dialog (`open-file-dialog`, `Cmd-O`)

`File > Open File…` (`Cmd-O`) runs `open-file-dialog`: the macOS open panel, as a sheet on the frame, starting in the base directory (`default-directory`) and offering Markdown files. The menu bar follows macOS conventions, so its Open item is the dialog a newcomer expects; `C-x C-f` (`find-file`, the minibuffer) is unchanged. With `openFileDialog` set to `false` the menu item runs `find-file` instead. The Web core asks the shell for the path (`chooseFile` in the host contract) and opens it the same way as a path picked in the minibuffer (chosen by the user, so not judged); a host without `chooseFile` falls back to `find-file`.

## 7. Design decisions and open questions

**The direction is not to show a cursor in the viewing screen.** How to select text for copying will be considered separately.

**Undecided:**

- The granularity of the history: whether to merge consecutive anchor movements within the same document into one entry (currently, one entry per anchor).
- Extension mechanisms.

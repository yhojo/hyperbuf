// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Yasuo Hojo

import assert from "node:assert/strict";
import test from "node:test";
import type { ElementContent } from "hast";
import { createRenderer } from "../src/pipeline.ts";
import {
  HIGHLIGHT_MAX_CHARS,
  HIGHLIGHT_MAX_LINE_CHARS,
  MAX_LINES,
  canHighlight,
  isSourcePath,
  languageFlags,
  lineOfAnchor,
  sourceLines,
  splitLines,
} from "../src/source.ts";

const renderer = await createRenderer();
const render = (text: string, path: string) => renderer.renderSource(text, path).html;
const lineCount = (html: string) => html.match(/<span class="line"/g)?.length ?? 0;

test("isSourcePath: files that are not .md; virtual buffers are documents", () => {
  assert.equal(isSourcePath("/p/a.md"), false);
  assert.equal(isSourcePath("*search: foo*"), false);
  assert.equal(isSourcePath("/p/a.ts"), true);
  assert.equal(isSourcePath("/p/Makefile"), true);
  assert.equal(isSourcePath("/p/a.md.txt"), true);
});

test("languageFlags: the file name first, then the extension", () => {
  assert.deepEqual(languageFlags("/p/src/Index.TS"), ["index.ts", "ts"]);
  assert.deepEqual(languageFlags("/p/Makefile"), ["makefile"]);
  assert.deepEqual(languageFlags("/p/.gitignore"), [".gitignore"]);
  assert.deepEqual(languageFlags("/p/a."), ["a."]);
});

test("sourceLines: CRLF and CR are newlines; a final newline starts no line", () => {
  assert.deepEqual(sourceLines(""), []);
  assert.deepEqual(sourceLines("a\nb\n"), ["a", "b"]);
  assert.deepEqual(sourceLines("a\r\nb\rc"), ["a", "b", "c"]);
  assert.deepEqual(sourceLines("a\n\n"), ["a", ""]);
  assert.deepEqual(sourceLines("\n"), [""]);
});

test("canHighlight: refuses large text and long lines", () => {
  const ok = "x".repeat(HIGHLIGHT_MAX_LINE_CHARS);
  assert.equal(canHighlight(ok, [ok]), true);
  assert.equal(canHighlight(`${ok}x`, [`${ok}x`]), false);
  const lines = Array.from({ length: HIGHLIGHT_MAX_CHARS / 64 + 1 }, () => "y".repeat(63));
  assert.equal(canHighlight(lines.join("\n"), lines), false);
});

test("splitLines: an element spanning newlines is closed and reopened on each line", () => {
  const span = (className: string, children: ElementContent[]): ElementContent => ({
    type: "element",
    tagName: "span",
    properties: { className: [className] },
    children,
  });
  const lines = splitLines([
    { type: "text", value: "a " },
    span("c", [{ type: "text", value: "/* x\n" }, span("k", [{ type: "text", value: "y\nz" }])]),
    { type: "text", value: " b\n\nlast" },
  ]);
  const text = (nodes: ElementContent[]): string =>
    nodes
      .map((n) =>
        n.type === "text" ? n.value : n.type === "element" ? `<${text(n.children)}>` : "",
      )
      .join("");
  assert.deepEqual(lines.map(text), ["a </* x>", "<<y>>", "<<z>> b", "", "last"]);
});

test("lineOfAnchor: line:N and GitHub's L forms", () => {
  assert.equal(lineOfAnchor("line:12"), 12);
  assert.equal(lineOfAnchor("L7"), 7);
  assert.equal(lineOfAnchor("L7-L20"), 7);
  assert.equal(lineOfAnchor("L7-20"), 7);
  assert.equal(lineOfAnchor("L0"), null);
  assert.equal(lineOfAnchor("l7"), null);
  assert.equal(lineOfAnchor("heading"), null);
  assert.equal(lineOfAnchor("L7x"), null);
});

test("renderSource: one element per line, highlighted by file name", () => {
  const out = render('const a = "x";\n// c\n', "/p/a.ts");
  assert.equal(lineCount(out), 2);
  assert.match(
    out,
    /^<pre class="source-view" data-digits="1"><code><span class="line" data-source-line="1">/,
  );
  assert.match(
    out,
    /data-source-line="2"><span class="pl-c">\/\/ c<\/span>\n<\/span><\/code><\/pre>$/,
  );
  assert.match(out, /pl-k/);
  assert.match(render("all:\n\techo hi\n", "/p/Makefile"), /pl-/);
  assert.match(render("a: 1\n", "/p/c.yml"), /pl-ent/);
});

test("renderSource: a multi-line token is colored on every line", () => {
  const out = render("/* a\n   b */\nlet x;\n", "/p/a.js");
  assert.match(out, /data-source-line="1"><span class="pl-c">\/\* a<\/span>\n<\/span>/);
  assert.match(out, /data-source-line="2"><span class="pl-c"> {3}b \*\/<\/span>\n<\/span>/);
});

test("renderSource: the file content is never interpreted as HTML", () => {
  for (const path of ["/p/a.html", "/p/a.txt", "/p/a.svg", "/p/noext"]) {
    const out = render('<script>alert(1)</script><img src=x onerror="y">\n', path);
    assert.doesNotMatch(out, /<script|<img/);
    assert.match(out, /&#x3C;/);
  }
});

test("renderSource: unknown languages and files past the limits are plain text", () => {
  assert.doesNotMatch(render("const a = 1;\n", "/p/a.unknown"), /pl-/);
  const long = `const a = "${"x".repeat(HIGHLIGHT_MAX_LINE_CHARS)}";\n`;
  const out = render(`${long}const b = 2;\n`, "/p/a.ts");
  assert.doesNotMatch(out, /pl-/);
  assert.equal(lineCount(out), 2);
});

test("renderSource: lazy grammars are loaded by prepareSource", async () => {
  assert.doesNotMatch(render("(defun f () 1)\n", "/p/a.el"), /pl-/);
  await renderer.prepareSource("/p/a.el");
  assert.match(render("(defun f () 1)\n", "/p/a.el"), /pl-/);
});

test("renderSource: an empty file, and lines past the limit", () => {
  assert.match(render("", "/p/a.txt"), /source-notice">\(empty file\)/);
  const out = render("\n".repeat(MAX_LINES + 5), "/p/a.txt");
  assert.equal(lineCount(out), MAX_LINES);
  assert.match(out, /data-digits="5"/);
  assert.match(out, /Showing the first 50,000 of 50,005 lines/);
});

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Yasuo Hojo

// Source buffers: a text file other than Markdown (source code, JSON, a log, …) that a link in a document points to,
// shown as highlighted text with line numbers (docs/dev/buffer-model.md §2.3). The pure part with no DOM dependency.
//
// A source buffer is an aid while reading documents, not a general file viewer: it is opened only by following a link
// (and brought back by the history and the session). The shell decides what counts as a text file and how large it may be;
// the limits here only keep rendering responsive.

import type { Element, ElementContent } from "hast";
import { isVirtualPath } from "./model.ts";

/**
 * Highlighting is skipped (plain text is shown) above these limits. A TextMate grammar takes time quadratic in the length
 * of a line (40,000 characters on one line: about 0.7 s; a minified 1 MB line does not finish), and linear in the size
 * (about 1 ms per KB for TypeScript).
 */
export const HIGHLIGHT_MAX_CHARS = 256 * 1024;
export const HIGHLIGHT_MAX_LINE_CHARS = 2000;
/** Lines beyond this are not shown (each line is an element; a file of only newlines would otherwise make a million). */
export const MAX_LINES = 50_000;

/** Whether the buffer of this path is shown as source text (a file that is not `.md`). */
export function isSourcePath(path: string): boolean {
  return !isVirtualPath(path) && !path.endsWith(".md");
}

/**
 * Names to look a grammar up by, most specific first: the file name (`Makefile`, `Dockerfile`, `index.js`), then the
 * extension (`yml`). Lowercase.
 */
export function languageFlags(path: string): string[] {
  const name = path.slice(path.lastIndexOf("/") + 1).toLowerCase();
  const dot = name.lastIndexOf(".");
  return dot > 0 && dot < name.length - 1 ? [name, name.slice(dot + 1)] : [name];
}

/** Splits text into lines (CRLF and CR count as one newline). A final newline does not start another line. */
export function sourceLines(text: string): string[] {
  if (text === "") return [];
  const lines = text.split(/\r\n|\r|\n/);
  if (lines[lines.length - 1] === "") lines.pop();
  return lines;
}

/** Whether the text is small enough to highlight without stalling the UI. */
export function canHighlight(text: string, lines: readonly string[]): boolean {
  return (
    text.length <= HIGHLIGHT_MAX_CHARS && lines.every((l) => l.length <= HIGHLIGHT_MAX_LINE_CHARS)
  );
}

/**
 * Splits highlighted content into lines. An element that spans a newline (a block comment, a multi-line string) is
 * closed at the end of the line and reopened on the next one, so every line is self-contained.
 */
export function splitLines(nodes: readonly ElementContent[]): ElementContent[][] {
  const lines: ElementContent[][] = [[]];
  /** The chain of open elements on the current line (outermost first). */
  let open: Element[] = [];
  const append = (node: ElementContent): void => {
    const parent = open[open.length - 1];
    (parent ? parent.children : (lines[lines.length - 1] as ElementContent[])).push(node);
  };
  const newline = (): void => {
    lines.push([]);
    const reopened: Element[] = [];
    for (const el of open) {
      const copy: Element = { ...el, properties: { ...el.properties }, children: [] };
      const parent = reopened[reopened.length - 1];
      (parent ? parent.children : (lines[lines.length - 1] as ElementContent[])).push(copy);
      reopened.push(copy);
    }
    open = reopened;
  };
  const walk = (list: readonly ElementContent[]): void => {
    for (const node of list) {
      if (node.type === "text") {
        const parts = node.value.split("\n");
        parts.forEach((part, i) => {
          if (i > 0) newline();
          if (part !== "") append({ type: "text", value: part });
        });
      } else if (node.type === "element") {
        const copy: Element = { ...node, properties: { ...node.properties }, children: [] };
        append(copy);
        open.push(copy);
        walk(node.children);
        open.pop();
      }
    }
  };
  walk(nodes);
  return lines;
}

/**
 * The line a link's anchor points to in a source buffer: `line:N` (as in documents), and GitHub's `L10`, `L10-L20`
 * and `L10-20` (the start of the range). null if it is not a line anchor.
 */
export function lineOfAnchor(anchor: string): number | null {
  const m = /^(?:line:(\d+)|L(\d+)(?:-L?\d+)?)$/.exec(anchor);
  if (!m) return null;
  const n = Number(m[1] ?? m[2]);
  return Number.isSafeInteger(n) && n > 0 ? n : null;
}

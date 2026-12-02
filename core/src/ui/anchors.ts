// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Yasuo Hojo

// Finds anchors (headings, lines, footnotes) in a rendered document.

import { lineOfAnchor } from "../source.ts";

/** Prefix that sanitize adds to ids. Must not be removed, to avoid clashes with the app's DOM. */
export const ID_PREFIX = "user-content-";

/** The line elements of a source buffer (source.ts; line N is item N - 1). null for a document. */
function sourceLineElements(root: HTMLElement): HTMLCollection | null {
  return root.querySelector(".source-view > code")?.children ?? null;
}

/**
 * "line:N" points to line N of the source Markdown (the nearest preceding block).
 * In a source buffer only line anchors exist (`line:N`, and GitHub's `L10` / `L10-L20`); a line past the end is the last line.
 */
export function findAnchor(root: HTMLElement, anchor: string): HTMLElement | null {
  const lines = sourceLineElements(root);
  if (lines) {
    const line = lineOfAnchor(anchor);
    if (line === null || lines.length === 0) return null;
    return lines[Math.min(line, lines.length) - 1] as HTMLElement;
  }
  const m = /^line:(\d+)$/.exec(anchor);
  if (m) {
    const n = Number(m[1]);
    let best: HTMLElement | null = null;
    for (const el of root.querySelectorAll<HTMLElement>("[data-source-line]")) {
      if (Number(el.dataset["sourceLine"]) <= n) best = el;
      else if (best) break;
    }
    return best ?? root.querySelector<HTMLElement>("[data-source-line]");
  }
  return (
    root.querySelector<HTMLElement>(`#${CSS.escape(ID_PREFIX + anchor)}`) ??
    root.querySelector<HTMLElement>(`#${CSS.escape(anchor)}`)
  );
}

/** Source Markdown line number of the block at the top of the screen (`L40` in the mode line). null if none. */
export function topSourceLine(content: HTMLElement): number | null {
  const lines = sourceLineElements(content);
  if (lines) {
    if (lines.length === 0) return null;
    // Lines are in order, so search by halves: this runs on every scroll and a source buffer can have tens of thousands of lines
    let low = 0;
    let high = lines.length - 1;
    while (low < high) {
      const mid = (low + high + 1) >> 1;
      if ((lines[mid] as HTMLElement).offsetTop <= content.scrollTop + 1) low = mid;
      else high = mid - 1;
    }
    return low + 1;
  }
  let line: number | null = null;
  for (const el of content.querySelectorAll<HTMLElement>("[data-source-line]")) {
    if (el.offsetTop > content.scrollTop + 1) break;
    line = Number(el.dataset["sourceLine"]);
  }
  return line ?? (content.querySelector<HTMLElement>("[data-source-line]") ? 1 : null);
}

export interface VisibleAnchor {
  id: string;
  /** How many px the top of the screen is below the top of that element. */
  delta: number;
}

/** The (upper) element with an id closest to the top of the screen. Used to restore the position after an external update. */
export function visibleAnchor(content: HTMLElement): VisibleAnchor | null {
  let best: VisibleAnchor | null = null;
  for (const el of content.querySelectorAll<HTMLElement>("[id]")) {
    if (el.offsetTop <= content.scrollTop + 1) {
      best = { id: el.id, delta: content.scrollTop - el.offsetTop };
    }
  }
  return best;
}

export interface HeadingElement {
  el: HTMLElement;
  level: number;
  /** Position of the top edge within the document (the scrolling element). */
  top: number;
}

/** Heading elements in the document, in order from the start. Used for outline-style navigation. */
export function headingElements(content: HTMLElement): HeadingElement[] {
  return [...content.querySelectorAll<HTMLElement>("h1,h2,h3,h4,h5,h6")].map((el) => ({
    el,
    level: Number(el.tagName.slice(1)),
    top: el.offsetTop,
  }));
}

export interface HeadingInfo {
  level: number;
  text: string;
  /** The anchor without the prefix (used in `path#id` links). */
  id: string;
}

/** Headings are taken from the rendered DOM (ids follow the GitHub scheme, so they may differ from regex-based parsing). */
export function headingsOf(content: HTMLElement): HeadingInfo[] {
  return [...content.querySelectorAll<HTMLElement>("h1,h2,h3,h4,h5,h6")].map((h) => ({
    level: Number(h.tagName.slice(1)),
    text: h.textContent ?? "",
    id: h.id.startsWith(ID_PREFIX) ? h.id.slice(ID_PREFIX.length) : h.id,
  }));
}

const PATHS = {
  lock: '<rect x="3.25" y="7" width="9.5" height="6.75" rx="1.75"/><path d="M5.5 7V5a2.5 2.5 0 0 1 5 0v2"/>',
  person: '<circle cx="8" cy="5.25" r="2.5"/><path d="M3.25 13.5c.75-2.4 2.6-3.6 4.75-3.6s4 1.2 4.75 3.6"/>',
  key: '<circle cx="5.25" cy="10.75" r="2.75"/><path d="M7.25 8.75 13 3M11 5l1.75 1.75"/>',
  clock: '<circle cx="8" cy="8" r="5.75"/><path d="M8 5v3.25l2 1.25"/>',
  check: '<path d="M3.5 8.5l3 3 6-7"/>',
  open: '<path d="M9.5 2.75h3.75V6.5M13.25 2.75 7.5 8.5M11.5 9.5v2.25a1.5 1.5 0 0 1-1.5 1.5H4.25a1.5 1.5 0 0 1-1.5-1.5V6a1.5 1.5 0 0 1 1.5-1.5H6.5"/>',
};

export function icon(name: keyof typeof PATHS): SVGSVGElement {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("class", "glyph");
  svg.setAttribute("aria-hidden", "true");
  svg.innerHTML = PATHS[name];
  return svg;
}

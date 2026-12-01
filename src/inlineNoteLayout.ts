export const noteHeight = 20;
const gap = 4;
const markerWidth = 24;
const previewWidth = 64;

type Box = {left:number; top:number; right:number; bottom:number};
export type NoteAnchor = {
  placement:'above'|'below'|'right'|'review';
  first:Box;
  last:Box;
  width:number;
};
type Position = {left:number; top:number; width:number; marker:boolean};

export function layoutInlineNotes<T extends NoteAnchor>(
  notes:T[], lines:Box[], surface:{width:number; height:number},
): (T & Position)[] {
  const placed:(T & Position)[] = [];
  for (const [index, note] of notes.entries()) {
    const above = note.first.top - gap - noteHeight;
    const below = note.last.bottom + gap;
    const firstLeft = note.first.left;
    const lastLeft = note.last.left;
    const preferred = note.placement === 'above'
      ? [[firstLeft, above], [firstLeft, above - noteHeight - gap], [lastLeft, below]]
      : [[lastLeft, below], [lastLeft, below + noteHeight + gap], [firstLeft, above]];
    if (note.placement === 'right') {
      const line = lines.find(line => line.top < note.first.bottom && line.bottom > note.first.top);
      preferred.unshift([Math.max(note.first.right, line?.right ?? 0) + gap, note.first.top]);
    }

    const spaces = preferred.flatMap(([anchorLeft, top]) => {
      const bottom = top + noteHeight;
      if (top < 0 || bottom > surface.height || surface.width < markerWidth) return [];
      const left = Math.max(0, Math.min(anchorLeft, surface.width - markerWidth));
      // A right-hand label must stay beyond the last word, even near the edge.
      if (top === note.first.top && left < anchorLeft) return [];
      let right = surface.width;
      // Leave a marker-sized slot for the next anchor on the same line.
      for (let nextIndex = index + 1; nextIndex < notes.length; nextIndex++) {
        const next = notes[nextIndex];
        if (next.placement !== note.placement) continue;
        const anchor = next.placement === 'above' ? next.first : next.last;
        const nextTop = next.placement === 'above'
          ? anchor.top - gap - noteHeight
          : anchor.bottom + gap;
        if (Math.abs(top - nextTop) >= 1) continue;
        if (anchor.left >= left + markerWidth + gap && anchor.left <= surface.width - markerWidth) {
          right = Math.min(right, anchor.left - gap);
        }
      }
      for (const box of lines) {
        if (box.top >= bottom || box.bottom <= top) continue;
        if (box.right + gap <= left) continue;
        right = Math.min(right, box.left - gap);
      }
      for (const box of placed) {
        if (box.top >= bottom + gap || box.top + noteHeight + gap <= top) continue;
        if (box.left + box.width + gap <= left) continue;
        right = Math.min(right, box.left - gap);
      }
      const width = right - left;
      return width >= markerWidth ? [{left, top, width}] : [];
    });

    const full = spaces.find(space => space.width >= note.width);
    const preview = full ?? spaces.find(space => space.width >= previewWidth);
    const chosen = preview ?? spaces[0];
    if (chosen) {
      placed.push({...note, ...chosen, width:preview ? Math.min(chosen.width, note.width) : markerWidth, marker:!preview});
    }
  }
  return placed;
}

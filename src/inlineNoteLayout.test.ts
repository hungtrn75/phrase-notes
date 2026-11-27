import {expect, it} from 'vitest';
import {layoutInlineNotes, noteHeight, type NoteAnchor} from './inlineNoteLayout';

const line = (top:number) => ({left:0,right:240,top,bottom:top+24});
const anchor = (placement:NoteAnchor['placement'], left:number, width:number):NoteAnchor => {
  const box = {...line(36),left,right:left+30};
  return {placement,width,first:box,last:box};
};

it('leaves room for adjacent notes and uses a marker when neither gap fits the full label', () => {
  const notes = layoutInlineNotes(
    [anchor('above',8,180), anchor('above',44,180)],
    [line(36),line(83)],
    {width:240,height:132},
  );
  expect(notes).toHaveLength(2);
  expect(notes[0].marker).toBe(true);
  expect(notes[1].width).toBe(180);
  for (const [index, note] of notes.entries()) {
    for (const other of notes.slice(index+1)) {
      const overlap = note.left < other.left+other.width && note.left+note.width > other.left &&
        note.top < other.top+noteHeight && note.top+noteHeight > other.top;
      expect(overlap).toBe(false);
    }
  }
});

it('keeps right-side labels and long feedback clear of the text even at tight line spacing', () => {
  const lines = [line(36),line(84),line(132)];
  const notes = layoutInlineNotes(
    [anchor('right',40,90), anchor('below',40,90), anchor('review',40,320)],
    lines,
    {width:240,height:180},
  );
  expect(notes.length).toBeGreaterThan(0);
  for (const note of notes) {
    expect(lines.some(line => note.top < line.bottom && note.top+noteHeight > line.top)).toBe(false);
  }
});

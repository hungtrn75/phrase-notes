import {describe, expect, it} from 'vitest';
import {segmentCaptions} from '../../functions/youtube-dictation.js';

const cue = (start: number, duration: number, ...parts: string[]) => ({
  tStartMs: start, dDurationMs: duration, segs: parts.map(utf8 => ({utf8})),
});

describe('YouTube caption segmentation', () => {
  it('combines consecutive caption fragments and clips the final cue to the audio duration', () => {
    expect(segmentCaptions({events: [
      cue(0, 300, '[Music]'), cue(400, 450, 'Could I'), cue(900, 750, ' have a ', 'coffee?'),
      cue(1800, 1200, 'Of course.'),
    ]}, 2700)).toEqual([
      {text: 'Could I have a coffee?', startMs: 400, endMs: 1650},
      {text: 'Of course.', startMs: 1800, endMs: 2700},
    ]);
  });

  it('deduplicates overlapping rolling captions and keeps sentence ranges separate', () => {
    expect(segmentCaptions({events: [
      cue(100, 1000, 'Good'), cue(500, 1000, 'Good morning.'),
      cue(1300, 1000, 'morning. How are you?'),
    ]}, 3000, {rolling: true})).toEqual([
      {text: 'Good morning.', startMs: 100, endMs: 1300},
      {text: 'How are you?', startMs: 1300, endMs: 2300},
    ]);
  });

  it('preserves repeated words in human captions and rejects captions without speech', () => {
    expect(segmentCaptions({events: [cue(100, 900, 'No.'), cue(800, 900, 'No.')]}, 2000))
      .toEqual([{text: 'No.', startMs: 100, endMs: 800}, {text: 'No.', startMs: 800, endMs: 1700}]);
    expect(() => segmentCaptions({events: [cue(0, 900, '[Applause]')]}, 1000)).toThrow(/căn mốc/);
  });
});

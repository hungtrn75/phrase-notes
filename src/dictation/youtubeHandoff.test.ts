import {describe, expect, it} from 'vitest';
import {makeDictationUrl, readPhraseNotesOrigin} from '../../chrome-extension/destination';
import {readDictationHandoff} from './lesson';

describe('YouTube links sent by the Chrome extension', () => {
  it('sends the video ID to the dictation view and drops other YouTube parameters', () => {
    const destination = new URL(makeDictationUrl('https://pharse-notes.web.app/', 'https://youtu.be/zJ0F_-wIzMc?t=10'));
    expect(destination.href).toBe('https://pharse-notes.web.app/?view=dictation&youtube=zJ0F_-wIzMc');
    expect(readDictationHandoff(destination.search)).toBe('https://www.youtube.com/watch?v=zJ0F_-wIzMc');
  });

  it('accepts a local dev server and rejects insecure or misleading origins', () => {
    expect(readPhraseNotesOrigin('http://localhost:5173/')).toBe('http://localhost:5173');
    for (const origin of ['http://example.com', 'javascript:alert(1)', 'https://user:pass@example.com']) {
      expect(() => readPhraseNotesOrigin(origin)).toThrow();
    }
  });

  it('ignores malformed handoffs and parameters on other views', () => {
    expect(readDictationHandoff('?view=dictation&youtube=invalid')).toBe('');
    expect(readDictationHandoff('?view=chunks&youtube=zJ0F_-wIzMc')).toBe('');
    expect(() => makeDictationUrl('https://pharse-notes.web.app', 'https://youtube.com.example.org/watch?v=zJ0F_-wIzMc')).toThrow();
  });
});

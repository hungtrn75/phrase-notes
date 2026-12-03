import {readYouTubeSource} from '../src/dictation/lesson';

export const defaultOrigin = 'https://pharse-notes.web.app';

export function readPhraseNotesOrigin(value: string): string {
  const invalid = () => new Error('Nhập địa chỉ HTTPS của Phrase Notes hoặc địa chỉ localhost để thử.');
  let url: URL;
  try { url = new URL(value.trim()); } catch { throw invalid(); }
  const loopback = url.hostname === 'localhost' || url.hostname === '127.0.0.1' || url.hostname === '[::1]';
  if (url.username || url.password || !(url.protocol === 'https:' || (loopback && url.protocol === 'http:'))) throw invalid();
  return url.origin;
}

export function makeDictationUrl(origin: string, youtubeUrl: string): string {
  const {videoId} = readYouTubeSource(youtubeUrl);
  const destination = new URL('/', readPhraseNotesOrigin(origin));
  destination.searchParams.set('view', 'dictation');
  destination.searchParams.set('youtube', videoId);
  return destination.href;
}

export type Segment = {id: string; text: string; startMs: number; endMs: number};
export type SavedAttempt = {input: string; result: 'correct' | 'revealed'};
export type Progress = Partial<Record<string, SavedAttempt>>;
export type Lesson = {
  id: string;
  title: string;
  youtube: {videoId: string; url: string};
  audioDurationMs: number;
  segments: Segment[];
  progress?: Progress;
};

export function readYouTubeSource(value: string): Lesson['youtube'] {
  const invalid = () => new Error('Hãy nhập đường dẫn đến một video YouTube.');
  let url: URL;
  try {
    url = new URL(value.trim());
  } catch {
    throw invalid();
  }
  if (url.protocol !== 'https:' || url.username || url.password || url.port) throw invalid();
  let videoId = '';
  if (url.hostname === 'youtu.be') {
    videoId = url.pathname.slice(1).replace(/\/$/, '');
  } else if (['youtube.com', 'www.youtube.com', 'm.youtube.com'].includes(url.hostname)) {
    videoId = url.pathname === '/watch' ? url.searchParams.get('v') ?? ''
      : url.pathname.match(/^\/(?:shorts|live)\/([^/]+)\/?$/)?.[1] ?? '';
  }
  if (!/^[\w-]{11}$/.test(videoId)) throw invalid();
  return {videoId, url: `https://www.youtube.com/watch?v=${videoId}`};
}

export function readDictationHandoff(search: string): string {
  const params = new URLSearchParams(search);
  const videoId = params.get('youtube') ?? '';
  return params.get('view') === 'dictation' && /^[\w-]{11}$/.test(videoId)
    ? `https://www.youtube.com/watch?v=${videoId}` : '';
}

export function readSegments(value: unknown, durationMs: number): Segment[] {
  if (!Number.isSafeInteger(durationMs) || durationMs <= 0) throw new Error('Thời lượng tệp âm thanh không hợp lệ.');
  const rows = Array.isArray(value) ? value : value && typeof value === 'object' && 'segments' in value ? value.segments : null;
  if (!Array.isArray(rows) || rows.length === 0 || rows.length > 250) {
    throw new Error('Tệp JSON phải có từ 1 đến 250 câu.');
  }

  let previousEnd = 0;
  return rows.map((row: unknown, index) => {
    if (!row || typeof row !== 'object') throw new Error(`Câu ${index + 1} thiếu nội dung hoặc mốc phát.`);
    const {text, startMs, endMs} = row as Partial<Segment>;
    if (typeof text !== 'string' || text.trim().length > 500 || !/[\p{L}\p{N}]/u.test(text)) {
      throw new Error(`Câu ${index + 1} phải có từ 1 đến 500 ký tự và chứa chữ hoặc số.`);
    }
    if (typeof startMs !== 'number' || typeof endMs !== 'number' ||
        !Number.isSafeInteger(startMs) || !Number.isSafeInteger(endMs) ||
        startMs < previousEnd || endMs <= startMs || endMs > durationMs) {
      throw new Error(`Mốc câu ${index + 1} bị chồng lấn hoặc nằm ngoài tệp audio.`);
    }
    previousEnd = endMs;
    return {id: String(index + 1), text: text.trim(), startMs, endMs};
  });
}

export function normalizeAnswer(text: string) {
  return text.normalize('NFKC').toLowerCase()
    .replace(/['’‘ʼ]/gu, '')
    .replace(/[^\p{L}\p{M}\p{N}]+/gu, ' ')
    .trim();
}

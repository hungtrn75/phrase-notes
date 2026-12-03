import {execFile} from 'node:child_process';
import {access, mkdtemp, readFile, readdir, rm, stat} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {promisify} from 'node:util';

const run = promisify(execFile);
const maxDuration = 300;
const maxAudioBytes = 6 * 1024 * 1024;
const languages = ['en', 'en-orig', 'en-US', 'en-GB', 'en-CA', 'en-AU', 'en-IE', 'en-NZ', 'en-IN'];
const audioTypes = {m4a: 'audio/mp4', webm: 'audio/webm'};
const bundledTool = new URL('./.tools/yt-dlp', import.meta.url);

export class YouTubeDictationError extends Error {
  constructor(message, status = 422) {
    super(message);
    this.status = status;
  }
}

function removeRollingPrefix(previous, incoming) {
  const comparable = text => text.toLowerCase().replace(/[^\p{L}\p{N}'’]/gu, '');
  const a = previous.map(comparable);
  const b = incoming.map(comparable);
  for (let count = Math.min(a.length, b.length); count > 0; count--) {
    if (a.slice(-count).every((word, index) => word && word === b[index])) return incoming.slice(count);
  }
  return incoming;
}

export function segmentCaptions(captions, durationMs, {rolling = false} = {}) {
  const events = Array.isArray(captions?.events) ? captions.events : [];
  const cues = [];
  for (const event of events) {
    if (!Number.isSafeInteger(event?.tStartMs) || !Number.isSafeInteger(event.dDurationMs) ||
        event.tStartMs < 0 || event.dDurationMs <= 0 || !Array.isArray(event.segs)) continue;
    const text = event.segs.map(part => typeof part?.utf8 === 'string' ? part.utf8 : '').join('')
      .replace(/\[[^\]]*\]/gu, ' ').replace(/\s+/gu, ' ').trim();
    const endMs = Math.min(durationMs, event.tStartMs + event.dDurationMs);
    if (/[\p{L}\p{N}]/u.test(text) && endMs > event.tStartMs) {
      cues.push({startMs: event.tStartMs, endMs, words: text.split(' ')});
    }
  }
  cues.sort((a, b) => a.startMs - b.startMs);

  const segments = [];
  let current;
  let previousWords = [];
  let previousEnd = 0;
  for (const cue of cues) {
    const overlaps = cue.startMs < previousEnd;
    const words = rolling && overlaps ? removeRollingPrefix(previousWords, cue.words) : cue.words;
    previousEnd = cue.endMs;
    previousWords = cue.words;
    if (!words.length) continue;
    const text = words.join(' ');

    const split = current && cue.startMs > current.startMs && (/[.!?]["'”’)]?$/u.test(current.text) ||
      cue.startMs - current.endMs > 900 || current.text.length + text.length > 120 || cue.endMs - current.startMs > 12000);
    if (!current || split) {
      // Rolling captions can remain visible after the next spoken phrase starts.
      if (current) current.endMs = Math.min(current.endMs, cue.startMs);
      current = {text, startMs: cue.startMs, endMs: cue.endMs};
      segments.push(current);
    } else {
      current.text += ` ${text}`;
      current.endMs = Math.max(current.endMs, cue.endMs);
    }
  }
  if (!segments.length || segments.length > 250 || segments.some(segment =>
    segment.endMs <= segment.startMs || segment.text.length > 500)) {
    throw new YouTubeDictationError('Không thể căn mốc từ phụ đề của video này. Hãy dùng video có phụ đề tiếng Anh rõ ràng hơn hoặc nhập tệp đã căn mốc.');
  }
  return segments;
}

async function readJson(path, limit) {
  if ((await stat(path)).size > limit) throw new YouTubeDictationError('Dữ liệu phụ đề của video vượt giới hạn.');
  return JSON.parse(await readFile(path, 'utf8'));
}

async function download(videoId, directory, signal) {
  let tool = process.env.YT_DLP_PATH || 'yt-dlp';
  if (!process.env.YT_DLP_PATH && await access(bundledTool).then(() => true, () => false)) {
    tool = fileURLToPath(bundledTool);
  }
  const args = [
    '--ignore-config', '--no-plugin-dirs', '--no-cache-dir', '--no-remote-components',
    '--js-runtimes', `node:${process.execPath}`, '--no-playlist', '--no-progress',
    '--socket-timeout', '8', '--retries', '1', '--fragment-retries', '1',
    '--match-filters', `duration > 0 & duration <= ${maxDuration} & !is_live`,
    '--format', 'bestaudio[ext=m4a][protocol=https]/bestaudio[ext=webm][protocol=https]',
    '--max-filesize', '6M', '--write-info-json', '--no-clean-info-json', '--write-subs', '--write-auto-subs',
    '--sub-langs', languages.join(','), '--sub-format', 'json3',
    '--output', 'lesson.%(ext)s', '--', `https://www.youtube.com/watch?v=${videoId}`,
  ];
  try {
    await run(tool, args, {cwd: directory, maxBuffer: 512 * 1024, timeout: 42000, signal});
  } catch (error) {
    if (signal?.aborted) throw error;
    if (error.code === 'ENOENT') throw new YouTubeDictationError('Máy chủ chưa cài công cụ tải YouTube.', 503);
    if (error.killed) throw new YouTubeDictationError('YouTube phản hồi quá lâu. Hãy thử lại hoặc nhập tệp âm thanh.', 504);
    if (/403|429|sign in|proxy|bot|unavailable|requested format|not available|could not connect|certificate/i.test(error.stderr ?? '')) {
      throw new YouTubeDictationError('Máy chủ không lấy được dữ liệu từ YouTube. Hãy thử video công khai khác hoặc nhập tệp âm thanh và lời thoại.', 502);
    }
    throw new YouTubeDictationError('Không tải được audio và phụ đề của video. Hãy thử video khác hoặc nhập tệp thủ công.', 502);
  }
}

function chooseCaptions(files, metadata) {
  return languages.filter(language => files.includes(`lesson.${language}.json3`))
    .map(language => ({language, manual: Boolean(metadata.subtitles?.[language]?.length), track: metadata.requested_subtitles?.[language]}))
    .filter(({track}) => {
      // YouTube adds tlang to translated tracks. Dictation needs the words actually spoken.
      try { return !new URL(track.url).searchParams.has('tlang'); } catch { return false; }
    })
    .sort((a, b) => Number(b.manual) - Number(a.manual) || Number(b.language === 'en-orig') - Number(a.language === 'en-orig'))[0];
}

export async function createYouTubeDictation(payload, {signal} = {}) {
  const {videoId} = payload ?? {};
  if (typeof videoId !== 'string' || !/^[\w-]{11}$/.test(videoId)) {
    throw new YouTubeDictationError('Đường dẫn video YouTube không hợp lệ.', 400);
  }
  const directory = await mkdtemp(join(tmpdir(), 'phrase-youtube-'));
  try {
    await download(videoId, directory, signal);
    const files = await readdir(directory);
    if (!files.includes('lesson.info.json')) {
      throw new YouTubeDictationError('Chọn một video YouTube công khai, không phát trực tiếp và dài tối đa 5 phút.');
    }
    const info = await readJson(join(directory, 'lesson.info.json'), 12 * 1024 * 1024);
    const durationMs = Math.floor(info.duration * 1000);
    if (info.id !== videoId || !Number.isSafeInteger(durationMs) || durationMs < 1 || durationMs > maxDuration * 1000) {
      throw new YouTubeDictationError('Chọn video YouTube dài tối đa 5 phút.');
    }
    const captions = chooseCaptions(files, info);
    if (!captions) throw new YouTubeDictationError('Không tìm thấy phụ đề tiếng Anh gốc. Hãy chọn video khác hoặc nhập audio và lời thoại đã căn mốc.');
    const extension = Object.keys(audioTypes).find(ext => files.includes(`lesson.${ext}`));
    if (!extension) throw new YouTubeDictationError('Không tìm thấy audio hỗ trợ hoặc audio lớn hơn 6 MB.');
    const path = join(directory, `lesson.${extension}`);
    const {size} = await stat(path);
    if (size === 0 || size > maxAudioBytes) throw new YouTubeDictationError('Tệp audio rỗng hoặc lớn hơn 6 MB.');
    const segments = segmentCaptions(await readJson(join(directory, `lesson.${captions.language}.json3`), 1024 * 1024), durationMs, {rolling: !captions.manual});
    return {
      title: typeof info.title === 'string' ? info.title.trim().slice(0, 160) || 'Bài nghe từ YouTube' : 'Bài nghe từ YouTube',
      segments,
      audio: {extension, contentType: audioTypes[extension], data: (await readFile(path)).toString('base64')},
    };
  } finally {
    await rm(directory, {recursive: true, force: true});
  }
}

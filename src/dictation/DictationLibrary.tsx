import {useEffect, useRef, useState, type FormEvent} from 'react';
import {apiFetch} from '../api';
import {storage} from '../firebase';
import {DictationExercise} from './Dictation';
import {readDictationHandoff, readSegments, readYouTubeSource, type Lesson} from './lesson';
import {addLesson, getAudioType, getLessonAudio, observeLessons} from './repository';
import {card, cardHeader, cardHeading, focusRing, formLabel, primaryButton, secondaryButton} from './styles';

const uploadField = 'mt-2 block max-w-full text-sm! font-normal! file:mr-2 file:rounded-md file:border file:border-study-line file:bg-green-50 file:px-3 file:py-1.5';

function readDuration(file: File, contentType: string): Promise<number> {
  const url = URL.createObjectURL(file.slice(0, file.size, contentType));
  const audio = new Audio();
  audio.preload = 'metadata';
  return new Promise((resolve, reject) => {
    function finish() {
      const duration = Math.floor(audio.duration * 1000);
      window.clearTimeout(timer);
      audio.onloadedmetadata = null;
      audio.onerror = null;
      audio.removeAttribute('src');
      audio.load();
      URL.revokeObjectURL(url);
      if (Number.isSafeInteger(duration) && duration > 0) resolve(duration);
      else reject(new Error('Không đọc được thời lượng. Hãy chọn tệp âm thanh mà trình duyệt phát được.'));
    }
    const timer = window.setTimeout(finish, 12000);
    audio.onloadedmetadata = finish;
    audio.onerror = finish;
    audio.src = url;
  });
}

function CreateFromYouTube({uid, disabled, onDone}: {uid: string; disabled: boolean; onDone: (lesson: Lesson) => void}) {
  const [url, setUrl] = useState(() => readDictationHandoff(window.location.search));
  const [progress, setProgress] = useState('');
  const [error, setError] = useState('');
  const request = useRef<AbortController | null>(null);
  useEffect(() => () => request.current?.abort(), []);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (disabled || request.current) return;
    const controller = new AbortController();
    request.current = controller;
    setError('');
    try {
      const youtube = readYouTubeSource(url);
      setProgress('Đang lấy audio và phụ đề từ YouTube…');
      const response = await apiFetch('/api/dictation-youtube', {
        method: 'POST', headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({videoId: youtube.videoId}), signal: controller.signal,
      });
      const data = await response.json().catch(() => null);
      if (!response.ok) throw new Error(typeof data?.error === 'string' ? data.error : 'Máy chủ không tạo được bài từ YouTube.');
      const title = data?.title;
      const {extension, contentType, data: encoded} = data?.audio ?? {};
      if (typeof title !== 'string' || !title.trim() || title.length > 160 || typeof encoded !== 'string' ||
          !encoded || encoded.length > 8 * 1024 * 1024 ||
          !((extension === 'm4a' && contentType === 'audio/mp4') || (extension === 'webm' && contentType === 'audio/webm'))) {
        throw new Error('Máy chủ trả về bài nghe không hợp lệ.');
      }
      const audio = new File([Uint8Array.from(atob(encoded), byte => byte.charCodeAt(0))], `youtube.${extension}`, {type: contentType});
      const audioDurationMs = await readDuration(audio, contentType);
      const cues = readSegments(data.segments, Math.max(audioDurationMs, 300000));
      const segments = readSegments(cues.filter(cue => cue.startMs < audioDurationMs)
        .map(cue => ({...cue, endMs: Math.min(cue.endMs, audioDurationMs)})), audioDurationMs);
      if (controller.signal.aborted) return;
      setProgress('Đang lưu audio và bài nghe vào Firebase…');
      const saved = await addLesson(uid, {title, youtube, segments, audioDurationMs}, audio);
      if (!controller.signal.aborted) {
        const page = new URL(window.location.href);
        if (page.searchParams.has('youtube')) {
          page.searchParams.delete('youtube');
          window.history.replaceState(window.history.state, '', page);
        }
        setUrl('');
        onDone(saved);
      }
    } catch (error) {
      if (!controller.signal.aborted) setError(error instanceof Error ? error.message : 'Không tạo được bài nghe.');
    } finally {
      if (request.current === controller) request.current = null;
      if (!controller.signal.aborted) setProgress('');
    }
  }

  return <form className="mt-5" onSubmit={event => void submit(event)}>
    <label className={formLabel}>Đường dẫn YouTube
      <input type="url" required value={url} onChange={event => {setUrl(event.target.value); setError('');}}
        maxLength={2000} placeholder="https://www.youtube.com/watch?v=…" disabled={disabled || Boolean(progress)}
        aria-describedby="dictation-youtube-help"/>
    </label>
    <p className="text-sm text-study-muted" id="dictation-youtube-help">Video công khai có phụ đề tiếng Anh, dài tối đa 5 phút.</p>
    <button className={primaryButton} type="submit" disabled={disabled || !url.trim() || Boolean(progress)}>Tạo bài từ link</button>
    {progress && <p role="status" className="text-sm text-study-muted">{progress}</p>}
    {error && <p role="alert" className="text-sm text-study-error">{error}</p>}
  </form>;
}

function ImportLesson({uid, onDone, onCancel}: {uid: string; onDone: () => void; onCancel: () => void}) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const uploading = useRef(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (uploading.current) return;
    const fields = new FormData(event.currentTarget);
    uploading.current = true;
    setBusy(true);
    setError('');
    try {
      const title = String(fields.get('title') ?? '').trim();
      if (!title || title.length > 160) throw new Error('Tên bài phải có từ 1 đến 160 ký tự.');
      const youtube = readYouTubeSource(String(fields.get('youtube') ?? ''));
      const audio = fields.get('audio');
      const transcript = fields.get('transcript');
      if (!(audio instanceof File) || !audio.size) throw new Error('Hãy chọn tệp âm thanh của video.');
      if (!(transcript instanceof File) || !transcript.size || transcript.size > 512 * 1024) {
        throw new Error('Hãy chọn tệp JSON có nội dung, dung lượng tối đa 512 KB.');
      }
      let captions: unknown;
      try {
        captions = JSON.parse(await transcript.text());
      } catch {
        throw new Error('Tệp lời thoại không đúng định dạng JSON.');
      }
      const audioDurationMs = await readDuration(audio, getAudioType(audio));
      const segments = readSegments(captions, audioDurationMs);
      await addLesson(uid, {title, youtube, segments, audioDurationMs}, audio);
      onDone();
    } catch (error) {
      setError(error instanceof Error ? error.message : 'Không nhập được bài nghe.');
    } finally {
      uploading.current = false;
      setBusy(false);
    }
  }

  return <section className={`${card} max-w-2xl`} aria-labelledby="dictation-import-title">
    <h2 id="dictation-import-title" className={cardHeading}>Nhập audio và lời thoại</h2>
    <form onSubmit={event => void submit(event)}>
      <fieldset className="mx-0 mt-5 min-w-0 border-0 p-0" disabled={busy}>
        <label className={formLabel}>Tên bài<input name="title" required maxLength={160}/></label>
        <label className={formLabel}>Đường dẫn YouTube<input name="youtube" type="url" required placeholder="https://www.youtube.com/watch?v=…"/></label>
        <label className={formLabel}>Tệp âm thanh <input className={uploadField} name="audio" type="file" accept=".mp3,.wav,.m4a,.aac,.ogg,.webm" required/></label>
        <label className={formLabel}>Lời thoại có mốc phát <input className={uploadField} name="transcript" type="file" accept=".json,application/json" aria-describedby="dictation-format" required/></label>
        <p id="dictation-format" className="text-sm leading-relaxed text-study-muted">Tệp JSON có mảng <code>segments</code>. Mỗi câu có <code>text</code>, <code>startMs</code> và <code>endMs</code> tính theo tệp âm thanh.</p>
      </fieldset>
      {error && <p className="text-sm text-study-error" role="alert">{error}</p>}
      <div className="mt-4 flex flex-wrap justify-end gap-2.5">
        <button type="button" className={secondaryButton} onClick={onCancel} disabled={busy}>Hủy</button>
        <button type="submit" className={primaryButton} disabled={busy}>{busy ? 'Đang tải lên và lưu…' : 'Lưu bài nghe'}</button>
      </div>
    </form>
  </section>;
}

export function DictationLibrary({uid}: {uid: string}) {
  const [state, setState] = useState<{lessons: Lesson[]; loading: boolean; error: string}>({lessons: [], loading: true, error: ''});
  const [retry, setRetry] = useState(0);
  const [importOpen, setImportOpen] = useState(false);
  const [opening, setOpening] = useState(false);
  const [openError, setOpenError] = useState('');
  const [opened, setOpened] = useState<{lesson: Lesson; url: string; sourceUrl: string} | null>(null);
  const active = opened && (state.lessons.find(lesson => lesson.id === opened.lesson.id) ?? opened.lesson);

  useEffect(() => {
    const onError = () => setState(current => ({...current, loading: false, error: 'Không tải được danh sách bài nghe. Hãy kiểm tra quyền Firestore.'}));
    try {
      return observeLessons(uid, lessons => setState({lessons, loading: false, error: ''}), onError);
    } catch {
      onError();
    }
  }, [uid, retry]);

  async function open(lesson: Lesson) {
    setOpening(true);
    setOpenError('');
    try {
      readSegments(lesson.segments, lesson.audioDurationMs);
      const sourceUrl = readYouTubeSource(lesson.youtube?.url ?? '').url;
      const url = await getLessonAudio(uid, lesson.id);
      setOpened({lesson, url, sourceUrl});
    } catch (error) {
      setOpenError(error instanceof Error && !('code' in error) ? error.message : 'Không tải được âm thanh. Hãy kiểm tra quyền Firebase Storage.');
    } finally {
      setOpening(false);
    }
  }

  return <main className="mx-auto max-w-[1060px] px-4 pt-[clamp(2rem,6vw,4.25rem)] pb-16 sm:px-6">
    <div className="mb-8">
      {active && <button className={secondaryButton} type="button" onClick={() => setOpened(null)}>← Danh sách bài</button>}
      <h1 className="mx-0 mt-2 mb-3 font-study-heading text-[clamp(2.25rem,6vw,3.75rem)] leading-none font-normal tracking-tight [overflow-wrap:anywhere]">
        {active ? active.title : 'Nghe chép chính tả'}
      </h1>
      {active && opened && <p className="m-0 text-study-muted">{active.segments.length} câu · <a className={`${focusRing} text-study-accent`} href={opened.sourceUrl} target="_blank" rel="noreferrer">Video nguồn trên YouTube ↗</a></p>}
    </div>
    {active && opened ? <DictationExercise key={active.id} lesson={active} audioUrl={opened.url} uid={uid}/> : <>
      {!storage && <p className="text-study-error" role="alert">Chưa cấu hình Firebase Storage cho bài nghe chép.</p>}
      {state.error && <div className="mb-4">
        <p className="text-study-error" role="alert">{state.error}</p>
        <button className={secondaryButton} type="button" onClick={() => {
          setState(current => ({...current, loading: true, error: ''}));
          setRetry(current => current + 1);
        }}>Thử lại</button>
      </div>}
      {openError && <p className="text-study-error" role="alert">{openError}</p>}
      {importOpen ? <ImportLesson uid={uid} onDone={() => setImportOpen(false)} onCancel={() => setImportOpen(false)}/>
        : <section className={card} aria-labelledby="dictation-library-title">
          <div className={cardHeader}>
            <h2 id="dictation-library-title" className={cardHeading}>Bài nghe của bạn</h2>
            <button type="button" className={secondaryButton} disabled={!storage || opening} onClick={() => setImportOpen(true)}>Nhập tệp thủ công</button>
          </div>
          <CreateFromYouTube uid={uid} disabled={!storage || opening} onDone={lesson => void open(lesson)}/>
          {state.loading ? <p role="status">Đang tải danh sách bài…</p> : !state.error && state.lessons.length === 0
            ? <p>Chưa có bài nghe.</p> : null}
          {state.lessons.length > 0 && <ul className="mx-0 mt-4 mb-0 list-none p-0">
            {state.lessons.map(lesson => <li key={lesson.id}><button type="button" className={`${focusRing} flex min-h-14 w-full items-center justify-between gap-3 border-0 border-b border-study-line bg-white px-1 py-3 text-left text-study-text hover:bg-green-50`} disabled={opening || !storage} onClick={() => void open(lesson)}>
              <span className="min-w-0 [overflow-wrap:anywhere]"><strong className="block text-sm">{lesson.title}</strong><small className="mt-1 block text-study-muted">{lesson.segments?.length ?? 0} câu</small></span><span aria-hidden="true">→</span>
            </button></li>)}
          </ul>}
          {opening && <p role="status">Đang tải âm thanh…</p>}
        </section>}
    </>}
  </main>;
}

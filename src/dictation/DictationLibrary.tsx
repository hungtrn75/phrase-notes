import {useEffect, useRef, useState, type FormEvent} from 'react';
import {storage} from '../firebase';
import {DictationExercise} from './Dictation';
import {readSegments, readYouTubeSource, type Lesson} from './lesson';
import {addLesson, getAudioType, getLessonAudio, observeLessons} from './repository';
import './dictation.css';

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

  return <section className="dictation-card dictation-import" aria-labelledby="dictation-import-title">
    <h2 id="dictation-import-title">Nhập bài từ YouTube</h2>
    <form onSubmit={event => void submit(event)}>
      <fieldset disabled={busy}>
        <label>Tên bài<input name="title" required maxLength={160}/></label>
        <label>Đường dẫn YouTube<input name="youtube" type="url" required placeholder="https://www.youtube.com/watch?v=…"/></label>
        <label>Tệp âm thanh <input name="audio" type="file" accept=".mp3,.wav,.m4a,.aac,.ogg,.webm" required/></label>
        <label>Lời thoại có mốc phát <input name="transcript" type="file" accept=".json,application/json" aria-describedby="dictation-format" required/></label>
        <p id="dictation-format">Tệp JSON có mảng <code>segments</code>. Mỗi câu có <code>text</code>, <code>startMs</code> và <code>endMs</code> tính theo tệp âm thanh.</p>
      </fieldset>
      {error && <p className="dictation-error" role="alert">{error}</p>}
      <div className="dictation-import-actions">
        <button type="button" className="button subtle" onClick={onCancel} disabled={busy}>Hủy</button>
        <button type="submit" className="button primary" disabled={busy}>{busy ? 'Đang tải lên và lưu…' : 'Lưu bài nghe'}</button>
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
  const [opened, setOpened] = useState<{id: string; url: string; sourceUrl: string} | null>(null);
  const active = opened && state.lessons.find(lesson => lesson.id === opened.id);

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
      setOpened({id: lesson.id, url, sourceUrl});
    } catch (error) {
      setOpenError(error instanceof Error && !('code' in error) ? error.message : 'Không tải được âm thanh. Hãy kiểm tra quyền Firebase Storage.');
    } finally {
      setOpening(false);
    }
  }

  return <main className="dictation-page">
    <div className="dictation-heading">
      {active && <button className="button subtle dictation-back" type="button" onClick={() => setOpened(null)}>← Danh sách bài</button>}
      <h1>{active ? active.title : 'Nghe chép chính tả'}</h1>
      {active && opened && <p>{active.segments.length} câu · <a href={opened.sourceUrl} target="_blank" rel="noreferrer">Video nguồn trên YouTube ↗</a></p>}
    </div>
    {active && opened ? <DictationExercise key={active.id} lesson={active} audioUrl={opened.url} uid={uid}/> : <>
      {!storage && <p className="dictation-error" role="alert">Chưa cấu hình Firebase Storage cho bài nghe chép.</p>}
      {state.error && <div className="dictation-list-error">
        <p className="dictation-error" role="alert">{state.error}</p>
        <button className="button subtle" type="button" onClick={() => {
          setState(current => ({...current, loading: true, error: ''}));
          setRetry(current => current + 1);
        }}>Thử lại</button>
      </div>}
      {openError && <p className="dictation-error" role="alert">{openError}</p>}
      {importOpen ? <ImportLesson uid={uid} onDone={() => setImportOpen(false)} onCancel={() => setImportOpen(false)}/>
        : <section className="dictation-card" aria-labelledby="dictation-library-title">
          <div className="dictation-exercise-heading">
            <h2 id="dictation-library-title">Bài nghe của bạn</h2>
            <button type="button" className="button primary" disabled={!storage || opening} onClick={() => setImportOpen(true)}>Nhập bài từ YouTube</button>
          </div>
          {state.loading ? <p role="status">Đang tải danh sách bài…</p> : !state.error && state.lessons.length === 0
            ? <p>Chưa có bài nghe. Nhập audio và lời thoại đã căn mốc để bắt đầu.</p> : null}
          {state.lessons.length > 0 && <ul className="dictation-lesson-list">
            {state.lessons.map(lesson => <li key={lesson.id}><button type="button" className="doc-item" disabled={opening || !storage} onClick={() => void open(lesson)}>
              <span><strong>{lesson.title}</strong><small>{lesson.segments?.length ?? 0} câu</small></span><span className="arrow" aria-hidden="true">→</span>
            </button></li>)}
          </ul>}
          {opening && <p role="status">Đang tải âm thanh…</p>}
        </section>}
    </>}
  </main>;
}

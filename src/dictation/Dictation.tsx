import {useEffect, useRef, useState, type FormEvent} from 'react';
import {normalizeAnswer, type Lesson, type SavedAttempt} from './lesson';
import {resetProgress, saveProgress} from './repository';

type Draft = {input: string; result?: 'incorrect'};
type Attempt = Draft | SavedAttempt;

function isFinished(attempt?: Attempt) {
  return attempt?.result === 'correct' || attempt?.result === 'revealed';
}

export function DictationExercise({lesson, audioUrl, uid}: {lesson: Lesson; audioUrl: string; uid: string}) {
  const [index, setIndex] = useState(0);
  const [drafts, setDrafts] = useState<Partial<Record<string, Draft>>>({});
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState('');
  const [showSummary, setShowSummary] = useState(false);
  const [speed, setSpeed] = useState(1);
  const [playing, setPlaying] = useState(false);
  const [audioError, setAudioError] = useState('');
  const player = useRef<HTMLAudioElement>(null);
  const answer = useRef<HTMLInputElement>(null);
  const cutoff = useRef<number | null>(null);
  const playbackRequest = useRef(0);
  const savingNow = useRef(false);
  const attempts = {...drafts, ...lesson.progress};
  const segment = lesson.segments[index];
  const attempt = attempts[segment.id] ?? {input: ''};
  const finished = isFinished(attempt);
  const completed = lesson.segments.filter(item => isFinished(attempts[item.id])).length;
  const correct = lesson.segments.filter(item => attempts[item.id]?.result === 'correct').length;

  function stopAudio() {
    playbackRequest.current++;
    cutoff.current = null;
    player.current?.pause();
    setPlaying(false);
  }

  function checkAudioBoundary() {
    if (player.current && cutoff.current !== null && player.current.currentTime >= cutoff.current) stopAudio();
  }

  useEffect(() => {
    const audio = player.current;
    return () => {
      playbackRequest.current++;
      audio?.pause();
    };
  }, []);

  useEffect(() => {
    if (!playing) return;
    let frame: number;
    function check() {
      checkAudioBoundary();
      if (cutoff.current !== null) frame = requestAnimationFrame(check);
    }
    frame = requestAnimationFrame(check);
    return () => cancelAnimationFrame(frame);
  }, [playing]);

  async function playAudio() {
    const audio = player.current;
    if (!audio) return;
    stopAudio();
    const request = playbackRequest.current;
    setAudioError('');
    try {
      if (audio.error) audio.load();
      audio.currentTime = segment.startMs / 1000;
      audio.playbackRate = speed;
      cutoff.current = segment.endMs / 1000;
      setPlaying(true);
      await audio.play();
    } catch {
      // A later replay, stop or navigation can cancel this request.
      if (request !== playbackRequest.current) return;
      stopAudio();
      setAudioError('Không phát được âm thanh. Hãy thử nghe lại.');
    }
  }

  function selectSentence(next: number) {
    stopAudio();
    setAudioError('');
    setSaveError('');
    setShowSummary(false);
    setIndex(next);
  }

  function editDraft(next: Draft) {
    setDrafts(current => ({...current, [segment.id]: next}));
    setSaveError('');
  }

  async function persist(write: () => Promise<void>, onSuccess: () => void) {
    if (savingNow.current) return;
    savingNow.current = true;
    setSaving(true);
    setSaveError('');
    try {
      await write();
      onSuccess();
    } catch {
      setSaveError('Không lưu được tiến độ. Hãy thử lại.');
    } finally {
      savingNow.current = false;
      setSaving(false);
    }
  }

  function saveAttempt(next: SavedAttempt | null) {
    return persist(() => saveProgress(uid, lesson.id, segment.id, next), () => {
      setDrafts(current => ({...current, [segment.id]: undefined}));
      if (next === null) answer.current?.focus({preventScroll: true});
    });
  }

  function restart() {
    return persist(() => resetProgress(uid, lesson.id), () => {
      setDrafts({});
      selectSentence(0);
    });
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (savingNow.current) return;
    if (finished) {
      if (completed === lesson.segments.length) {
        stopAudio();
        setShowSummary(true);
      } else {
        const next = lesson.segments.findIndex((item, position) => position > index && !isFinished(attempts[item.id]));
        selectSentence(next === -1 ? lesson.segments.findIndex(item => !isFinished(attempts[item.id])) : next);
        answer.current?.focus({preventScroll: true});
      }
      return;
    }

    const typed = normalizeAnswer(attempt.input);
    if (!typed) return;
    if (typed === normalizeAnswer(segment.text)) void saveAttempt({input: attempt.input, result: 'correct'});
    else editDraft({input: attempt.input, result: 'incorrect'});
  }

  const feedback = attempt.result === 'incorrect' ? 'Chưa chính xác. Hãy nghe lại và sửa câu bạn đã gõ.'
    : attempt.result === 'correct' ? 'Chính xác!' : attempt.result === 'revealed' ? 'Đáp án' : '';

  return <>
    <audio ref={player} src={audioUrl} preload="metadata" onTimeUpdate={checkAudioBoundary} onEnded={stopAudio}/>
    <div className="dictation-layout">
      <aside className="dictation-card dictation-progress" aria-label="Tiến độ bài nghe">
        <h2>Tiến độ</h2>
        <p>{completed}/{lesson.segments.length} câu đã xong</p>
        <progress aria-label="Số câu đã xong" value={completed} max={lesson.segments.length}/>
        <nav className="dictation-sentences" aria-label="Chọn câu">
          {lesson.segments.map((item, position) => {
            const result = attempts[item.id]?.result;
            const label = result === 'correct' ? 'đã gõ đúng' : result === 'revealed' ? 'đã xem đáp án' : 'chưa xong';
            return <button key={item.id} type="button" disabled={saving} aria-label={`Câu ${position + 1}, ${label}`}
              aria-current={!showSummary && index === position ? 'step' : undefined}
              data-result={isFinished(attempts[item.id]) ? result : undefined}
              onClick={() => selectSentence(position)}>{position + 1}</button>;
          })}
        </nav>
      </aside>
      {showSummary ? <section className="dictation-card dictation-summary" aria-labelledby="dictation-result">
        <h2 id="dictation-result">Hoàn thành bài nghe</h2>
        <p><strong>{correct}/{lesson.segments.length}</strong> câu gõ đúng</p>
        <p>{completed - correct} câu đã xem đáp án</p>
        {saveError && <p className="dictation-error" role="alert">{saveError}</p>}
        <button className="button primary" type="button" disabled={saving} onClick={() => void restart()}>{saving ? 'Đang lưu…' : 'Làm lại bài'}</button>
      </section> : <section className="dictation-card dictation-exercise" aria-labelledby="dictation-sentence">
        <div className="dictation-exercise-heading">
          <h2 id="dictation-sentence">Câu {index + 1} / {lesson.segments.length}</h2>
          <label className="dictation-speed">Tốc độ
            <select value={speed} onChange={event => {
              const rate = Number(event.target.value);
              setSpeed(rate);
              if (player.current) player.current.playbackRate = rate;
            }}>
              <option value={0.75}>0,75×</option><option value={1}>1×</option><option value={1.25}>1,25×</option>
            </select>
          </label>
        </div>
        <div className="dictation-player">
          <button type="button" className="button primary" onClick={() => void playAudio()}><span aria-hidden="true">▶</span>{playing ? 'Phát lại' : 'Nghe câu này'}</button>
          <button type="button" className="button subtle" disabled={!playing} onClick={stopAudio}>Dừng</button>
        </div>
        {audioError && <p className="dictation-error" role="alert">{audioError}</p>}
        <form onSubmit={submit}>
          <label className="dictation-answer">Gõ câu bạn nghe được
            <input ref={answer} type="text" lang="en" maxLength={500} value={attempt.input} onChange={event => editDraft({input: event.target.value})}
              placeholder="Nhập câu tiếng Anh…" autoComplete="off" autoCapitalize="none" spellCheck={false}
              readOnly={finished || saving} aria-invalid={attempt.result === 'incorrect'} aria-describedby="dictation-feedback"/>
          </label>
          <div id="dictation-feedback" className="dictation-feedback" data-result={attempt.result} role="status">
            {feedback && <strong>{feedback}</strong>}
            {finished && <p lang="en">{segment.text}</p>}
          </div>
          {saveError && <p className="dictation-error" role="alert">{saveError}</p>}
          <div className="dictation-actions">
            <button type="button" className="button subtle" disabled={saving || index === 0} onClick={() => selectSentence(index - 1)}>← Câu trước</button>
            {finished ? <button type="button" disabled={saving} className="button subtle" onClick={() => void saveAttempt(null)}>Làm lại câu</button>
              : <button type="button" disabled={saving} className="button subtle" onClick={() => void saveAttempt({input: attempt.input, result: 'revealed'})}>Xem đáp án</button>}
            <button className="button primary" type="submit" disabled={saving || (!finished && !normalizeAnswer(attempt.input))}>
              {saving ? 'Đang lưu…' : finished ? (completed === lesson.segments.length ? 'Xem kết quả' : 'Câu tiếp →') : 'Kiểm tra'}
            </button>
          </div>
        </form>
      </section>}
    </div>
  </>;
}

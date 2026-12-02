import {phraseKey,type ChunkSource} from './chunkLibrary';
import {emptyLibrary,PracticeChangeError,practiceSyncError,updatePractice} from './practiceRepository';
import {useEffect,useRef,useState, type FormEvent} from 'react';
import {apiFetch} from './api';
import {parseChunkInput} from './chunkInput';
import {englishLevels,type EnglishLevel} from './geminiKeys';
import {PracticeGlossary,SpeakingExercise,type PracticeFeedback as Feedback,type PracticeRecording,type SpokenFeedback,type SpokenTurn,type Vocabulary} from './SpeakingExercise';
import {dailyReviews,dueReviews,modes,recordIssue,recordReview,reviewId,type Chunk,type Library,type Mode,type RecurringIssue} from './reviewSchedule';
import './chunk-practice.css';

type Task = Chunk & {mode:Mode; chunkId:string; focus?:RecurringIssue; avoid?:string};
type Question = {id:string; question:string; example:string; hints:string[]; glossary:Vocabulary[]};
type Exercise = Task & Question & {level:EnglishLevel};

const modeNames = {recall:'Tự nhớ cụm từ',translation:'Dịch Việt → Anh',speaking:'Luyện nói'};
const verdictNames = {correct:'Dùng cụm đúng', partial:'Gần đúng', retry:'Cần ôn lại'};

function Sources({sources}:{sources?:ChunkSource[]}) {
  if (!sources?.length) return null;
  return <details className="chunk-hints">
    <summary>Ngữ cảnh gốc ({sources.length})</summary>
    {sources.map(source=>{
      const query = new URLSearchParams({document:source.documentId,annotation:source.annotationId,
        start:String(source.start),end:String(source.end)});
      return <div key={source.documentId+':'+source.start+':'+source.end}>
        <blockquote lang="en">{source.sentence}</blockquote>
        {source.meaning&&<p>{source.meaning}</p>}
        <a href={'?'+query.toString()} target="_blank" rel="noopener noreferrer">Về đoạn gốc · {source.title}</a>
      </div>;
    })}
  </details>;
}

function makeTask(chunk:Chunk,mode:Mode,focus?:RecurringIssue):Task {
  return {...chunk,id:reviewId(chunk.id,mode),chunkId:chunk.id,mode,focus};
}

function taskPayload(task:Task) {
  return {id:task.id,phrase:task.phrase,context:task.context,sourceExample:task.sources?.[0]?.sentence.slice(0,900),mode:task.mode,focus:task.focus?.note,avoid:task.avoid};
}

async function requestPractice<T>(apiKey:string, payload:unknown):Promise<T> {
  const headers:Record<string,string> = {'Content-Type':'application/json'};
  if (apiKey) headers['x-gemini-api-key'] = apiKey;
  const response = await apiFetch('/api/chunk-practice',{method:'POST',headers,body:JSON.stringify(payload)});
  const result = await response.json().catch(()=>null);
  if (!response.ok || !result) throw new Error(result?.error || 'Không thể kết nối dịch vụ ôn cụm từ.');
  return result as T;
}

export function ChunkPractice({uid, syncedLibrary, syncFailed, retrySync, apiKey, level, onSettings}:{
  uid:string; syncedLibrary:Library|null; syncFailed:boolean; retrySync:()=>void;
  apiKey:string; level:EnglishLevel; onSettings:()=>void;
}) {
  const library = syncedLibrary ?? emptyLibrary;
  const reachedTarget = useRef(false);
  useEffect(()=>{
    const target = location.hash.slice(1);
    if (!syncedLibrary || reachedTarget.current || !target.startsWith('chunk-')) return;
    const row = document.getElementById(target);
    if (row) {
      row.scrollIntoView({block:'center'});
      reachedTarget.current = true;
    }
  },[syncedLibrary]);
  const [batch,setBatch] = useState('');
  const [mode,setMode] = useState<Mode|'mixed'>('mixed');
  const [exercises,setExercises] = useState<Exercise[]>([]);
  const [results,setResults] = useState<Feedback[]>([]);
  const [answer,setAnswer] = useState('');
  const [feedback,setFeedback] = useState<Feedback|null>(null);
  const [busy,setBusy] = useState(false);
  const [error,setError] = useState('');
  const [saving,setSaving] = useState(false);
  const [saveError,setSaveError] = useState('');
  const [editing,setEditing] = useState<Chunk|null>(null);

  const exercise = exercises[results.length];
  const finished = exercises.length > 0 && !exercise;
  const toRetry = exercises.filter((_,index)=>results[index]?.verdict !== 'correct');
  const today = dailyReviews(library);
  const dueCount = dueReviews(library).length;
  const weakSpots = library.issues.filter(issue=>issue.count>=2).sort((a,b)=>b.count-a.count||b.lastSeen-a.lastSeen);
  const canStart = !busy && !saving && !editing && library.chunks.length>0;

  async function saveLibrary(change:(current:Library)=>Library) {
    if (saving) return false;
    setSaving(true);
    setSaveError('');
    try {
      await updatePractice(uid,current=>({library:change(current)}));
      return true;
    } catch (reason) {
      setSaveError(reason instanceof Error ? reason.message : practiceSyncError);
      return false;
    } finally {
      setSaving(false);
    }
  }

  async function addChunks(event:FormEvent) {
    event.preventDefault();
    const input = batch;
    const entries = parseChunkInput(input);
    if (!entries.length || entries.some(entry=>entry.phrase.length>240 || entry.context.length>500)) {
      setError('Mỗi cụm hoặc cấu trúc tối đa 240 ký tự, phần giải thích tối đa 500 ký tự.');
      return;
    }
    const candidates = entries.map(entry=>({...entry,id:crypto.randomUUID()}));
    if (await saveLibrary(current=>{
      const seen = new Set(current.chunks.map(chunk=>phraseKey(chunk.phrase)));
      const additions = candidates.filter(chunk=>{
        const key = phraseKey(chunk.phrase);
        if (seen.has(key)) return false;
        seen.add(key);
        return true;
      });
      if (!additions.length) throw new PracticeChangeError('Các cụm này đã có trong danh sách.');
      return {...current,chunks:[...current.chunks,...additions]};
    })) {
      setBatch(current=>current===input?'':current);
      setError('');
    }
  }

  function resetSession(next:Exercise[] = []) {
    setExercises(next);
    setResults([]);
    setFeedback(null);
    setAnswer('');
    setError('');
    setSaveError('');
  }

  function startManual() {
    const chosenModes:Mode[] = mode==='mixed'?['recall','translation']:[mode];
    const tasks = chosenModes.flatMap(chosenMode=>[...library.chunks].sort((a,b)=>
      (library.progress[reviewId(a.id,chosenMode)]?.reviewedAt??0)
      -(library.progress[reviewId(b.id,chosenMode)]?.reviewedAt??0),
    ).slice(0,chosenMode==='speaking'?2:4).map(chunk=>makeTask(chunk,chosenMode)));
    void start(tasks);
  }

  function startDaily() {
    void start(dailyReviews(library).map(({chunk,mode})=>makeTask(chunk,mode)));
  }

  function startDrill() {
    const picked = new Set<string>();
    const tasks:Task[] = [];
    for (const issue of weakSpots) {
      const chunk = library.chunks.find(entry=>entry.id===issue.chunkId);
      if (!chunk || picked.has(chunk.id)) continue;
      picked.add(chunk.id);
      tasks.push(makeTask(chunk,'translation',issue));
      if (tasks.length===5) break;
    }
    void start(tasks);
  }

  async function start(tasks:Task[]) {
    if (!tasks.length || !canStart) return;
    setBusy(true);
    setError('');
    try {
      const {questions} = await requestPractice<{questions:Question[]}>(apiKey,{
        action:'generate',level,
        items:tasks.map(taskPayload),
      });
      const byId = new Map(questions.map(question=>[question.id,question]));
      resetSession(tasks.map(task=>{
        const question = byId.get(task.id);
        if (!question) throw new Error('Bài ôn bị thiếu câu hỏi. Hãy thử lại.');
        return {...task,...question,level};
      }));
    } catch (reason) {
      setError(reason instanceof Error?reason.message:'Không tạo được bài ôn.');
    } finally {
      setBusy(false);
    }
  }

  function saveResult(exercise:Exercise,result:Feedback) {
    const now = Date.now();
    return saveLibrary(current=>{
      const chunk = current.chunks.find(item=>item.id===exercise.chunkId);
      if (!chunk || chunk.phrase!==exercise.phrase || chunk.context!==exercise.context) {
        throw new PracticeChangeError('Cụm này đã thay đổi. Hãy mở một bài ôn mới.');
      }
      return {
        ...current,
        progress:{
          ...current.progress,
          [exercise.id]:recordReview(current.progress[exercise.id],result.verdict,now),
        },
        issues:recordIssue(current.issues,exercise.chunkId,result.verdict,result.issue,exercise.focus?.kind,now),
      };
    });
  }

  async function showFeedback(exercise:Exercise,result:Feedback) {
    if (await saveResult(exercise,result)) setFeedback(result);
  }

  function submitSpoken(exercise:Exercise,question:string,audio:PracticeRecording,prior?:SpokenTurn) {
    return requestPractice<SpokenFeedback>(apiKey,{
      action:'speak',level:exercise.level,item:{...taskPayload(exercise),question},audio,prior,
    });
  }

  async function completeSpoken(exercise:Exercise,result:Feedback) {
    if (await saveResult(exercise,result)) setResults(previous=>[...previous,result]);
  }

  async function grade(event:FormEvent) {
    event.preventDefault();
    if (!exercise || !answer.trim() || feedback || busy || saving) return;
    setBusy(true);
    setError('');
    const {question} = exercise;
    try {
      await showFeedback(exercise, await requestPractice<Feedback>(apiKey,{
        action:'grade', level:exercise.level, item:{...taskPayload(exercise),question}, answer:answer.trim(),
      }));
    } catch (reason) {
      setError(reason instanceof Error?reason.message:'Không thể chấm câu trả lời.');
    } finally {
      setBusy(false);
    }
  }

  function nextQuestion() {
    if (!exercise || !feedback) return;
    setResults([...results,feedback]);
    setAnswer('');
    setFeedback(null);
    setError('');
  }

  async function saveEdit(event:FormEvent) {
    event.preventDefault();
    if (!editing?.phrase.trim()) return;
    const phrase = editing.phrase.trim();
    const context = editing.context.trim();
    if (await saveLibrary(current=>{
      const previous = current.chunks.find(chunk=>chunk.id===editing.id);
      if (!previous) throw new PracticeChangeError('Cụm này đã được xóa trên thiết bị khác.');
      if (current.chunks.some(chunk=>chunk.id!==editing.id && phraseKey(chunk.phrase)===phraseKey(phrase))) {
        throw new PracticeChangeError('Cụm này đã có trong danh sách.');
      }
      const next = previous.phrase!==phrase || previous.context!==context ? clearReviews(current,editing.id) : current;
      return {...next,chunks:current.chunks.map(chunk=>chunk.id===editing.id?{...chunk,phrase,context}:chunk)};
    })) setEditing(null);
  }

  function clearReviews(current:Library, id:string):Library {
    const progress = {...current.progress};
    for (const skill of modes) delete progress[reviewId(id,skill)];
    return {...current,progress,issues:current.issues.filter(issue=>issue.chunkId!==id)};
  }

  return <main className="chunk-workspace">
    <h1>Ôn cụm từ với Gemini</h1>
    {error&&<p className="chunk-error" role="alert">{error} <button type="button" onClick={onSettings}>Cài đặt</button></p>}
    {saveError&&<p className="chunk-error" role="alert">{saveError}</p>}
    {syncFailed&&<p className="chunk-error" role="alert">{practiceSyncError} <button type="button" onClick={retrySync}>Thử lại</button></p>}
    {!syncedLibrary && !syncFailed && <p role="status">Đang đồng bộ thư viện cụm từ…</p>}

    {syncedLibrary && (exercise ? <section className="card chunk-card">
      <div className="chunk-meta">
        <span>Câu {results.length+1}/{exercises.length} · {modeNames[exercise.mode]} · {exercise.level}</span>
        <button type="button" className="button subtle" disabled={busy || saving} onClick={()=>resetSession()}>Về danh sách</button>
      </div>
      <Sources key={exercise.id} sources={exercise.sources}/>
      {exercise.mode==='speaking' ? <SpeakingExercise
        key={exercise.id}
        opening={exercise.question}
        hints={exercise.hints}
        submit={(question,audio,prior)=>submitSpoken(exercise,question,audio,prior)}
        complete={result=>void completeSpoken(exercise,result)}
        saving={saving}
      /> : <>
      <h2>{exercise.question}</h2>
      <p className="chunk-meta">{exercise.mode==='recall'?'Dùng cụm phù hợp để viết một câu tiếng Anh.':'Dịch câu trên sang tiếng Anh theo cách bạn sẽ nói.'}</p>
      {!feedback&&<details className="chunk-hints" key={'hints-'+exercise.id}>
        <summary>Gợi ý</summary>
        {exercise.hints.length>0 ? <ul>{exercise.hints.map((hint,index)=><li key={index}>{hint}</li>)}</ul>
          : <p>{exercise.mode==='recall'
           ? 'Xác định ai đang nói, họ muốn làm gì và trong tình huống nào. Sau đó thử nhớ một cụm phù hợp.'
           : 'Tách câu thành người thực hiện, hành động và các chi tiết như thời gian hoặc người nhận.'}</p>}
      </details>}
      <form onSubmit={grade}>
        <label>Câu trả lời tiếng Anh
          <textarea rows={3} maxLength={1500} value={answer} onChange={event=>setAnswer(event.target.value)}
            disabled={busy || saving || !!feedback} placeholder="Thử viết lại bằng lời của bạn…" />
        </label>
        {!feedback&&<div className="chunk-actions">
          <button className="button primary" disabled={busy || saving || !answer.trim()}>{busy?'Đang nhận xét…':'Kiểm tra câu trả lời'}</button>
          <button type="button" className="button subtle" disabled={busy || saving} onClick={()=>{
            setError('');
            void showFeedback(exercise,{verdict:'retry',feedback:'Hãy thử đặt một câu khác với cụm này khi ôn lại.',natural:exercise.example,glossary:exercise.glossary,issue:null});
          }}>Xem câu mẫu</button>
        </div>}
      </form>
      {feedback&&<div className="chunk-feedback" aria-live="polite">
        <strong>{verdictNames[feedback.verdict]} · <span lang="en">{exercise.phrase}</span></strong>
        <p>{feedback.feedback}</p>
        <p className="chunk-example" lang="en">{feedback.natural}</p>
        <PracticeGlossary key={exercise.id} terms={feedback.glossary}/>
        <button type="button" className="button primary" onClick={nextQuestion}>{results.length+1===exercises.length?'Xem kết quả':'Câu tiếp theo'}</button>
      </div>}
      </>}
    </section> : finished ? <section className="card chunk-card">
      <h2>Đã hoàn thành {results.length} câu</h2>
      <p>{results.length-toRetry.length} câu dùng đúng cụm · {toRetry.length} câu cần ôn thêm</p>
      {toRetry.length>0&&<ul className="chunk-retry-list">{toRetry.map(task=><li key={task.id}><strong lang="en">{task.phrase}</strong> · {modeNames[task.mode]}</li>)}</ul>}
      <div className="chunk-actions">
        {toRetry.length>0&&<button className="button primary" disabled={busy || saving} onClick={()=>void start(toRetry.map(task=>({...task,avoid:task.question})))}>{busy?'Đang tạo tình huống mới…':'Luyện lại với đề mới'}</button>}
        <button className="button subtle" disabled={busy || saving} onClick={()=>resetSession()}>Về danh sách</button>
      </div>
    </section> : <>
    <section className="card chunk-today">
      <div>
        <h2>Ôn hôm nay</h2>
        <p>{today.length ? `Buổi này có ${today.length} câu, ưu tiên các cụm bạn còn vướng. ${dueCount>today.length?`Còn ${dueCount-today.length} lượt đến hạn sau buổi này.`:''}`
          : library.chunks.length?'Bạn đã ôn hết các lượt đến hạn. Bạn vẫn có thể luyện thêm theo ý muốn.':'Thêm cụm từ của bạn để bắt đầu buổi ôn đầu tiên.'}</p>
        {today.length>0&&<p className="chunk-meta">{modes.map(skill=>{
          const count = today.filter(task=>task.mode===skill).length;
          return count?`${count} ${modeNames[skill].toLowerCase()}`:'';
        }).filter(Boolean).join(' · ')}</p>}
      </div>
      <button type="button" className="button primary" disabled={!today.length||!canStart} onClick={startDaily}>
        {busy?'Đang tạo bài…':'Bắt đầu ôn hôm nay'}
      </button>
    </section>
    <div className="chunk-grid">
      <section className="card chunk-card">
        <h2>Thêm cụm từ hoặc cấu trúc</h2>
        <form onSubmit={addChunks}>
          <label>Mỗi dòng một cụm hoặc cấu trúc. Thêm nghĩa sau dấu <code>|</code> hoặc dùng các dòng gạch đầu dòng bên dưới để giải thích từng phần của cấu trúc.
            <textarea rows={6} value={batch} maxLength={40000} onChange={event=>setBatch(event.target.value)}
              placeholder={'circle back on | hẹn trao đổi lại sau cuộc họp\n\nHand off + something + to + someone\n* Hand off: chuyển giao, bàn giao\n* Something: công việc hoặc trách nhiệm\n* To someone: cho một người hoặc đội khác'} />
          </label>
          <button className="button primary" disabled={!batch.trim() || busy || saving}>Thêm vào danh sách</button>
        </form>
        <h2>Luyện thêm</h2>
        <p className="chunk-meta">Trình độ bài mới: <strong>{level} · {englishLevels[level]}</strong>{' '}
          <button type="button" className="chunk-settings-link" onClick={onSettings}>Đổi trình độ</button>
        </p>
        <label>Kiểu luyện
          <select value={mode} disabled={busy || saving} onChange={event=>setMode(event.target.value as typeof mode)}>
            <option value="mixed">Kết hợp cả hai</option>
            <option value="recall">{modeNames.recall}</option>
            <option value="translation">{modeNames.translation}</option>
            <option value="speaking">{modeNames.speaking}</option>
          </select>
        </label>
        <p className="chunk-meta">Gemini nhận các cụm được chọn, bối cảnh và câu trả lời để tạo và chấm bài.</p>
        <button className="button primary" disabled={!canStart} onClick={startManual}>
          {busy?'Đang tạo câu hỏi…':'Bắt đầu ôn bài'}
        </button>
      </section>
      <div className="chunk-side">
      <section className="card chunk-card">
        <h2>Lỗi hay lặp</h2>
        {weakSpots.length ? <>
          <ul className="chunk-issues">{weakSpots.map(issue=><li key={issue.chunkId+':'+issue.kind}>
            <strong lang="en">{library.chunks.find(chunk=>chunk.id===issue.chunkId)?.phrase}</strong>{' '}
            <span className="chunk-meta">· {issue.count} lần</span>
            <p>{issue.note}</p>
          </li>)}</ul>
          <button type="button" className="button primary" disabled={!canStart} onClick={startDrill}>Luyện những lỗi này</button>
        </> : <p className="chunk-meta">Khi cùng một lỗi xuất hiện từ hai lần với một cụm, bạn sẽ thấy nó ở đây và có thể luyện bằng tình huống mới.</p>}
      </section>
      <section className="card chunk-card">
        <h2>Cụm từ của bạn <span className="count">{library.chunks.length}</span></h2>
        {!library.chunks.length&&<p>Thêm các cụm từ giao tiếp hoặc công việc để bắt đầu.</p>}
        <ul className="chunk-list">{library.chunks.map(chunk=><li key={chunk.id} id={'chunk-'+chunk.id}>
          {editing?.id===chunk.id ? <form onSubmit={saveEdit}>
            <label>Cụm từ hoặc cấu trúc<input required maxLength={240} value={editing.phrase} onChange={event=>setEditing({...editing,phrase:event.target.value})}/></label>
            <label>Giải thích hoặc bối cảnh<textarea rows={3} maxLength={500} value={editing.context} onChange={event=>setEditing({...editing,context:event.target.value})}/></label>
            <div className="chunk-actions">
              <button className="button primary" disabled={saving}>Lưu</button>
              <button type="button" className="button subtle" onClick={()=>setEditing(null)}>Hủy</button>
            </div>
          </form> : <>
            <div><strong lang="en">{chunk.phrase}</strong>{chunk.context&&<p>{chunk.context}</p>}<Sources sources={chunk.sources}/></div>
            <button type="button" className="button subtle" disabled={busy || saving} aria-label={'Sửa '+chunk.phrase} onClick={()=>{setEditing(chunk);setError('');}}>Sửa</button>
            <button type="button" className="button subtle" disabled={busy || saving} aria-label={'Xóa '+chunk.phrase} onClick={()=>{
              if (!window.confirm('Xóa cụm này và kết quả ôn của nó?')) return;
              void saveLibrary(current=>({
                ...clearReviews(current,chunk.id),
                chunks:current.chunks.filter(entry=>entry.id!==chunk.id),
              }));
            }}>Xóa</button>
          </>}
        </li>)}</ul>
      </section>
      </div>
    </div></>)}
  </main>;
}

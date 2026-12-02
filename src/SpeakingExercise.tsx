import {useEffect, useRef, useState} from 'react';
import type {Issue,Verdict} from './reviewSchedule';

export type Vocabulary = {term:string;meaning:string};
export type PracticeFeedback = {verdict:Verdict;feedback:string;natural:string;glossary:Vocabulary[];issue:Issue|null};
export type SpokenFeedback = PracticeFeedback & {transcript:string;followUp:string};
export type SpokenTurn = {question:string;answer:string};
export type PracticeRecording = {mimeType:string;data:string};

const formats = [
  ['audio/webm','audio/webm'],
  ['audio/ogg','audio/ogg'],
  ['audio/mp4','audio/m4a'],
  ['audio/wav','audio/wav'],
] as const;
const maxRecordingMs = 30000;

export function PracticeGlossary({terms}:{terms:Vocabulary[]}) {
  if (!terms.length) return null;
  return <details className="chunk-hints">
    <summary>Gợi ý từ vựng trong câu mẫu</summary>
    <dl>{terms.map(({term,meaning})=><div key={term}>
      <dt lang="en">{term}</dt><dd>{meaning}</dd>
    </div>)}</dl>
  </details>;
}

function encodeRecording(blob:Blob,mimeType:string):Promise<PracticeRecording> {
  if (!blob.size || blob.size>1_200_000) return Promise.reject(new Error('Bản ghi trống hoặc quá lớn. Hãy nói lại một câu ngắn.'));
  return new Promise((resolve,reject)=>{
    const reader = new FileReader();
    reader.onload = ()=>{
      const data = String(reader.result).split(',')[1];
      if (data) resolve({mimeType,data});
      else reject(new Error('Không đọc được bản ghi.'));
    };
    reader.onerror = ()=>reject(new Error('Không đọc được bản ghi.'));
    reader.readAsDataURL(blob);
  });
}

export function SpeakingExercise({opening, hints, submit, complete, saving=false}:{
  opening:string;
  hints:string[];
  submit:(question:string, recording:PracticeRecording, prior?:SpokenTurn)=>Promise<SpokenFeedback>;
  complete:(result:PracticeFeedback)=>void;
  saving?:boolean;
}) {
  const [first,setFirst] = useState<SpokenFeedback|null>(null);
  const [reply,setReply] = useState<SpokenFeedback|null>(null);
  const [recording,setRecording] = useState(false);
  const [waitingForMic,setWaitingForMic] = useState(false);
  const [sending,setSending] = useState(false);
  const [clip,setClip] = useState<{blob:Blob;mimeType:string;url:string}|null>(null);
  const [error,setError] = useState('');
  const active = useRef(true);
  const recorder = useRef<MediaRecorder|null>(null);
  const stream = useRef<MediaStream|null>(null);
  const timer = useRef<number|undefined>(undefined);
  const question = first?.followUp || opening;

  useEffect(()=>{
    active.current = true;
    return ()=>{
      active.current = false;
      window.clearTimeout(timer.current);
      if (recorder.current?.state==='recording') recorder.current.stop();
      stream.current?.getTracks().forEach(track=>track.stop());
      if ('speechSynthesis' in window) window.speechSynthesis.cancel();
    };
  },[]);
  useEffect(()=>()=>{if (clip) URL.revokeObjectURL(clip.url);},[clip]);

  function stop() {
    window.clearTimeout(timer.current);
    if (recorder.current?.state==='recording') recorder.current.stop();
  }

  async function record() {
    setError('');
    if (!navigator.mediaDevices?.getUserMedia || !window.MediaRecorder) {
      setError('Trình duyệt này không hỗ trợ ghi âm tại địa chỉ hiện tại.');
      return;
    }
    const format = formats.find(([candidate])=>MediaRecorder.isTypeSupported(candidate));
    if (!format) {
      setError('Trình duyệt này không có định dạng ghi âm được hỗ trợ.');
      return;
    }
    setWaitingForMic(true);
    try {
      if ('speechSynthesis' in window) window.speechSynthesis.cancel();
      const microphone = await navigator.mediaDevices.getUserMedia({audio:true});
      if (!active.current) {
        microphone.getTracks().forEach(track=>track.stop());
        return;
      }
      stream.current = microphone;
      const media = new MediaRecorder(microphone,{mimeType:format[0],audioBitsPerSecond:64000});
      const pieces:BlobPart[] = [];
      recorder.current = media;
      media.ondataavailable = event=>{if (event.data.size) pieces.push(event.data);};
      media.onerror = ()=>{
        if (active.current) setError('Ghi âm bị gián đoạn. Hãy thử lại.');
      };
      media.onstop = ()=>{
        window.clearTimeout(timer.current);
        microphone.getTracks().forEach(track=>track.stop());
        if (!active.current) return;
        const blob = new Blob(pieces,{type:media.mimeType});
        setRecording(false);
        setClip({blob,mimeType:format[1],url:URL.createObjectURL(blob)});
      };
      media.start();
      setClip(null);
      setRecording(true);
      timer.current = window.setTimeout(stop,maxRecordingMs);
    } catch {
      stream.current?.getTracks().forEach(track=>track.stop());
      if (active.current) setError('Không mở được micro. Hãy kiểm tra quyền truy cập rồi thử lại.');
    } finally {
      if (active.current) setWaitingForMic(false);
    }
  }

  function listen() {
    if (!('speechSynthesis' in window)) {
      setError('Trình duyệt này không hỗ trợ đọc câu hỏi thành tiếng.');
      return;
    }
    window.speechSynthesis.cancel();
    const line = new SpeechSynthesisUtterance(question);
    line.lang = 'en-US';
    window.speechSynthesis.speak(line);
  }

  async function send() {
    if (!clip || sending) return;
    setSending(true);
    setError('');
    try {
      const encoded = await encodeRecording(clip.blob,clip.mimeType);
      const prior = first ? {question:opening,answer:first.transcript} : undefined;
      const result = await submit(question,encoded,prior);
      if (active.current) setReply(result);
    } catch (reason) {
      if (active.current) setError(reason instanceof Error ? reason.message : 'Không nhận xét được bản ghi.');
    } finally {
      if (active.current) setSending(false);
    }
  }

  function advance() {
    if (!reply) return;
    if (!first && reply.followUp) {
      setFirst(reply);
      setReply(null);
      setClip(null);
      return;
    }
    // Keep an issue from the opening reply when the follow-up was a different question.
    const outcome = first?.verdict!=='correct' && first?.issue && !reply.issue
      ? {...reply,verdict:reply.verdict==='correct'?first.verdict:reply.verdict,issue:first.issue} : reply;
    complete(outcome);
  }

  return <div className="spoken-practice">
    <h2 lang="en">{question}</h2>
    <div className="chunk-actions">
      <button type="button" className="button subtle" disabled={recording||waitingForMic} onClick={listen}>Nghe câu hỏi</button>
      <span className="chunk-meta">{first?'Lượt hỏi thêm':'Lượt mở đầu'}</span>
    </div>
    {!first&&hints.length>0&&<details className="chunk-hints"><summary>Gợi ý</summary>
      <ul>{hints.map((hint,index)=><li key={index}>{hint}</li>)}</ul>
    </details>}
    {!reply&&<p className="chunk-meta">Trả lời bằng tiếng Anh, tối đa 30 giây. Bản ghi chỉ được gửi đến Gemini khi bạn bấm gửi.</p>}
    {error&&<p className="chunk-error" role="alert">{error}</p>}
    {!reply&&<div className="chunk-actions">
      {recording ? <button type="button" className="button primary" onClick={stop}>Dừng ghi âm</button>
       : <button type="button" className="button primary" disabled={sending||waitingForMic} onClick={record}>
         {waitingForMic?'Đang chờ quyền micro…':clip?'Ghi lại':'Ghi âm câu trả lời'}
       </button>}
      {clip&&!recording&&<button type="button" className="button subtle" disabled={sending} onClick={send}>
        {sending?'Gemini đang nghe…':'Gửi để nhận xét'}
      </button>}
    </div>}
    {clip&&<audio className="spoken-player" controls src={clip.url} aria-label="Nghe lại câu trả lời"/>}
    {reply&&<div className="chunk-feedback" aria-live="polite">
      <strong>Gemini nghe được</strong>
      <p lang="en">{reply.transcript}</p>
      <p>{reply.feedback}</p>
      <p className="chunk-example" lang="en">{reply.natural}</p>
      <PracticeGlossary terms={reply.glossary}/>
      <div className="chunk-actions">
        <button type="button" className="button primary" disabled={saving} onClick={advance}>
          {!first&&reply.followUp?'Trả lời câu hỏi tiếp':'Xong lượt nói'}
        </button>
        <button type="button" className="button subtle" onClick={()=>{setReply(null);setClip(null);}}>Nói lại câu này</button>
      </div>
    </div>}
  </div>;
}

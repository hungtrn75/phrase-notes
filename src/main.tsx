import {apiFetch} from './api';
import React,{lazy,Suspense,useCallback,useEffect,useLayoutEffect,useMemo,useRef,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {Annotation,colors,Doc,fresh,normalize,Placement,selectionOffsets,validate} from './model';
import * as repo from './repository';
import {listLegacy} from './legacy-repository';
import {configured,observeAuth,login,logout,loginError} from './firebase';
import {Shadowing} from './Shadowing';
import {GeminiSettings} from './GeminiSettings';
import {ChunkPractice} from './ChunkPractice';
import {addNoteToLibrary} from './chunkLibrary';
import {observePractice,PracticeChangeError,updatePractice} from './practiceRepository';
import type {Library} from './reviewSchedule';
import {loadKeys} from './geminiKeys';
import {createReadingSegments} from './readingSegments';
import {visibleNotes} from './visibleNotes';
import {layoutInlineNotes,noteHeight,type NoteAnchor} from './inlineNoteLayout';
import type {User} from 'firebase/auth';
import './tailwind.css';

type AppSection='documents'|'shadowing'|'chunks'|'dictation';
const Dictation=lazy(()=>import('./dictation/DictationLibrary').then(module=>({default:module.DictationLibrary})));

const meaningOf=(a:Annotation)=>[...Object.values(a.notes).map(n=>n?.text||''),...(a.extraNotes||[]).map(n=>n.text)].filter(Boolean).join(' / ');
function speakPhrase(text:string){if(!('speechSynthesis' in window))return false;window.speechSynthesis.cancel();const utterance=new SpeechSynthesisUtterance(text);utterance.lang='en-US';const voices=window.speechSynthesis.getVoices();utterance.voice=voices.find(v=>v.lang.toLowerCase()==='en-us')||voices.find(v=>v.lang.toLowerCase().startsWith('en'))||null;window.speechSynthesis.speak(utterance);return true;}
const defaultNoteColor=(placement:Placement)=>placement==='above'?'#e07818':'#cc3333';
const labels:Record<Placement,string>={above:'Trên',below:'Dưới',right:'Lề phải'};
const ReadingText=React.memo(function ReadingText({text,annotations,onOpen}:{text:string;annotations:Annotation[];onOpen:(a:Annotation)=>void}){
 const segments=useMemo(()=>createReadingSegments(text,annotations),[text,annotations]);
 return <>{segments.map(({start,end,annotation})=><span key={start} data-start={start} data-annotation-id={annotation?.id} className={annotation?'highlight'+(meaningOf(annotation)?' has-note':''):''} title={annotation&&meaningOf(annotation)?'Nhấn để xem ghi chú':undefined} style={annotation?{backgroundColor:annotation.color}:undefined} onClick={annotation?()=>{if(window.getSelection()?.isCollapsed)onOpen(annotation)}:undefined}>{text.slice(start,end)}</span>)}</>;
});
type InlineAnchor = NoteAnchor & {key:string; id:string; text:string; color:string};
type NotePosition = ReturnType<typeof layoutInlineNotes<InlineAnchor>>[number];
const InlineNotes=React.memo(function InlineNotes({annotations,spacing,lineSpacing,wordSpacing,root,onEdit}:{annotations:Annotation[];spacing:Doc['spacing'];lineSpacing?:number;wordSpacing?:number;root:React.RefObject<HTMLDivElement|null>;onEdit:(a:Annotation,placement:NoteAnchor['placement'])=>void}) {
 const [positions,setPositions]=useState<NotePosition[]>([]);
 useLayoutEffect(()=>{
  const element=root.current; if(!element)return;
  let frame=0,scrollFrame=0,disposed=false;let allPositions:NotePosition[]=[];
  const updateVisible=(force=false)=>{if(disposed)return;const visible=visibleNotes(allPositions,element.getBoundingClientRect().top,window.innerHeight);setPositions(previous=>!force&&previous.length===visible.length&&previous.every((p,i)=>p.key===visible[i].key)?previous:visible);};
  const onScroll=()=>{if(scrollFrame)return;scrollFrame=requestAnimationFrame(()=>{scrollFrame=0;updateVisible();});};
  const measure=()=>{cancelAnimationFrame(frame);frame=requestAnimationFrame(()=>{
   const container=element.getBoundingClientRect();
   const anchors:InlineAnchor[]=[];
   const local=(rect:DOMRect)=>({
    left:rect.left-container.left,right:rect.right-container.left,
    top:rect.top-container.top,bottom:rect.bottom-container.top,
   });
   const nodes:{node:Node;start:number;end:number}[]=[];const walker=document.createTreeWalker(element,NodeFilter.SHOW_TEXT);let node:Node|null,offset=0;while((node=walker.nextNode())){const length=node.textContent?.length||0;if(length){nodes.push({node,start:offset,end:offset+length});offset+=length;}}
   const findNode=(point:number,isEnd:boolean)=>{let low=0,high=nodes.length;while(low<high){const middle=(low+high)>>>1;if(isEnd?nodes[middle].end<point:nodes[middle].end<=point)low=middle+1;else high=middle;}return nodes[low];};
   const lines=new Map<number,ReturnType<typeof local>>();
   const textRange=document.createRange();
   for(const {node} of nodes){
    textRange.selectNodeContents(node);
    for(const rect of textRange.getClientRects()){
     if(rect.width<=0||rect.height<=0)continue;
     const box=local(rect),key=Math.round(box.top);
     const line=lines.get(key);
     if(line){
      line.left=Math.min(line.left,box.left);
      line.right=Math.max(line.right,box.right);
      line.bottom=Math.max(line.bottom,box.bottom);
     }else lines.set(key,box);
    }
   }

   const measureLabel=document.createElement('canvas').getContext('2d');
   if(measureLabel)measureLabel.font='12px Inter, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif';
   for(const a of [...annotations].sort((x,y)=>x.start-y.start)){
    const review=a.review?.meaning===meaningOf(a)&&a.review.status!=='correct'?a.review.feedback:'';
    if(!Object.keys(a.notes).length&&!a.extraNotes?.length&&!review)continue;
    const first=findNode(a.start,false),last=findNode(a.end,true);
    if(!first||!last||a.start<first.start||a.end>last.end)continue;
    textRange.setStart(first.node,a.start-first.start);
    textRange.setEnd(last.node,a.end-last.start);
    const rects=Array.from(textRange.getClientRects()).filter(rect=>rect.width>0&&rect.height>0);
    if(!rects.length)continue;
    const firstBox=local(rects[0]),lastBox=local(rects[rects.length-1]);
    for(const placement of ['above','below','right','review'] as const){
     const item=placement==='review'?null:a.extraNotes?.filter(n=>n.placement===placement).at(-1)||a.notes[placement];
     const text=placement==='review'?(review?'Gemini: '+review:''):item?.text;
     if(!text)continue;
     const label=text.replace(/\s+/g,' ').trim();
     const width=Math.max(24,Math.min(320,Math.ceil(measureLabel?.measureText(label).width??label.length*7)+14));
     anchors.push({
      key:JSON.stringify([a.id,placement]),id:a.id,text,color:placement==='review'?'#c73d3d':item?.color||a.color,
      placement,first:firstBox,last:lastBox,width,
     });
    }
   }
   allPositions=layoutInlineNotes(anchors,[...lines.values()],container);
   updateVisible(true);
  });};
  measure();const observer=new ResizeObserver(measure);observer.observe(element);window.addEventListener('resize',measure);window.addEventListener('scroll',onScroll,{passive:true,capture:true});document.fonts.ready.then(()=>{if(!disposed)measure()});
  return ()=>{disposed=true;cancelAnimationFrame(frame);cancelAnimationFrame(scrollFrame);observer.disconnect();window.removeEventListener('resize',measure);window.removeEventListener('scroll',onScroll,true)};
 },[annotations,spacing,lineSpacing,wordSpacing,root]);
 return <div className="inline-notes">{positions.map(pos=><button
  key={pos.key} type="button"
  className={'inline-note'+(pos.marker?' note-marker':'')}
  style={{left:pos.left,top:pos.top,width:pos.width,height:noteHeight,borderColor:pos.color,color:pos.color}}
  title={pos.text}
  aria-label={pos.text}
  onClick={()=>{const annotation=annotations.find(a=>a.id===pos.id);if(annotation)onEdit(annotation,pos.placement);}}
 >{pos.marker?'…':pos.text}</button>)}</div>;
});
function App({user}:{user:User}){
 const [creating,setCreating]=useState(false), [deleting,setDeleting]=useState<string|null>(null);
 const [section,setSection]=useState<AppSection>('documents'), [settingsOpen,setSettingsOpen]=useState(false), [keySettings,setKeySettings]=useState(()=>loadKeys(user.uid));
 const apiKey=keySettings.keys.find(k=>k.id===keySettings.activeId)?.key||'';
 const [practiceLibrary,setPracticeLibrary]=useState<Library|null>(null);
 const [practiceSyncFailed,setPracticeSyncFailed]=useState(false);
 const [practiceRetry,setPracticeRetry]=useState(0);
 useEffect(()=>{
  setPracticeSyncFailed(false);
  return observePractice(user.uid,library=>{
   setPracticeLibrary(library);
   setPracticeSyncFailed(false);
  },()=>setPracticeSyncFailed(true));
 },[user.uid,practiceRetry]);
 const [chunkNotice,setChunkNotice]=useState<{text:string;id?:string}|null>(null);
 const [routeLesson,setRouteLesson]=useState<string|null>(null);
 const [reviewing,setReviewing]=useState(false), [notesHidden,setNotesHidden]=useState(false);
 const [noteQuery,setNoteQuery]=useState(''),[noteFilter,setNoteFilter]=useState<'all'|'empty'|'review'>('all'),[practice,setPractice]=useState(false),[revealed,setRevealed]=useState<string|null>(null),[practiceMarks,setPracticeMarks]=useState<Record<string,'remembered'|'again'>>({}),[undoNote,setUndoNote]=useState<{docId:string;annotation:Annotation}|null>(null);
 const [docs,setDocs]=useState<Doc[]>([]), [doc,setDoc]=useState<Doc|null>(null), [draft,setDraft]=useState(''), [title,setTitle]=useState(''), [tab,setTab]=useState<'notes'|'translation'>('notes'), [color,setColor]=useState(colors[0]), [selected,setSelected]=useState<{start:number;end:number}|null>(null), [editing,setEditing]=useState<string|null>(null), [placement,setPlacement]=useState<Placement>('above'), [note,setNote]=useState(''), [noteColor,setNoteColor]=useState(defaultNoteColor('above')), [extraId,setExtraId]=useState<string|null>(null), [status,setStatus]=useState('Đã lưu'), [error,setError]=useState(''), [search,setSearch]=useState<string|null>(null);
 const root=useRef<HTMLDivElement>(null), current=useRef<Doc|null>(null), timer=useRef<ReturnType<typeof setTimeout>|null>(null), queue=useRef<Promise<void>>(Promise.resolve()), opener=useRef<HTMLElement|null>(null), statusRef=useRef(status);
 const changeStatus=(value:string)=>{statusRef.current=value;setStatus(value)};
 const migrate=async()=>{try{const existing=new Set((await repo.list()).map(d=>d.id));const old=await listLegacy();let count=0;for(const item of old){if(existing.has(item.id))continue;const err=validate(item);if(err)continue;await repo.save({...item,revision:0});count++;}await refresh();setError(`Đã chuyển ${count} tài liệu từ trình duyệt lên Firebase.`);}catch{setError('Không thể chuyển dữ liệu cũ. Hãy thử lại.');}};
 const refresh=()=>repo.list().then(setDocs).catch(()=>setError('Không thể đọc dữ liệu trên trình duyệt.'));
 useEffect(()=>{refresh();},[]);
 const updateLocal=(d:Doc|null)=>{current.current=d;setDoc(d)};
 const setRoute=(id:string|null,view:AppSection='documents',lessonId:string|null=null)=>{const url=new URL(window.location.href);url.hash='';for(const key of ['annotation','start','end','youtube'])url.searchParams.delete(key);url.searchParams.delete('document');url.searchParams.delete('view');url.searchParams.delete('lesson');if(id)url.searchParams.set('document',id);if(view==='chunks'||view==='dictation'||(id&&view==='shadowing'))url.searchParams.set('view',view);if(id&&view==='shadowing'&&lessonId)url.searchParams.set('lesson',lessonId);history.pushState(null,'',url);setSection(view);setRouteLesson(lessonId);};
 const persist=useCallback((snapshot:Doc)=>{changeStatus('Đang lưu'); queue.current=queue.current.then(async()=>{const latest=current.current; if(!latest || latest.id!==snapshot.id)return; try {const saved=await repo.save({...snapshot,revision:latest.revision}); if(current.current?.id===saved.id){const merged={...current.current,revision:saved.revision,updatedAt:saved.updatedAt};current.current=merged;setDoc(merged);} changeStatus('Đã lưu');refresh();} catch(e){changeStatus(e instanceof Error && e.message==='conflict'?'Xung đột':'Lỗi lưu');}}); return queue.current;},[]);
 const change=(fn:(d:Doc)=>Doc, delayed=false)=>{const d=current.current;if(!d)return;const next=fn(d);updateLocal(next);if(timer.current)clearTimeout(timer.current);if(delayed)timer.current=setTimeout(()=>{timer.current=null;persist(next)},300);else persist(next);};
 const flush=async()=>{if(timer.current){clearTimeout(timer.current);timer.current=null;if(current.current)persist(current.current);} await queue.current;};
 const open=async(d:Doc|null)=>{await flush();if(statusRef.current==='Xung đột'||statusRef.current==='Lỗi lưu')return; updateLocal(d);setRoute(d?.id||null);setSelected(null);setEditing(null);setError('');};
 useEffect(()=>{let sequence=0,disposed=false;const sync=async()=>{const request=++sequence;const params=new URLSearchParams(location.search),requested=params.get('view'),view=(requested==='chunks'||requested==='shadowing'||requested==='dictation')?requested:'documents',id=view==='dictation'?null:params.get('document'),lessonId=params.get('lesson');await flush();if(disposed||request!==sequence)return;if(statusRef.current==='Xung đột'||statusRef.current==='Lỗi lưu'){if(current.current)setRoute(current.current.id);setError('Hãy xử lý lỗi lưu trước khi chuyển tài liệu.');return;}if(!id){updateLocal(null);setSection(view==='chunks'||view==='dictation'?view:'documents');setRouteLesson(null);return;}if(current.current?.id===id){setSection(view);setRouteLesson(lessonId);return;}try{const all=await repo.list();if(disposed||request!==sequence)return;const target=all.find(d=>d.id===id);if(!target){setError('Không tìm thấy tài liệu hoặc bạn không có quyền truy cập.');updateLocal(null);setSection('documents');return;}updateLocal(target);setSection(view);setRouteLesson(lessonId);setSelected(null);setEditing(null);}catch{if(!disposed)setError('Không thể tải tài liệu từ địa chỉ này.');}};sync();window.addEventListener('popstate',sync);return ()=>{disposed=true;window.removeEventListener('popstate',sync)};},[]);
 const openStudy=async(view:'chunks'|'dictation')=>{
  if(section===view)return;
  await flush();
  if(statusRef.current==='Xung đột'||statusRef.current==='Lỗi lưu')return;
  updateLocal(null);
  setEditing(null);
  setSelected(null);
  setSearch(null);
  setError('');
  setRoute(null,view);
 };
 const capture=()=>{if(!root.current||!doc)return;const s=selectionOffsets(root.current,doc.sourceText);if(s)setSelected(s);};
 const choose=(s:{start:number;end:number}, edit=false)=>{if(!doc)return;const quote=doc.sourceText.slice(s.start,s.end);if(/\n[\t ]*\n/.test(quote)){setError('Hãy chọn cụm từ trong từng đoạn, không chọn qua dòng trắng.');return;} const same=doc.annotations.find(a=>a.start===s.start&&a.end===s.end); if(same){openEditor(same);return;} const a:Annotation={id:crypto.randomUUID(),...s,quote,color,notes:{}};const candidate={...doc,annotations:[...doc.annotations,a]};const invalid=validate(candidate);if(invalid){setError(invalid);return;}change(()=>candidate);setSelected(null);setError('');if(edit)openEditor(a);};
 const openEditor=useCallback((a:Annotation,requested?:NoteAnchor['placement'])=>{
  setUndoNote(null);
  opener.current=document.activeElement as HTMLElement;
  const preferred=(Object.keys(labels) as Placement[]).find(p=>a.notes[p])||a.extraNotes?.[0]?.placement||'above';
  const placement=requested&&requested!=='review'?requested:preferred;
  const extra=requested&&requested!=='review'||!a.notes[placement]
   ? a.extraNotes?.filter(n=>n.placement===placement).at(-1)
   : undefined;
  setEditing(a.id);
  setPlacement(placement);
  setExtraId(extra?.id??null);
  setNote(extra?.text??a.notes[placement]?.text??'');
  setNoteColor(extra?.color??a.notes[placement]?.color??defaultNoteColor(placement));
 },[]);
 const edited=doc?.annotations.find(a=>a.id===editing);
 const focusNote = useCallback((input:HTMLTextAreaElement|null)=>{
  if(!input)return;
  // Let touch users open the keyboard when they are ready to edit.
  const target = window.matchMedia('(pointer: coarse)').matches
   ? input.closest<HTMLElement>('.modal')
   : input;
  target?.focus({preventScroll:true});
 },[]);
 const close = useCallback(()=>{
  if('speechSynthesis' in window)window.speechSynthesis.cancel();
  const previous = opener.current;
  setEditing(null);
  requestAnimationFrame(()=>previous?.focus({preventScroll:true}));
 },[]);
 useEffect(()=>{
  if(!editing)return;
  const onKeyDown = (event:KeyboardEvent)=>{
   if(event.key!=='Escape')return;
   event.preventDefault();
   close();
  };
  document.addEventListener('keydown',onKeyDown);
  return ()=>document.removeEventListener('keydown',onKeyDown);
 },[editing,close]);
 const modify=(fn:(a:Annotation)=>Annotation)=>{if(!editing)return;change(d=>({...d,annotations:d.annotations.map(a=>a.id===editing?fn(a):a)}));};
 const jumpToAnnotation=(a:Annotation)=>{const target=root.current?.querySelector<HTMLElement>(`[data-annotation-id="${CSS.escape(a.id)}"]`);target?.scrollIntoView({behavior:'smooth',block:'center'});if(target){target.classList.add('annotation-focus');setTimeout(()=>target.classList.remove('annotation-focus'),1800);}};
 useEffect(()=>{if(!undoNote)return;const timeout=setTimeout(()=>setUndoNote(null),5000);return ()=>clearTimeout(timeout)},[undoNote]);
 const withDraft=(annotation:Annotation):Annotation=>{
  const entry={placement,text:note,color:noteColor};
  if(extraId==='new')return {...annotation,extraNotes:[...(annotation.extraNotes??[]),{...entry,id:crypto.randomUUID()}]};
  if(extraId)return {...annotation,extraNotes:annotation.extraNotes?.map(item=>item.id===extraId?{...item,...entry}:item)};
  return {...annotation,notes:{...annotation.notes,[placement]:{text:note,color:noteColor}}};
 };
 const saveNote=()=>{
  setUndoNote(null);
  if(!note.trim()){setError('Hãy nhập nội dung ghi chú.');return;}
  modify(withDraft);setError('');close();
 };
 const addToPractice=async(annotation:Annotation)=>{
  if(!doc)return;
  try {
   const result=await updatePractice(user.uid,library=>{
    try {return addNoteToLibrary(library,doc,annotation,meaningOf(annotation));}
    catch(error) {throw new PracticeChangeError(error instanceof Error?error.message:'Không thể thêm cụm từ.');}
   });
   setChunkNotice({text:result.message,id:result.id});
  } catch(reason) {
   setChunkNotice({text:reason instanceof Error&&!(reason instanceof DOMException)?reason.message:'Không lưu được cụm vào thư viện.'});
  }
 };
 useEffect(()=>{
  if(!chunkNotice)return;
  const timer=window.setTimeout(()=>setChunkNotice(null),8000);
  return ()=>window.clearTimeout(timer);
 },[chunkNotice]);
 const documentId=doc?.id;
 useLayoutEffect(()=>{
  const query=new URLSearchParams(location.search);
  if(section!=='documents'||query.get('document')!==documentId||!query.has('annotation')||!root.current)return;
  const start=Number(query.get('start')),end=Number(query.get('end'));
  if(!Number.isInteger(start)||!Number.isInteger(end)||start<0||end<=start)return;
  const range=document.createRange();
  const spans=root.current.querySelectorAll<HTMLElement>('[data-start]');
  let foundStart=false;
  for(const span of spans){
   const offset=Number(span.dataset.start),node=span.firstChild;
   if(!node||node.nodeType!==Node.TEXT_NODE)continue;
   const limit=offset+(node.textContent?.length??0);
   if(start>=offset&&start<limit){
    range.setStart(node,start-offset);foundStart=true;
   }
   if(foundStart&&end<=limit){
    range.setEnd(node,end-offset);
    const selection=window.getSelection();
    selection?.removeAllRanges();selection?.addRange(range);
    const rect=range.getBoundingClientRect();
    window.scrollBy({top:rect.top-window.innerHeight/2+Math.min(rect.height,window.innerHeight)/2,behavior:'instant'});
    break;
   }
  }
 },[documentId,section]);
 const reviewAll=async()=>{if(!doc?.annotations.length){setError('Hãy tô ít nhất một cụm từ trước khi đánh giá.');return;}if(doc.annotations.length>100){setError('Mỗi lần đánh giá hỗ trợ tối đa 100 cụm.');return;}const snapshot=doc.annotations.map(a=>({id:a.id,quote:a.quote,meaning:meaningOf(a)}));setReviewing(true);setError('');try{const response=await apiFetch('/api/review',{method:'POST',headers:{'content-type':'application/json',...(apiKey?{'x-gemini-api-key':apiKey}:{})},body:JSON.stringify({sourceText:doc.sourceText,items:snapshot})});const result=await response.json();if(!response.ok)throw new Error(result.error||'Không thể đánh giá.');change(d=>({...d,annotations:d.annotations.map(a=>{const original=snapshot.find(x=>x.id===a.id);const r=result.results.find((x:{id:string})=>x.id===a.id);return original&&r&&meaningOf(a)===original.meaning?{...a,review:{status:r.status,feedback:r.feedback,meaning:original.meaning}}:a;})}));}catch(e){setError(e instanceof Error?e.message:'Không thể đánh giá.');}finally{setReviewing(false);}};
 const exportDoc=()=>{if(!doc)return;const link=document.createElement('a');link.href=URL.createObjectURL(new Blob([JSON.stringify(doc,null,2)],{type:'application/json'}));link.download='phrase-notes.json';link.click();URL.revokeObjectURL(link.href);};
 const importDoc=async(file:File)=>{try{const d=JSON.parse(await file.text()) as Doc;const invalid=validate(d);if(invalid)throw new Error(invalid);const copy={...d,id:crypto.randomUUID(),revision:0};await flush();const saved=await repo.save(copy);updateLocal(saved);setRoute(saved.id);refresh();setError('');}catch(e){setError(e instanceof Error?e.message:'Không thể nhập tệp JSON.');}};
 const copy=async()=>{if(!doc)return;await flush();const d=fresh(doc.sourceText,doc.title+' (bản sao)');const saved=await repo.save(d);updateLocal(saved);setRoute(saved.id);refresh();};

 return <><header><button className="brand" onClick={()=>{setSection('documents');open(null)}}><span className="logo">✳</span><span>phrase<span className="brand-light">notes</span></span></button><div className="header-right"><button className="button subtle header-nav" aria-pressed={section==='dictation'} onClick={()=>openStudy('dictation')}>Nghe chép</button><button className="button subtle header-nav" aria-pressed={section==='chunks'} onClick={()=>openStudy('chunks')}>Ôn cụm từ</button><button className="button subtle header-nav" onClick={()=>setSettingsOpen(true)}>Cài đặt</button><span className="status">{user.email}</span><button className="button subtle" onClick={async()=>{await flush();await logout()}}>Đăng xuất</button><span className={'status '+(status==='Đã lưu'?'':'warn')}><i/> {status}</span><button className={'button subtle'+(section==='chunks'||section==='dictation'?' header-nav':'')} onClick={()=>open(null)}>Tài liệu của tôi</button></div></header>
 {section==='dictation'?<Suspense fallback={<main className="home">Đang tải bài nghe…</main>}><Dictation uid={user.uid}/></Suspense>:section==='chunks'?<ChunkPractice uid={user.uid} syncedLibrary={practiceLibrary} syncFailed={practiceSyncFailed} retrySync={()=>setPracticeRetry(value=>value+1)} apiKey={apiKey} level={keySettings.englishLevel} onSettings={()=>setSettingsOpen(true)}/>:section==='shadowing'&&doc?<Shadowing key={doc.id} document={doc} apiKey={apiKey} selectedLessonId={routeLesson} onSelectLesson={id=>setRoute(doc.id,'shadowing',id)} onBack={()=>setRoute(doc.id)}/>:!doc?<main className="home"><div className="eyebrow">KHÔNG GIAN HỌC TẬP CỦA BẠN</div><h1>Ghi chú những điều<br/><em>đáng nhớ.</em></h1><p className="intro">Một nơi yên tĩnh để đọc, ghi chú và hiểu tiếng Anh theo cách của riêng bạn.</p><div className="home-grid"><section className="card new-card"><div className="section-heading"><div><span className="step">01 / BẮT ĐẦU</span><h2>Tài liệu mới</h2></div><span className="icon">↗</span></div><label>TÊN TÀI LIỆU <span className="optional">TÙY CHỌN</span><input value={title} onChange={e=>setTitle(e.target.value)} placeholder="Ví dụ: Một đoạn mình muốn nhớ"/></label><label>VĂN BẢN TIẾNG ANH<textarea className="source-input" value={draft} maxLength={30000} onChange={e=>setDraft(e.target.value)} placeholder="Dán đoạn tiếng Anh của bạn vào đây..."/></label><div className="card-footer"><span>{draft.length.toLocaleString()} / 30.000 ký tự</span><button className="button primary" disabled={!draft.trim()||creating} onClick={async()=>{if(creating)return;setCreating(true);const d=fresh(draft,title.trim()||undefined);try{const saved=await repo.save(d);updateLocal(saved);setRoute(saved.id);setDraft('');setTitle('');refresh();}catch{setError('Không thể lưu tài liệu.');}finally{setCreating(false);}}}>{creating?'Đang lưu…':'Bắt đầu ghi chú'} <span>→</span></button></div></section><section className="library"><div className="section-heading"><div><span className="step">02 / THƯ VIỆN</span><h2>Tài liệu của bạn <span className="count">{docs.length}</span></h2></div></div>{docs.length?docs.map(d=><div className="doc-row" key={d.id}><button className="doc-item" onClick={()=>open(d)}><span className="doc-icon">▤</span><span><strong>{d.title}</strong><small>{d.annotations.length} vùng tô · {new Date(d.updatedAt).toLocaleDateString('vi-VN')}</small></span><span className="arrow">↗</span></button><button className="danger" disabled={deleting!==null} onClick={async()=>{if(!window.confirm(`Xóa tài liệu “${d.title}”?`))return;setDeleting(d.id);try{await repo.remove(d.id);setDocs(xs=>xs.filter(x=>x.id!==d.id));}catch{setError("Không thể xóa tài liệu.");}finally{setDeleting(null);}}}>{deleting===d.id?"Đang xóa…":"Xóa"}</button></div>):<div className="empty"><div className="empty-icon">✎</div><strong>Chưa có tài liệu nào</strong><p>Những đoạn văn bạn lưu sẽ xuất hiện ở đây.</p></div>}<button className="import" onClick={migrate}>Chuyển tài liệu từ trình duyệt này</button><label className="import">⇧ &nbsp; Nhập tài liệu JSON<input type="file" accept="application/json,.json" onChange={e=>{const f=e.target.files?.[0];if(f)importDoc(f);e.target.value='';}}/></label></section></div><footer>ĐƯỢC TẠO CHO NHỮNG ĐIỀU BẠN MUỐN GHI NHỚ <span>✳</span> DỮ LIỆU LƯU TRÊN THIẾT BỊ CỦA BẠN</footer></main>:<main className="workspace"><div className="workspace-head"><div><div className="eyebrow">TÀI LIỆU CỦA BẠN / ĐANG ĐỌC</div><textarea className="title-input" aria-label="Tên tài liệu" rows={1} value={doc.title} onChange={e=>change(d=>({...d,title:e.target.value.replace(/\n/g,' ')}),true)}/></div><div className="actions"><button className="button subtle" onClick={async()=>{await flush();if(statusRef.current==='Xung đột'||statusRef.current==='Lỗi lưu')return;setRoute(doc.id,'shadowing')}}>Luyện shadowing</button><button className="button subtle" onClick={copy}>Sao chép để sửa văn bản</button><button className="button subtle" onClick={exportDoc}>↓ Xuất JSON</button></div></div><div className="toolstrip"><div className="palette"><span>MÀU TÔ</span>{colors.map(c=><button key={c} aria-label={'Màu '+c} className={'swatch '+(color===c?'active':'')} style={{background:c}} onClick={()=>{setColor(c);if(selected){const old=color;setColor(c);const a:Annotation={id:crypto.randomUUID(),...selected,quote:doc.sourceText.slice(selected.start,selected.end),color:c,notes:{}};const same=doc.annotations.find(x=>x.start===a.start&&x.end===a.end);const candidate={...doc,annotations:[...doc.annotations,a]};const invalid=validate(candidate);if(same)openEditor(same);else if(invalid)setError(invalid);else {change(()=>candidate);setSelected(null);}void old;}}}/>)}<input type="color" aria-label="Màu tùy chỉnh" value={color} onChange={e=>setColor(e.target.value)}/></div><div className="tool-actions"><button onClick={()=>{setPractice(v=>!v);setRevealed(null)}} aria-pressed={practice}>{practice?'Kết thúc ôn tập':'☷ Ôn tập'}</button><button onClick={()=>setNotesHidden(v=>!v)} aria-pressed={notesHidden}>{notesHidden?'Hiện ghi chú':'Ẩn ghi chú'}</button><button onClick={reviewAll} disabled={reviewing}>{reviewing?'Đang đánh giá…':'✦ Đánh giá với Gemini'}</button><button onClick={()=>setSearch('')}>⌕ Chọn cụm từ</button><button onClick={()=>selected?choose(selected,true):setError('Hãy chọn một cụm từ trước hoặc dùng Chọn cụm từ.')}>＋ Thêm ghi chú</button><button onClick={()=>change(d=>({...d,spacing:d.spacing==='normal'?'wide':'normal',lineSpacing:d.spacing==='normal'?112:68,wordSpacing:d.spacing==='normal'?0.14:0.08}))}>↕ {doc.spacing==='normal'?'Thường':'Rộng'}</button></div></div><div className="spacing-controls" aria-label="Điều chỉnh khoảng cách"><label>Khoảng cách dòng <output>{doc.lineSpacing??(doc.spacing==='wide'?112:68)} px</output><input type="range" min="48" max="160" step="4" value={doc.lineSpacing??(doc.spacing==='wide'?112:68)} onChange={e=>change(d=>({...d,lineSpacing:Number(e.target.value)}),true)} onBlur={flush}/></label><label>Khoảng cách từ <output>{(doc.wordSpacing??(doc.spacing==='wide'?0.14:0.08)).toFixed(2)} em</output><input type="range" min="0" max="0.5" step="0.02" value={doc.wordSpacing??(doc.spacing==='wide'?0.14:0.08)} onChange={e=>change(d=>({...d,wordSpacing:Number(e.target.value)}),true)} onBlur={flush}/></label></div><div className="workspace-grid"><section className="reading-card"><div className="reading-header"><span>VĂN BẢN GỐC</span><span>CHỌN MỘT CỤM TỪ ĐỂ GHI CHÚ</span></div><div className="reading-wrap"><div className={'reading '+doc.spacing} style={{lineHeight:`${doc.lineSpacing??(doc.spacing==='wide'?112:68)}px`,wordSpacing:`${doc.wordSpacing??(doc.spacing==='wide'?0.14:0.08)}em`}} ref={root} tabIndex={0} onMouseUp={capture} onKeyUp={capture} onTouchEnd={()=>setTimeout(capture,50)}>{<ReadingText text={doc.sourceText} annotations={doc.annotations} onOpen={practice?(a)=>{setTab('notes');setRevealed(a.id)}:openEditor}/>}</div>{!notesHidden&&!practice&&<InlineNotes annotations={doc.annotations} spacing={doc.spacing} lineSpacing={doc.lineSpacing} wordSpacing={doc.wordSpacing} root={root} onEdit={openEditor}/> }</div>{selected&&<div className="selection-bar"><span>“{doc.sourceText.slice(selected.start,selected.end)}”</span><button onClick={()=>choose(selected,true)}>＋ Ghi chú</button><button onClick={()=>choose(selected)}>Tô màu</button><button onClick={()=>{if(!speakPhrase(doc.sourceText.slice(selected.start,selected.end)))setError('Trình duyệt này không hỗ trợ đọc văn bản.')}}>🔊 Nghe</button></div>}</section><aside className="sidebar"><div className="tabs"><button className={tab==='notes'?'selected':''} onClick={()=>setTab('notes')}>Ghi chú <span>{doc.annotations.length}</span></button><button className={tab==='translation'?'selected':''} onClick={()=>setTab('translation')}>Bản dịch</button></div>{tab==='notes'?<div className="note-list">{practice?<div className="practice-panel"><h3>Ôn tập cụm từ</h3><p>Nhấn vào cụm từ để xem nghĩa, sau đó tự đánh giá mức độ ghi nhớ.</p>{doc.annotations.filter(a=>meaningOf(a)).length?doc.annotations.filter(a=>meaningOf(a)).sort((a,b)=>a.start-b.start).map(a=><div className="practice-card" key={a.id}><button className="practice-phrase" onClick={()=>setRevealed(revealed===a.id?null:a.id)}>{a.quote} <span>{revealed===a.id?'Ẩn nghĩa':'Xem nghĩa'}</span></button>{revealed===a.id&&<><p>{meaningOf(a)}</p><div className="practice-actions"><button onClick={()=>setPracticeMarks(m=>({...m,[a.id]:'again'}))} aria-pressed={practiceMarks[a.id]==='again'}>Cần ôn</button><button onClick={()=>setPracticeMarks(m=>({...m,[a.id]:'remembered'}))} aria-pressed={practiceMarks[a.id]==='remembered'}>Đã nhớ</button></div></>}{practiceMarks[a.id]&&<small>{practiceMarks[a.id]==='remembered'?'✓ Đã nhớ':'↻ Cần ôn'}</small>}</div>):<div className="empty">Thêm nghĩa cho cụm từ để bắt đầu ôn tập.</div>}<small>Kết quả được giữ trong phiên hiện tại.</small></div>:notesHidden?<div className="empty"><strong>Ghi chú đang được ẩn</strong><p>Hãy tự nhớ lại, rồi chọn Hiện ghi chú để kiểm tra.</p></div>:doc.annotations.length?<><div className="note-filters"><input aria-label="Tìm ghi chú" placeholder="Tìm cụm từ hoặc ghi chú..." value={noteQuery} onChange={e=>setNoteQuery(e.target.value)}/><select aria-label="Lọc ghi chú" value={noteFilter} onChange={e=>setNoteFilter(e.target.value as typeof noteFilter)}><option value="all">Tất cả</option><option value="empty">Chưa ghi nghĩa</option><option value="review">Cần xem lại</option></select></div>{[...doc.annotations].sort((a,b)=>a.start-b.start).filter(a=>(a.quote+' '+meaningOf(a)).toLocaleLowerCase('vi').includes(noteQuery.toLocaleLowerCase('vi'))&&(noteFilter==='all'||(noteFilter==='empty'?!meaningOf(a):!!a.review&&a.review.meaning===meaningOf(a)&&a.review.status!=='correct'))).map(a=><div key={a.id} className="note-row"><button type="button" className="note-item" onClick={()=>openEditor(a)}><span className="note-color" style={{background:a.color}}/><span><strong>{a.quote}</strong>{Object.entries(a.notes).map(([p,n])=><small key={p}><b>{labels[p as Placement]}:</b> {n?.text}</small>)}{(a.extraNotes||[]).map(n=><small key={n.id} style={{color:n.color}}><b>{labels[n.placement]}:</b> {n.text}</small>)}{!Object.keys(a.notes).length&&!a.extraNotes?.length&&<small>Chưa có ghi chú</small>}{a.review&&a.review.meaning===meaningOf(a)&&<small className={a.review.status==='correct'?'review-correct':'review-feedback'}><b>Gemini · {a.review.status==='correct'?'Phù hợp':a.review.status==='incorrect'?'Cần sửa':'Gợi ý'}:</b> {a.review.feedback}</small>}</span></button><button type="button" className="note-row-jump" onClick={()=>addToPractice(a)} aria-label={'Thêm vào ôn: '+a.quote}>＋ Ôn</button><button type="button" className="note-row-jump" aria-label={'Về đoạn gốc: '+a.quote} title="Về đoạn gốc" onClick={()=>jumpToAnnotation(a)}>↗</button></div>)}</>:<div className="empty"><div className="empty-icon">✳</div><strong>Chưa có ghi chú</strong><p>Chọn một cụm từ trong đoạn văn để bắt đầu.</p></div>}</div>:<div className="translation"><p>Bản dịch tiếng Việt của toàn bộ đoạn văn.</p><textarea placeholder="Viết bản dịch của bạn ở đây..." value={doc.translationText} onChange={e=>change(d=>({...d,translationText:e.target.value}),true)} onBlur={flush}/></div>}</aside></div></main>}
 {undoNote&&doc?.id===undoNote.docId&&<div className="toast undo-toast" role="status">Đã xóa. <button onClick={()=>{const previous=undoNote.annotation;change(d=>({...d,annotations:d.annotations.some(a=>a.id===previous.id)?d.annotations.map(a=>a.id===previous.id?previous:a):[...d.annotations,previous]}));setUndoNote(null)}}>Hoàn tác</button><button aria-label="Đóng" onClick={()=>setUndoNote(null)}>×</button></div>}
 {chunkNotice&&<div className="toast chunk-notice" role="status">{chunkNotice.text}{chunkNotice.id&&<a href={'?view=chunks#chunk-'+chunkNotice.id} target="_blank" rel="noopener noreferrer">Mở cụm</a>}<button aria-label="Đóng thông báo" onClick={()=>setChunkNotice(null)}>×</button></div>}
 {settingsOpen&&<GeminiSettings uid={user.uid} initial={keySettings} onSave={setKeySettings} onClose={()=>setSettingsOpen(false)}/>}
 {error&&<div className="toast" role="alert">{error}<button onClick={()=>setError('')}>×</button></div>}
 {(status==='Xung đột'||status==='Lỗi lưu')&&doc&&<div className="toast conflict">{status==='Xung đột'?'Tài liệu đã được thay đổi ở tab khác.':'Không thể lưu thay đổi.'} <button onClick={async()=>{const d=current.current;if(!d)return;if(status==='Xung đột'){const saved=await repo.save({...d,id:crypto.randomUUID(),revision:0,title:d.title+' (bản sao)'});updateLocal(saved);changeStatus('Đã lưu');refresh();}else persist(d);}}>{status==='Xung đột'?'Lưu thành bản sao':'Thử lại'}</button><button onClick={async()=>{const all=await repo.list();const latest=all.find(x=>x.id===doc.id);if(latest){updateLocal(latest);changeStatus('Đã lưu');}}}>Tải bản đã lưu</button></div>}
 {editing&&edited&&<div className="backdrop" onMouseDown={e=>{if(e.target===e.currentTarget)close()}}><div className="modal" role="dialog" aria-modal="true" aria-labelledby="editor-title" tabIndex={-1}><div className="modal-head"><div><span className="step">GHI CHÚ CỤM TỪ</span><h2 id="editor-title">“{edited.quote}”</h2>{edited.review&&edited.review.meaning===meaningOf(edited)&&<p className="editor-review">Gemini · {edited.review.feedback}</p>}<button type="button" className="speak-button" onClick={()=>{if(!speakPhrase(edited.quote))setError('Trình duyệt này không hỗ trợ đọc văn bản.')}} aria-label="Nghe phát âm cụm từ">🔊 Nghe phát âm</button></div><button className="close" onClick={close}>×</button></div><label className="note-content">NGHĨA HOẶC GHI CHÚ<textarea ref={focusNote} maxLength={500} value={note} onChange={e=>setNote(e.target.value)} onKeyDown={e=>{if(e.key==='Enter'&&!e.shiftKey&&!e.nativeEvent.isComposing){e.preventDefault();saveNote();}}} placeholder="Viết điều bạn muốn ghi nhớ..."/></label><p className="note-hint">Enter để lưu · Shift + Enter để xuống dòng</p><div className="note-options"><div className="note-options-title">Tùy chỉnh ghi chú</div><label>MÀU TÔ<input type="color" value={edited.color} onChange={e=>modify(a=>({...a,color:e.target.value}))}/></label><label>VỊ TRÍ</label><div className="position">{(Object.keys(labels) as Placement[]).map(p=><button key={p} className={placement===p?'active':''} onClick={()=>{setPlacement(p);setExtraId(null);setNote(edited.notes[p]?.text||'');setNoteColor(edited.notes[p]?.color||defaultNoteColor(p))}}>{labels[p]} {edited.notes[p]?'•':''}</button>)}</div><div className="extra-notes"><button type="button" onClick={()=>{setExtraId(null);setNote(edited.notes[placement]?.text||'');setNoteColor(edited.notes[placement]?.color||defaultNoteColor(placement))}}>Ghi chú chính{edited.notes[placement]?' •':''}</button>{(edited.extraNotes||[]).filter(n=>n.placement===placement).map((n,i)=><button type="button" key={n.id} className={extraId===n.id?'active':''} onClick={()=>{setExtraId(n.id);setNote(n.text);setNoteColor(n.color||defaultNoteColor(n.placement))}}>Ghi chú {i+2}</button>)}<button type="button" onClick={()=>{setExtraId('new');setNote('');setNoteColor(defaultNoteColor(placement))}}>＋ Thêm ghi chú</button></div><label>MÀU GHI CHÚ</label><div className="note-palette"><button type="button" className={noteColor==='#e07818'?'active':''} style={{background:'#e07818'}} aria-label="Màu cam" title="Màu cam" onClick={()=>setNoteColor('#e07818')}/><input aria-label="Màu ghi chú tùy chỉnh" type="color" value={noteColor} onChange={e=>setNoteColor(e.target.value)}/><span>Màu cam · chọn màu khác</span></div></div><button type="button" className="button subtle" onClick={()=>addToPractice(note.trim()?withDraft(edited):edited)}>Thêm vào ôn</button><div className="editor-status" aria-live="polite">{status}</div><div className="modal-footer"><button className="danger" disabled={extraId==='new'} onClick={()=>{setUndoNote({docId:doc!.id,annotation:edited});if(extraId&&extraId!=='new'){modify(a=>({...a,extraNotes:(a.extraNotes||[]).filter(n=>n.id!==extraId)}));setExtraId(null);setNote(edited.notes[placement]?.text||'');setNoteColor(edited.notes[placement]?.color||defaultNoteColor(placement));}else if(edited.notes[placement]){modify(a=>{const notes={...a.notes};delete notes[placement];return {...a,notes}});setNote('');}else{change(d=>({...d,annotations:d.annotations.filter(a=>a.id!==editing)}));close();}}}>{extraId&&extraId!=='new'||edited.notes[placement]?'Xóa ghi chú':'Xóa vùng tô'}</button>{(meaningOf(edited))&&<button className="danger" onClick={()=>{setUndoNote({docId:doc!.id,annotation:edited});change(d=>({...d,annotations:d.annotations.filter(a=>a.id!==editing)}));close()}}>Xóa vùng tô</button>}<button className="button primary" onClick={saveNote}>Lưu ghi chú →</button></div></div></div>}
 {search!==null&&doc&&<div className="backdrop"><div className="modal" role="dialog" aria-modal="true"><div className="modal-head"><h2>Chọn cụm từ</h2><button className="close" onClick={()=>setSearch(null)}>×</button></div><input autoFocus placeholder="Tìm trong tài liệu..." value={search} onChange={e=>setSearch(e.target.value)}/><div className="results">{search&&Array.from(doc.sourceText.matchAll(new RegExp(search.replace(/[.*+?^${}()|[\]\\]/g,'\\$&'),'gi'))).slice(0,100).map(m=><button key={m.index} onClick={()=>{setSelected({start:m.index!,end:m.index!+m[0].length});setSearch(null)}}>…{doc.sourceText.slice(Math.max(0,m.index!-25),m.index!)}<strong>{m[0]}</strong>{doc.sourceText.slice(m.index!+m[0].length,m.index!+m[0].length+25)}…</button>)}</div></div></div>}
 </>;
}

function AuthGate(){const [user,setUser]=useState<User|null>(null),[loading,setLoading]=useState(true),[error,setError]=useState('');useEffect(()=>observeAuth(u=>{setUser(u);setLoading(false)}),[]);if(loading)return <main className="home">Đang kiểm tra đăng nhập…</main>;if(!configured)return <main className="home"><h1>Thiết lập Firebase</h1><p>Hãy điền cấu hình Firebase vào tệp .env.local theo hướng dẫn trong README, rồi khởi động lại ứng dụng.</p></main>;if(!user)return <main className="home"><div className="eyebrow">PHRASE NOTES</div><h1>Chào mừng trở lại.</h1><p className="intro">Đăng nhập để lưu bài học và mở lại trên các thiết bị của bạn.</p><button className="button primary" onClick={()=>login().catch(e=>setError(loginError(e)))}>Đăng nhập bằng Google</button>{error&&<p role="alert">{error}</p>}</main>;return <App key={user.uid} user={user}/>;}
createRoot(document.getElementById('root')!).render(<AuthGate/>);

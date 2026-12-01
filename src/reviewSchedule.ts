import type {ChunkSource} from './chunkLibrary';
export type Mode = 'recall' | 'translation' | 'speaking';
export type Verdict = 'correct' | 'partial' | 'retry';
export type Chunk = {id:string; phrase:string; context:string; sources?:ChunkSource[]};
export type IssueKind = 'preposition' | 'word_order' | 'verb_form' | 'missing_part' | 'word_choice' | 'meaning';
export type Issue = {kind:IssueKind; note:string};
export type RecurringIssue = Issue & {chunkId:string; count:number; lastSeen:number};
export type Progress = {verdict:Verdict; reviewedAt:number; dueAt?:number; streak?:number};
export type Library = {chunks:Chunk[]; progress:Record<string,Progress>; issues:RecurringIssue[]};

export const modes:Mode[] = ['recall','translation','speaking'];
export const reviewId = (chunkId:string, mode:Mode) => chunkId+':'+mode;
const intervals = [2,4,7,14,30];

function nextDate(time:number, days:number) {
  const date = new Date(time);
  date.setHours(0,0,0,0);
  date.setDate(date.getDate()+days);
  return date.getTime();
}

function dueAt(progress:Progress|undefined) {
  return progress?.dueAt ?? (progress ? nextDate(progress.reviewedAt,1) : 0);
}

export function recordReview(previous:Progress|undefined, verdict:Verdict, now=Date.now()):Progress {
  // Repeating a correct answer in the same session does not advance the schedule.
  const earlySuccess = verdict==='correct' && previous?.verdict==='correct' && dueAt(previous)>now;
  if (earlySuccess) return previous;
  const repairedToday = verdict==='correct' && previous && previous.verdict!=='correct'
    && nextDate(previous.reviewedAt,1)>now;
  const streak = verdict==='correct' && !repairedToday ? (previous?.streak ?? 0)+1 : 0;
  const days = streak ? intervals[Math.min(streak,intervals.length)-1] : 1;
  return {verdict,reviewedAt:now,streak,dueAt:nextDate(now,days)};
}

export function dueReviews(library:Library, now=Date.now()) {
  return library.chunks.flatMap(chunk=>modes.map(mode=>({
    chunk, mode, progress:library.progress[reviewId(chunk.id,mode)],
  }))).filter(({progress})=>dueAt(progress)<=now).sort((a,b)=>{
    const priority = (progress:Progress|undefined) => progress?.verdict==='correct'?1:progress?0:2;
    return priority(a.progress)-priority(b.progress) || dueAt(a.progress)-dueAt(b.progress);
  });
}

export function dailyReviews(library:Library, now=Date.now()) {
  const due = dueReviews(library,now);
  const chosen:typeof due = [];
  const used = new Set<string>();

  function take(mode?:Mode, distinct=false) {
    const entry = due.find(item=>(!mode || item.mode===mode) && (!distinct || !used.has(item.chunk.id))
      && !chosen.includes(item));
    if (!entry) return false;
    chosen.push(entry);
    used.add(entry.chunk.id);
    return true;
  }

  for (const mode of ['recall','recall','recall','translation','translation','speaking'] as const) {
    if (!take(mode,true)) take(mode);
  }
  while (chosen.length<6 && (take(undefined,true) || take())) { /* Fill from other due skills. */ }
  return chosen;
}

export function recordIssue(
  issues:RecurringIssue[], chunkId:string, verdict:Verdict, issue:Issue|null, focus?:IssueKind, now=Date.now(),
) {
  if (verdict==='correct' && focus) return issues.filter(entry=>entry.chunkId!==chunkId || entry.kind!==focus);
  if (verdict==='correct' || !issue) return issues;
  const previous = issues.find(entry=>entry.chunkId===chunkId && entry.kind===issue.kind);
  return [...issues.filter(entry=>entry!==previous),{...issue,chunkId,count:(previous?.count??0)+1,lastSeen:now}];
}

import {expect,it} from 'vitest';
import {dailyReviews,dueReviews,recordIssue,recordReview,reviewId,type Chunk,type Progress} from './reviewSchedule';

const day = (date:number,hour=0)=>new Date(2026,10,date,hour).getTime();

it('brings mistakes back tomorrow and increases intervals on successful reviews that are due',()=>{
  const failed = recordReview(undefined,'retry',day(1,13));
  expect(failed.dueAt).toBe(day(2));
  const repaired = recordReview(failed,'correct',day(1,14));
  expect(repaired.dueAt).toBe(day(2));
  const first = recordReview(repaired,'correct',day(2,10));
  expect(first.dueAt).toBe(day(4));
  const repeatedEarly = recordReview(first,'correct',day(2,11));
  expect(repeatedEarly).toEqual(first);
  const second = recordReview(first,'correct',day(4,10));
  expect(second.dueAt).toBe(day(8));
  expect(recordReview(second,'partial',day(8,12)).dueAt).toBe(day(9));
});

it('creates a six-question plan with speaking, with ineligible reviews excluded',()=>{
  const chunks:Chunk[] = Array.from({length:10},(_,index)=>({id:String(index),phrase:'Phrase '+index,context:''}));
  const progress:Record<string,Progress> = {
    [reviewId('9','recall')]:{verdict:'retry',reviewedAt:day(1),dueAt:day(2)},
    [reviewId('0','speaking')]:{verdict:'correct',reviewedAt:day(1),dueAt:day(4),streak:1},
  };
  const library = {chunks,progress,issues:[]};
  const plan = dailyReviews(library,day(2));
  expect(plan.map(task=>task.mode)).toEqual(['recall','recall','recall','translation','translation','speaking']);
  expect(plan[0].chunk.id).toBe('9');
  expect(new Set(plan.map(task=>task.chunk.id)).size).toBe(6);
  expect(dueReviews(library,day(2)).some(task=>task.mode==='speaking'&&task.chunk.id==='0')).toBe(false);
});

it('keeps repeated errors by chunk and clears a specific error after a successful drill',()=>{
  const mistake = {kind:'preposition',note:'Thiếu to trước người nhận.'} as const;
  const once = recordIssue([],'handoff','partial',mistake,undefined,day(1));
  const twice = recordIssue(once,'handoff','retry',mistake,undefined,day(2));
  expect(twice[0].count).toBe(2);
  const another = recordIssue(twice,'handoff','partial',{kind:'verb_form',note:'Dùng dạng nguyên mẫu.'},undefined,day(2));
  expect(recordIssue(another,'handoff','correct',null,'preposition',day(3)).map(issue=>issue.kind)).toEqual(['verb_form']);
});

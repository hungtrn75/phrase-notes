import {expect,it} from 'vitest';
import {addNoteToLibrary} from './chunkLibrary';
import {fresh,type Annotation} from './model';
import type {Library} from './reviewSchedule';

const document = fresh('We hand off the report. Tomorrow we hand off the budget to Linh.','Handover');
const first = document.sourceText.indexOf('hand off');
const last = document.sourceText.lastIndexOf('hand off');
const at = (start:number):Annotation=>({
  start,end:start+8,id:String(start),quote:'hand off',color:'#aaaaaa',notes:{},
});
const library:Library = {
  chunks:[{id:'old',phrase:'Hand  off',context:'Nghĩa của tôi'}],
  progress:{'old:recall':{verdict:'correct',reviewedAt:123}},
  issues:[],
};

it('links a repeated phrase to its actual sentence while preserving the existing review and meaning',()=>{
  const added = addNoteToLibrary(library,document,at(last),'bàn giao');
  expect(added.id).toBe('old');
  expect(added.library.chunks).toHaveLength(1);
  expect(added.library.chunks[0]).toMatchObject({context:'Nghĩa của tôi',sources:[{
    sentence:'Tomorrow we hand off the budget to Linh.',start:last,documentId:document.id,meaning:'bàn giao',
  }]});
  const earlier = addNoteToLibrary(added.library,document,at(first),'chuyển giao');
  expect(earlier.library.chunks[0].sources?.map(source=>source.start)).toEqual([first,last]);
  expect(earlier.library.progress).toEqual(library.progress);
});

it('refreshes a source when the same note is added again without creating a duplicate',()=>{
  const empty:Library = {chunks:[],progress:{},issues:[]};
  const added = addNoteToLibrary(empty,document,at(first),'chuyển');
  const refreshed = addNoteToLibrary(added.library,document,at(first),'bàn giao');
  expect(refreshed.id).toBe(added.id);
  expect(refreshed.library.chunks[0].context).toBe('bàn giao');
  expect(refreshed.library.chunks[0].sources).toHaveLength(1);
  expect(refreshed.library.chunks[0].sources?.[0].meaning).toBe('bàn giao');
});

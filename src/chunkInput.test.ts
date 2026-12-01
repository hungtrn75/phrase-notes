import {expect,it} from 'vitest';
import {parseChunkInput} from './chunkInput';

it('keeps the pasted explanation with its structure, including Unicode line breaks',()=>{
  const input = [
    'Hand off + something + to + someone',
    '* Hand off: Chuyển giao, bàn giao.',
    '* Something: Công việc, nhiệm vụ hoặc trách nhiệm.',
    '• To someone: Cho một người hoặc đội ngũ khác.',
    'circle back on | Trao đổi lại',
  ].join('\u2028');

  expect(parseChunkInput(input)).toEqual([
    {
      phrase:'Hand off + something + to + someone',
      context:'Hand off: Chuyển giao, bàn giao.\nSomething: Công việc, nhiệm vụ hoặc trách nhiệm.\nTo someone: Cho một người hoặc đội ngũ khác.',
    },
    {phrase:'circle back on',context:'Trao đổi lại'},
  ]);
});

it('still allows bullet lists of standalone phrases',()=>{
  expect(parseChunkInput('- follow up | gửi lời nhắc\n* leave it with me')).toEqual([
    {phrase:'follow up',context:'gửi lời nhắc'},
    {phrase:'leave it with me',context:''},
  ]);
});

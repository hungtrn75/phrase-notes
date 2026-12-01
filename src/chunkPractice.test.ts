import {afterEach, expect, it, vi} from 'vitest';
import {practiceChunks} from '../scripts/gemini.js';

const recall = {id:'daily:recall',phrase:'circle back on',context:'Trao đổi lại sau cuộc họp',mode:'recall'};
const translation = {...recall,id:'daily:translation',mode:'translation'};
const question = 'Mai mình trao đổi lại về ngân sách nhé.';
const example = 'Let’s circle back on the budget tomorrow.';

function mockGemini(result:unknown) {
  const request = vi.fn(async (_url:string, _options:RequestInit)=>Response.json({
    candidates:[{content:{parts:[{text:JSON.stringify(result)}]}}],
  }));
  vi.stubGlobal('fetch',request);
  return request;
}

afterEach(()=>vi.unstubAllGlobals());

it('asks for separate questions for both modes and rejects missing or duplicate question IDs', async ()=>{
  const request = mockGemini({questions:[
    {id:recall.id,question:'Bạn muốn hẹn bàn lại chuyện ngân sách. Bạn nói thế nào?',example},
    {id:translation.id,question,example},
  ]});
  const payload = {action:'generate',level:'A2',items:[recall,translation]};
  await expect(practiceChunks(payload,'test-key')).resolves.toMatchObject({
    questions:[{id:recall.id},{id:translation.id}],
  });
  const settings = JSON.parse(String(request.mock.calls[0][1].body));
  expect(JSON.parse(settings.contents[0].parts[0].text)).toEqual([recall,translation]);
  expect(settings.systemInstruction.parts[0].text).toContain('CEFR A2');
  mockGemini({questions:[{id:recall.id,question,example},{id:recall.id,question,example}]});
  await expect(practiceChunks(payload,'test-key')).rejects.toThrow('trả thiếu nội dung');
});

it('passes the answer separately and accepts partial credit for alternative phrasing', async ()=>{
  const result = {verdict:'partial',feedback:'Đúng ý. Thử dùng cụm mục tiêu trong câu sau.',natural:example,glossary:[{term:'budget',meaning:'ngân sách'}]};
  const request = mockGemini(result);
  const answer = 'Let’s talk about the budget again tomorrow.';
  const item = {...translation,question};
  await expect(practiceChunks({action:'grade',level:'B2',item,answer},'test-key')).resolves.toEqual({...result,issue:null});
  const settings = JSON.parse(String(request.mock.calls[0][1].body));
  expect(JSON.parse(settings.contents[0].parts[0].text)).toEqual({item,answer});
  expect(settings.systemInstruction.parts[0].text).toContain('CEFR B2');
});


it('keeps hints free of an explicit target and limits glossary entries to the sample sentence', async ()=>{
  mockGemini({questions:[{
    id:translation.id,
    question,example,
    hints:['Hãy nghĩ đến việc hẹn nói lại sau.', 'Dùng circle back on.'],
    glossary:[
      {term:'budget',meaning:'ngân sách'},
      {term:'invoice',meaning:'hóa đơn'},
    ],
  }]});
  await expect(practiceChunks({action:'generate',items:[translation]},'test-key')).resolves.toEqual({
    questions:[{
      id:translation.id,question,example,
      hints:['Hãy nghĩ đến việc hẹn nói lại sau.'],
      glossary:[{term:'budget',meaning:'ngân sách'}],
    }],
  });
});

it('rejects an unsupported CEFR level before calling Gemini', async ()=>{
  const request = mockGemini({});
  await expect(practiceChunks({action:'generate',level:'B3',items:[recall]},'test-key'))
    .rejects.toThrow('Trình độ tiếng Anh không hợp lệ');
  expect(request).not.toHaveBeenCalled();
});

it('sends audio separately and gives Gemini only the immediately preceding conversation turn', async ()=>{
  const item = {...recall,mode:'speaking',question:'Who will take over while you are away?'};
  const audio = {mimeType:'audio/webm',data:'AQID'};
  const response = {verdict:'partial',feedback:'Thêm giới từ to trước người nhận.',natural:'I’ll hand off the task to Linh.',
    glossary:[],issue:{kind:'preposition',note:'Thiếu to.'},transcript:'I will hand off the task Linh.',followUp:'When will you tell Linh?'};
  const request = mockGemini(response);
  await expect(practiceChunks({action:'speak',item,audio},'test-key')).resolves.toEqual(response);
  expect(JSON.parse(String(request.mock.calls[0][1].body)).contents[0].parts).toEqual([
    {text:JSON.stringify({item})},{inlineData:audio},
  ]);
  const prior = {question:item.question,answer:response.transcript};
  const nextItem = {...item,question:response.followUp};
  await expect(practiceChunks({action:'speak',item:nextItem,audio,prior},'test-key')).resolves.toMatchObject({followUp:''});
  expect(JSON.parse(String(request.mock.calls[1][1].body)).contents[0].parts[0].text).toBe(JSON.stringify({item:nextItem,prior}));
  await expect(practiceChunks({action:'speak',item,audio:{...audio,mimeType:'text/html'}},'test-key')).rejects.toThrow('không hợp lệ');
});

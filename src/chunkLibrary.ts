import type {Annotation,Doc} from './model';
import type {Library} from './reviewSchedule';

export type ChunkSource = {
  documentId:string;
  title:string;
  annotationId:string;
  start:number;
  end:number;
  sentence:string;
  meaning:string;
};

export const libraryKey = (uid:string) => 'phrase-notes-chunk-practice-'+uid;
export const phraseKey = (text:string) => text.normalize('NFC').trim().replace(/\s+/g,' ').replace(/[’‘]/g,"'").toLowerCase();

export function readLibrary(key:string):Library {
  const raw = localStorage.getItem(key);
  if (!raw) return {chunks:[],progress:{},issues:[]};
  const data = JSON.parse(raw);
  if (!Array.isArray(data?.chunks) || !data.progress) throw new Error('Không đọc được danh sách ôn trên thiết bị này.');
  return {...data,issues:Array.isArray(data.issues)?data.issues:[]};
}

function sourceSentence(text:string,start:number,end:number) {
  const sentences = new Intl.Segmenter('en',{granularity:'sentence'}).segment(text);
  const first = sentences.containing(start);
  const last = sentences.containing(end-1);
  const from = Math.max(first?.index??start,start-300);
  const to = Math.min(last ? last.index+last.segment.length : end,end+300);
  return text.slice(from,to).trim();
}

export function addNoteToLibrary(library:Library,doc:Doc,annotation:Annotation,meaning:string) {
  const phrase = annotation.quote.trim().replace(/\s+/g,' ');
  if (!phrase || phrase.length>240) throw new Error('Hãy chọn một cụm từ dài tối đa 240 ký tự để thêm vào ôn.');
  const source:ChunkSource = {
    documentId:doc.id,title:doc.title,annotationId:annotation.id,
    start:annotation.start,end:annotation.end,
    sentence:sourceSentence(doc.sourceText,annotation.start,annotation.end),
    meaning,
  };
  const existing = library.chunks.find(chunk=>phraseKey(chunk.phrase)===phraseKey(phrase));
  const sources = existing?.sources??[];
  const previous = sources.find(item=>item.documentId===doc.id && item.start===source.start && item.end===source.end);
  const importedMeaning = existing?.context && previous && existing.context===previous.meaning.slice(0,500);
  const context = importedMeaning || !existing?.context ? meaning.slice(0,500) : existing.context;
  const chunk = {
    id:existing?.id??crypto.randomUUID(),phrase:existing?.phrase??phrase,
    context,
    sources:[source,...sources.filter(item=>item!==previous)],
  };
  const chunks = existing ? library.chunks.map(entry=>entry.id===existing.id?{...entry,...chunk}:entry) : [...library.chunks,chunk];
  return {library:{...library,chunks},id:chunk.id,
    message:previous?'Đã cập nhật nguồn của cụm này.':existing?'Đã thêm nguồn vào cụm có sẵn.':'Đã thêm cụm vào danh sách ôn.'};
}

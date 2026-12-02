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

export function mergeLibraries(current:Library, incoming:Library):Library {
  const chunks = [...current.chunks];
  const progress = {...current.progress};
  const byPhrase = new Map(chunks.map((chunk,index)=>[phraseKey(chunk.phrase),index]));
  const ids = new Map<string,string>();

  for (const chunk of incoming.chunks) {
    const key = phraseKey(chunk.phrase);
    const index = byPhrase.get(key);
    if (index === undefined) {
      byPhrase.set(key,chunks.length);
      chunks.push(chunk);
      ids.set(chunk.id,chunk.id);
      continue;
    }
    const existing = chunks[index];
    ids.set(chunk.id,existing.id);
    const sources = new Map((existing.sources??[]).map(source=>[sourceKey(source),source]));
    for (const source of chunk.sources??[]) {
      if (!sources.has(sourceKey(source))) sources.set(sourceKey(source),source);
    }
    chunks[index] = {...existing,context:existing.context||chunk.context};
    if (sources.size) chunks[index].sources = [...sources.values()];
  }

  for (const [key,review] of Object.entries(incoming.progress)) {
    const split = key.lastIndexOf(':');
    const id = ids.get(key.slice(0,split));
    if (!id || split<0) continue;
    const target = id+key.slice(split);
    if (!progress[target] || progress[target].reviewedAt<review.reviewedAt) progress[target] = review;
  }

  const issues = new Map(current.issues.map(issue=>[`${issue.chunkId}:${issue.kind}`,issue]));
  for (const issue of incoming.issues) {
    const chunkId = ids.get(issue.chunkId);
    if (!chunkId) continue;
    const key = `${chunkId}:${issue.kind}`;
    const existing = issues.get(key);
    const latest = existing && existing.lastSeen>=issue.lastSeen ? existing : issue;
    issues.set(key,{...latest,chunkId,count:Math.max(existing?.count??0,issue.count)});
  }

  return {chunks,progress,issues:[...issues.values()]};
}

function sourceKey(source:ChunkSource) {
  return `${source.documentId}:${source.start}:${source.end}`;
}

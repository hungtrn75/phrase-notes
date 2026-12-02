import {doc,onSnapshot,runTransaction,type DocumentSnapshot} from 'firebase/firestore';
import {firestore} from './firebase';
import {libraryKey,mergeLibraries,readLibrary} from './chunkLibrary';
import type {Library} from './reviewSchedule';

export const emptyLibrary:Library = {chunks:[],progress:{},issues:[]};
export const practiceSyncError = 'Không đồng bộ được thư viện cụm từ. Hãy kiểm tra kết nối và thử lại.';

function read(snapshot:DocumentSnapshot):Library {
  return snapshot.exists() ? JSON.parse(snapshot.get('payload')) as Library : emptyLibrary;
}

function database() {
  if (!firestore) throw new Error(practiceSyncError);
  return firestore;
}

function reference(uid:string) {
  return doc(database(),'users',uid,'practice','library');
}

async function migrate(uid:string) {
  const key = libraryKey(uid);
  if (localStorage.getItem(key+':imported')) return;
  const legacy = readLibrary(key);
  if (!legacy.chunks.length) return;
  const digest = await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify(legacy)));
  const id = Array.from(new Uint8Array(digest),byte=>byte.toString(16).padStart(2,'0')).join('');
  const marker = doc(database(),'users',uid,'practiceImports',id);
  const library = reference(uid);
  await runTransaction(database(),async transaction=>{
    if ((await transaction.get(marker)).exists()) return;
    const current = read(await transaction.get(library));
    transaction.set(library,{payload:JSON.stringify(mergeLibraries(current,legacy))});
    transaction.set(marker,{imported:true});
  });
  try {localStorage.setItem(key+':imported','1');} catch {
    // The Firestore marker still prevents importing the same data again.
  }
}

export function observePractice(uid:string, onLibrary:(value:Library)=>void, onError:()=>void) {
  let active = true;
  let stop: (()=>void)|undefined;
  void migrate(uid).then(()=>{
    if (!active) return;
    stop = onSnapshot(reference(uid),{includeMetadataChanges:true},snapshot=>{
      if (snapshot.metadata.fromCache && !snapshot.exists()) return;
      try {onLibrary(read(snapshot));} catch {onError();}
    },onError);
  }).catch(()=>{if (active) onError();});
  return ()=>{active = false; stop?.();};
}

export async function updatePractice<T extends {library:Library}>(uid:string, change:(current:Library)=>T):Promise<T> {
  try {
    await migrate(uid);
    const library = reference(uid);
    return await runTransaction(database(),async transaction=>{
      const current = read(await transaction.get(library));
      const result = change(current);
      transaction.set(library,{payload:JSON.stringify(result.library)});
      return result;
    });
  } catch (error) {
    if (error instanceof PracticeChangeError) throw error;
    throw new Error(practiceSyncError,{cause:error});
  }
}

export class PracticeChangeError extends Error {}

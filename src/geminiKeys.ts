export type GeminiKey = {id:string; name:string; key:string};
export const englishLevels = {
 A1:'Mới bắt đầu',
 A2:'Sơ cấp',
 B1:'Trung cấp',
 B2:'Trung cấp cao',
 C1:'Nâng cao',
 C2:'Thành thạo',
} as const;
export type EnglishLevel = keyof typeof englishLevels;
export type KeySettings = {keys:GeminiKey[]; activeId:string; englishLevel:EnglishLevel};

const defaultLevel:EnglishLevel = 'B1';
const storageKey = (uid:string) => 'phrase-notes-gemini-keys-'+uid;

function readLevel(value:unknown):EnglishLevel {
 return typeof value==='string' && Object.hasOwn(englishLevels,value) ? value as EnglishLevel : defaultLevel;
}

export function loadKeys(uid:string):KeySettings {
 try {
  const saved = localStorage.getItem(storageKey(uid));
  if (saved) {
   const value = JSON.parse(saved);
   if (Array.isArray(value?.keys)) {
    const keys = value.keys.filter((item:GeminiKey)=>item && typeof item.id==='string'
     && typeof item.name==='string' && typeof item.key==='string' && item.key);
    return {
     keys,
     activeId:keys.some((item:GeminiKey)=>item.id===value.activeId) ? value.activeId : keys[0]?.id||'',
     englishLevel:readLevel(value.englishLevel),
    };
   }
  }

  const old = localStorage.getItem('phrase-notes-gemini-'+uid);
  if (old) {
   const key = {id:'legacy',name:'Key hiện tại',key:old};
   return {keys:[key],activeId:key.id,englishLevel:defaultLevel};
  }
 } catch { /* Keep settings usable when browser storage is unavailable. */ }
 return {keys:[],activeId:'',englishLevel:defaultLevel};
}

export function saveKeys(uid:string,settings:KeySettings) {
 localStorage.setItem(storageKey(uid),JSON.stringify(settings));
 localStorage.removeItem('phrase-notes-gemini-'+uid);
}

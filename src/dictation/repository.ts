import {collection, deleteField, doc, FieldPath, onSnapshot, orderBy, query, serverTimestamp, setDoc, updateDoc} from 'firebase/firestore';
import {deleteObject, getDownloadURL, ref, uploadBytes} from 'firebase/storage';
import {auth, firestore, storage} from '../firebase';
import {type Lesson, type SavedAttempt} from './lesson';

const audioTypes = {
  mp3: 'audio/mpeg', wav: 'audio/wav', m4a: 'audio/mp4',
  aac: 'audio/aac', ogg: 'audio/ogg', webm: 'audio/webm',
};

function lessons(uid: string) {
  if (!firestore || auth?.currentUser?.uid !== uid) throw new Error('Hãy đăng nhập để dùng bài nghe chép.');
  return collection(firestore, 'users', uid, 'dictation');
}

function audioFile(uid: string, id: string) {
  if (!storage || auth?.currentUser?.uid !== uid) throw new Error('Chưa cấu hình Firebase Storage cho tài khoản này.');
  return ref(storage, `users/${uid}/dictation/${id}/audio`);
}

export function observeLessons(uid: string, change: (items: Lesson[]) => void, onError: () => void) {
  return onSnapshot(query(lessons(uid), orderBy('createdAt', 'desc')), snapshot => {
    change(snapshot.docs.map(item => ({...item.data(), id: item.id} as Lesson)));
  }, onError);
}

export function getAudioType(file: File) {
  const extension = file.name.toLowerCase().split('.').at(-1) as keyof typeof audioTypes | undefined;
  const contentType = extension && Object.hasOwn(audioTypes, extension) ? audioTypes[extension] : null;
  if (!contentType) throw new Error('Chọn một tệp MP3, WAV, M4A, AAC, OGG hoặc WebM.');
  if (file.size === 0 || file.size > 20 * 1024 * 1024) throw new Error('Tệp âm thanh phải có dung lượng từ 1 byte đến 20 MB.');
  return contentType;
}

export async function addLesson(uid: string, lesson: Omit<Lesson, 'id' | 'progress'>, audio: File) {
  const target = doc(lessons(uid));
  const object = audioFile(uid, target.id);
  await uploadBytes(object, audio, {contentType: getAudioType(audio)});
  try {
    await setDoc(target, {...lesson, createdAt: serverTimestamp()});
  } catch {
    try {
      await deleteObject(object);
    } catch {
      throw new Error('Không lưu được bài. Không thể dọn tệp đã tải lên Firebase Storage.');
    }
    throw new Error('Không lưu được bài. Hãy kiểm tra quyền Firestore và thử lại.');
  }
  return {...lesson, id: target.id};
}

export function getLessonAudio(uid: string, id: string) {
  return getDownloadURL(audioFile(uid, id));
}

export function saveProgress(uid: string, lessonId: string, segmentId: string, attempt: SavedAttempt | null) {
  return updateDoc(doc(lessons(uid), lessonId), new FieldPath('progress', segmentId), attempt ?? deleteField());
}

export function resetProgress(uid: string, lessonId: string) {
  return updateDoc(doc(lessons(uid), lessonId), {progress: deleteField()});
}

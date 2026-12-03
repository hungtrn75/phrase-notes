import {readYouTubeSource} from '../src/dictation/lesson';
import {defaultOrigin, makeDictationUrl, readPhraseNotesOrigin} from './destination';
import './popup.css';

// Only the Chrome extension methods used by this popup are needed at runtime.
declare const chrome: {
  tabs: {
    query(query: {active: boolean; currentWindow: boolean}): Promise<Array<{url?: string}>>;
    create(options: {url: string}): Promise<unknown>;
  };
  storage: {local: {
    get(key: string): Promise<Record<string, unknown>>;
    set(values: Record<string, string>): Promise<void>;
  }};
};

const form = document.querySelector<HTMLFormElement>('#dictation-form')!;
const youtube = document.querySelector<HTMLInputElement>('#youtube')!;
const site = document.querySelector<HTMLInputElement>('#site')!;
const settings = document.querySelector<HTMLDetailsElement>('#site-settings')!;
const status = document.querySelector('#tab-status')!;
const error = document.querySelector<HTMLElement>('#error')!;
const button = document.querySelector<HTMLButtonElement>('#open')!;
let opening = false;

function showError(message: string) {
  error.textContent = message;
  error.hidden = !message;
}

site.value = defaultOrigin;
const [preferences, tabs] = await Promise.allSettled([
  chrome.storage.local.get('origin'),
  chrome.tabs.query({active: true, currentWindow: true}),
]);
if (preferences.status === 'fulfilled' && typeof preferences.value.origin === 'string') {
  try { site.value = readPhraseNotesOrigin(preferences.value.origin); } catch { /* Keep the valid default. */ }
}

try {
  youtube.value = readYouTubeSource(tabs.status === 'fulfilled' ? tabs.value[0]?.url ?? '' : '').url;
  status.textContent = 'Đã lấy link từ tab YouTube đang mở.';
} catch {
  status.textContent = 'Mở một video YouTube hoặc dán link vào ô trên.';
}

button.disabled = !youtube.value;
form.addEventListener('input', () => {
  showError('');
  button.disabled = opening || !youtube.value.trim();
});

form.addEventListener('submit', async event => {
  event.preventDefault();
  if (opening) return;
  showError('');
  let origin: string;
  try {
    origin = readPhraseNotesOrigin(site.value);
  } catch (cause) {
    settings.open = true;
    showError((cause as Error).message);
    site.focus();
    return;
  }

  let url: string;
  try {
    url = makeDictationUrl(origin, youtube.value);
  } catch (cause) {
    showError((cause as Error).message);
    youtube.focus();
    return;
  }

  opening = true;
  button.disabled = true;
  try {
    await chrome.storage.local.set({origin});
    await chrome.tabs.create({url});
    window.close();
  } catch {
    showError('Không mở được Phrase Notes. Hãy thử lại.');
  } finally {
    opening = false;
    button.disabled = !youtube.value.trim();
  }
});

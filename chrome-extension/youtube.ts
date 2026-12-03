import {defaultOrigin, makeDictationUrl, readPhraseNotesOrigin} from './destination';
import playerCss from './youtube.css?inline';

declare const chrome: {storage: {
  local: {get(key: string): Promise<Record<string, unknown>>};
  onChanged: {addListener(listener: (changes: Record<string, {newValue?: unknown}>, area: string) => void): void};
}};

const host = document.createElement('phrase-notes-dictation');
const shadow = host.attachShadow({mode: 'open'});
const stylesheet = new CSSStyleSheet();
stylesheet.replaceSync(playerCss);
shadow.adoptedStyleSheets = [stylesheet];

const link = document.createElement('a');
link.className = 'pointer-events-auto inline-flex min-h-9 items-center rounded-lg border border-white/25 bg-[#314f3e] px-3 py-1.5 font-sans text-sm font-semibold text-white no-underline shadow-md hover:bg-[#49745a] focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-white';
link.textContent = 'Tạo bài nghe chép';
link.setAttribute('aria-label', 'Tạo bài nghe chép trên Phrase Notes, mở tab mới');
link.target = '_blank';
link.rel = 'noopener noreferrer';
shadow.append(link);

let origin = defaultOrigin;
let frame: number | null = null;
let locationSeen = '';
let waitingForPlayer = false;

function playerForPage() {
  if (location.pathname.startsWith('/shorts/')) {
    return document.querySelector('ytd-reel-video-renderer[is-active] .html5-video-player, #shorts-player.html5-video-player');
  }
  return document.querySelector('#movie_player.html5-video-player, ytd-watch-flexy .html5-video-player, #player-container-id .html5-video-player');
}

function refreshLink() {
  try {
    const url = makeDictationUrl(origin, location.href);
    if (link.href !== url) link.href = url;
    return true;
  } catch {
    return false;
  }
}

function syncButton() {
  frame = null;
  locationSeen = location.href;
  const valid = refreshLink();
  const player = valid ? playerForPage() : null;
  waitingForPlayer = valid && !player;
  if (!player) host.remove();
  else if (host.parentElement !== player) player.append(host);
}

function scheduleSync() {
  if (frame === null) frame = requestAnimationFrame(syncButton);
}

function updateOrigin(value: unknown) {
  try { origin = typeof value === 'string' ? readPhraseNotesOrigin(value) : defaultOrigin; }
  catch { origin = defaultOrigin; }
  scheduleSync();
}

link.addEventListener('click', event => {
  event.stopPropagation();
  if (!refreshLink()) event.preventDefault();
});

void chrome.storage.local.get('origin').then(settings => updateOrigin(settings.origin), scheduleSync);
chrome.storage.onChanged.addListener((changes, area) => {
  if (area === 'local' && changes.origin) updateOrigin(changes.origin.newValue);
});

// YouTube replaces the player during navigation without reloading the tab.
document.addEventListener('yt-navigate-finish', scheduleSync);
window.addEventListener('popstate', scheduleSync);
const observer = new MutationObserver(records => {
  if (waitingForPlayer || location.href !== locationSeen || (host.parentElement && !host.isConnected) ||
      records.some(record => record.type === 'attributes')) scheduleSync();
});
observer.observe(document.documentElement, {childList: true, subtree: true, attributes: true, attributeFilter: ['is-active']});
scheduleSync();

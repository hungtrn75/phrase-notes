import {createHash} from 'node:crypto';
import {mkdir, readFile, rename, rm, writeFile} from 'node:fs/promises';

const release = '2026.11.23';
const expectedHash = '249ddb058234276bc449b9cd9492aad9f133bda5923c61a9e39983ae114ef17d';
const tools = new URL('./.tools/', import.meta.url);
const target = new URL('yt-dlp', tools);
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');

if (process.platform !== 'linux' || process.arch !== 'x64') {
  throw new Error('This installer targets Linux x64. Install yt-dlp for your OS and use YT_DLP_PATH for local development.');
}

const installed = await readFile(target).catch(error => {
  if (error.code !== 'ENOENT') throw error;
  return null;
});

if (!installed || sha256(installed) !== expectedHash) {
  const url = `https://github.com/yt-dlp/yt-dlp/releases/download/${release}/yt-dlp_linux`;
  const response = await fetch(url, {signal: AbortSignal.timeout(90000)});
  if (!response.ok) throw new Error(`yt-dlp release download failed (HTTP ${response.status}).`);
  const bytes = Buffer.from(await response.arrayBuffer());
  if (sha256(bytes) !== expectedHash) throw new Error('yt-dlp release checksum did not match.');
  await mkdir(tools, {recursive: true});
  const staging = new URL(`yt-dlp.${process.pid}.download`, tools);
  try {
    await writeFile(staging, bytes, {mode: 0o755, flag: 'wx'});
    await rename(staging, target);
  } finally {
    await rm(staging, {force: true});
  }
}

import {fileURLToPath} from 'node:url';
import tailwindcss from '@tailwindcss/vite';
import {defineConfig} from 'vite';

const root = fileURLToPath(new URL('./chrome-extension', import.meta.url));

export default defineConfig(({mode}) => {
  const contentScript = mode === 'content-script';
  return {
    root,
    base: './',
    plugins: [tailwindcss()],
    publicDir: contentScript ? false : undefined,
    build: {
      target: 'chrome110',
      outDir: fileURLToPath(new URL('./dist-extension', import.meta.url)),
      emptyOutDir: !contentScript,
      modulePreload: {polyfill: false},
      lib: contentScript ? {
        entry: fileURLToPath(new URL('./chrome-extension/youtube.ts', import.meta.url)),
        name: 'PhraseNotesYouTube',
        formats: ['iife'],
        fileName: () => 'youtube.js',
      } : undefined,
    },
  };
});

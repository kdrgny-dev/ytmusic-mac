import { defineConfig } from 'astro/config';

// Static output. version.json lives in public/ so it stays at the site root —
// the running app polls /version.json for updates.
export default defineConfig({
  site: 'https://ytmusic-mac.vercel.app',
  build: { inlineStylesheets: 'always' },
});

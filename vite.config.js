import { defineConfig } from 'vite';

// En GitHub Pages la pagina vive en /nombre-del-repo/ (lo define el workflow con BASE_PATH).
export default defineConfig({
  base: process.env.BASE_PATH || '/',
  server: { port: 5173, open: true },
  build: {
    rollupOptions: { output: { manualChunks: { supabase: ['@supabase/supabase-js'] } } }
  }
});

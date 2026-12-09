/* =====================================================================
   TUTORMATCH - La API en tu compu (Node.js), sin desplegar nada.
     npm run local               pagina + API en http://localhost:3000,
                                 con Supabase (base y Auth) y MongoDB Atlas
     npm run local:sin-internet  igual, pero con el PostgreSQL de tu compu
                                 (LOCAL_DATABASE_URL) y MongoDB local
   Es el MISMO codigo que la Edge Function (supabase/functions/_shared/app.js).
   ===================================================================== */
import fs from 'node:fs';
import path from 'node:path';
import { serve } from '@hono/node-server';
import { serveStatic } from '@hono/node-server/serve-static';
import { RAIZ, SIN_INTERNET, urlBaseDeDatos, explicarErrorPg } from './entorno.js';
import { crearApp } from '../supabase/functions/_shared/app.js';

process.chdir(RAIZ);
const PUERTO = Number(process.env.PUERTO || 3000);

let urlBd;
try { urlBd = urlBaseDeDatos(); } catch (e) { console.error(`\n*** ${e.message} ***\n`); process.exit(1); }

const env = {
  ...process.env,
  DATABASE_URL: urlBd,
  SUPABASE_URL: process.env.SUPABASE_URL || process.env.VITE_SUPABASE_URL,
  SUPABASE_ANON_KEY: process.env.SUPABASE_ANON_KEY || process.env.VITE_SUPABASE_PUBLISHABLE_KEY || process.env.VITE_SUPABASE_ANON_KEY
};
if (SIN_INTERNET) {
  env.TM_MODO_AUTH = 'local';
  env.MONGODB_URI = process.env.LOCAL_MONGODB_URI || 'mongodb://127.0.0.1:27017';
}
const { app, q, q1, mongo, tareasProgramadas, MODO_AUTH } = crearApp((k) => env[k]);

// La pagina compilada (dist/) se sirve desde el mismo servidor
if (!fs.existsSync(path.join(RAIZ, 'dist', 'index.html'))) {
  console.error('\n*** Falta la carpeta dist: usa "npm run local" (compila la pagina y luego inicia). ***\n');
  process.exit(1);
}
app.use('/*', serveStatic({ root: './dist' }));
app.get('*', serveStatic({ path: './dist/index.html' }));

const servidor = serve({ fetch: app.fetch, port: PUERTO }, async () => {
  try {
    const r = await q1('SELECT current_database() AS base, (SELECT count(*) FROM usuario) AS usuarios');
    const host = new URL(urlBd).hostname;
    console.log(`PostgreSQL conectado: ${/supabase/.test(host) ? 'Supabase' : 'local'} (${host}), base "${r.base}" con ${r.usuarios} usuarios.`);
  } catch (e) {
    const causa = e.code === '42P01' ? `La base esta vacia: ejecuta npm run bd${SIN_INTERNET ? ' -- --sin-internet' : ''} (o pega supabase/schema.sql en el SQL Editor)` : explicarErrorPg(e);
    console.log('*** No se pudo usar PostgreSQL ***\n    ' + causa);
  }
  console.log(`Inicio de sesion: ${MODO_AUTH === 'supabase' ? 'Supabase Auth' : 'contrasenas de la tabla usuario (sin internet)'}`);
  await tareasProgramadas();
  setInterval(tareasProgramadas, 5 * 60 * 1000 + 1000);
  if (!(await mongo())) console.log('MongoDB no conectado: el sistema funciona sin chat, avisos ni busquedas guardadas.');
  console.log(`\nTutorMatch funcionando: abre http://localhost:${PUERTO} en el navegador (Ctrl + C para detener)\n`);
});
servidor.on('error', (e) => {
  console.error(e.code === 'EADDRINUSE'
    ? `\n*** El puerto ${PUERTO} ya esta en uso: TutorMatch (u otro programa) ya esta abierto en otra terminal. Cierralo con Ctrl + C o usa otro puerto. ***\n`
    : e.message);
  process.exit(1);
});

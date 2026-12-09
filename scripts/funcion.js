/* =====================================================================
   TUTORMATCH - Sube la API a Supabase (Edge Function "api")
     npm run supabase:login     una sola vez: autoriza la CLI de Supabase
     npm run funcion:secretos   sube DATABASE_URL y MONGODB_URI (del .env)
     npm run funcion:desplegar  publica supabase/functions/api
   El proyecto se saca de VITE_SUPABASE_URL (https://<proyecto>.supabase.co).
   ===================================================================== */
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { RAIZ } from './entorno.js';

const url = (process.env.VITE_SUPABASE_URL || '').trim();
const ref = (/^https:\/\/([a-z0-9]+)\.supabase\.co/.exec(url) || [])[1];
if (!ref) {
  console.error('\n*** VITE_SUPABASE_URL del .env no es la de un proyecto de Supabase (https://xxxx.supabase.co). ***\n');
  process.exit(1);
}
const supabase = (args) => {
  const r = spawnSync('npx', ['supabase', ...args, '--project-ref', ref], { stdio: 'inherit', cwd: RAIZ, shell: process.platform === 'win32' });
  return r.status ?? 1;
};

const accion = process.argv[2];
if (accion === 'secretos') {
  // La API usa la misma conexion "Session pooler" que npm run bd
  const secretos = {
    TM_DATABASE_URL: process.env.DATABASE_URL,
    MONGODB_URI: process.env.MONGODB_URI,
    MONGODB_BASE: process.env.MONGODB_BASE || 'tutormatch'
  };
  const faltan = Object.entries(secretos).filter(([, v]) => !v || /TU-CONTRASENA|USUARIO:CLAVE/.test(v)).map(([k]) => k);
  if (faltan.length) console.log(`Aviso: en el .env falta completar ${faltan.join(', ')}; no se sube.`);
  // Se pasan por un archivo temporal (en Windows el & de la URI de MongoDB rompe la terminal)
  const carpeta = path.join(RAIZ, 'supabase', '.temp');
  fs.mkdirSync(carpeta, { recursive: true });
  const archivo = path.join(carpeta, 'secretos.env');
  fs.writeFileSync(archivo, Object.entries(secretos).filter(([k]) => !faltan.includes(k)).map(([k, v]) => `${k}=${v}`).join('\n') + '\n');
  try {
    // Ruta relativa: en Windows una carpeta con espacios ("Noel Condori") rompe el comando
    const st = supabase(['secrets', 'set', '--env-file', 'supabase/.temp/secretos.env']);
    if (st === 0) console.log('\nListo: secretos guardados en Supabase (Edge Functions -> Secrets).');
    process.exitCode = st;
  } finally { fs.rmSync(archivo, { force: true }); }
} else if (accion === 'desplegar') {
  const st = supabase(['functions', 'deploy', 'api', '--no-verify-jwt', '--use-api']);
  if (st === 0) console.log(`\nListo. Prueba la API: ${url}/functions/v1/api/catalogos`);
  process.exitCode = st;
} else {
  console.log('Uso: node scripts/funcion.js secretos | desplegar');
}

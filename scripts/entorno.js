/* Lee el archivo .env (process.loadEnvFile viene con Node 22) y decide a que
   PostgreSQL conectarse:
     - normal:          DATABASE_URL        (Supabase)
     - --sin-internet:  LOCAL_DATABASE_URL  (PostgreSQL instalado en tu compu)  */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const RAIZ = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const archivo = path.join(RAIZ, '.env');
if (fs.existsSync(archivo)) process.loadEnvFile(archivo);

export const SIN_INTERNET = process.argv.includes('--sin-internet');
const argBase = process.argv.find((a) => a.startsWith('--url='));

export function urlBaseDeDatos() {
  const nombre = SIN_INTERNET ? 'LOCAL_DATABASE_URL' : 'DATABASE_URL';
  const url = argBase ? argBase.slice(6) : (process.env[nombre] || '').trim();
  if (!url || url.includes('TU-CONTRASENA') || url.includes('[YOUR-PASSWORD]')) {
    throw new Error(`Falta ${nombre} en el archivo .env (copia .env.example como .env y completalo; ver GUIA-CONFIGURACION.md, paso 3).`);
  }
  return url;
}

// Supabase pide SSL con su propio certificado; PostgreSQL local, sin SSL.
export function opcionesPg(url) {
  const u = new URL(url);
  const local = ['localhost', '127.0.0.1', '::1'].includes(u.hostname);
  u.searchParams.delete('sslmode');
  return { connectionString: u.toString(), ssl: local ? false : { rejectUnauthorized: false }, local, host: u.hostname, base: decodeURIComponent(u.pathname.slice(1) || 'postgres'), usuario: decodeURIComponent(u.username) };
}

// Mensaje claro segun el codigo del error (PostgreSQL en espanol da el texto en espanol)
export function explicarErrorPg(e) {
  if (e.code === '28P01' || /password authentication failed/i.test(e.message)) return 'La contrasena de la cadena de conexion (.env) no es correcta.';
  if (e.code === '28000' || /tenant or user not found/i.test(e.message)) return 'El usuario de la cadena de conexion no existe. En Supabase copia la cadena "Session pooler" tal cual (usuario postgres.xxxxx).';
  if (e.code === '3D000') return 'La base de datos de la cadena de conexion no existe.';
  if (e.code === 'ENOTFOUND' || e.code === 'EAI_AGAIN') return `No se encuentra el servidor ${e.hostname || ''}. Revisa tu internet o la cadena de conexion (.env).`;
  if (e.code === 'ECONNREFUSED') return 'PostgreSQL no responde (no esta encendido o el puerto no es el correcto).';
  if (e.code === 'ETIMEDOUT' || /timeout/i.test(e.message)) return 'La conexion tardo demasiado. Si usas la conexion "Direct" de Supabase, cambia a "Session pooler" (la directa necesita IPv6).';
  return e.message;
}

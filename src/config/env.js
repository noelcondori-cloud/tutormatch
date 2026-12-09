/**
 * Variables de entorno (Vite solo expone las que empiezan con VITE_).
 * Se copian en el archivo .env (ver .env.example y GUIA-CONFIGURACION.md).
 */
const leer = (nombre) => String(import.meta.env[nombre] ?? '').trim();

// Supabase (base de datos, Auth y la Edge Function "api")
export const SUPABASE_URL = leer('VITE_SUPABASE_URL').replace(/\/+$/, '');
export const SUPABASE_KEY = leer('VITE_SUPABASE_PUBLISHABLE_KEY') || leer('VITE_SUPABASE_ANON_KEY');

// true = la web (Supabase Auth).  false = modo sin internet (login contra la tabla usuario)
export const MODO_WEB = Boolean(SUPABASE_URL && SUPABASE_KEY);

// Donde esta la API /api/...:
//   (vacio) -> la Edge Function de Supabase: <SUPABASE_URL>/functions/v1
//   misma   -> el mismo servidor que entrega la pagina (npm run local)
//   otra URL -> esa (por ejemplo http://localhost:3000)
const api = leer('VITE_API_URL');
export const URL_API = (api === 'misma' ? '' : api || (MODO_WEB ? `${SUPABASE_URL}/functions/v1` : '')).replace(/\/+$/, '');
export const API_EN_SUPABASE = MODO_WEB && !api;

// URL publica del sitio (a donde vuelve el enlace de "olvide mi contrasena")
export const URL_SITIO = (
  leer('VITE_SITE_URL') || (typeof window !== 'undefined' ? `${window.location.origin}${import.meta.env.BASE_URL}` : '')
).replace(/\/+$/, '');

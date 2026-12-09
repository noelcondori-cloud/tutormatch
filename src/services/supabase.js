import { createClient } from '@supabase/supabase-js';
import { MODO_WEB, SUPABASE_KEY, SUPABASE_URL } from '../config/env.js';

// Se revisa ANTES de crear el cliente: al abrir el enlace del correo de
// "olvide mi contrasena", la URL trae #...type=recovery y el cliente la limpia.
export const ENLACE_RECUPERACION = typeof window !== 'undefined' && /type=recovery/.test(window.location.hash);

/**
 * Cliente unico de Supabase (solo para Auth: iniciar sesion, registrar,
 * recuperar contrasena). Los datos se piden a la API (Edge Function).
 * Es null en el modo sin internet.
 */
export const supabase = MODO_WEB
  ? createClient(SUPABASE_URL, SUPABASE_KEY, {
      auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true, storageKey: 'tutormatch.auth' }
    })
  : null;

const TRADUCCIONES = [
  [/invalid login credentials/i, 'Correo o contraseña incorrectos.'],
  [/email not confirmed/i, 'Aún no confirmaste tu correo. Revisa tu bandeja (y la carpeta Spam).'],
  [/user already registered|already been registered/i, 'Ese correo ya tiene una cuenta. Inicia sesión.'],
  [/password should be at least|weak.?password/i, 'La contraseña debe tener al menos 6 caracteres.'],
  [/same.*password|different from the old/i, 'La nueva contraseña debe ser distinta de la anterior.'],
  [/rate limit|too many requests|security purposes/i, 'Demasiados intentos seguidos. Espera un minuto y vuelve a intentar.'],
  [/failed to fetch|network|load failed/i, 'No hay conexión con Supabase. Revisa tu internet.'],
  [/jwt expired|session.*missing|auth session missing/i, 'Tu sesión expiró. Vuelve a iniciar sesión.'],
  [/unable to validate email|invalid format/i, 'El correo no es válido.']
];

/** Convierte un error de Supabase Auth en un mensaje en espanol. */
export function traducirErrorAuth(error) {
  const mensaje = error?.message ?? String(error ?? 'Error desconocido');
  const encontrado = TRADUCCIONES.find(([patron]) => patron.test(mensaje));
  return new Error(encontrado ? encontrado[1] : mensaje);
}

/** access_token de la sesion actual (o '' si no hay sesion). */
export async function tokenSupabase() {
  if (!supabase) return '';
  const { data } = await supabase.auth.getSession();
  return data.session?.access_token || '';
}

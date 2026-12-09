// =====================================================================
// TUTORMATCH - Supabase Edge Function "api"
// Publica la API (supabase/functions/_shared/app.js) en:
//   https://<tu-proyecto>.supabase.co/functions/v1/api/...
// Supabase le entrega solas SUPABASE_URL, SUPABASE_ANON_KEY,
// SUPABASE_SERVICE_ROLE_KEY y SUPABASE_DB_URL. TM_DATABASE_URL y MONGODB_URI
// (del archivo .env) se suben con:
//   npm run funcion:secretos
// =====================================================================
import { crearApp } from '../_shared/app.js';

const { app } = crearApp((nombre: string) => (nombre === 'TM_EN_NUBE' ? 'si' : Deno.env.get(nombre)));

Deno.serve(app.fetch);

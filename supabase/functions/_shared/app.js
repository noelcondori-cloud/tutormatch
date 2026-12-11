/* =====================================================================
   TUTORMATCH - API (las mismas rutas /api/... de la version local)
   Base de Datos II (SIS-221) - UCB "San Pablo", La Paz

   Este archivo corre en DOS lugares sin cambios:
     - En la nube: Supabase Edge Function "api" (Deno)  -> supabase/functions/api/index.ts
     - En local: Node.js (npm run local)                 -> scripts/api-local.js

   - PostgreSQL (Supabase): todas las reglas del negocio. La API NO repite
     validaciones: llama a los procedimientos y funciones (sp_*, fn_*) y
     devuelve el mensaje del trigger cuando algo se rechaza.
   - Supabase Auth: inicio de sesion, registro y recuperar contrasena.
   - MongoDB (Atlas): busquedas, chat, notificaciones y materiales (opcional:
     si MongoDB no responde, el resto del sistema funciona igual).
   ===================================================================== */
import { Hono } from 'hono';
import { cors } from 'hono/cors';
import pg from 'pg';

const { Pool, types } = pg;

// Las fechas de PostgreSQL llegan como texto ("2026-12-10 15:00:00"): sin
// conversiones de zona horaria en JavaScript.
types.setTypeParser(1114, (v) => v);   // timestamp
types.setTypeParser(1184, (v) => v);   // timestamptz
types.setTypeParser(1082, (v) => v);   // date
types.setTypeParser(1700, (v) => (v === null ? null : Number(v)));   // numeric
types.setTypeParser(20, (v) => Number(v));                           // bigint (count)

/**
 * Crea la API.  leerVariable(nombre) devuelve una variable de entorno
 * (Deno.env.get en Supabase, process.env en Node).
 */
export function crearApp(leerVariable) {
const V = (nombre) => String(leerVariable(nombre) ?? '').trim();

// ---------------------------------------------------------------------
// Configuracion
// ---------------------------------------------------------------------
const SUPABASE_URL = V('SUPABASE_URL').replace(/\/+$/, '');
const CLAVE_PUBLICA = V('SUPABASE_ANON_KEY') || V('SUPABASE_PUBLISHABLE_KEY');
const CLAVE_SERVICIO = V('SUPABASE_SERVICE_ROLE_KEY') || V('SUPABASE_SECRET_KEY');
// supabase: Supabase Auth (la web).  local: contrasenas en la tabla usuario (sin internet).
const MODO_AUTH = V('TM_MODO_AUTH') || (SUPABASE_URL ? 'supabase' : 'local');
const URL_BD = V('TM_DATABASE_URL') || V('DATABASE_URL') || V('SUPABASE_DB_URL');
const EN_NUBE = V('TM_EN_NUBE') === 'si';

if (!URL_BD) throw new Error('Falta DATABASE_URL (la cadena de conexion de PostgreSQL / Supabase).');

// Supabase pide SSL; su certificado es propio, por eso no se valida la cadena.
const urlBd = new URL(URL_BD);
const esLocal = ['localhost', '127.0.0.1', '::1'].includes(urlBd.hostname);
urlBd.searchParams.delete('sslmode');
const pool = new Pool({
  connectionString: urlBd.toString(),
  ssl: esLocal ? false : { rejectUnauthorized: false },
  max: EN_NUBE ? 3 : 10,
  idleTimeoutMillis: 30000,
  connectionTimeoutMillis: 10000
});
// Cada conexion trabaja en el esquema tutormatch y con la hora de La Paz
pool.on('connect', (cli) => {
  cli.query("SET search_path TO tutormatch, public; SET TimeZone TO 'America/La_Paz'").catch(() => {});
});
pool.on('error', () => { /* conexion caida: el pool abre otra */ });

const q = async (sql, params = []) => (await pool.query(sql, params)).rows;
const q1 = async (sql, params = []) => (await q(sql, params))[0] || null;

// ---------------------------------------------------------------------
// MongoDB (opcional). El driver se carga solo cuando hace falta.
// ---------------------------------------------------------------------
const MONGO_URL = V('MONGODB_URI') || V('MONGODB_URL');
const MONGO_BASE = V('MONGODB_BASE') || 'tutormatch';
let M = null;            // modulo "mongodb" (MongoClient, ObjectId, BSON)
let mongoDb = null;
let mongoUltimoIntento = 0;
let mongoError = MONGO_URL ? '' : 'Falta MONGODB_URI';
async function mongo() {
  if (mongoDb) return mongoDb;
  if (!MONGO_URL) return null;
  if (Date.now() - mongoUltimoIntento < 15000) return null;
  mongoUltimoIntento = Date.now();
  try {
    M = M || await import('mongodb');
    const cliente = new M.MongoClient(MONGO_URL, { serverSelectionTimeoutMS: 5000, maxPoolSize: EN_NUBE ? 3 : 10 });
    await cliente.connect();
    mongoDb = cliente.db(MONGO_BASE);
    mongoError = '';
    console.log('MongoDB conectado:', MONGO_URL.replace(/\/\/[^@]*@/, '//***@'), '/', MONGO_BASE);
  } catch (e) {
    mongoError = e.message;
    console.log('MongoDB no disponible (el sistema sigue sin chat, notificaciones ni busquedas):', e.message);
  }
  return mongoDb;
}
const ObjectId = { isValid: (v) => /^[0-9a-f]{24}$/i.test(String(v || '')) };
const nuevoObjectId = (v) => new M.ObjectId(v);
const DOS_ANIOS = 2 * 365 * 24 * 3600 * 1000;
async function notificar(idUsuario, tipo, titulo, mensaje, datos = {}) {
  const db = await mongo();
  if (!db) return;
  const ahora = new Date();
  await db.collection('notificaciones').insertOne({
    id_usuario: idUsuario, tipo, titulo, mensaje, datos, canales: ['APP', 'CORREO'],
    fecha: ahora, leida: false, expira_en: new Date(ahora.getTime() + DOS_ANIOS)
  }).catch((e) => console.log('notificacion no guardada:', e.message));
}

// ---------------------------------------------------------------------
// Sesiones
//  - Modo supabase: el navegador inicia sesion con Supabase Auth y manda su
//    access_token; aqui se pregunta a Supabase quien es (correo) y se busca
//    ese correo en la tabla usuario.
//  - Modo local (sin internet): /api/login revisa la contrasena de la tabla
//    usuario y entrega un token firmado (HMAC) "tm.<id>.<vence>.<firma>".
// ---------------------------------------------------------------------
const SECRETO_LOCAL = V('TM_SECRETO') || crypto.randomUUID();
const codificador = new TextEncoder();
let llaveHmac = null;
async function firmar(texto) {
  llaveHmac = llaveHmac || await crypto.subtle.importKey('raw', codificador.encode(SECRETO_LOCAL),
    { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const firma = new Uint8Array(await crypto.subtle.sign('HMAC', llaveHmac, codificador.encode(texto)));
  return Array.from(firma, (b) => b.toString(16).padStart(2, '0')).join('');
}
async function tokenLocal(id) {
  const cuerpo = `tm.${id}.${Date.now() + 12 * 3600 * 1000}`;
  return `${cuerpo}.${await firmar(cuerpo)}`;
}
async function idDeTokenLocal(token) {
  const [p, id, vence, firma] = token.split('.');
  if (p !== 'tm' || !firma || Number(vence) < Date.now()) return null;
  return (await firmar(`tm.${id}.${vence}`)) === firma ? Number(id) : null;
}

// Contrasenas del modo local (sin internet): scrypt con sal.
async function hashClave(clave) {
  const { scryptSync, randomBytes } = await import('node:crypto');
  const sal = randomBytes(16).toString('hex');
  return `scrypt$${sal}$${scryptSync(clave, sal, 32).toString('hex')}`;
}
async function claveCorrecta(clave, guardado) {
  const [alg, sal, h] = String(guardado).split('$');
  if (alg === 'sha256') {   // administradores creados con sp_crear_administrador
    const { createHash } = await import('node:crypto');
    return createHash('sha256').update(sal + clave, 'utf8').digest('hex') === h;
  }
  if (alg !== 'scrypt') return false;
  const { scryptSync, timingSafeEqual } = await import('node:crypto');
  return timingSafeEqual(scryptSync(clave, sal, 32), Buffer.from(h, 'hex'));
}

// Supabase Auth: quien es el dueno del access_token (se recuerda 60 s)
const cacheTokens = new Map();
async function idDeTokenSupabase(token) {
  const guardado = cacheTokens.get(token);
  if (guardado && guardado.vence > Date.now()) return guardado.id;
  const r = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
    headers: { apikey: CLAVE_PUBLICA || CLAVE_SERVICIO, Authorization: `Bearer ${token}` }
  });
  if (!r.ok) return null;
  const u = await r.json();
  const fila = await q1('SELECT id_usuario FROM usuario WHERE lower(correo_institucional) = lower($1)', [u.email || '']);
  const id = fila ? fila.id_usuario : 0;   // 0 = tiene cuenta en Supabase pero no esta en TutorMatch
  if (cacheTokens.size > 500) cacheTokens.clear();
  cacheTokens.set(token, { id, vence: Date.now() + 60000 });
  return id;
}
async function idDeToken(token) {
  if (!token) return null;
  if (token.startsWith('tm.')) return idDeTokenLocal(token);
  if (MODO_AUTH === 'supabase') return idDeTokenSupabase(token);
  return null;
}

// Crea la cuenta en Supabase Auth (ya confirmada) con la API de administracion
const MENSAJES_AUTH = [
  [/already (been )?registered|already exists/i, 'Ese correo ya tiene una cuenta. Inicia sesion o usa "Olvide mi contrasena".'],
  [/password should be at least|weak/i, 'La contrasena es muy debil: usa al menos 6 caracteres.'],
  [/invalid.*email|unable to validate email/i, 'El correo no es valido.'],
  [/rate limit|too many/i, 'Demasiados intentos seguidos. Espera un minuto y vuelve a intentar.']
];
async function crearCuentaSupabase(correo, contrasena, datos) {
  if (!CLAVE_SERVICIO) throw falla(500, 'La API no tiene SUPABASE_SERVICE_ROLE_KEY: no puede crear cuentas.');
  const r = await fetch(`${SUPABASE_URL}/auth/v1/admin/users`, {
    method: 'POST',
    headers: { apikey: CLAVE_SERVICIO, Authorization: `Bearer ${CLAVE_SERVICIO}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: correo, password: contrasena, email_confirm: true, user_metadata: datos })
  });
  if (r.ok) return;
  const e = await r.json().catch(() => ({}));
  const texto = e.msg || e.message || e.error_description || e.error || `Supabase Auth respondio ${r.status}`;
  const conocido = MENSAJES_AUTH.find(([patron]) => patron.test(texto));
  throw falla(400, conocido ? conocido[1] : texto);
}

async function datosUsuario(id) {
  const u = await q1(`SELECT u.id_usuario, u.nombres, u.apellido_paterno, u.apellido_materno, u.correo_institucional,
                             u.codigo_universitario, u.telefono, u.estado, r.roles
                        FROM usuario u JOIN v_usuario_roles r USING (id_usuario) WHERE u.id_usuario = $1`, [id]);
  if (!u) return null;
  u.nombre = `${u.nombres} ${u.apellido_paterno}`;
  u.estudiante = await q1(`SELECT e.semestre_actual, e.indice_confiabilidad, c.nombre AS carrera, e.id_carrera,
                                  fn_puede_recibir_tutoria(e.id_estudiante) AS puede_recibir,
                                  fn_semestre_limite_recibe(e.id_estudiante) AS semestre_limite,
                                  fn_semestre_valido_tutor(e.id_estudiante) AS semestre_tutor
                             FROM estudiante e JOIN carrera c USING (id_carrera) WHERE e.id_estudiante = $1`, [id]);
  u.tutor = await q1(`SELECT estado, biografia, total_horas_dictadas, fn_creditos_tutor(id_tutor) AS creditos
                        FROM tutor WHERE id_tutor = $1`, [id]);
  u.personal = await q1('SELECT cargo FROM administrador WHERE id_administrador = $1', [id]);
  return u;
}

// ---------------------------------------------------------------------
// Reglas que dependen del paso del tiempo (48 h para responder, cierre de
// sesiones olvidadas). En Supabase las ejecuta pg_cron cada 5 minutos
// (supabase/schema.sql, parte 9); ademas la API las corre como respaldo cada 5 minutos.
// ---------------------------------------------------------------------
let ultimaTarea = 0;
async function tareasProgramadas() {
  if (Date.now() - ultimaTarea < 5 * 60 * 1000) return;
  ultimaTarea = Date.now();
  try {
    await q('CALL sp_expirar_solicitudes()');
    await q('CALL sp_cerrar_sesiones_vencidas()');
  } catch (e) { /* sin conexion: se reintenta mas tarde */ }
}

// ---------------------------------------------------------------------
// Hono + rutas al estilo Express:  api.get(ruta, ...manejadores)
// ---------------------------------------------------------------------
const hono = new Hono();
hono.use('/api/*', cors({
  origin: '*',
  allowHeaders: ['authorization', 'content-type', 'apikey', 'x-client-info'],
  allowMethods: ['GET', 'POST', 'OPTIONS'],
  maxAge: 86400
}));

function registrar(metodo, camino, manejadores) {
  hono.on(metodo, camino, async (c) => {
    const req = {
      params: c.req.param(),
      query: c.req.query(),
      headers: Object.fromEntries([...c.req.raw.headers].map(([k, v]) => [k.toLowerCase(), v])),
      body: metodo === 'POST' ? await c.req.json().catch(() => ({})) : {}
    };
    let salida;
    const res = {
      statusCode: 200, headersSent: false,
      status(s) { this.statusCode = s; return this; },
      json(d) { salida = d; this.headersSent = true; return this; }
    };
    try {
      for (const h of manejadores) {
        let siguiente = false;
        await h(req, res, () => { siguiente = true; });
        if (res.headersSent || !siguiente) break;
      }
    } catch (e) {
      console.log('Error:', e.message);
      return c.json({ error: e.message }, 500);
    }
    return c.json(salida === undefined ? { ok: true } : salida, res.statusCode);
  });
}
const api = {
  get: (camino, ...m) => registrar('GET', camino, m),
  post: (camino, ...m) => registrar('POST', camino, m)
};

// Los errores de PostgreSQL (triggers, CHECK, EXCLUDE) se devuelven al
// usuario con un mensaje legible.
const MENSAJES_RESTRICCION = {
  ex_sesion_aula_horario: 'El aula ya tiene otra sesion que se cruza en ese horario.',
  ex_sesion_tutor_horario: 'El tutor ya tiene otra sesion que se cruza en ese horario.',
  ex_disponibilidad_solape: 'Ya publicaste un horario que se cruza con ese.',
  ex_horario_libre_solape: 'Esa aula ya tiene un horario libre que se cruza con ese en el mismo periodo.',
  uq_usuario_correo: 'Ese correo ya esta registrado.',
  uq_usuario_codigo: 'Ese codigo universitario ya esta registrado.',
  ck_usuario_correo: 'El correo debe ser institucional (@ucb.edu.bo).',
  ck_solicitud_duracion: 'La duracion debe ser de 30 a 180 minutos, en bloques de 30.',
  ck_solicitud_horario: 'El horario debe ser de lunes a sabado, entre 07:00 y 21:00.',
  ck_sesion_horario: 'El horario debe ser de lunes a sabado, entre 07:00 y 21:00.',
  ck_disponibilidad_horas: 'El horario debe estar entre 07:00 y 21:00 y terminar despues de empezar.',
  ck_estudiante_semestre: 'El semestre debe estar entre 1 y 10.',
  ck_historial_nota: 'La nota debe estar entre 0 y 100.',
  pk_valoracion: 'Ya valoraste esta sesion.',
  pk_inscripcion_sesion: 'Ya estas inscrito en esta sesion.',
  uq_historial_nota: 'Ese estudiante ya tiene nota en esa materia y periodo.',
  pk_tutor_materia: 'Ya pediste la habilitacion para esa materia.',
  pk_tutor: 'Ya eres tutor.'
};
function mensajeError(e) {
  if (e.constraint && MENSAJES_RESTRICCION[e.constraint]) return MENSAJES_RESTRICCION[e.constraint];
  if (e.code === '23514' || e.code === '23505' || e.code === '23P01') return `Regla de la base de datos: ${e.constraint || e.message}`;
  if (e.code === 'ECONNREFUSED' || e.code === 'ENOTFOUND' || e.code === '28P01' || e.code === '3D000') {
    return 'La API no puede conectarse a PostgreSQL. Revisa DATABASE_URL.';
  }
  return e.message;
}
const ruta = (fn) => async (req, res) => {
  try {
    const r = await fn(req, res);
    if (!res.headersSent) res.json(r === undefined ? { ok: true } : r);
  } catch (e) {
    if (!e.status) console.log('Error:', e.message);
    res.status(e.status || 400).json({ error: e.status ? e.message : mensajeError(e) });
  }
};
const falla = (status, message) => Object.assign(new Error(message), { status });

// Autenticacion (cabecera Authorization: Bearer <token>)
function auth(...rolesPermitidos) {
  return async (req, res, next) => {
    await tareasProgramadas();
    const token = (req.headers.authorization || '').replace(/^Bearer\s+/i, '');
    let id;
    try { id = await idDeToken(token); } catch (e) {
      return res.status(503).json({ error: e.code ? mensajeError(e) : `No se pudo verificar tu sesion con Supabase Auth (${e.message}).` });
    }
    if (id === 0) return res.status(403).json({ error: 'Tu cuenta de Supabase no esta registrada en TutorMatch. Crea tu cuenta desde "Crear cuenta de estudiante".' });
    if (!id) return res.status(401).json({ error: 'Sesion vencida. Vuelve a iniciar sesion.' });
    const fila = await q1('SELECT estado, (SELECT roles FROM v_usuario_roles WHERE id_usuario = $1) AS roles FROM usuario WHERE id_usuario = $1', [id]);
    if (!fila || fila.estado !== 'ACTIVO') {
      return res.status(403).json({ error: `Tu cuenta esta ${fila ? fila.estado : 'eliminada'}. Comunicate con la administracion.` });
    }
    if (rolesPermitidos.length && !rolesPermitidos.some((r) => fila.roles.includes(r))) {
      return res.status(403).json({ error: 'No tienes permiso para esta opcion.' });
    }
    req.uid = id;
    req.roles = fila.roles;
    next();
  };
}
const EST = auth('ESTUDIANTE');
const TUT = auth('TUTOR');
const ADM = auth('ADMINISTRADOR');
const CUALQUIERA = auth();

// =====================================================================
// 1. ACCESO
// =====================================================================
// Como inicia sesion la pagina (supabase o local)
api.get('/api/config', (req, res) => res.json({ modo_auth: MODO_AUTH }));

// Solo en modo local (sin internet). En la web el login lo hace Supabase Auth.
api.post('/api/login', ruta(async (req) => {
  if (MODO_AUTH !== 'local') throw falla(400, 'En la web el inicio de sesion lo hace Supabase Auth.');
  const { correo, contrasena } = req.body;
  const u = await q1('SELECT * FROM fn_login($1)', [String(correo || '').trim().toLowerCase()]);
  if (!u || !(await claveCorrecta(String(contrasena || ''), u.contrasena_hash))) throw falla(401, 'Correo o contrasena incorrectos.');
  if (u.estado !== 'ACTIVO') throw falla(403, `Tu cuenta esta ${u.estado}. Comunicate con la administracion.`);
  return { token: await tokenLocal(u.id_usuario), usuario: await datosUsuario(u.id_usuario) };
}));

api.post('/api/salir', (req, res) => res.json({ ok: true }));

api.get('/api/yo', CUALQUIERA, ruta(async (req) => datosUsuario(req.uid)));

// Registro de estudiante: sp_registrar_estudiante valida todo (correo @ucb.edu.bo,
// codigo, semestre...). En la web, ademas se crea su cuenta en Supabase Auth en la
// MISMA transaccion: si Supabase la rechaza, el estudiante tampoco queda guardado.
api.post('/api/registro', ruta(async (req) => {
  const d = req.body;
  if (!d.contrasena || d.contrasena.length < 6) throw falla(400, 'La contrasena debe tener al menos 6 caracteres.');
  const correo = String(d.correo || '').trim().toLowerCase();
  const cli = await pool.connect();
  try {
    await cli.query('BEGIN');
    const r = (await cli.query('CALL sp_registrar_estudiante($1,$2,$3,$4,$5,$6,$7,$8,$9,NULL)',
      [d.codigo, d.nombres, d.apellido_paterno, d.apellido_materno || '', correo, d.telefono || null,
       MODO_AUTH === 'supabase' ? 'supabase-auth' : await hashClave(d.contrasena), d.id_carrera, d.semestre])).rows[0];
    if (MODO_AUTH === 'supabase') {
      await crearCuentaSupabase(correo, d.contrasena, { id_usuario: r.p_id, nombre: `${d.nombres} ${d.apellido_paterno}` });
    }
    await cli.query('COMMIT');
    return { id: r.p_id };
  } catch (e) {
    await cli.query('ROLLBACK').catch(() => {});
    throw e;
  } finally { cli.release(); }
}));

api.get('/api/catalogos', ruta(async () => ({
  carreras: await q('SELECT id_carrera, nombre FROM carrera ORDER BY nombre'),
  materias: await q('SELECT id_materia, sigla, nombre, es_critica FROM materia WHERE activa ORDER BY sigla'),
  periodos: await q(`SELECT id_periodo, gestion || '-' || numero AS nombre, fecha_inicio, fecha_fin,
                            current_date BETWEEN fecha_inicio AND fecha_fin AS vigente
                       FROM periodo_academico ORDER BY gestion DESC, numero DESC`),
  aulas: await q(`SELECT a.id_aula, a.codigo, e.nombre AS bloque, a.piso, a.capacidad, a.tipo, a.habilitada
                    FROM aula a JOIN edificio e USING (id_edificio) ORDER BY e.nombre, a.codigo`),
  edificios: await q('SELECT id_edificio, nombre FROM edificio ORDER BY nombre'),
  tipos_penalizacion: await q('SELECT codigo, nombre, gravedad, puntos FROM tipo_penalizacion WHERE activo ORDER BY gravedad, codigo'),
  parametros: await q('SELECT clave, valor, descripcion FROM parametro ORDER BY clave')
})));

api.get('/api/estado', ruta(async () => {
  const db = await mongo();
  const dw = await q1("SELECT count(*) > 0 AS hay FROM information_schema.schemata WHERE schema_name = 'oro'");
  return { postgres: true, mongodb: !!db, mongodb_error: db ? '' : mongoError, datawarehouse: dw.hay, modo_auth: MODO_AUTH };
}));

// =====================================================================
// 2. ESTUDIANTE
// =====================================================================
api.get('/api/est/inicio', EST, ruta(async (req) => ({
  agenda: await q(`SELECT a.*, v.tutor, v.bloque FROM fn_agenda_usuario($1, now()::timestamp) a
                     JOIN v_sesion_detalle v USING (id_sesion)
                    WHERE a.estado = 'PROGRAMADA' ORDER BY a.inicio LIMIT 8`, [req.uid]),
  solicitudes: await q(`SELECT estado, count(*) AS n FROM solicitud_tutoria WHERE id_estudiante = $1
                         GROUP BY estado`, [req.uid]),
  por_valorar: await q1(`SELECT count(*) AS n FROM inscripcion_sesion i JOIN sesion s USING (id_sesion)
                           WHERE i.id_estudiante = $1 AND i.estado = 'ASISTIO' AND s.estado = 'REALIZADA'
                             AND s.fecha_hora_fin > now() - make_interval(days => fn_param('VALORACION_MAX_DIAS')::int)
                             AND NOT EXISTS (SELECT 1 FROM valoracion v WHERE v.id_sesion = s.id_sesion AND v.id_estudiante = $1)`, [req.uid]),
  materias_pendientes: await q('SELECT * FROM fn_materias_pendientes($1)', [req.uid])
})));

// Busqueda de tutores: fn_buscar_tutores + registro de la busqueda en MongoDB
api.get('/api/est/buscar', EST, ruta(async (req) => {
  const idMateria = Number(req.query.materia);
  const dia = req.query.dia ? Number(req.query.dia) : null;
  const franja = req.query.franja || null;
  let filas = await q('SELECT * FROM fn_buscar_tutores($1, $2::smallint)', [req.uid, idMateria]);
  const hora = (t) => Number(String(t).slice(0, 2));
  if (dia) filas = filas.filter((f) => ['Lunes', 'Martes', 'Miercoles', 'Jueves', 'Viernes', 'Sabado'].indexOf(f.dia) + 1 === dia);
  if (franja === 'MANANA') filas = filas.filter((f) => hora(f.hora_inicio) < 12);
  if (franja === 'TARDE') filas = filas.filter((f) => hora(f.hora_inicio) >= 12 && hora(f.hora_inicio) < 18);
  if (franja === 'NOCHE') filas = filas.filter((f) => hora(f.hora_inicio) >= 18);

  // Agrupa los horarios por tutor
  const tutores = [];
  for (const f of filas) {
    let t = tutores.find((x) => x.id_tutor === f.id_tutor);
    if (!t) {
      t = { id_tutor: f.id_tutor, tutor: f.tutor, semestre: f.semestre, calificacion: f.calificacion_materia,
            valoraciones: f.valoraciones_materia, horarios: [] };
      tutores.push(t);
    }
    t.horarios.push({ id_disponibilidad: f.id_disponibilidad, dia: f.dia, hora_inicio: f.hora_inicio, hora_fin: f.hora_fin });
  }
  let idBusqueda = null;
  const db = await mongo();
  if (db) {
    const m = await q1('SELECT sigla, nombre FROM materia WHERE id_materia = $1', [idMateria]);
    const filtros = {};
    if (dia) filtros.dia_semana = dia;
    if (franja) filtros.franja = franja;
    const r = await db.collection('busquedas').insertOne({
      id_estudiante: req.uid, fecha: new Date(), materia: m, filtros,
      total_resultados: tutores.length, tutores_mostrados: tutores.map((t) => t.id_tutor),
      tutor_elegido: null, id_solicitud: null, dispositivo: 'WEB'
    }).catch((e) => { console.log('busqueda no guardada:', e.message); return null; });
    idBusqueda = r ? String(r.insertedId) : null;
  }
  return { tutores, id_busqueda: idBusqueda, puede_recibir: (await q1('SELECT fn_puede_recibir_tutoria($1) AS p', [req.uid])).p };
}));

api.post('/api/est/solicitudes', EST, ruta(async (req) => {
  const d = req.body;
  const r = await q1('CALL sp_crear_solicitud($1,$2,$3::smallint,$4::timestamp,$5::smallint,$6::tipo_sesion,$7,NULL)',
    [req.uid, d.id_disponibilidad, d.id_materia, d.fecha_hora, d.duracion, d.tipo, d.tema]);
  const s = await q1(`SELECT s.id_tutor, m.sigla, m.nombre, s.fecha_hora_propuesta FROM solicitud_tutoria s
                        JOIN materia m USING (id_materia) WHERE id_solicitud = $1`, [r.p_id]);
  const yo = await datosUsuario(req.uid);
  await notificar(s.id_tutor, 'SOLICITUD_NUEVA', 'Nueva solicitud de tutoria',
    `${yo.nombre} te pide una tutoria de ${s.nombre} el ${s.fecha_hora_propuesta.slice(0, 16)}.`,
    { id_solicitud: r.p_id, materia: s.sigla });
  const db = await mongo();
  if (db && d.id_busqueda && ObjectId.isValid(d.id_busqueda)) {
    await db.collection('busquedas').updateOne({ _id: nuevoObjectId(d.id_busqueda) },
      { $set: { tutor_elegido: s.id_tutor, id_solicitud: r.p_id } }).catch(() => {});
  }
  return { id_solicitud: r.p_id };
}));

api.get('/api/est/solicitudes', EST, ruta(async (req) => q(`
  SELECT s.id_solicitud, s.estado, s.fecha_hora_propuesta, s.fecha_hora_contrapropuesta, s.duracion_min, s.tipo,
         s.tema, s.fecha_solicitud, s.motivo_rechazo, m.sigla, m.nombre AS materia,
         u.nombres || ' ' || u.apellido_paterno AS tutor, s.id_tutor,
         (SELECT i.id_sesion FROM inscripcion_sesion i WHERE i.id_solicitud = s.id_solicitud) AS id_sesion
    FROM solicitud_tutoria s JOIN materia m USING (id_materia) JOIN usuario u ON u.id_usuario = s.id_tutor
   WHERE s.id_estudiante = $1 ORDER BY s.fecha_solicitud DESC LIMIT 60`, [req.uid])));

api.post('/api/est/solicitudes/:id/cancelar', EST, ruta(async (req) => {
  await q('CALL sp_cancelar_solicitud($1,$2)', [req.params.id, req.uid]);
}));

api.post('/api/est/solicitudes/:id/contrapropuesta', EST, ruta(async (req) => {
  await q('CALL sp_responder_contrapropuesta($1,$2,$3)', [req.params.id, req.uid, !!req.body.acepta]);
  const s = await q1('SELECT id_tutor, estado FROM solicitud_tutoria WHERE id_solicitud = $1', [req.params.id]);
  await notificar(s.id_tutor, 'SOLICITUD_RESPONDIDA', 'Respuesta a tu contrapropuesta',
    `El estudiante ${req.body.acepta ? 'acepto' : 'no acepto'} el nuevo horario (solicitud ${req.params.id}).`,
    { id_solicitud: Number(req.params.id), estado: s.estado });
}));

api.get('/api/est/sesiones', EST, ruta(async (req) => q(`
  SELECT v.*, i.estado AS mi_estado, s.id_tutor, s.tema,
         EXISTS (SELECT 1 FROM valoracion x WHERE x.id_sesion = v.id_sesion AND x.id_estudiante = $1) AS valorada,
         (v.estado = 'REALIZADA' AND i.estado = 'ASISTIO'
          AND v.fecha_hora_fin > now() - make_interval(days => fn_param('VALORACION_MAX_DIAS')::int)) AS puede_valorar
    FROM inscripcion_sesion i JOIN v_sesion_detalle v USING (id_sesion) JOIN sesion s USING (id_sesion)
   WHERE i.id_estudiante = $1 ORDER BY v.fecha_hora_inicio DESC LIMIT 60`, [req.uid])));

api.post('/api/est/sesiones/:id/valorar', EST, ruta(async (req) => {
  const d = req.body;
  await q('CALL sp_valorar_sesion($1,$2,$3::smallint,$4::smallint,$5::smallint,$6)',
    [req.params.id, req.uid, d.dominio_tema, d.claridad, d.puntualidad, d.comentario || null]);
}));

api.get('/api/est/grupales', EST, ruta(async (req) => q(`
  SELECT v.* FROM v_sesion_detalle v JOIN sesion s USING (id_sesion)
   WHERE v.tipo = 'GRUPAL' AND v.estado = 'PROGRAMADA' AND v.fecha_hora_inicio > now() AND v.cupos_libres > 0
     AND s.id_tutor <> $1
     AND NOT EXISTS (SELECT 1 FROM inscripcion_sesion i WHERE i.id_sesion = v.id_sesion AND i.id_estudiante = $1)
   ORDER BY v.fecha_hora_inicio`, [req.uid])));

api.post('/api/est/grupales/:id/inscribir', EST, ruta(async (req) => {
  await q('CALL sp_inscribir_estudiante($1,$2)', [req.params.id, req.uid]);
}));

api.get('/api/est/confiabilidad', EST, ruta(async (req) => ({
  indice: (await q1('SELECT indice_confiabilidad FROM estudiante WHERE id_estudiante = $1', [req.uid])).indice_confiabilidad,
  suspension: (await q1("SELECT fn_param('INDICE_SUSPENSION') AS v")).v,
  penalizaciones: await q('SELECT * FROM v_penalizacion_detalle WHERE id_estudiante = $1 ORDER BY fecha DESC', [req.uid])
})));

// El estudiante ve si es candidato a tutor (lo asciende el administrador) [V008]
api.get('/api/est/ser-tutor', EST, ruta(async (req) => ({
  notas: await q(`SELECT h.id_materia, m.sigla, m.nombre, max(h.nota_final) AS nota, bool_or(h.habilita_tutoria) AS habilita,
                         (SELECT tm.estado_validacion FROM tutor_materia tm WHERE tm.id_tutor = $1 AND tm.id_materia = h.id_materia) AS estado
                    FROM historial_academico h JOIN materia m USING (id_materia)
                   WHERE h.id_estudiante = $1 GROUP BY h.id_materia, m.sigla, m.nombre ORDER BY m.sigla`, [req.uid])
})));
api.post('/api/tut/habilitacion', TUT, ruta(async (req) => {
  await q('CALL sp_solicitar_habilitacion($1,$2::smallint)', [req.uid, req.body.id_materia]);
}));

// =====================================================================
// 3. SESIONES: cancelar y reportar (estudiante o tutor)
// =====================================================================
api.post('/api/sesiones/:id/cancelar', CUALQUIERA, ruta(async (req) => {
  const r = await q1('CALL sp_registrar_cancelacion($1,$2,$3,$4::tipo_justificacion,NULL)',
    [req.params.id, req.uid, req.body.motivo, req.body.justificacion || 'NINGUNA']);
  const pen = await q1(`SELECT p.id_estudiante, tp.nombre, tp.puntos FROM penalizacion p JOIN tipo_penalizacion tp USING (id_tipo_penalizacion)
                         WHERE p.id_cancelacion = $1`, [r.p_id]);
  if (pen) await notificar(pen.id_estudiante, 'PENALIZACION', 'Penalizacion aplicada', `${pen.nombre}: -${pen.puntos} puntos.`, { puntos: pen.puntos });
  return { id_cancelacion: r.p_id, penalizacion: pen };
}));

api.post('/api/reportes', CUALQUIERA, ruta(async (req) => {
  const d = req.body;
  const r = await q1('CALL sp_crear_reporte($1,$2,$3,$4::motivo_reporte,$5,NULL)',
    [req.uid, d.id_denunciado, d.id_sesion, d.motivo, d.descripcion]);
  return { id_reporte: r.p_id };
}));

// =====================================================================
// 4. TUTOR
// =====================================================================
api.get('/api/tut/inicio', TUT, ruta(async (req) => ({
  tutor: await q1(`SELECT t.estado, t.total_horas_dictadas, fn_creditos_tutor(t.id_tutor) AS creditos,
                          round(fn_minutos_semana_tutor(t.id_tutor, now()::timestamp) / 60.0, 1) AS horas_semana,
                          fn_param('MAX_HORAS_SEMANA_TUTOR') AS limite_semana, fn_param('HORAS_POR_CREDITO') AS horas_credito
                     FROM tutor t WHERE t.id_tutor = $1`, [req.uid]),
  materias: await q(`SELECT m.id_materia, m.sigla, m.nombre, tm.estado_validacion, tm.calificacion_promedio, tm.total_valoraciones,
                            tm.observacion,
                            (SELECT round(avg(v.dominio_tema),2) FROM valoracion v JOIN sesion s USING (id_sesion)
                              WHERE s.id_tutor = tm.id_tutor AND s.id_materia = tm.id_materia) AS dominio,
                            (SELECT round(avg(v.claridad),2) FROM valoracion v JOIN sesion s USING (id_sesion)
                              WHERE s.id_tutor = tm.id_tutor AND s.id_materia = tm.id_materia) AS claridad,
                            (SELECT round(avg(v.puntualidad),2) FROM valoracion v JOIN sesion s USING (id_sesion)
                              WHERE s.id_tutor = tm.id_tutor AND s.id_materia = tm.id_materia) AS puntualidad
                       FROM tutor_materia tm JOIN materia m USING (id_materia) WHERE tm.id_tutor = $1 ORDER BY m.sigla`, [req.uid]),
  pendientes: (await q1("SELECT count(*) AS n FROM solicitud_tutoria WHERE id_tutor = $1 AND estado = 'PENDIENTE'", [req.uid])).n,
  agenda: await q(`SELECT v.* FROM v_sesion_detalle v JOIN sesion s USING (id_sesion)
                    WHERE s.id_tutor = $1 AND v.estado = 'PROGRAMADA' ORDER BY v.fecha_hora_inicio LIMIT 8`, [req.uid])
})));

api.get('/api/tut/horarios', TUT, ruta(async (req) => q(
  'SELECT * FROM v_disponibilidad_tutores WHERE id_tutor = $1 ORDER BY dia_semana, hora_inicio', [req.uid])));
api.post('/api/tut/horarios', TUT, ruta(async (req) => {
  await q('CALL sp_publicar_disponibilidad($1,$2::smallint,$3::time,$4::time,NULL)', [req.uid, req.body.dia, req.body.inicio, req.body.fin]);
}));
api.post('/api/tut/horarios/:id/retirar', TUT, ruta(async (req) => {
  await q('CALL sp_retirar_disponibilidad($1,$2)', [req.uid, req.params.id]);
}));

api.get('/api/tut/solicitudes', TUT, ruta(async (req) => q(`
  SELECT s.id_solicitud, s.estado, s.fecha_hora_propuesta, s.fecha_hora_contrapropuesta, s.duracion_min, s.tipo, s.tema,
         s.fecha_solicitud, s.motivo_rechazo, m.sigla, m.nombre AS materia, s.id_estudiante,
         u.nombres || ' ' || u.apellido_paterno AS estudiante, e.semestre_actual, e.indice_confiabilidad,
         s.fecha_solicitud + make_interval(hours => fn_param('SOLICITUD_EXPIRA_HORAS')::int) AS vence
    FROM solicitud_tutoria s JOIN materia m USING (id_materia) JOIN usuario u ON u.id_usuario = s.id_estudiante
    JOIN estudiante e ON e.id_estudiante = s.id_estudiante
   WHERE s.id_tutor = $1 ORDER BY (s.estado = 'PENDIENTE') DESC, s.fecha_solicitud DESC LIMIT 60`, [req.uid])));

// Aulas libres para una fecha (las que el Centro de Computo dejo libres y nadie ocupa)
api.get('/api/aulas-libres', CUALQUIERA, ruta(async (req) => q(
  'SELECT * FROM fn_aulas_libres($1::timestamp, $2::smallint, $3::smallint)',
  [req.query.inicio, req.query.duracion, req.query.capacidad || 1])));

api.post('/api/tut/solicitudes/:id/responder', TUT, ruta(async (req) => {
  const d = req.body;
  const id = Number(req.params.id);
  const s = await q1('SELECT id_estudiante, fecha_hora_propuesta FROM solicitud_tutoria WHERE id_solicitud = $1', [id]);
  if (d.accion === 'aceptar') {
    await q('CALL sp_responder_solicitud($1,$2,true,$3::smallint,$4::smallint,NULL)', [id, req.uid, d.id_aula || null, d.cupo || null]);
    const ses = await q1(`SELECT v.aula, v.bloque, v.fecha_hora_inicio FROM inscripcion_sesion i JOIN v_sesion_detalle v USING (id_sesion)
                           WHERE i.id_solicitud = $1`, [id]);
    await notificar(s.id_estudiante, 'SOLICITUD_RESPONDIDA', 'Solicitud aceptada',
      `Tu tutoria es el ${ses.fecha_hora_inicio.slice(0, 16)} en el aula ${ses.aula} (${ses.bloque}).`, { id_solicitud: id, estado: 'ACEPTADA', aula: ses.aula });
  } else if (d.accion === 'rechazar') {
    await q('CALL sp_responder_solicitud($1,$2,false,NULL,NULL,$3)', [id, req.uid, d.motivo || null]);
    await notificar(s.id_estudiante, 'SOLICITUD_RESPONDIDA', 'Solicitud rechazada', d.motivo || 'El tutor no puede atenderte.', { id_solicitud: id, estado: 'RECHAZADA' });
  } else if (d.accion === 'contrapropuesta') {
    await q('CALL sp_proponer_otro_horario($1,$2,$3::timestamp)', [id, req.uid, d.fecha_hora]);
    await notificar(s.id_estudiante, 'CONTRAPROPUESTA', 'El tutor propone otro horario',
      `Nuevo horario propuesto: ${String(d.fecha_hora).replace('T', ' ')}.`, { id_solicitud: id, nueva_fecha: d.fecha_hora });
  } else throw falla(400, 'Accion no valida');
}));

api.get('/api/tut/sesiones', TUT, ruta(async (req) => {
  const sesionesTutor = await q(`SELECT v.*, s.tema FROM v_sesion_detalle v JOIN sesion s USING (id_sesion)
                                  WHERE s.id_tutor = $1 ORDER BY v.fecha_hora_inicio DESC LIMIT 40`, [req.uid]);
  const ids = sesionesTutor.map((s) => s.id_sesion);
  const inscritos = ids.length ? await q(`SELECT i.id_sesion, i.id_estudiante, i.estado, u.nombres || ' ' || u.apellido_paterno AS estudiante
                                            FROM inscripcion_sesion i JOIN usuario u ON u.id_usuario = i.id_estudiante
                                           WHERE i.id_sesion = ANY($1) ORDER BY estudiante`, [ids]) : [];
  for (const s of sesionesTutor) s.alumnos = inscritos.filter((i) => i.id_sesion === s.id_sesion);
  return sesionesTutor;
}));
api.post('/api/tut/sesiones/:id/asistencia', TUT, ruta(async (req) => {
  await q('CALL sp_marcar_asistencia($1,$2,$3,$4)', [req.params.id, req.uid, req.body.id_estudiante, !!req.body.asistio]);
}));
api.post('/api/tut/sesiones/:id/finalizar', TUT, ruta(async (req) => {
  await q('CALL sp_finalizar_sesion($1,$2)', [req.params.id, req.uid]);
  const alumnos = await q("SELECT id_estudiante FROM inscripcion_sesion WHERE id_sesion = $1 AND estado = 'ASISTIO'", [req.params.id]);
  for (const a of alumnos) {
    await notificar(a.id_estudiante, 'VALORACION_PENDIENTE', 'Valora tu tutoria',
      'Califica el dominio del tema, la claridad y la puntualidad del tutor.', { id_sesion: Number(req.params.id) });
  }
}));
api.post('/api/tut/grupales', TUT, ruta(async (req) => {
  const d = req.body;
  const r = await q1('CALL sp_crear_sesion_grupal($1,$2::smallint,$3::smallint,$4::timestamp,$5::smallint,$6::smallint,$7,NULL)',
    [req.uid, d.id_materia, d.id_aula, d.inicio, d.duracion, d.cupo, d.tema]);
  return { id_sesion: r.p_id };
}));

// =====================================================================
// 5. MONGODB: notificaciones, chat, materiales
// =====================================================================
const sinMongo = { mongodb: false };
api.get('/api/notificaciones', CUALQUIERA, ruta(async (req) => {
  const db = await mongo();
  if (!db) return { ...sinMongo, lista: [] };
  const lista = await db.collection('notificaciones').find({ id_usuario: req.uid }).sort({ fecha: -1 }).limit(30).toArray();
  return { mongodb: true, lista, sin_leer: lista.filter((n) => !n.leida).length };
}));
api.post('/api/notificaciones/leer', CUALQUIERA, ruta(async (req) => {
  const db = await mongo();
  if (db) await db.collection('notificaciones').updateMany({ id_usuario: req.uid, leida: false }, { $set: { leida: true } });
}));

async function solicitudDelUsuario(id, uid) {
  const s = await q1(`SELECT s.id_solicitud, s.id_estudiante, s.id_tutor, s.estado, m.sigla, m.nombre,
                             ue.nombres || ' ' || ue.apellido_paterno AS estudiante, ut.nombres || ' ' || ut.apellido_paterno AS tutor,
                             (SELECT i.id_sesion FROM inscripcion_sesion i WHERE i.id_solicitud = s.id_solicitud) AS id_sesion
                        FROM solicitud_tutoria s JOIN materia m USING (id_materia)
                        JOIN usuario ue ON ue.id_usuario = s.id_estudiante JOIN usuario ut ON ut.id_usuario = s.id_tutor
                       WHERE s.id_solicitud = $1`, [id]);
  if (!s || (s.id_estudiante !== uid && s.id_tutor !== uid)) throw falla(403, 'Esta conversacion no es tuya.');
  return s;
}
api.get('/api/chat/:id', CUALQUIERA, ruta(async (req) => {
  const s = await solicitudDelUsuario(Number(req.params.id), req.uid);
  const db = await mongo();
  if (!db) return { ...sinMongo, mensajes: [] };
  const col = db.collection('mensajes');
  const doc = await col.findOne({ id_solicitud: s.id_solicitud });
  if (doc) {
    // marca como leidos los mensajes del otro participante
    await col.updateOne({ _id: doc._id }, { $set: { 'mensajes.$[m].leido': true } }, { arrayFilters: [{ 'm.de': { $ne: req.uid } }] });
  }
  return { mongodb: true, mensajes: doc ? doc.mensajes : [], solicitud: s };
}));
api.post('/api/chat/:id', CUALQUIERA, ruta(async (req) => {
  const s = await solicitudDelUsuario(Number(req.params.id), req.uid);
  const texto = String(req.body.texto || '').trim();
  if (!texto) throw falla(400, 'Escribe un mensaje.');
  const db = await mongo();
  if (!db) throw falla(503, 'MongoDB no esta conectado: el chat no esta disponible.');
  const ahora = new Date();
  const msg = { de: req.uid, texto, fecha: ahora, leido: false };
  await db.collection('mensajes').updateOne({ id_solicitud: s.id_solicitud }, {
    $push: { mensajes: msg }, $inc: { total_mensajes: 1 },
    $set: { ultimo_mensaje: ahora, estado_solicitud: s.estado, id_sesion: s.id_sesion },
    $setOnInsert: {
      materia: { sigla: s.sigla, nombre: s.nombre }, creado: ahora,
      participantes: [{ id_usuario: s.id_estudiante, nombre: s.estudiante, rol: 'ESTUDIANTE' },
                      { id_usuario: s.id_tutor, nombre: s.tutor, rol: 'TUTOR' }]
    }
  }, { upsert: true });
}));

api.get('/api/materiales/:idSesion', CUALQUIERA, ruta(async (req) => {
  const db = await mongo();
  if (!db) return { ...sinMongo, lista: [] };
  return { mongodb: true, lista: await db.collection('materiales_sesion').find({ id_sesion: Number(req.params.idSesion) }).sort({ fecha: -1 }).toArray() };
}));
api.post('/api/materiales/:idSesion', TUT, ruta(async (req) => {
  const d = req.body;
  const ses = await q1(`SELECT s.id_tutor, m.sigla, m.nombre FROM sesion s JOIN materia m USING (id_materia) WHERE s.id_sesion = $1`, [req.params.idSesion]);
  if (!ses || ses.id_tutor !== req.uid) throw falla(403, 'Solo el tutor de la sesion puede subir material.');
  const db = await mongo();
  if (!db) throw falla(503, 'MongoDB no esta conectado: no se puede guardar material.');
  const doc = {
    id_sesion: Number(req.params.idSesion), id_tutor: req.uid, materia: { sigla: ses.sigla, nombre: ses.nombre },
    tipo: d.tipo, titulo: d.titulo, etiquetas: String(d.etiquetas || '').split(',').map((x) => x.trim().toLowerCase()).filter(Boolean),
    fecha: new Date(), descargas: 0, visible_para: 'INSCRITOS'
  };
  // cada tipo de material lleva campos distintos (documento polimorfico)
  if (d.tipo === 'ENLACE') doc.enlace = d.enlace;
  if (d.tipo === 'PDF' || d.tipo === 'IMAGEN') doc.archivo = { nombre: d.archivo, tamano_kb: 0 };
  if (d.tipo === 'EJERCICIOS') doc.ejercicios = String(d.ejercicios || '').split('\n').map((x) => x.trim()).filter(Boolean).map((e, i) => ({ numero: i + 1, enunciado: e }));
  try {
    await db.collection('materiales_sesion').insertOne(doc);
  } catch (e) {
    throw falla(400, `MongoDB rechazo el documento (validador $jsonSchema): ${e.message}`);
  }
}));
api.post('/api/materiales/descarga/:id', CUALQUIERA, ruta(async (req) => {
  const db = await mongo();
  if (db && ObjectId.isValid(req.params.id)) {
    await db.collection('materiales_sesion').updateOne({ _id: nuevoObjectId(req.params.id) }, { $inc: { descargas: 1 } });
  }
}));

// =====================================================================
// 6. ADMINISTRADOR
// =====================================================================
api.get('/api/adm/panel', ADM, ruta(async (req) => ({
  tareas: await q('SELECT * FROM fn_panel_administrador($1)', [req.uid]),
  numeros: await q1(`SELECT (SELECT count(*) FROM estudiante) AS estudiantes, (SELECT count(*) FROM tutor WHERE estado = 'ACTIVO') AS tutores,
                            (SELECT count(*) FROM sesion WHERE estado = 'PROGRAMADA' AND fecha_hora_inicio > now()) AS proximas,
                            (SELECT count(*) FROM solicitud_tutoria WHERE estado = 'PENDIENTE') AS pendientes`)
})));

api.get('/api/adm/aulas', ADM, ruta(async (req) => ({
  aulas: await q(`SELECT a.id_aula, a.codigo, e.nombre AS bloque, a.piso, a.capacidad, a.tipo, a.habilitada FROM aula a
                    JOIN edificio e USING (id_edificio) ORDER BY e.nombre, a.codigo`),
  horarios: await q(`SELECT h.id_horario_libre, h.id_aula, h.dia_semana, h.hora_inicio, h.hora_fin, a.codigo, p.gestion || '-' || p.numero AS periodo,
                            u.nombres || ' ' || u.apellido_paterno AS registrado_por
                       FROM horario_aula_libre h JOIN aula a USING (id_aula) JOIN periodo_academico p USING (id_periodo)
                       JOIN usuario u ON u.id_usuario = h.id_admin_registro
                      WHERE h.id_periodo = $1 ORDER BY a.codigo, h.dia_semana, h.hora_inicio`, [req.query.periodo])
})));
api.post('/api/adm/horarios', ADM, ruta(async (req) => {
  const d = req.body;
  await q('CALL sp_registrar_horario_libre($1,$2::smallint,$3::smallint,$4::smallint,$5::time,$6::time,NULL)',
    [req.uid, d.id_aula, d.id_periodo, d.dia, d.inicio, d.fin]);
}));
api.post('/api/adm/aulas', ADM, ruta(async (req) => {
  const d = req.body;
  await q('CALL sp_crear_aula($1,$2,$3,$4::smallint,$5::smallint,$6::tipo_aula,NULL)', [req.uid, d.codigo, d.edificio, d.piso, d.capacidad, d.tipo]);
}));
api.post('/api/adm/aulas/:id/habilitar', ADM, ruta(async (req) => {
  await q('CALL sp_habilitar_aula($1,$2::smallint,$3)', [req.uid, req.params.id, !!req.body.habilitada]);
}));

api.get('/api/adm/usuarios', ADM, ruta(async (req) => q(`
  SELECT r.*, e.semestre_actual, e.indice_confiabilidad, t.estado AS estado_tutor, c.nombre AS carrera
    FROM v_usuario_roles r LEFT JOIN estudiante e ON e.id_estudiante = r.id_usuario
    LEFT JOIN carrera c ON c.id_carrera = e.id_carrera LEFT JOIN tutor t ON t.id_tutor = r.id_usuario
   ORDER BY (r.estado <> 'ACTIVO') DESC, (t.estado IS NOT NULL AND t.estado <> 'ACTIVO') DESC, r.nombre_completo`)));
api.post('/api/adm/usuarios/:id/estado', ADM, ruta(async (req) => {
  if (req.body.estado === 'ACTIVO') await q('CALL sp_reactivar_usuario($1,$2,$3)', [req.uid, req.params.id, req.body.motivo || null]);
  else await q('CALL sp_cambiar_estado_usuario($1,$2,$3::estado_usuario)', [req.uid, req.params.id, req.body.estado]);
}));
// Ascender un estudiante a tutor y degradarlo [V008]
api.get('/api/adm/candidato/:id', ADM, ruta(async (req) => ({
  estudiante: await q1(`SELECT r.nombre_completo, e.semestre_actual, c.nombre AS carrera, t.estado AS estado_tutor
                          FROM v_usuario_roles r JOIN estudiante e ON e.id_estudiante = r.id_usuario
                          JOIN carrera c ON c.id_carrera = e.id_carrera LEFT JOIN tutor t ON t.id_tutor = e.id_estudiante
                         WHERE r.id_usuario = $1`, [req.params.id]),
  materias: await q(`SELECT m.id_materia, m.sigla, m.nombre, max(h.nota_final) AS nota,
                            (SELECT tm.estado_validacion FROM tutor_materia tm WHERE tm.id_tutor = $1 AND tm.id_materia = m.id_materia) AS estado
                       FROM historial_academico h JOIN materia m USING (id_materia)
                      WHERE h.id_estudiante = $1 AND h.habilita_tutoria
                      GROUP BY m.id_materia, m.sigla, m.nombre ORDER BY m.sigla`, [req.params.id])
})));
api.post('/api/adm/tutores/:id/ascender', ADM, ruta(async (req) => {
  const materias = (req.body.materias || []).map(Number);
  await q('CALL sp_ascender_tutor($1,$2,$3::smallint[],$4)', [req.uid, req.params.id, materias, req.body.biografia || null]);
}));
api.post('/api/adm/tutores/:id/degradar', ADM, ruta(async (req) => {
  await q('CALL sp_degradar_tutor($1,$2,$3)', [req.uid, req.params.id, req.body.motivo || '']);
}));
api.post('/api/adm/tutores/:id/estado', ADM, ruta(async (req) => {
  await q('CALL sp_revisar_tutor($1,$2,$3::estado_tutor)', [req.uid, req.params.id, req.body.estado]);
}));

api.get('/api/adm/reportes', ADM, ruta(async () => q(`
  SELECT r.id_reporte, r.motivo, r.estado, r.fecha_reporte, r.descripcion, r.id_sesion, r.resolucion,
         ud.nombres || ' ' || ud.apellido_paterno AS denunciante, uo.nombres || ' ' || uo.apellido_paterno AS denunciado
    FROM reporte r JOIN usuario ud ON ud.id_usuario = r.id_denunciante JOIN usuario uo ON uo.id_usuario = r.id_denunciado
   ORDER BY (r.estado IN ('ABIERTO','EN_REVISION')) DESC, r.fecha_reporte DESC LIMIT 50`)));
api.post('/api/adm/reportes/:id', ADM, ruta(async (req) => {
  const d = req.body;
  await q('CALL sp_resolver_reporte($1,$2,$3::estado_reporte,$4,$5)', [req.uid, req.params.id, d.estado, d.resolucion || null, !!d.penalizar]);
}));

api.get('/api/adm/penalizaciones', ADM, ruta(async () => ({
  penalizaciones: await q('SELECT * FROM v_penalizacion_detalle ORDER BY fecha DESC LIMIT 60'),
  justificaciones: await q(`SELECT c.id_cancelacion, c.id_sesion, c.motivo, c.justificacion, c.fecha_hora, c.anticipacion_horas,
                                   c.cancelo_tutor, u.nombres || ' ' || u.apellido_paterno AS usuario
                              FROM v_cancelacion_detalle c JOIN usuario u ON u.id_usuario = c.id_usuario
                             WHERE c.justificacion <> 'NINGUNA' AND NOT c.justificacion_aprobada AND c.id_admin_aprobador IS NULL
                             ORDER BY c.fecha_hora DESC`),
  en_riesgo: await q('SELECT * FROM v_usuarios_en_riesgo ORDER BY indice_confiabilidad LIMIT 15')
})));
api.post('/api/adm/penalizaciones', ADM, ruta(async (req) => {
  const d = req.body;
  const r = await q1('CALL sp_aplicar_penalizacion($1,$2,$3,$4,$5,NULL)', [req.uid, d.id_estudiante, d.codigo, d.id_sesion || null, d.detalle || null]);
  const tp = await q1('SELECT nombre, puntos FROM tipo_penalizacion WHERE codigo = $1', [d.codigo]);
  await notificar(Number(d.id_estudiante), 'PENALIZACION', 'Penalizacion aplicada', `${tp.nombre}: -${tp.puntos} puntos.`, { id_penalizacion: r.p_id, puntos: tp.puntos });
}));
api.post('/api/adm/penalizaciones/:id/anular', ADM, ruta(async (req) => {
  await q('CALL sp_anular_penalizacion($1,$2,$3)', [req.uid, req.params.id, req.body.motivo]);
}));
api.post('/api/adm/justificaciones/:id', ADM, ruta(async (req) => {
  await q('CALL sp_resolver_justificacion($1,$2,$3)', [req.uid, req.params.id, !!req.body.aprobar]);
}));

api.get('/api/adm/conflictos', ADM, ruta(async () => q(`
  SELECT c.id_estudiante, c.id_tutor, c.tipo, c.descripcion, c.fecha_registro,
         ue.nombres || ' ' || ue.apellido_paterno AS estudiante, ut.nombres || ' ' || ut.apellido_paterno AS tutor
    FROM conflicto_interes c JOIN usuario ue ON ue.id_usuario = c.id_estudiante JOIN usuario ut ON ut.id_usuario = c.id_tutor
   ORDER BY c.fecha_registro DESC`)));
api.post('/api/adm/conflictos', ADM, ruta(async (req) => {
  const d = req.body;
  await q('CALL sp_registrar_conflicto($1,$2,$3,$4::tipo_conflicto,$5)', [req.uid, d.id_estudiante, d.id_tutor, d.tipo, d.descripcion || null]);
}));
api.post('/api/adm/conflictos/levantar', ADM, ruta(async (req) => {
  await q('CALL sp_levantar_conflicto($1,$2,$3)', [req.uid, req.body.id_estudiante, req.body.id_tutor]);
}));

api.get('/api/adm/bitacora', ADM, ruta(async () => q('SELECT * FROM v_bitacora_admin ORDER BY fecha DESC LIMIT 80')));

api.get('/api/personas', ADM, ruta(async (req) => q(`
  SELECT e.id_estudiante AS id, u.nombres || ' ' || u.apellido_paterno || ' (' || u.codigo_universitario || ')' AS nombre,
         (t.id_tutor IS NOT NULL) AS es_tutor
    FROM estudiante e JOIN usuario u ON u.id_usuario = e.id_estudiante LEFT JOIN tutor t ON t.id_tutor = e.id_estudiante
   ORDER BY u.nombres, u.apellido_paterno`)));

// ---------------------------------------------------------------------
// Datawarehouse (vistas oro.v_pbi_*) y carga de busquedas de MongoDB
// ---------------------------------------------------------------------
api.get('/api/adm/dw', ADM, ruta(async () => {
  const hay = await q1("SELECT count(*) > 0 AS hay FROM information_schema.schemata WHERE schema_name = 'oro'");
  if (!hay.hay) return { instalado: false };
  return {
    instalado: true,
    ultima_carga: await q('SELECT capa, count(*) AS tablas, sum(filas) AS filas, max(fecha) AS fecha FROM etl.v_ultima_carga GROUP BY capa ORDER BY min(fecha)'),
    kpi: await q('SELECT * FROM oro.v_pbi_kpi_periodo ORDER BY periodo'),
    calificacion: await q('SELECT * FROM oro.v_pbi_calificacion_tutor_materia WHERE puesto_en_la_materia <= 3 ORDER BY materia, puesto_en_la_materia'),
    demanda: await q('SELECT * FROM oro.v_pbi_demanda_materia'),
    ocupacion: await q('SELECT * FROM oro.v_pbi_ocupacion_aulas'),
    insatisfecha: await q('SELECT * FROM oro.v_pbi_demanda_insatisfecha'),
    rechazos: await q('SELECT tabla, regla, accion, count(*) AS n FROM plata.rechazo GROUP BY 1,2,3 ORDER BY n DESC')
  };
}));
api.post('/api/adm/dw/etl', ADM, ruta(async (req) => {
  let cargadas = null;
  if (req.body.con_mongo) {
    const db = await mongo();
    if (!db) throw falla(503, 'MongoDB no esta conectado: no se pueden traer las busquedas.');
    const docs = await db.collection('busquedas').find({}).toArray();
    // mismo formato que mongoexport (Extended JSON): {"_id":{"$oid":..},"fecha":{"$date":..}}
    const json = docs.map((d) => M.BSON.EJSON.stringify(d, { relaxed: true }));
    const cli = await pool.connect();
    try {
      await cli.query('BEGIN');
      await cli.query('TRUNCATE bronce.mongo_busqueda');
      await cli.query('INSERT INTO bronce.mongo_busqueda (documento) SELECT unnest($1::jsonb[])', [json]);
      await cli.query('COMMIT');
    } catch (e) { await cli.query('ROLLBACK'); throw e; } finally { cli.release(); }
    cargadas = docs.length;
  }
  await q('CALL etl.sp_ejecutar_etl()');
  await q("SELECT fn_registrar_bitacora($1, 'EJECUTAR_ETL', 'etl.log_carga', NULL, $2)",
    [req.uid, cargadas === null ? 'Solo PostgreSQL' : `Con ${cargadas} busquedas de MongoDB`]);
  return { busquedas_cargadas: cargadas };
}));

// =====================================================================
// 7. NOTAS Y MATERIAS DE TUTORES (las ve y valida el administrador) [V008]
// =====================================================================
api.get('/api/adm/habilitaciones', ADM, ruta(async () => q(`
  SELECT p.*, e.semestre_actual, c.nombre AS carrera, t.estado AS estado_tutor
    FROM v_habilitaciones_pendientes p JOIN estudiante e ON e.id_estudiante = p.id_tutor
    JOIN carrera c ON c.id_carrera = e.id_carrera JOIN tutor t ON t.id_tutor = p.id_tutor ORDER BY p.fecha_solicitud`)));
api.post('/api/adm/habilitaciones', ADM, ruta(async (req) => {
  const d = req.body;
  const m = await q1('SELECT id_materia, nombre FROM materia WHERE sigla = $1', [d.sigla]);
  await q('CALL sp_validar_habilitacion($1,$2,$3::smallint,$4,$5)', [req.uid, d.id_tutor, m.id_materia, !!d.aprobar, d.observacion || null]);
}));
api.get('/api/adm/notas', ADM, ruta(async () => q(`
  SELECT h.id_historial, u.nombres || ' ' || u.apellido_paterno AS estudiante, u.codigo_universitario, m.sigla, m.nombre AS materia,
         p.gestion || '-' || p.numero AS periodo, h.nota_final, h.habilita_tutoria, h.fecha_carga
    FROM historial_academico h JOIN usuario u ON u.id_usuario = h.id_estudiante JOIN materia m USING (id_materia)
    JOIN periodo_academico p USING (id_periodo) ORDER BY h.fecha_carga DESC, h.id_historial DESC LIMIT 40`)));
api.post('/api/adm/notas', ADM, ruta(async (req) => {
  const d = req.body;
  await q('CALL sp_cargar_historial($1,$2,$3::smallint,$4::smallint,$5,NULL)', [req.uid, d.id_estudiante, d.id_materia, d.id_periodo, d.nota]);
}));


// ---------------------------------------------------------------------
// Ruta desconocida y errores no previstos
// ---------------------------------------------------------------------
hono.notFound((c) => c.json({ error: `No existe la ruta ${c.req.method} ${new URL(c.req.url).pathname}` }, 404));
hono.onError((e, c) => c.json({ error: e.message }, 500));

return { app: hono, pool, q, q1, mongo, tareasProgramadas, MODO_AUTH };
}

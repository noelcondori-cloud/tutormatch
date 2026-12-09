/* =========================================================
   TutorMatch – interfaz web
   Cada pantalla pide sus datos a la API (/api/...): en la web es
   la Edge Function "api" de Supabase, que llama a los procedimientos
   y funciones de PostgreSQL y a las colecciones de MongoDB Atlas.
   La sesion (iniciar, registrar, recuperar contrasena) la maneja
   Supabase Auth.
   ========================================================= */
import './estilos.css';
import { supabase, tokenSupabase, traducirErrorAuth, ENLACE_RECUPERACION } from './services/supabase.js';
import { MODO_WEB, URL_API, API_EN_SUPABASE, URL_SITIO } from './config/env.js';

(() => {
const app = document.getElementById('app');
const zonaAvisos = document.getElementById('avisos');

/* ---------------------------------------------------------
   Estado y utilidades
   --------------------------------------------------------- */
const estado = {
  token: localStorage.getItem('tm_token'),
  usuario: null,
  pantalla: 'login',
  cat: null,            // catálogos (materias, aulas, periodos…)
  conexion: { postgres: false, mongodb: false, datawarehouse: false },
  sinLeer: 0,
  modal: null,
  memoria: {}           // filtros de cada pantalla
};

const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const DIAS = ['', 'Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];
const DIAS_CORTO = ['', 'Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
const pad = (n) => String(n).padStart(2, '0');
const hhmm = (t) => String(t || '').slice(0, 5);
function fechaHora(s) {           // "2026-12-10 15:00:00" -> "Jue 10/12/2026 15:00"
  if (!s) return '';
  if (typeof s !== 'string') s = new Date(s).toISOString();
  const [f, h] = s.replace('T', ' ').split(' ');
  const [a, m, d] = f.split('-');
  const dia = new Date(Number(a), Number(m) - 1, Number(d)).getDay() || 7;
  return `${DIAS_CORTO[dia]} ${d}/${m}/${a}${h ? ' ' + h.slice(0, 5) : ''}`;
}
const fechaLocal = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const num = (v, dec = 1) => (v === null || v === undefined ? '—' : Number(v).toLocaleString('es-BO', { minimumFractionDigits: dec, maximumFractionDigits: dec }));
const estrellas = (c) => { const n = Math.round(Number(c) || 0); return '★'.repeat(n) + '☆'.repeat(5 - n); };
const iniciales = (n) => String(n).split(' ').map((x) => x[0]).slice(0, 2).join('').toUpperCase();
const opciones = (lista, valor, valorDe = (x) => x, textoDe = (x) => x) =>
  lista.map((x) => `<option value="${esc(valorDe(x))}"${String(valorDe(x)) === String(valor) ? ' selected' : ''}>${esc(textoDe(x))}</option>`).join('');
const implementa = (t) => `<span class="implementa">${esc(t)}</span>`;
const tieneRol = (r) => estado.usuario && estado.usuario.roles.includes(r);

const COLOR = {
  ACTIVO: 'verde', APROBADO: 'verde', ACEPTADA: 'verde', REALIZADA: 'verde', ASISTIO: 'verde', RESUELTO: 'verde', VIGENTE: 'rojo',
  PENDIENTE: 'naranja', CONTRAPROPUESTA: 'dorado', EN_REVISION: 'naranja', ABIERTO: 'naranja', PROGRAMADA: 'azul', INSCRITO: 'azul',
  RECHAZADA: 'rojo', RECHAZADO: 'rojo', SUSPENDIDO: 'rojo', NO_ASISTIO: 'rojo', NO_REALIZADA: 'rojo', CANCELADA: 'gris', CANCELADO: 'gris',
  EXPIRADA: 'gris', INACTIVO: 'gris', DEGRADADO: 'gris', ADMINISTRADOR: 'azul', DESCARTADO: 'gris', ANULADA: 'gris', INDIVIDUAL: 'gris', GRUPAL: 'dorado'
};
const etiqueta = (t) => `<span class="badge ${COLOR[t] || 'gris'}">${esc(String(t).replace(/_/g, ' '))}</span>`;

function aviso(mensaje, tipo = '') {
  const t = document.createElement('div');
  t.className = `toast ${tipo}`;
  t.textContent = mensaje;
  zonaAvisos.appendChild(t);
  setTimeout(() => t.remove(), 5000);
}

const SIN_SERVIDOR = API_EN_SUPABASE
  ? 'La API de TutorMatch (Edge Function "api" de Supabase) no respondió. Intenta de nuevo en unos minutos o avisa al administrador.'
  : 'La página no está abierta desde el servidor de TutorMatch. En la terminal de VS Code ejecuta npm run local y entra a http://localhost:3000. No uses Live Server ni abras el index.html con doble clic.';
async function api(metodo, url, cuerpo) {
  let r;
  try {
    const token = MODO_WEB ? await tokenSupabase() : (estado.token || '');
    r = await fetch(URL_API + url, {
      method: metodo,
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: cuerpo ? JSON.stringify(cuerpo) : undefined
    });
  } catch (e) {
    throw new Error(location.protocol === 'file:' ? SIN_SERVIDOR
      : API_EN_SUPABASE ? 'No hay conexión con el servidor de TutorMatch (Supabase). Revisa tu internet e intenta de nuevo.'
      : 'No hay conexión con el servidor. ¿Sigue corriendo npm run local en la terminal?');
  }
  // Las respuestas de TutorMatch siempre son JSON; si no, otro programa sirvió la página
  if (!(r.headers.get('content-type') || '').includes('application/json')) throw new Error(SIN_SERVIDOR);
  const datos = await r.json().catch(() => ({}));
  if (r.status === 401 && estado.usuario) { cerrarSesionLocal(); throw new Error(datos.error || 'Tu sesión expiró. Vuelve a iniciar sesión.'); }
  if (r.status === 404 && datos.code === 'NOT_FOUND') throw new Error(SIN_SERVIDOR);
  if (!r.ok) throw new Error(datos.error || datos.message || datos.msg || `Error ${r.status}`);
  return datos;
}
const GET = (u) => api('GET', u);
const POST = (u, b = {}) => api('POST', u, b);

// Ejecuta una acción y muestra el resultado (o el mensaje del trigger)
async function hacer(fn, exito) {
  try {
    await fn();
    if (exito) aviso(exito, 'exito');
    cerrarModal();
    await mostrar();
  } catch (e) {
    if (estado.modal) { estado.modal.error = e.message; pintarModal(); } else aviso(e.message, 'error');
  }
}

/* ---------------------------------------------------------
   Menús por rol
   --------------------------------------------------------- */
function menus() {
  const m = [];
  if (tieneRol('ESTUDIANTE')) {
    m.push(['Como estudiante', [['e-inicio', 'Inicio'], ['e-buscar', 'Buscar tutor'], ['e-solicitudes', 'Mis solicitudes'],
      ['e-sesiones', 'Mis sesiones'], ['e-grupales', 'Sesiones grupales'], ['e-confiabilidad', 'Mi confiabilidad'],
      ...(tieneRol('TUTOR') ? [] : [['e-ser-tutor', '¿Cómo ser tutor?']])]]);
  }
  if (tieneRol('TUTOR')) {
    m.push(['Como tutor', [['t-inicio', 'Panel del tutor'], ['t-horarios', 'Mis horarios libres'], ['t-solicitudes', 'Solicitudes recibidas'],
      ['t-sesiones', 'Mis tutorías'], ['t-materias', 'Mis materias']]]);
  }
  if (tieneRol('ADMINISTRADOR')) {
    m.push(['Administración', [['a-panel', 'Panel'], ['a-aulas', 'Aulas y horarios libres'], ['a-usuarios', 'Usuarios y tutores'],
      ['a-reportes', 'Reportes'], ['a-penalizaciones', 'Penalizaciones'], ['a-conflictos', 'Conflictos de interés'],
      ['a-bitacora', 'Bitácora'], ['a-dw', 'Datawarehouse']]]);
    m.push(['Gestión académica', [['a-notas', 'Cargar notas'], ['a-validar', 'Validar materias de tutores']]]);
  }
  return m;
}
function inicioPorRol() {
  if (tieneRol('ADMINISTRADOR')) return 'a-panel';
  if (tieneRol('TUTOR')) return 't-inicio';
  return 'e-inicio';
}

/* ---------------------------------------------------------
   Estructura de la página
   --------------------------------------------------------- */
function marco(html) {
  const u = estado.usuario;
  const roles = u.roles.map((r) => r.replace('_ACADEMICO', '').toLowerCase()).join(', ');
  const items = menus().map(([titulo, lista]) => `<div class="menu-titulo">${esc(titulo)}</div>` +
    lista.map(([id, t]) => `<button class="menu-item${estado.pantalla === id ? ' activo' : ''}" data-accion="ir" data-p="${id}">${esc(t)}</button>`).join('')).join('');
  const c = estado.conexion;
  return `<header class="barra-superior">
      <div class="marca"><span class="punto">T</span>TutorMatch <small>UCB «San Pablo» · tutorías entre pares</small></div>
      <div class="usuario-actual"><span class="nombre">${esc(u.nombre)} · ${esc(roles)}</span>
        <button class="campana" data-accion="notificaciones" title="Notificaciones (MongoDB)">Avisos${estado.sinLeer ? `<span class="cuenta">${estado.sinLeer}</span>` : ''}</button>
        ${MODO_WEB ? '<button class="btn-salir" data-accion="cambiar-clave" title="Cambiar mi contraseña (Supabase Auth)">Mi contraseña</button>' : ''}
        <button class="btn-salir" data-accion="salir">Cerrar sesión</button></div>
    </header>
    <div class="contenedor">
      <nav class="menu-lateral">${items}
        <div class="conexiones">${MODO_WEB ? 'Supabase' : 'PostgreSQL'}: <b class="${c.postgres ? 'si' : 'no'}">${c.postgres ? 'conectado' : 'sin conexión'}</b><br>
          MongoDB: <b class="${c.mongodb ? 'si' : 'no'}">${c.mongodb ? 'conectado' : 'sin conexión'}</b><br>
          Datawarehouse: <b class="${c.datawarehouse ? 'si' : 'no'}">${c.datawarehouse ? 'instalado' : 'no instalado'}</b></div>
      </nav>
      <main class="contenido" id="contenido" tabindex="-1">${html}
        <footer class="pie">TutorMatch · Base de Datos II (SIS-221) · UCB «San Pablo», La Paz · 2026</footer></main>
    </div>`;
}

async function mostrar() {
  if (!estado.usuario) {
    const publicas = { registro: vistaRegistro, recuperar: vistaRecuperar, 'nueva-clave': vistaNuevaClave };
    app.innerHTML = await (publicas[estado.pantalla] || vistaLogin)();
    return;
  }
  const vista = VISTAS[estado.pantalla] || VISTAS[inicioPorRol()];
  const zona = document.getElementById('contenido');
  if (zona) zona.innerHTML = '<div class="cargando"><span class="giro"></span>Cargando…</div>';
  let html;
  try { html = await vista(); } catch (e) { html = `<div class="aviso error">${esc(e.message)}</div>`; }
  app.innerHTML = marco(html);
  pintarModal();
  const principal = document.getElementById('contenido');
  if (principal && !estado.modal) principal.focus({ preventScroll: true });
}

function ir(p) {
  estado.pantalla = p;
  estado.modal = null;
  mostrar();
  window.scrollTo(0, 0);
}

async function refrescarAvisos() {
  try {
    const n = await GET('/api/notificaciones');
    estado.sinLeer = n.sin_leer || 0;
    estado.conexion.mongodb = n.mongodb;
  } catch { /* nada */ }
}

/* ---------------------------------------------------------
   Modal
   --------------------------------------------------------- */
function abrirModal(titulo, contenido, alAbrir) {
  estado.modal = { titulo, contenido, error: '', alAbrir };
  pintarModal();
}
function cerrarModal() { estado.modal = null; pintarModal(); }
function pintarModal() {
  let fondo = document.getElementById('fondo-modal');
  if (!estado.modal) { if (fondo) fondo.remove(); return; }
  if (!fondo) { fondo = document.createElement('div'); fondo.id = 'fondo-modal'; fondo.className = 'fondo-modal'; document.body.appendChild(fondo); }
  const m = estado.modal;
  fondo.innerHTML = `<div class="modal" role="dialog"><h2>${esc(m.titulo)}</h2>
    ${m.error ? `<div class="aviso error">${esc(m.error)}</div>` : ''}${typeof m.contenido === 'function' ? m.contenido() : m.contenido}</div>`;
  if (m.alAbrir) m.alAbrir(fondo);
}

/* =========================================================
   ACCESO
   ========================================================= */
function vistaLogin() {
  const m = estado.memoria.login || { correo: '', contrasena: '' };
  return `<div class="publica"><div class="caja-publica">
    <div class="logo-login"><span class="punto">T</span><div><h1>TutorMatch</h1>
      <div class="nota">Tutorías entre pares · UCB «San Pablo» La Paz</div></div></div>
    <form data-form="login" novalidate>
      ${estado.memoria.errorLogin ? `<div class="aviso error">${esc(estado.memoria.errorLogin)}</div>` : ''}
      <div class="campo"><label for="correo">Correo institucional</label>
        <input id="correo" type="email" name="correo" value="${esc(m.correo)}" placeholder="nombre.apellido@ucb.edu.bo" autocomplete="username"></div>
      <div class="campo"><label for="clave">Contraseña</label>
        <input id="clave" type="password" name="contrasena" value="${esc(m.contrasena)}" autocomplete="current-password"></div>
      <div class="botones"><button class="btn grande" type="submit">Ingresar</button>
        <a data-accion="ir-publico" data-p="registro">Crear cuenta de estudiante</a></div>
      ${MODO_WEB ? '<p class="nota" style="margin-top:10px"><a data-accion="ir-publico" data-p="recuperar">¿Olvidaste tu contraseña?</a></p>' : ''}
    </form>
    <div class="demo">¿Primera vez? Crea tu cuenta con tu correo <b>@ucb.edu.bo</b>.</div>
  </div></div>`;
}

async function vistaRegistro() {
  const cat = await catalogos();
  return `<div class="publica"><div class="caja-publica ancha">
    <h1>Crear cuenta de estudiante</h1><p class="subtitulo">Solo con correo institucional @ucb.edu.bo</p>
    <form data-form="registro" style="margin-top:16px" novalidate>
      ${estado.memoria.errorRegistro ? `<div class="aviso error">${esc(estado.memoria.errorRegistro)}</div>` : ''}
      <div class="rejilla dos">
        <div class="campo"><label>Nombres *</label><input name="nombres" required></div>
        <div class="campo"><label>Código universitario *</label><input name="codigo" required maxlength="15" placeholder="El de tu carnet UCB, ej.: 62001"></div>
        <div class="campo"><label>Apellido paterno *</label><input name="apellido_paterno" required></div>
        <div class="campo"><label>Apellido materno</label><input name="apellido_materno"></div>
        <div class="campo col-todo"><label>Correo institucional *</label><input type="email" name="correo" placeholder="nombre.apellido@ucb.edu.bo"></div>
        <div class="campo"><label>Carrera *</label><select name="id_carrera">${opciones(cat.carreras, '', (c) => c.id_carrera, (c) => c.nombre)}</select></div>
        <div class="campo"><label>Semestre actual *</label><select name="semestre">${opciones([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 1)}</select></div>
        <div class="campo"><label>Teléfono</label><input name="telefono" placeholder="7xxxxxxx"></div>
        <div class="campo"><label>Contraseña * (mínimo 6)</label><input type="password" name="contrasena"></div>
      </div>
      <div class="botones"><button class="btn grande" type="submit">Crear cuenta</button>
        <button class="btn contorno grande" type="button" data-accion="ir-publico" data-p="login">Volver</button></div>
    </form>
    ${implementa('sp_registrar_estudiante · el trigger asigna el rol ESTUDIANTE · CHECK del correo @ucb.edu.bo')}
  </div></div>`;
}

// Olvidé mi contraseña: Supabase Auth manda un enlace al correo
function vistaRecuperar() {
  const m = estado.memoria.recuperar || {};
  return `<div class="publica"><div class="caja-publica">
    <h1>Recuperar contraseña</h1>
    <p class="subtitulo">Te enviaremos un enlace a tu correo institucional para crear una nueva.</p>
    <form data-form="recuperar" style="margin-top:16px" novalidate>
      ${m.error ? `<div class="aviso error">${esc(m.error)}</div>` : ''}
      ${m.enviado ? `<div class="aviso exito">Listo: si <b>${esc(m.correo)}</b> tiene cuenta, en unos minutos llega un correo de Supabase con el enlace. Revisa también la carpeta Spam.</div>` : ''}
      <div class="campo"><label for="correo-rec">Correo institucional</label>
        <input id="correo-rec" type="email" name="correo" value="${esc(m.correo || '')}" placeholder="nombre.apellido@ucb.edu.bo" autocomplete="username"></div>
      <div class="botones"><button class="btn grande" type="submit">Enviar enlace</button>
        <button class="btn contorno grande" type="button" data-accion="ir-publico" data-p="login">Volver</button></div>
    </form>
    ${implementa('Supabase Auth · resetPasswordForEmail')}
  </div></div>`;
}
// Se llega aquí desde el enlace del correo (sesión de recuperación)
function vistaNuevaClave() {
  const m = estado.memoria.nuevaClave || {};
  return `<div class="publica"><div class="caja-publica">
    <h1>Crea tu nueva contraseña</h1>
    <form data-form="nueva-clave" style="margin-top:16px" novalidate>
      ${m.error ? `<div class="aviso error">${esc(m.error)}</div>` : ''}
      <div class="campo"><label>Nueva contraseña (mínimo 6)</label><input type="password" name="clave" autocomplete="new-password"></div>
      <div class="campo"><label>Repite la contraseña</label><input type="password" name="repetir" autocomplete="new-password"></div>
      <div class="botones"><button class="btn grande" type="submit">Guardar y entrar</button></div>
    </form>
    ${implementa('Supabase Auth · updateUser')}
  </div></div>`;
}

async function catalogos(forzar) {
  if (!estado.cat || forzar) estado.cat = await GET('/api/catalogos');
  return estado.cat;
}
const periodoVigente = () => (estado.cat.periodos.find((p) => p.vigente) || estado.cat.periodos[0]);

/* =========================================================
   ESTUDIANTE
   ========================================================= */
async function vistaEstInicio() {
  const [d, u] = [await GET('/api/est/inicio'), estado.usuario];
  const e = u.estudiante;
  const pend = d.solicitudes.find((s) => s.estado === 'PENDIENTE')?.n || 0;
  const contra = d.solicitudes.find((s) => s.estado === 'CONTRAPROPUESTA')?.n || 0;
  const filas = d.agenda.map((s) => `<tr><td>${fechaHora(s.inicio)}</td><td>${hhmm(s.fin.slice(11))}</td><td>${esc(s.materia)}</td>
      <td>${esc(s.rol === 'TUTOR' ? 'Tú (tutor)' : s.tutor)}</td><td>${esc(s.aula)} · ${esc(s.bloque)}</td><td>${etiqueta(s.tipo)}</td></tr>`).join('')
    || '<tr><td colspan="6" class="vacio">No tienes tutorías programadas. <a data-accion="ir" data-p="e-buscar">Busca un tutor</a></td></tr>';
  const materias = d.materias_pendientes.map((m) => `<span class="chip">${esc(m.sigla)} · ${esc(m.nombre)} <span class="nota">(${m.semestre}° sem)</span>
      ${m.es_critica ? '<span class="badge dorado">crítica</span>' : ''}</span>`).join('') || '<p class="nota">Sin materias en tu plan.</p>';
  return `<div class="encabezado"><h1>Hola, ${esc(u.nombres)}</h1><p class="subtitulo">${esc(e.carrera)} · ${e.semestre_actual}° semestre</p></div>
    ${e.puede_recibir ? '' : `<div class="aviso dorado">Ya no puedes recibir tutorías: se reciben hasta antes de Taller de Grado I (${e.semestre_limite}° semestre en tu carrera). Puedes postularte como tutor.</div>`}
    ${contra ? `<div class="aviso dorado">Tienes ${contra} solicitud(es) con un horario nuevo propuesto por el tutor. <a data-accion="ir" data-p="e-solicitudes">Responder</a></div>` : ''}
    ${d.por_valorar.n ? `<div class="aviso">Tienes ${d.por_valorar.n} tutoría(s) por valorar. <a data-accion="ir" data-p="e-sesiones">Valorar ahora</a></div>` : ''}
    <div class="fila-tarjetas">
      <div class="tarjeta"><div class="dato-grande">${num(e.indice_confiabilidad, 0)}</div><div class="dato-etiqueta">Índice de confiabilidad (de 100)</div></div>
      <div class="tarjeta"><div class="dato-grande">${d.agenda.length}</div><div class="dato-etiqueta">Tutorías programadas</div></div>
      <div class="tarjeta"><div class="dato-grande">${pend}</div><div class="dato-etiqueta">Solicitudes esperando respuesta</div></div>
      <div class="tarjeta"><div class="dato-grande">${d.por_valorar.n}</div><div class="dato-etiqueta">Tutorías por valorar</div></div>
    </div>
    <div class="tarjeta"><div class="cabecera-tarjeta"><h3>Próximas tutorías</h3><button class="btn" data-accion="ir" data-p="e-buscar">Buscar tutor</button></div>
      <div class="tabla-scroll"><table><thead><tr><th>Inicio</th><th>Fin</th><th>Materia</th><th>Tutor</th><th>Aula</th><th>Tipo</th></tr></thead><tbody>${filas}</tbody></table></div></div>
    <div class="tarjeta"><h3>Materias de tu plan en las que puedes pedir apoyo</h3>${materias}</div>
    ${implementa('fn_agenda_usuario · fn_materias_pendientes · fn_puede_recibir_tutoria · fn_semestre_limite_recibe')}`;
}

async function vistaEstBuscar() {
  const cat = await catalogos();
  const f = estado.memoria.buscar || (estado.memoria.buscar = { materia: cat.materias[0].id_materia, dia: '', franja: '' });
  let resultados = '';
  if (f.resultado) {
    const r = f.resultado;
    resultados = r.tutores.length
      ? r.tutores.map((t) => `<div class="tutor-item"><div class="avatar">${iniciales(t.tutor)}</div><div style="flex:1">
          <div class="tutor-nombre">${esc(t.tutor)} <span class="nota">· ${t.semestre}° semestre</span></div>
          <div><span class="estrellas">${estrellas(t.calificacion)}</span> <b>${num(t.calificacion, 2)}</b>
            <span class="nota">en esta materia · ${t.valoraciones} valoraciones</span></div>
          <div class="nota" style="margin-top:6px">Horarios libres publicados por el tutor (elige uno):</div>
          <div>${t.horarios.map((h) => `<button class="horario-btn" data-accion="solicitar" data-tutor="${t.id_tutor}" data-disp="${h.id_disponibilidad}">
              ${esc(h.dia)} ${hhmm(h.hora_inicio)}–${hhmm(h.hora_fin)}</button>`).join('')}</div></div></div>`).join('')
      : `<div class="tarjeta"><b>No hay tutores disponibles con esos filtros.</b>
          <p class="nota">Tu búsqueda quedó registrada en MongoDB: así la universidad sabe en qué materias faltan tutores (demanda insatisfecha).</p></div>`;
    if (!r.puede_recibir) resultados = '<div class="aviso dorado">Por tu semestre ya no puedes recibir tutorías (límite: antes de Taller de Grado I).</div>';
  }
  return `<div class="encabezado"><h1>Buscar tutor</h1><p class="subtitulo">Los tutores publican sus horas libres; tú eliges la que te sirve</p></div>
    <div class="tarjeta"><form data-form="buscar" class="rejilla" style="margin:0" novalidate>
      <div class="campo"><label>Materia</label><select name="materia">${opciones(cat.materias, f.materia, (m) => m.id_materia, (m) => `${m.sigla} · ${m.nombre}`)}</select></div>
      <div class="campo"><label>Día</label><select name="dia"><option value="">Cualquiera</option>${opciones([1, 2, 3, 4, 5, 6], f.dia, (x) => x, (x) => DIAS[x])}</select></div>
      <div class="campo"><label>Franja</label><select name="franja"><option value="">Cualquiera</option>${opciones(['MANANA', 'TARDE', 'NOCHE'], f.franja, (x) => x, (x) => ({ MANANA: 'Mañana (antes de 12:00)', TARDE: 'Tarde (12:00–18:00)', NOCHE: 'Noche (desde 18:00)' }[x]))}</select></div>
      <button class="btn grande" type="submit">Buscar</button></form></div>
    ${f.resultado ? `<p class="nota">${f.resultado.tutores.length} tutor(es) encontrados, ordenados por su calificación en esta materia.</p>` : ''}
    ${resultados}
    ${implementa('fn_buscar_tutores (PostgreSQL) · cada búsqueda se guarda en la colección busquedas (MongoDB)')}`;
}

function modalSolicitud(idTutor, idDisp) {
  const r = estado.memoria.buscar.resultado;
  const t = r.tutores.find((x) => x.id_tutor === idTutor);
  const h = t.horarios.find((x) => x.id_disponibilidad === idDisp);
  const nDia = DIAS.indexOf(h.dia.replace('Miercoles', 'Miércoles').replace('Sabado', 'Sábado'));
  // próximas 4 fechas de ese día de la semana (desde mañana)
  // las tutorías solo se dan dentro del periodo vigente (las aulas libres son por periodo)
  const finPeriodo = periodoVigente().fecha_fin;
  const fechas = [];
  const d = new Date(); d.setDate(d.getDate() + 1);
  while (fechas.length < 4 && fechaLocal(d) <= finPeriodo) { if ((d.getDay() || 7) === nDia) fechas.push(fechaLocal(d)); d.setDate(d.getDate() + 1); }
  if (!fechas.length) return aviso(`El periodo termina el ${fechaHora(finPeriodo)} y no quedan ${h.dia.toLowerCase()}s antes de esa fecha. Elige otro horario.`, 'error');
  const [hi, mi] = hhmm(h.hora_inicio).split(':').map(Number);
  const [hf, mf] = hhmm(h.hora_fin).split(':').map(Number);
  const ini = hi * 60 + mi, fin = hf * 60 + mf;
  const horas = [];
  for (let x = ini; x + 30 <= fin; x += 30) horas.push(`${pad(Math.floor(x / 60))}:${pad(x % 60)}`);
  const materia = estado.cat.materias.find((m) => String(m.id_materia) === String(estado.memoria.buscar.materia));
  abrirModal(`Solicitar tutoría a ${t.tutor}`, () => `
    <p class="nota">${esc(materia.sigla)} · ${esc(materia.nombre)} · horario elegido: <b>${esc(h.dia)} ${hhmm(h.hora_inicio)}–${hhmm(h.hora_fin)}</b></p>
    <form data-form="solicitud" data-tutor="${idTutor}" data-disp="${idDisp}" data-ini="${ini}" data-fin="${fin}" novalidate>
      <div class="rejilla dos">
        <div class="campo"><label>Fecha</label><select name="fecha">${opciones(fechas, fechas[0], (x) => x, (x) => fechaHora(x))}</select></div>
        <div class="campo"><label>Hora de inicio</label><select name="hora">${opciones(horas, horas[0])}</select></div>
        <div class="campo"><label>Duración</label><select name="duracion">${opciones([30, 60, 90, 120, 150, 180].filter((x) => x <= fin - ini), 60, (x) => x, (x) => `${x} minutos`)}</select></div>
        <div class="campo"><label>Tipo</label><select name="tipo"><option value="INDIVIDUAL">Individual</option><option value="GRUPAL">Grupal (con compañeros)</option></select></div>
        <div class="campo col-todo"><label>Tema que necesitas reforzar *</label><input name="tema" placeholder="Ej.: Límites y continuidad"></div>
      </div>
      <p class="nota">La base de datos valida: anticipación mínima de 12 h, máximo 3 solicitudes pendientes, que la hora esté dentro del horario del tutor, que el tutor no pase de 10 h por semana y que no haya conflicto de interés.</p>
      <div class="botones"><button class="btn grande" type="submit">Enviar solicitud</button>
        <button class="btn contorno grande" type="button" data-accion="cerrar-modal">Cancelar</button></div>
    </form>`);
}

async function vistaEstSolicitudes() {
  const lista = await GET('/api/est/solicitudes');
  const filas = lista.map((s) => {
    let acciones = `<button class="btn chico contorno" data-accion="chat" data-id="${s.id_solicitud}">Chat</button>`;
    if (s.estado === 'PENDIENTE') acciones += `<button class="btn chico peligro" data-accion="cancelar-solicitud" data-id="${s.id_solicitud}">Cancelar</button>`;
    if (s.estado === 'CONTRAPROPUESTA') {
      acciones += `<button class="btn chico exito" data-accion="contra" data-id="${s.id_solicitud}" data-acepta="1">Aceptar nuevo horario</button>
        <button class="btn chico peligro" data-accion="contra" data-id="${s.id_solicitud}" data-acepta="0">No me sirve</button>`;
    }
    return `<tr><td>${s.id_solicitud}</td><td>${esc(s.sigla)}<div class="nota">${esc(s.tema)}</div></td><td>${esc(s.tutor)}</td>
      <td>${fechaHora(s.fecha_hora_propuesta)}<div class="nota">${s.duracion_min} min · ${s.tipo.toLowerCase()}</div>
        ${s.fecha_hora_contrapropuesta ? `<div><b>Propone:</b> ${fechaHora(s.fecha_hora_contrapropuesta)}</div>` : ''}</td>
      <td>${etiqueta(s.estado)}${s.motivo_rechazo ? `<div class="nota">${esc(s.motivo_rechazo)}</div>` : ''}</td><td class="acciones">${acciones}</td></tr>`;
  }).join('') || '<tr><td colspan="6" class="vacio">Aún no enviaste solicitudes.</td></tr>';
  return `<div class="encabezado"><h1>Mis solicitudes</h1><p class="subtitulo">El tutor tiene 48 horas para responder; si no, la solicitud expira</p></div>
    <div class="tarjeta tabla-scroll"><table><thead><tr><th>N.º</th><th>Materia y tema</th><th>Tutor</th><th>Fecha pedida</th><th>Estado</th><th></th></tr></thead>
      <tbody>${filas}</tbody></table></div>
    ${implementa('sp_crear_solicitud · sp_cancelar_solicitud · sp_responder_contrapropuesta · chat en la colección mensajes (MongoDB)')}`;
}

async function vistaEstSesiones() {
  const lista = await GET('/api/est/sesiones');
  const ahora = new Date();
  const filas = lista.map((s) => {
    const futura = s.estado === 'PROGRAMADA' && new Date(s.fecha_hora_inicio.replace(' ', 'T')) > ahora;
    let acc = `<button class="btn chico contorno" data-accion="materiales" data-id="${s.id_sesion}">Material</button>`;
    if (s.puede_valorar && !s.valorada) acc += `<button class="btn chico exito" data-accion="valorar" data-id="${s.id_sesion}" data-tutor="${esc(s.tutor)}">Valorar</button>`;
    if (futura && s.mi_estado === 'INSCRITO') acc += `<button class="btn chico peligro" data-accion="cancelar-sesion" data-id="${s.id_sesion}" data-inicio="${s.fecha_hora_inicio}">Cancelar</button>`;
    if (!futura) acc += `<a class="nota" data-accion="reportar" data-id="${s.id_sesion}" data-denunciado="${s.id_tutor}" data-nombre="${esc(s.tutor)}" style="margin-left:6px">Reportar</a>`;
    return `<tr><td>${fechaHora(s.fecha_hora_inicio)}</td><td>${esc(s.sigla)}<div class="nota">${esc(s.tema)}</div></td><td>${esc(s.tutor)}</td>
      <td>${esc(s.aula)} · ${esc(s.bloque)}</td><td>${etiqueta(s.tipo)}</td><td>${etiqueta(s.estado)}</td>
      <td>${etiqueta(s.mi_estado)}${s.valorada ? ' <span class="badge verde">valorada</span>' : ''}</td><td class="acciones">${acc}</td></tr>`;
  }).join('') || '<tr><td colspan="8" class="vacio">Aún no tienes sesiones.</td></tr>';
  return `<div class="encabezado"><h1>Mis sesiones</h1><p class="subtitulo">Todas las tutorías son presenciales, en aulas que el Centro de Cómputo dejó libres</p></div>
    <div class="tarjeta tabla-scroll"><table><thead><tr><th>Fecha</th><th>Materia</th><th>Tutor</th><th>Aula</th><th>Tipo</th><th>Sesión</th><th>Mi asistencia</th><th></th></tr></thead>
      <tbody>${filas}</tbody></table></div>
    ${implementa('sp_valorar_sesion (3 criterios) · sp_registrar_cancelacion (penaliza si faltan menos de 2 h) · sp_crear_reporte · materiales_sesion (MongoDB)')}`;
}

async function vistaEstGrupales() {
  const lista = await GET('/api/est/grupales');
  const filas = lista.map((s) => `<tr><td>${fechaHora(s.fecha_hora_inicio)}</td><td>${esc(s.sigla)} · ${esc(s.materia)}</td><td>${esc(s.tutor)}</td>
      <td>${esc(s.aula)} · ${esc(s.bloque)}</td><td class="num">${s.inscritos}/${s.cupo_maximo}</td>
      <td><button class="btn chico" data-accion="inscribir" data-id="${s.id_sesion}">Inscribirme</button></td></tr>`).join('')
    || '<tr><td colspan="6" class="vacio">No hay sesiones grupales con cupo en este momento.</td></tr>';
  return `<div class="encabezado"><h1>Sesiones grupales abiertas</h1><p class="subtitulo">Únete a una tutoría grupal que ya armó un tutor</p></div>
    <div class="tarjeta tabla-scroll"><table><thead><tr><th>Fecha</th><th>Materia</th><th>Tutor</th><th>Aula</th><th class="num">Cupo</th><th></th></tr></thead><tbody>${filas}</tbody></table></div>
    ${implementa('sp_inscribir_estudiante · el trigger controla el cupo y los choques de horario')}`;
}

async function vistaEstConfiabilidad() {
  const d = await GET('/api/est/confiabilidad');
  const ind = Number(d.indice);
  const color = ind >= 80 ? 'var(--verde)' : ind >= d.suspension ? 'var(--naranja)' : 'var(--rojo)';
  const filas = d.penalizaciones.map((p) => `<tr><td>${fechaHora(p.fecha)}</td><td>${esc(p.tipo)}</td><td class="num">${p.gravedad}</td>
      <td class="num">-${p.puntos}</td><td>${etiqueta(p.estado)}${p.motivo_anulacion ? `<div class="nota">${esc(p.motivo_anulacion)}</div>` : ''}</td><td>${esc(p.detalle || '')}</td></tr>`).join('')
    || '<tr><td colspan="6" class="vacio">No tienes penalizaciones. ¡Sigue así!</td></tr>';
  const tipos = estado.cat.tipos_penalizacion.map((t) => `<tr><td>${esc(t.nombre)}</td><td class="num">${t.gravedad}</td><td class="num">-${t.puntos}</td></tr>`).join('');
  return `<div class="encabezado"><h1>Mi confiabilidad</h1><p class="subtitulo">Empiezas con 100 puntos; las faltas restan según su gravedad</p></div>
    <div class="dos-col" style="margin-bottom:14px">
      <div class="tarjeta"><h3>Índice actual</h3><div class="dato-grande" style="color:${color}">${num(ind, 0)} / 100</div>
        <div class="medidor"><div style="width:${ind}%;background:${color}"></div></div>
        <p class="nota">Si baja de <b>${num(d.suspension, 0)}</b>, la cuenta se suspende automáticamente (trigger). Si una penalización se anula, los puntos vuelven.</p></div>
      <div class="tarjeta"><h3>Escala de gravedad (1 a 5)</h3><table><thead><tr><th>Falta</th><th class="num">Gravedad</th><th class="num">Puntos</th></tr></thead><tbody>${tipos}</tbody></table></div>
    </div>
    <div class="tarjeta tabla-scroll"><h3>Historial de penalizaciones</h3><table><thead><tr><th>Fecha</th><th>Falta</th><th class="num">Gravedad</th><th class="num">Puntos</th><th>Estado</th><th>Detalle</th></tr></thead><tbody>${filas}</tbody></table></div>
    ${implementa('tipo_penalizacion · penalizacion · tg_penalizacion_indice · tg_estudiante_suspender')}`;
}

async function vistaSerTutor() {
  const d = await GET('/api/est/ser-tutor');
  const u = estado.usuario;
  const esTutor = tieneRol('TUTOR');
  const filas = d.notas.map((n) => {
    let acc = '';
    if (n.estado) acc = etiqueta(n.estado);
    else if (n.habilita && esTutor) acc = `<button class="btn chico" data-accion="habilitacion" data-id="${n.id_materia}">Pedir dictar esta materia</button>`;
    else if (n.habilita) acc = '<span class="nota">Puedes ser tutor de esta materia</span>';
    else acc = '<span class="nota">Necesitas 80 o más</span>';
    return `<tr><td>${esc(n.sigla)}</td><td>${esc(n.nombre)}</td><td class="num"><b>${num(n.nota, 0)}</b></td><td>${acc}</td></tr>`;
  }).join('') || '<tr><td colspan="4" class="vacio">El administrador todavía no cargó tus notas.</td></tr>';
  const candidato = d.notas.some((n) => n.habilita);
  const info = esTutor ? '' : `<div class="tarjeta"><h3>¿Cómo ser tutor?</h3>
      <p>El <b>administrador</b> es quien te asciende a tutor desde su panel. Requisitos:</p>
      <ul><li>Estar entre <b>3° y 9° semestre</b> (estás en ${u.estudiante.semestre_actual}°) ${u.estudiante.semestre_tutor ? etiqueta('APROBADO') : etiqueta('RECHAZADO')}</li>
        <li>Tener <b>80 o más</b> en la materia que vas a dictar ${candidato ? etiqueta('APROBADO') : etiqueta('PENDIENTE')}</li></ul>
      <p class="nota">Cuando te ascienda, vuelve a entrar al sistema y aparecerá el menú «Como tutor».</p></div>`;
  return `<div class="encabezado"><h1>${esTutor ? 'Mis materias' : '¿Cómo ser tutor?'}</h1>
      <p class="subtitulo">Se dicta tutoría en las materias donde se sacó 80 o más; el administrador las aprueba</p></div>
    ${info}
    <div class="tarjeta tabla-scroll"><h3>Mis notas (cargadas por el administrador)</h3>
      <table><thead><tr><th>Sigla</th><th>Materia</th><th class="num">Nota</th><th>${esTutor ? 'Habilitación' : 'Estado'}</th></tr></thead><tbody>${filas}</tbody></table></div>
    ${implementa(esTutor ? 'sp_solicitar_habilitacion (nota ≥ 80, FK compuesta al historial) · la aprueba el administrador' : 'sp_ascender_tutor lo ejecuta el administrador · tg_tutor_validar (semestre 3 a 9)')}`;
}

/* =========================================================
   TUTOR
   ========================================================= */
async function vistaTutInicio() {
  const d = await GET('/api/tut/inicio');
  const t = d.tutor;
  const pct = Math.min(100, (t.horas_semana / t.limite_semana) * 100);
  const filasM = d.materias.map((m) => `<tr><td>${esc(m.sigla)} · ${esc(m.nombre)}</td><td>${etiqueta(m.estado_validacion)}</td>
      <td class="num">${num(m.dominio, 2)}</td><td class="num">${num(m.claridad, 2)}</td><td class="num">${num(m.puntualidad, 2)}</td>
      <td class="num"><b>${num(m.calificacion_promedio, 2)}</b> <span class="estrellas">${estrellas(m.calificacion_promedio)}</span></td><td class="num">${m.total_valoraciones}</td></tr>`).join('')
    || '<tr><td colspan="7" class="vacio">Aún no tienes materias. <a data-accion="ir" data-p="t-materias">Solicitar habilitación</a></td></tr>';
  const agenda = d.agenda.map((s) => `<tr><td>${fechaHora(s.fecha_hora_inicio)}</td><td>${esc(s.sigla)}</td><td>${esc(s.aula)} · ${esc(s.bloque)}</td>
      <td>${etiqueta(s.tipo)}</td><td class="num">${s.inscritos}/${s.cupo_maximo}</td></tr>`).join('') || '<tr><td colspan="5" class="vacio">Sin tutorías programadas.</td></tr>';
  return `<div class="encabezado"><h1>Panel del tutor</h1><p class="subtitulo">Estado: ${etiqueta(t.estado)}</p></div>
    ${t.estado !== 'ACTIVO' ? '<div class="aviso error">Tu cuenta de tutor está en revisión por calificación baja: no apareces en las búsquedas hasta que la administración la revise.</div>' : ''}
    ${d.pendientes ? `<div class="aviso dorado">Tienes ${d.pendientes} solicitud(es) por responder. <a data-accion="ir" data-p="t-solicitudes">Responder</a></div>` : ''}
    <div class="fila-tarjetas">
      <div class="tarjeta"><div class="dato-grande">${num(t.horas_semana)} h</div><div class="dato-etiqueta">Esta semana (límite ${num(t.limite_semana, 0)} h)</div>
        <div class="medidor"><div style="width:${pct}%;background:${pct >= 90 ? 'var(--rojo)' : 'var(--dorado)'}"></div></div></div>
      <div class="tarjeta"><div class="dato-grande">${num(t.total_horas_dictadas)}</div><div class="dato-etiqueta">Horas dictadas en total</div></div>
      <div class="tarjeta"><div class="dato-grande">${t.creditos}</div><div class="dato-etiqueta">Créditos extracurriculares (1 cada ${num(t.horas_credito, 0)} h)</div></div>
      <div class="tarjeta"><div class="dato-grande">${d.pendientes}</div><div class="dato-etiqueta">Solicitudes pendientes</div></div>
    </div>
    <div class="tarjeta tabla-scroll"><h3>Mi calificación por materia (3 criterios, de 1 a 5)</h3>
      <table><thead><tr><th>Materia</th><th>Habilitación</th><th class="num">Dominio</th><th class="num">Claridad</th><th class="num">Puntualidad</th><th class="num">Promedio</th><th class="num">Valoraciones</th></tr></thead><tbody>${filasM}</tbody></table></div>
    <div class="tarjeta tabla-scroll"><h3>Próximas tutorías</h3><table><thead><tr><th>Fecha</th><th>Materia</th><th>Aula</th><th>Tipo</th><th class="num">Inscritos</th></tr></thead><tbody>${agenda}</tbody></table></div>
    ${implementa('fn_minutos_semana_tutor (límite 10 h) · fn_creditos_tutor · tutor_materia.calificacion_promedio (tg_valoracion_promedio)')}`;
}

async function vistaTutHorarios() {
  const lista = await GET('/api/tut/horarios');
  const filas = lista.map((h) => `<tr><td>${esc(DIAS[h.dia_semana])}</td><td>${hhmm(h.hora_inicio)}</td><td>${hhmm(h.hora_fin)}</td>
      <td><button class="btn chico peligro" data-accion="retirar-horario" data-id="${h.id_disponibilidad}">Retirar</button></td></tr>`).join('')
    || '<tr><td colspan="4" class="vacio">No publicaste horarios: los estudiantes no te encontrarán.</td></tr>';
  const horas = []; for (let h = 7; h <= 21; h++) { horas.push(`${pad(h)}:00`); if (h < 21) horas.push(`${pad(h)}:30`); }
  return `<div class="encabezado"><h1>Mis horarios libres</h1><p class="subtitulo">Publica las horas en que puedes dar tutoría; el estudiante elige una</p></div>
    <div class="dos-col">
      <div class="tarjeta"><h3>Publicar horario</h3><form data-form="horario" novalidate><div class="rejilla">
        <div class="campo"><label>Día</label><select name="dia">${opciones([1, 2, 3, 4, 5, 6], 1, (x) => x, (x) => DIAS[x])}</select></div>
        <div class="campo"><label>Desde</label><select name="inicio">${opciones(horas, '14:00')}</select></div>
        <div class="campo"><label>Hasta</label><select name="fin">${opciones(horas, '16:00')}</select></div></div>
        <div class="botones"><button class="btn grande" type="submit">Publicar</button></div></form>
        <p class="nota">La base no deja publicar dos horarios que se crucen el mismo día (restricción EXCLUDE) ni fuera de 07:00–21:00.</p></div>
      <div class="tarjeta tabla-scroll"><h3>Horarios publicados</h3><table><thead><tr><th>Día</th><th>Desde</th><th>Hasta</th><th></th></tr></thead><tbody>${filas}</tbody></table></div>
    </div>
    ${implementa('sp_publicar_disponibilidad · sp_retirar_disponibilidad (no se borra: se desactiva)')}`;
}

async function vistaTutSolicitudes() {
  const lista = await GET('/api/tut/solicitudes');
  const filas = lista.map((s) => {
    let acc = `<button class="btn chico contorno" data-accion="chat" data-id="${s.id_solicitud}">Chat</button>`;
    if (s.estado === 'PENDIENTE') {
      acc += `<button class="btn chico exito" data-accion="aceptar" data-id="${s.id_solicitud}" data-inicio="${s.fecha_hora_propuesta}" data-dur="${s.duracion_min}" data-tipo="${s.tipo}">Aceptar</button>
        <button class="btn chico" data-accion="contrapropuesta" data-id="${s.id_solicitud}">Otro horario</button>
        <button class="btn chico peligro" data-accion="rechazar" data-id="${s.id_solicitud}">Rechazar</button>`;
    }
    return `<tr><td>${s.id_solicitud}</td><td>${esc(s.estudiante)}<div class="nota">${s.semestre_actual}° sem · índice ${num(s.indice_confiabilidad, 0)}</div></td>
      <td>${esc(s.sigla)}<div class="nota">${esc(s.tema)}</div></td>
      <td>${fechaHora(s.fecha_hora_propuesta)}<div class="nota">${s.duracion_min} min · ${s.tipo.toLowerCase()}</div>
        ${s.fecha_hora_contrapropuesta ? `<div><b>Propuse:</b> ${fechaHora(s.fecha_hora_contrapropuesta)}</div>` : ''}</td>
      <td>${etiqueta(s.estado)}${s.estado === 'PENDIENTE' ? `<div class="nota">vence ${fechaHora(s.vence)}</div>` : ''}</td><td class="acciones">${acc}</td></tr>`;
  }).join('') || '<tr><td colspan="6" class="vacio">No recibiste solicitudes.</td></tr>';
  return `<div class="encabezado"><h1>Solicitudes recibidas</h1><p class="subtitulo">Acepta (se asigna un aula libre), propone otro horario o rechaza</p></div>
    <div class="tarjeta tabla-scroll"><table><thead><tr><th>N.º</th><th>Estudiante</th><th>Materia</th><th>Fecha pedida</th><th>Estado</th><th></th></tr></thead><tbody>${filas}</tbody></table></div>
    ${implementa('sp_responder_solicitud · sp_proponer_otro_horario · fn_aulas_libres (solo en horarios del Centro de Cómputo)')}`;
}

async function modalAceptar(id, inicio, dur, tipo) {
  let aulas = [];
  try { aulas = await GET(`/api/aulas-libres?inicio=${encodeURIComponent(inicio)}&duracion=${dur}&capacidad=${tipo === 'GRUPAL' ? 2 : 1}`); } catch (e) { aviso(e.message, 'error'); }
  abrirModal(`Aceptar solicitud ${id}`, () => `<p>Fecha: <b>${fechaHora(inicio)}</b> · ${dur} min · ${tipo.toLowerCase()}</p>
    <form data-form="aceptar" data-id="${id}" novalidate>
      ${aulas.length ? `<div class="campo" style="margin-bottom:10px"><label>Aula libre en ese horario (según el PDF del Centro de Cómputo)</label>
        <select name="id_aula">${opciones(aulas, aulas[0].id_aula, (a) => a.id_aula, (a) => `${a.codigo} · ${a.bloque}, piso ${a.piso} · ${a.tipo.toLowerCase()} · ${a.capacidad} personas`)}</select></div>`
        : '<div class="aviso error">No hay aulas libres en ese horario. Propón otro horario al estudiante.</div>'}
      ${tipo === 'GRUPAL' ? `<div class="campo"><label>Cupo máximo (2 a 10)</label><input type="number" name="cupo" min="2" max="10" value="4"></div>` : ''}
      <div class="botones"><button class="btn grande exito" type="submit"${aulas.length ? '' : ' disabled'}>Aceptar y crear la sesión</button>
        <button class="btn contorno grande" type="button" data-accion="cerrar-modal">Cancelar</button></div></form>`);
}

async function vistaTutSesiones() {
  const lista = await GET('/api/tut/sesiones');
  const ahora = new Date();
  const tarjetas = lista.map((s) => {
    const empezo = new Date(s.fecha_hora_inicio.replace(' ', 'T')) <= ahora;
    const alumnos = s.alumnos.map((a) => `<tr><td>${esc(a.estudiante)}</td><td>${etiqueta(a.estado)}</td><td class="acciones">
        ${s.estado === 'PROGRAMADA' && empezo && a.estado === 'INSCRITO' ? `<button class="btn chico exito" data-accion="asistencia" data-id="${s.id_sesion}" data-est="${a.id_estudiante}" data-asistio="1">Asistió</button>
          <button class="btn chico peligro" data-accion="asistencia" data-id="${s.id_sesion}" data-est="${a.id_estudiante}" data-asistio="0">No asistió</button>` : ''}
        ${s.estado !== 'PROGRAMADA' ? `<a class="nota" data-accion="reportar" data-id="${s.id_sesion}" data-denunciado="${a.id_estudiante}" data-nombre="${esc(a.estudiante)}">Reportar</a>` : ''}</td></tr>`).join('')
      || '<tr><td colspan="3" class="vacio">Sin inscritos</td></tr>';
    let acc = `<button class="btn chico contorno" data-accion="materiales" data-id="${s.id_sesion}" data-tutor="1">Material</button>`;
    if (s.estado === 'PROGRAMADA' && empezo) acc += `<button class="btn chico" data-accion="finalizar" data-id="${s.id_sesion}">Finalizar sesión</button>`;
    if (s.estado === 'PROGRAMADA' && !empezo) acc += `<button class="btn chico peligro" data-accion="cancelar-sesion" data-id="${s.id_sesion}" data-inicio="${s.fecha_hora_inicio}">Cancelar</button>`;
    return `<div class="tarjeta"><div class="cabecera-tarjeta"><div><h3 style="margin:0">${fechaHora(s.fecha_hora_inicio)} · ${esc(s.sigla)} ${etiqueta(s.tipo)} ${etiqueta(s.estado)}</h3>
        <div class="nota">${esc(s.tema)} · aula ${esc(s.aula)} (${esc(s.bloque)}) · ${s.duracion_min} min · ${s.inscritos}/${s.cupo_maximo} inscritos</div></div>
        <div class="acciones">${acc}</div></div>
      <table><thead><tr><th>Estudiante</th><th>Asistencia</th><th></th></tr></thead><tbody>${alumnos}</tbody></table></div>`;
  }).join('') || '<div class="tarjeta vacio">Todavía no tienes tutorías.</div>';
  return `<div class="encabezado"><div class="cabecera-tarjeta"><div><h1>Mis tutorías</h1><p class="subtitulo">Marca la asistencia y cierra la sesión al terminar</p></div>
      <button class="btn grande" data-accion="nueva-grupal">+ Nueva sesión grupal</button></div></div>
    ${tarjetas}
    ${implementa('sp_marcar_asistencia · sp_finalizar_sesion (suma horas y créditos) · sp_crear_sesion_grupal · materiales_sesion (MongoDB)')}`;
}

async function modalGrupal() {
  const inicio = await GET('/api/tut/inicio');
  const materias = inicio.materias.filter((m) => m.estado_validacion === 'APROBADO');
  if (!materias.length) return aviso('Necesitas al menos una materia aprobada por el administrador.', 'error');
  const d = new Date(); d.setDate(d.getDate() + 2);
  abrirModal('Nueva sesión grupal', () => `<form data-form="grupal" novalidate><div class="rejilla dos">
      <div class="campo col-todo"><label>Materia</label><select name="id_materia">${opciones(materias, materias[0].id_materia, (m) => m.id_materia, (m) => `${m.sigla} · ${m.nombre}`)}</select></div>
      <div class="campo"><label>Fecha y hora</label><input type="datetime-local" name="inicio" value="${fechaLocal(d)}T14:00" data-cambio="buscar-aulas"></div>
      <div class="campo"><label>Duración</label><select name="duracion" data-cambio="buscar-aulas">${opciones([60, 90, 120, 150, 180], 120, (x) => x, (x) => `${x} min`)}</select></div>
      <div class="campo"><label>Cupo (2 a 10)</label><input type="number" name="cupo" min="2" max="10" value="6" data-cambio="buscar-aulas"></div>
      <div class="campo"><label>Aula libre</label><select name="id_aula" id="sel-aulas"><option value="">Elige fecha y hora…</option></select></div>
      <div class="campo col-todo"><label>Tema</label><input name="tema" placeholder="Ej.: Repaso para el segundo parcial"></div></div>
      <div class="botones"><button class="btn grande" type="submit">Crear sesión</button>
        <button class="btn contorno grande" type="button" data-accion="cerrar-modal">Cancelar</button></div></form>`,
  () => buscarAulasGrupal());
}
async function buscarAulasGrupal() {
  const f = document.querySelector('form[data-form="grupal"]');
  if (!f) return;
  const sel = f.querySelector('#sel-aulas');
  try {
    const aulas = await GET(`/api/aulas-libres?inicio=${encodeURIComponent(f.inicio.value.replace('T', ' ') + ':00')}&duracion=${f.duracion.value}&capacidad=${f.cupo.value}`);
    sel.innerHTML = aulas.length ? opciones(aulas, aulas[0].id_aula, (a) => a.id_aula, (a) => `${a.codigo} · ${a.bloque} · ${a.capacidad} personas`)
      : '<option value="">No hay aulas libres en ese horario</option>';
  } catch { sel.innerHTML = '<option value="">Fecha no válida</option>'; }
}

/* =========================================================
   ADMINISTRADOR
   ========================================================= */
async function vistaPanel() {
  const d = await GET('/api/adm/panel');
  const n = d.numeros;
  const esAdmin = tieneRol('ADMINISTRADOR');
  const destino = { 'Habilitaciones de tutores por validar': 'a-validar', 'Justificaciones de cancelacion por revisar': 'a-penalizaciones',
    'Reportes abiertos': 'a-reportes', 'Usuarios suspendidos por bajo indice': 'a-usuarios', 'Tutores en revision por calificacion baja': 'a-usuarios',
    'Aulas sin horario libre en el periodo vigente': 'a-aulas' };
  const filas = d.tareas.map((t) => {
    const p = destino[t.tarea];
    const puede = esAdmin;
    return `<tr><td>${esc(t.tarea)}</td><td>${etiqueta(t.responsable)}</td><td class="num"><b>${t.cantidad}</b></td>
      <td>${puede && p && t.cantidad > 0 ? `<a data-accion="ir" data-p="${p}">Atender</a>` : ''}</td></tr>`;
  }).join('');
  return `<div class="encabezado"><h1>Panel de administración</h1><p class="subtitulo">${esc(estado.usuario.personal?.cargo || '')}</p></div>
    <div class="fila-tarjetas">
      <div class="tarjeta"><div class="dato-grande">${n.estudiantes}</div><div class="dato-etiqueta">Estudiantes registrados</div></div>
      <div class="tarjeta"><div class="dato-grande">${n.tutores}</div><div class="dato-etiqueta">Tutores activos</div></div>
      <div class="tarjeta"><div class="dato-grande">${n.proximas}</div><div class="dato-etiqueta">Tutorías programadas</div></div>
      <div class="tarjeta"><div class="dato-grande">${n.pendientes}</div><div class="dato-etiqueta">Solicitudes sin responder</div></div>
    </div>
    <div class="tarjeta tabla-scroll"><h3>Tareas pendientes</h3><table><thead><tr><th>Tarea</th><th>Responsable</th><th class="num">Cantidad</th><th></th></tr></thead><tbody>${filas}</tbody></table></div>
    ${implementa('fn_panel_administrador · cada acción del personal queda en bitacora_admin')}`;
}

async function vistaAulas() {
  const cat = await catalogos();
  const m = estado.memoria.aulas || (estado.memoria.aulas = { periodo: periodoVigente().id_periodo });
  const d = await GET(`/api/adm/aulas?periodo=${m.periodo}`);
  const filasAulas = d.aulas.map((a) => `<tr><td><b>${esc(a.codigo)}</b></td><td>${esc(a.bloque)}</td><td class="num">${a.piso}</td><td class="num">${a.capacidad}</td>
      <td>${esc(a.tipo.replace('_', ' ').toLowerCase())}</td><td>${a.habilitada ? etiqueta('ACTIVO') : etiqueta('INACTIVO')}</td>
      <td class="num">${d.horarios.filter((h) => h.id_aula === a.id_aula).length}</td>
      <td><a data-accion="habilitar-aula" data-id="${a.id_aula}" data-v="${a.habilitada ? 0 : 1}">${a.habilitada ? 'Deshabilitar' : 'Habilitar'}</a></td></tr>`).join('');
  // rejilla semanal: aula x día
  const rejilla = d.aulas.filter((a) => d.horarios.some((h) => h.id_aula === a.id_aula)).map((a) => `<tr><td><b>${esc(a.codigo)}</b></td>${[1, 2, 3, 4, 5, 6].map((dia) =>
    `<td>${d.horarios.filter((h) => h.id_aula === a.id_aula && h.dia_semana === dia).map((h) => `<span class="chip">${hhmm(h.hora_inicio)}–${hhmm(h.hora_fin)}</span>`).join('')}</td>`).join('')}</tr>`).join('')
    || '<tr><td colspan="7" class="vacio">Aún no se registraron horarios libres para este periodo.</td></tr>';
  const horas = []; for (let h = 7; h <= 21; h++) { horas.push(`${pad(h)}:00`); if (h < 21) horas.push(`${pad(h)}:30`); }
  return `<div class="encabezado"><h1>Aulas y horarios libres</h1><p class="subtitulo">El Centro de Cómputo envía un PDF con las aulas libres; aquí se registran a mano</p></div>
    <div class="tarjeta"><div class="cabecera-tarjeta"><h3>Horarios libres por aula</h3>
      <div class="campo" style="width:240px"><select data-cambio="periodo-aulas">${opciones(cat.periodos, m.periodo, (p) => p.id_periodo, (p) => `Periodo ${p.nombre}${p.vigente ? ' (vigente)' : ''}`)}</select></div></div>
      <div class="tabla-scroll"><table><thead><tr><th>Aula</th>${[1, 2, 3, 4, 5, 6].map((x) => `<th>${DIAS[x]}</th>`).join('')}</tr></thead><tbody>${rejilla}</tbody></table></div></div>
    <div class="dos-col" style="margin-bottom:14px">
      <div class="tarjeta"><h3>Registrar horario del PDF</h3><form data-form="horario-aula" novalidate><div class="rejilla dos">
        <div class="campo"><label>Aula</label><select name="id_aula">${opciones(d.aulas.filter((a) => a.habilitada), '', (a) => a.id_aula, (a) => `${a.codigo} · ${a.bloque}`)}</select></div>
        <div class="campo"><label>Día</label><select name="dia">${opciones([1, 2, 3, 4, 5, 6], 1, (x) => x, (x) => DIAS[x])}</select></div>
        <div class="campo"><label>Desde</label><select name="inicio">${opciones(horas, '14:00')}</select></div>
        <div class="campo"><label>Hasta</label><select name="fin">${opciones(horas, '16:00')}</select></div></div>
        <button class="btn grande" type="submit">Registrar en el periodo seleccionado</button></form></div>
      <div class="tarjeta"><h3>Nueva aula</h3><form data-form="aula" novalidate><div class="rejilla dos">
        <div class="campo"><label>Código</label><input name="codigo" placeholder="C12"></div>
        <div class="campo"><label>Bloque</label><input name="edificio" list="lista-bloques" placeholder="Bloque C">
          <datalist id="lista-bloques">${cat.edificios.map((e) => `<option value="${esc(e.nombre)}">`).join('')}</datalist></div>
        <div class="campo"><label>Piso</label><input type="number" name="piso" value="2"></div>
        <div class="campo"><label>Capacidad</label><input type="number" name="capacidad" value="20"></div>
        <div class="campo col-todo"><label>Tipo</label><select name="tipo"><option value="AULA">Aula</option><option value="SALA_ESTUDIO">Sala de estudio</option><option value="LABORATORIO">Laboratorio</option></select></div></div>
        <button class="btn grande" type="submit">Crear aula</button></form></div>
    </div>
    <div class="tarjeta tabla-scroll"><h3>Aulas</h3><table><thead><tr><th>Aula</th><th>Bloque</th><th class="num">Piso</th><th class="num">Capacidad</th><th>Tipo</th><th>Estado</th><th class="num">Horarios</th><th></th></tr></thead><tbody>${filasAulas}</tbody></table></div>
    ${implementa('sp_registrar_horario_libre (EXCLUDE: sin cruces) · sp_crear_aula · sp_habilitar_aula · v_horarios_aulas_libres')}`;
}

async function vistaUsuarios() {
  const lista = await GET('/api/adm/usuarios');
  const f = estado.memoria.usuarios || (estado.memoria.usuarios = { texto: '', filtro: 'Todos' });
  const t = f.texto.toLowerCase();
  const vis = lista.filter((u) => (!t || `${u.nombre_completo} ${u.correo_institucional} ${u.codigo_universitario}`.toLowerCase().includes(t)) &&
    (f.filtro === 'Todos' || (f.filtro === 'Suspendidos' && u.estado !== 'ACTIVO') || (f.filtro === 'Tutores' && u.estado_tutor && u.estado_tutor !== 'INACTIVO') ||
     (f.filtro === 'Estudiantes (se pueden ascender)' && u.semestre_actual && (!u.estado_tutor || u.estado_tutor === 'INACTIVO')) ||
     (f.filtro === 'Tutores en revisión' && ['EN_REVISION', 'SUSPENDIDO'].includes(u.estado_tutor))));
  const filas = vis.slice(0, 120).map((u) => `<tr><td>${esc(u.nombre_completo)}<div class="nota">${esc(u.correo_institucional)}</div></td>
      <td>${esc(u.roles.join(', ').toLowerCase())}</td><td>${u.semestre_actual ? `${u.semestre_actual}°` : ''}</td>
      <td class="num">${u.indice_confiabilidad !== null ? num(u.indice_confiabilidad, 0) : ''}</td><td>${etiqueta(u.estado)}</td>
      <td>${u.estado_tutor ? etiqueta(u.estado_tutor === 'INACTIVO' ? 'DEGRADADO' : u.estado_tutor) : ''}</td><td class="acciones">
        ${u.estado === 'ACTIVO' ? `<a data-accion="estado-usuario" data-id="${u.id_usuario}" data-e="SUSPENDIDO">Suspender</a>` : `<a data-accion="estado-usuario" data-id="${u.id_usuario}" data-e="ACTIVO">Reactivar</a>`}
        ${u.semestre_actual && u.estado === 'ACTIVO' && (!u.estado_tutor || u.estado_tutor === 'INACTIVO') ? `<span class="sep">·</span><a data-accion="ascender" data-id="${u.id_usuario}"><b>Ascender a tutor</b></a>` : ''}
        ${['EN_REVISION', 'SUSPENDIDO'].includes(u.estado_tutor) ? `<span class="sep">·</span><a data-accion="estado-tutor" data-id="${u.id_usuario}" data-e="ACTIVO">Rehabilitar tutor</a>` : ''}
        ${u.estado_tutor === 'ACTIVO' ? `<span class="sep">·</span><a data-accion="estado-tutor" data-id="${u.id_usuario}" data-e="EN_REVISION">Poner en revisión</a>` : ''}
        ${u.estado_tutor && u.estado_tutor !== 'INACTIVO' ? `<span class="sep">·</span><a data-accion="degradar" data-id="${u.id_usuario}" data-n="${esc(u.nombre_completo)}" class="texto-peligro">Degradar</a>` : ''}</td></tr>`).join('')
    || '<tr><td colspan="7" class="vacio">Sin resultados.</td></tr>';
  return `<div class="encabezado"><h1>Usuarios y tutores</h1><p class="subtitulo">${lista.length} usuarios · el administrador asciende a un estudiante a tutor y lo degrada</p></div>
    <div class="tarjeta"><div class="rejilla" style="margin:0">
      <div class="campo"><label>Buscar</label><input type="search" value="${esc(f.texto)}" placeholder="Nombre, correo o código" data-entrada="buscar-usuarios"></div>
      <div class="campo"><label>Mostrar</label><select data-cambio="filtro-usuarios">${opciones(['Todos', 'Estudiantes (se pueden ascender)', 'Tutores', 'Tutores en revisión', 'Suspendidos'], f.filtro)}</select></div></div></div>
    <div class="tarjeta tabla-scroll"><table><thead><tr><th>Usuario</th><th>Roles</th><th>Sem.</th><th class="num">Índice</th><th>Cuenta</th><th>Tutor</th><th></th></tr></thead><tbody>${filas}</tbody></table></div>
    ${implementa('sp_ascender_tutor · sp_degradar_tutor · sp_cambiar_estado_usuario · sp_reactivar_usuario · sp_revisar_tutor')}`;
}

async function vistaReportes() {
  const lista = await GET('/api/adm/reportes');
  const filas = lista.map((r) => `<tr><td>${r.id_reporte}</td><td>${fechaHora(r.fecha_reporte)}</td><td>${esc(r.denunciante)}</td><td>${esc(r.denunciado)}</td>
      <td>${etiqueta(r.motivo)}<div class="nota">${esc(r.descripcion || '')}</div></td><td>${etiqueta(r.estado)}${r.resolucion ? `<div class="nota">${esc(r.resolucion)}</div>` : ''}</td>
      <td>${['ABIERTO', 'EN_REVISION'].includes(r.estado) ? `<button class="btn chico" data-accion="resolver-reporte" data-id="${r.id_reporte}">Resolver</button>` : ''}</td></tr>`).join('')
    || '<tr><td colspan="7" class="vacio">No hay reportes.</td></tr>';
  return `<div class="encabezado"><h1>Reportes</h1><p class="subtitulo">Denuncias entre estudiantes y tutores sobre una sesión</p></div>
    <div class="tarjeta tabla-scroll"><table><thead><tr><th>N.º</th><th>Fecha</th><th>Denunciante</th><th>Denunciado</th><th>Motivo</th><th>Estado</th><th></th></tr></thead><tbody>${filas}</tbody></table></div>
    ${implementa('sp_resolver_reporte (puede penalizar) · un reporte cerrado no se reabre (trigger)')}`;
}

async function vistaPenalizaciones() {
  const d = await GET('/api/adm/penalizaciones');
  const personas = estado.memoria.personas || (estado.memoria.personas = await GET('/api/personas'));
  const riesgo = d.en_riesgo.map((u) => `<tr><td>${esc(u.estudiante)}</td><td class="num"><b>${num(u.indice_confiabilidad, 0)}</b></td><td>${etiqueta(u.estado)}</td><td class="num">${u.penalizaciones_vigentes}</td></tr>`).join('')
    || '<tr><td colspan="4" class="vacio">Nadie en riesgo.</td></tr>';
  const just = d.justificaciones.map((j) => `<tr><td>${esc(j.usuario)}${j.cancelo_tutor ? ' <span class="badge dorado">tutor</span>' : ''}</td><td>${esc(j.motivo)}</td>
      <td>${etiqueta(j.justificacion)}</td><td class="num">${num(j.anticipacion_horas)} h antes</td>
      <td class="acciones"><button class="btn chico exito" data-accion="justificacion" data-id="${j.id_cancelacion}" data-a="1">Aprobar</button>
        <button class="btn chico peligro" data-accion="justificacion" data-id="${j.id_cancelacion}" data-a="0">Rechazar</button></td></tr>`).join('')
    || '<tr><td colspan="5" class="vacio">No hay justificaciones por revisar.</td></tr>';
  const hist = d.penalizaciones.map((p) => `<tr><td>${fechaHora(p.fecha)}</td><td>${esc(p.estudiante)}</td><td>${esc(p.tipo)}</td><td class="num">${p.gravedad}</td>
      <td class="num">-${p.puntos}</td><td>${etiqueta(p.estado)}</td><td>${p.estado === 'VIGENTE' ? `<a data-accion="anular" data-id="${p.id_penalizacion}">Anular</a>` : esc(p.motivo_anulacion || '')}</td></tr>`).join('');
  return `<div class="encabezado"><h1>Penalizaciones</h1><p class="subtitulo">Escala de gravedad 1 a 5 (5 puntos por nivel). Bajo 60 puntos, la cuenta se suspende sola</p></div>
    <div class="dos-col" style="margin-bottom:14px">
      <div class="tarjeta"><h3>Aplicar penalización</h3><form data-form="penalizar" novalidate>
        <div class="campo" style="margin-bottom:10px"><label>Estudiante o tutor</label><select name="id_estudiante">${opciones(personas, '', (p) => p.id, (p) => p.nombre + (p.es_tutor ? ' · tutor' : ''))}</select></div>
        <div class="campo" style="margin-bottom:10px"><label>Falta</label><select name="codigo">${opciones(estado.cat.tipos_penalizacion, '', (t) => t.codigo, (t) => `${t.nombre} (gravedad ${t.gravedad}, -${t.puntos})`)}</select></div>
        <div class="campo"><label>Detalle</label><input name="detalle"></div>
        <div class="botones"><button class="btn grande peligro" type="submit">Aplicar</button></div></form></div>
      <div class="tarjeta tabla-scroll"><h3>Usuarios en riesgo</h3><table><thead><tr><th>Usuario</th><th class="num">Índice</th><th>Cuenta</th><th class="num">Vigentes</th></tr></thead><tbody>${riesgo}</tbody></table></div>
    </div>
    <div class="tarjeta tabla-scroll"><h3>Justificaciones de cancelación por revisar</h3><table><thead><tr><th>Usuario</th><th>Motivo</th><th>Justificación</th><th class="num">Anticipación</th><th></th></tr></thead><tbody>${just}</tbody></table></div>
    <div class="tarjeta tabla-scroll"><h3>Historial</h3><table><thead><tr><th>Fecha</th><th>Usuario</th><th>Falta</th><th class="num">Grav.</th><th class="num">Puntos</th><th>Estado</th><th></th></tr></thead><tbody>${hist}</tbody></table></div>
    ${implementa('sp_aplicar_penalizacion · sp_anular_penalizacion (devuelve los puntos) · sp_resolver_justificacion')}`;
}

async function vistaConflictos() {
  const lista = await GET('/api/adm/conflictos');
  const personas = estado.memoria.personas || (estado.memoria.personas = await GET('/api/personas'));
  const filas = lista.map((c) => `<tr><td>${esc(c.estudiante)}</td><td>${esc(c.tutor)}</td><td>${etiqueta(c.tipo)}</td><td>${esc(c.descripcion || '')}</td>
      <td><a data-accion="levantar" data-e="${c.id_estudiante}" data-t="${c.id_tutor}">Levantar</a></td></tr>`).join('') || '<tr><td colspan="5" class="vacio">No hay conflictos registrados.</td></tr>';
  return `<div class="encabezado"><h1>Conflictos de interés</h1><p class="subtitulo">Un tutor no puede dar tutoría a un familiar, su pareja o alguien a quien califica como auxiliar</p></div>
    <div class="tarjeta"><h3>Registrar conflicto</h3><form data-form="conflicto" class="rejilla" novalidate>
      <div class="campo"><label>Estudiante</label><select name="id_estudiante">${opciones(personas, '', (p) => p.id, (p) => p.nombre)}</select></div>
      <div class="campo"><label>Tutor</label><select name="id_tutor">${opciones(personas.filter((p) => p.es_tutor), '', (p) => p.id, (p) => p.nombre)}</select></div>
      <div class="campo"><label>Tipo</label><select name="tipo">${opciones(['FAMILIAR', 'PAREJA', 'AUXILIAR_DOCENCIA', 'OTRO'], 'FAMILIAR')}</select></div>
      <div class="campo"><label>Descripción</label><input name="descripcion"></div>
      <button class="btn grande" type="submit">Registrar</button></form></div>
    <div class="tarjeta tabla-scroll"><table><thead><tr><th>Estudiante</th><th>Tutor</th><th>Tipo</th><th>Descripción</th><th></th></tr></thead><tbody>${filas}</tbody></table></div>
    ${implementa('sp_registrar_conflicto · fn_hay_conflicto: el tutor desaparece de la búsqueda de ese estudiante')}`;
}

async function vistaBitacora() {
  const lista = await GET('/api/adm/bitacora');
  const filas = lista.map((b) => `<tr><td>${fechaHora(b.fecha)}</td><td>${esc(b.personal)}<div class="nota">${esc(b.cargo)}</div></td><td>${etiqueta(b.accion)}</td>
      <td>${esc(b.tabla_afectada)}</td><td>${esc(b.id_registro || '')}</td><td>${esc(b.detalle || '')}</td></tr>`).join('') || '<tr><td colspan="6" class="vacio">Sin registros.</td></tr>';
  return `<div class="encabezado"><h1>Bitácora del personal</h1><p class="subtitulo">Cada acción del personal administrativo queda registrada y no se puede borrar</p></div>
    <div class="tarjeta tabla-scroll"><table><thead><tr><th>Fecha</th><th>Personal</th><th>Acción</th><th>Tabla</th><th>Registro</th><th>Detalle</th></tr></thead><tbody>${filas}</tbody></table></div>
    ${implementa('bitacora_admin · fn_registrar_bitacora · tg_bitacora_inmutable')}`;
}

function barras(lista, etiquetaDe, valorDe, textoDe, clase = '') {
  const max = Math.max(1, ...lista.map(valorDe));
  return lista.map((x) => `<div class="barra-fila"><span>${esc(etiquetaDe(x))}</span>
      <div class="barra-pista"><div class="barra-relleno ${clase}" style="width:${(valorDe(x) / max) * 100}%"></div></div><span class="num">${textoDe(x)}</span></div>`).join('');
}
async function vistaDW() {
  const d = await GET('/api/adm/dw');
  if (!d.instalado) return `<div class="encabezado"><h1>Datawarehouse</h1></div><div class="aviso error">El Datawarehouse no está instalado. Ejecuta supabase/schema.sql (SQL Editor de Supabase o npm run bd).</div>`;
  const ult = d.kpi[d.kpi.length - 1] || {};
  const capas = d.ultima_carga.map((c) => `<tr><td>${etiqueta(c.capa)}</td><td class="num">${c.tablas}</td><td class="num">${c.filas}</td><td>${fechaHora(c.fecha)}</td></tr>`).join('');
  const kpi = d.kpi.map((k) => `<tr><td>${esc(k.periodo)}</td><td class="num">${k.sesiones_realizadas}</td><td class="num">${num(k.horas_dictadas)}</td>
      <td class="num">${k.estudiantes_atendidos}</td><td class="num">${num(k.pct_inasistencia)} %</td><td class="num">${num(k.calificacion_promedio, 2)}</td><td class="num">${k.tutores_activos}</td></tr>`).join('');
  const porMateria = {};
  d.calificacion.forEach((c) => { (porMateria[c.sigla] = porMateria[c.sigla] || []).push(c); });
  const calif = Object.entries(porMateria).map(([s, l]) => `<tr><td><b>${esc(s)}</b></td>${[0, 1, 2].map((i) => `<td>${l[i] ? `${esc(l[i].tutor)} <b>${num(l[i].calificacion, 2)}</b> <span class="nota">(${l[i].valoraciones})</span>` : ''}</td>`).join('')}</tr>`).join('');
  const ocupacion = d.ocupacion.filter((o) => o.periodo === ult.periodo);
  return `<div class="encabezado"><div class="cabecera-tarjeta"><div><h1>Datawarehouse</h1><p class="subtitulo">Arquitectura medallón: bronce → plata → oro (lo que usa Power BI)</p></div>
      <div class="botones" style="margin:0"><button class="btn grande" data-accion="etl" data-mongo="0">Ejecutar ETL</button>
        <button class="btn grande contorno" data-accion="etl" data-mongo="1">ETL + búsquedas de MongoDB</button></div></div></div>
    <div class="fila-tarjetas">
      <div class="tarjeta"><div class="dato-grande">${ult.sesiones_realizadas ?? '—'}</div><div class="dato-etiqueta">Sesiones realizadas ${esc(ult.periodo || '')}</div></div>
      <div class="tarjeta"><div class="dato-grande">${num(ult.horas_dictadas)}</div><div class="dato-etiqueta">Horas dictadas</div></div>
      <div class="tarjeta"><div class="dato-grande">${num(ult.calificacion_promedio, 2)}</div><div class="dato-etiqueta">Calificación promedio</div></div>
      <div class="tarjeta"><div class="dato-grande">${num(ult.pct_inasistencia)} %</div><div class="dato-etiqueta">Inasistencia</div></div>
    </div>
    <div class="tarjeta tabla-scroll"><h3>Indicadores por semestre (oro.v_pbi_kpi_periodo)</h3><table><thead><tr><th>Periodo</th><th class="num">Sesiones</th><th class="num">Horas</th><th class="num">Estudiantes</th><th class="num">Inasistencia</th><th class="num">Calificación</th><th class="num">Tutores</th></tr></thead><tbody>${kpi}</tbody></table></div>
    <div class="dos-col" style="margin-bottom:14px">
      <div class="tarjeta"><h3>Horas dictadas por materia</h3>${barras(d.demanda.slice().sort((a, b) => b.horas_dictadas - a.horas_dictadas).slice(0, 10), (x) => x.sigla, (x) => Number(x.horas_dictadas), (x) => `${num(x.horas_dictadas, 0)} h`)}</div>
      <div class="tarjeta"><h3>Ocupación de aulas ${esc(ult.periodo || '')}</h3>${barras(ocupacion, (x) => x.aula, (x) => Number(x.porcentaje_ocupacion), (x) => `${num(x.porcentaje_ocupacion)} %`, 'dorado')}
        <p class="nota">Horas usadas sobre las horas libres que dio el Centro de Cómputo.</p></div>
    </div>
    <div class="tarjeta tabla-scroll"><h3>Mejores tutores por materia (oro.v_pbi_calificacion_tutor_materia, mínimo 3 valoraciones)</h3>
      <table><thead><tr><th>Materia</th><th>1.º</th><th>2.º</th><th>3.º</th></tr></thead><tbody>${calif}</tbody></table></div>
    <div class="tarjeta"><h3>Demanda insatisfecha (MongoDB + PostgreSQL)</h3>
      ${d.insatisfecha.length ? barras(d.insatisfecha.slice().sort((a, b) => b.pct_sin_tutor - a.pct_sin_tutor).slice(0, 10), (x) => x.sigla, (x) => Number(x.pct_sin_tutor), (x) => `${num(x.pct_sin_tutor, 0)} %`, 'rojo')
        + '<p class="nota">Porcentaje de búsquedas que no encontraron ningún tutor.</p>' : '<p class="nota">Sin búsquedas cargadas. Usa «ETL + búsquedas de MongoDB».</p>'}</div>
    <div class="dos-col">
      <div class="tarjeta tabla-scroll"><h3>Última carga (etl.log_carga)</h3><table><thead><tr><th>Capa</th><th class="num">Tablas</th><th class="num">Filas</th><th>Fecha</th></tr></thead><tbody>${capas}</tbody></table></div>
      <div class="tarjeta tabla-scroll"><h3>Control de calidad (plata.rechazo)</h3><table><thead><tr><th>Tabla</th><th>Regla</th><th>Acción</th><th class="num">N</th></tr></thead>
        <tbody>${d.rechazos.map((r) => `<tr><td>${esc(r.tabla)}</td><td>${esc(r.regla)}</td><td>${etiqueta(r.accion)}</td><td class="num">${r.n}</td></tr>`).join('') || '<tr><td colspan="4" class="vacio">Sin datos rechazados: todo llegó limpio.</td></tr>'}</tbody></table></div>
    </div>
    ${implementa('etl.sp_ejecutar_etl · bronce.mongo_busqueda (jsonb) · vistas oro.v_pbi_* que se conectan a Power BI')}`;
}

/* =========================================================
   GESTIÓN ACADÉMICA (administrador) [V008]
   ========================================================= */
async function vistaValidar() {
  const lista = await GET('/api/adm/habilitaciones');
  const filas = lista.map((h) => `<tr><td>${esc(h.tutor)}<div class="nota">${esc(h.carrera)} · ${h.semestre_actual}° sem</div></td><td>${esc(h.sigla)} · ${esc(h.materia)}</td>
      <td class="num"><b>${num(h.nota_final, 0)}</b></td><td>${fechaHora(h.fecha_solicitud)}</td><td class="acciones">
      <button class="btn chico exito" data-accion="validar" data-t="${h.id_tutor}" data-s="${esc(h.sigla)}" data-a="1">Aprobar</button>
      <button class="btn chico peligro" data-accion="validar" data-t="${h.id_tutor}" data-s="${esc(h.sigla)}" data-a="0">Rechazar</button></td></tr>`).join('')
    || '<tr><td colspan="5" class="vacio">No hay habilitaciones pendientes.</td></tr>';
  return `<div class="encabezado"><h1>Validar materias de tutores</h1><p class="subtitulo">Materias que los tutores pidieron dictar después de ser ascendidos</p></div>
    <div class="tarjeta tabla-scroll"><table><thead><tr><th>Tutor</th><th>Materia</th><th class="num">Nota</th><th>Solicitado</th><th></th></tr></thead><tbody>${filas}</tbody></table></div>
    ${implementa('v_habilitaciones_pendientes · sp_validar_habilitacion (queda en la bitácora)')}`;
}

async function vistaNotas() {
  const cat = await catalogos();
  const personas = estado.memoria.personas || (estado.memoria.personas = await GET('/api/personas'));
  const lista = await GET('/api/adm/notas');
  const filas = lista.map((n) => `<tr><td>${esc(n.estudiante)}<div class="nota">${esc(n.codigo_universitario)}</div></td><td>${esc(n.sigla)} · ${esc(n.materia)}</td>
      <td>${esc(n.periodo)}</td><td class="num"><b>${num(n.nota_final, 0)}</b></td><td>${n.habilita_tutoria ? etiqueta('APROBADO') : '<span class="nota">menos de 80</span>'}</td></tr>`).join('');
  return `<div class="encabezado"><h1>Cargar notas</h1><p class="subtitulo">Con 80 o más, el estudiante puede ser ascendido a tutor de esa materia</p></div>
    <div class="tarjeta"><form data-form="nota" class="rejilla" novalidate>
      <div class="campo"><label>Estudiante</label><select name="id_estudiante">${opciones(personas, '', (p) => p.id, (p) => p.nombre)}</select></div>
      <div class="campo"><label>Materia</label><select name="id_materia">${opciones(cat.materias, '', (m) => m.id_materia, (m) => `${m.sigla} · ${m.nombre}`)}</select></div>
      <div class="campo"><label>Periodo</label><select name="id_periodo">${opciones(cat.periodos, '', (p) => p.id_periodo, (p) => p.nombre)}</select></div>
      <div class="campo"><label>Nota final (0–100)</label><input type="number" name="nota" min="0" max="100" value="85"></div>
      <button class="btn grande" type="submit">Cargar nota</button></form></div>
    <div class="tarjeta tabla-scroll"><h3>Últimas notas cargadas</h3><table><thead><tr><th>Estudiante</th><th>Materia</th><th>Periodo</th><th class="num">Nota</th><th>Habilita tutoría</th></tr></thead><tbody>${filas}</tbody></table></div>
    ${implementa('sp_cargar_historial · historial_academico.habilita_tutoria (columna calculada nota ≥ 80)')}`;
}

const VISTAS = {
  'e-inicio': vistaEstInicio, 'e-buscar': vistaEstBuscar, 'e-solicitudes': vistaEstSolicitudes, 'e-sesiones': vistaEstSesiones,
  'e-grupales': vistaEstGrupales, 'e-confiabilidad': vistaEstConfiabilidad, 'e-ser-tutor': vistaSerTutor,
  't-inicio': vistaTutInicio, 't-horarios': vistaTutHorarios, 't-solicitudes': vistaTutSolicitudes, 't-sesiones': vistaTutSesiones, 't-materias': vistaSerTutor,
  'a-panel': vistaPanel, 'a-aulas': vistaAulas, 'a-usuarios': vistaUsuarios, 'a-reportes': vistaReportes, 'a-penalizaciones': vistaPenalizaciones,
  'a-conflictos': vistaConflictos, 'a-bitacora': vistaBitacora, 'a-dw': vistaDW,
  'a-notas': vistaNotas, 'a-validar': vistaValidar
};

/* =========================================================
   Sesión
   ========================================================= */
async function entrar(datos) {
  if (datos.token) { estado.token = datos.token; localStorage.setItem('tm_token', datos.token); }
  estado.usuario = datos.usuario;
  estado.memoria = {};
  await Promise.all([catalogos(), GET('/api/estado').then((c) => { estado.conexion = c; }), refrescarAvisos()]);
  ir(inicioPorRol());
}
function cerrarSesionLocal() {
  if (supabase) supabase.auth.signOut({ scope: 'local' }).catch(() => {});
  estado.usuario = null; estado.token = null; localStorage.removeItem('tm_token');
  estado.pantalla = 'login'; estado.modal = null; pintarModal(); mostrar();
}
// Web: Supabase Auth valida la contraseña y la API devuelve los datos del usuario.
// Sin internet: la API revisa la contraseña de la tabla usuario.
async function iniciarSesion(correo, contrasena) {
  correo = String(correo || '').trim().toLowerCase();
  if (!MODO_WEB) return entrar(await POST('/api/login', { correo, contrasena }));
  const { error } = await supabase.auth.signInWithPassword({ email: correo, password: String(contrasena || '') });
  if (error) throw traducirErrorAuth(error);
  try {
    await entrar({ usuario: await GET('/api/yo') });
  } catch (e) {
    await supabase.auth.signOut({ scope: 'local' }).catch(() => {});
    throw e;
  }
}
async function recargarUsuario() { estado.usuario = await GET('/api/yo'); }

/* =========================================================
   Formularios
   ========================================================= */
const FORMULARIOS = {
  async login(d) {
    estado.memoria.login = d;
    try { estado.memoria.errorLogin = ''; await iniciarSesion(d.correo, d.contrasena); }
    catch (e) { estado.memoria.errorLogin = e.message; mostrar(); }
  },
  async registro(d) {
    try {
      await POST('/api/registro', d);
      estado.memoria.errorRegistro = '';
      await iniciarSesion(d.correo, d.contrasena);
      aviso('Cuenta creada. ¡Bienvenido a TutorMatch!', 'exito');
    } catch (e) { estado.memoria.errorRegistro = e.message; mostrar(); }
  },
  async recuperar(d) {
    const m = (estado.memoria.recuperar = { correo: String(d.correo || '').trim().toLowerCase() });
    try {
      if (!/^[^@\s]+@ucb\.edu\.bo$/.test(m.correo)) throw new Error('Escribe tu correo institucional (@ucb.edu.bo).');
      const { error } = await supabase.auth.resetPasswordForEmail(m.correo, { redirectTo: `${URL_SITIO}/` });
      if (error) throw traducirErrorAuth(error);
      m.enviado = true;
    } catch (e) { m.error = e.message; }
    mostrar();
  },
  async 'nueva-clave'(d) {
    const m = (estado.memoria.nuevaClave = {});
    try {
      if (String(d.clave || '').length < 6) throw new Error('La contraseña debe tener al menos 6 caracteres.');
      if (d.clave !== d.repetir) throw new Error('Las dos contraseñas no son iguales.');
      const { error } = await supabase.auth.updateUser({ password: d.clave });
      if (error) throw traducirErrorAuth(error);
      await entrar({ usuario: await GET('/api/yo') });
      aviso('Contraseña cambiada. ¡Bienvenido de nuevo!', 'exito');
    } catch (e) { m.error = e.message; mostrar(); }
  },
  async 'cambiar-clave'(d) {
    await hacer(async () => {
      if (String(d.clave || '').length < 6) throw new Error('La contraseña debe tener al menos 6 caracteres.');
      if (d.clave !== d.repetir) throw new Error('Las dos contraseñas no son iguales.');
      const { error } = await supabase.auth.updateUser({ password: d.clave });
      if (error) throw traducirErrorAuth(error);
    }, 'Contraseña cambiada. La próxima vez entra con la nueva.');
  },
  async buscar(d) {
    const f = estado.memoria.buscar;
    Object.assign(f, d);
    try { f.resultado = await GET(`/api/est/buscar?materia=${d.materia}&dia=${d.dia}&franja=${d.franja}`); refrescarAvisos(); mostrar(); }
    catch (e) { aviso(e.message, 'error'); }
  },
  async solicitud(d, form) {
    const b = estado.memoria.buscar;
    const [h, m] = d.hora.split(':').map(Number);
    if (h * 60 + m + Number(d.duracion) > Number(form.dataset.fin)) {
      estado.modal.error = 'La tutoría se pasa del horario que publicó el tutor: reduce la duración o empieza antes.'; return pintarModal();
    }
    await hacer(() => POST('/api/est/solicitudes', {
      id_disponibilidad: Number(form.dataset.disp), id_materia: Number(b.materia), fecha_hora: `${d.fecha} ${d.hora}:00`,
      duracion: Number(d.duracion), tipo: d.tipo, tema: d.tema, id_busqueda: b.resultado.id_busqueda
    }).then(() => { estado.pantalla = 'e-solicitudes'; }), 'Solicitud enviada. El tutor tiene 48 horas para responder.');
  },
  async valorar(d, form) {
    await hacer(() => POST(`/api/est/sesiones/${form.dataset.id}/valorar`, d), 'Gracias por tu valoración.');
  },
  async 'cancelar-sesion'(d, form) {
    await hacer(async () => {
      const r = await POST(`/api/sesiones/${form.dataset.id}/cancelar`, d);
      if (r.penalizacion) aviso(`Se aplicó una penalización: ${r.penalizacion.nombre} (-${r.penalizacion.puntos}).`, 'error');
    }, 'Sesión cancelada.');
    await recargarUsuario().catch(() => {});
  },
  async reportar(d, form) {
    await hacer(() => POST('/api/reportes', { ...d, id_sesion: Number(form.dataset.id), id_denunciado: Number(form.dataset.denunciado) }), 'Reporte enviado a la administración.');
  },
  async horario(d) { await hacer(() => POST('/api/tut/horarios', d), 'Horario publicado.'); },
  async aceptar(d, form) { await hacer(() => POST(`/api/tut/solicitudes/${form.dataset.id}/responder`, { accion: 'aceptar', ...d }), 'Solicitud aceptada: la sesión quedó programada.'); },
  async rechazar(d, form) { await hacer(() => POST(`/api/tut/solicitudes/${form.dataset.id}/responder`, { accion: 'rechazar', ...d }), 'Solicitud rechazada.'); },
  async contrapropuesta(d, form) {
    await hacer(() => POST(`/api/tut/solicitudes/${form.dataset.id}/responder`, { accion: 'contrapropuesta', fecha_hora: d.fecha_hora.replace('T', ' ') + ':00' }), 'Se envió el nuevo horario al estudiante.');
  },
  async grupal(d) {
    if (!d.id_aula) { estado.modal.error = 'Elige un aula libre.'; return pintarModal(); }
    await hacer(() => POST('/api/tut/grupales', { ...d, inicio: d.inicio.replace('T', ' ') + ':00' }), 'Sesión grupal creada.');
  },
  async material(d, form) { await hacer(() => POST(`/api/materiales/${form.dataset.id}`, d), 'Material guardado en MongoDB.'); },
  async chat(d, form) {
    try { await POST(`/api/chat/${form.dataset.id}`, d); abrirChat(Number(form.dataset.id)); } catch (e) { aviso(e.message, 'error'); }
  },
  async 'horario-aula'(d) { await hacer(() => POST('/api/adm/horarios', { ...d, id_periodo: estado.memoria.aulas.periodo }), 'Horario libre registrado.'); },
  async aula(d) { await hacer(async () => { await POST('/api/adm/aulas', d); await catalogos(true); }, 'Aula creada.'); },
  async 'resolver-reporte'(d, form) { await hacer(() => POST(`/api/adm/reportes/${form.dataset.id}`, { ...d, penalizar: !!d.penalizar }), 'Reporte resuelto.'); },
  async penalizar(d) { await hacer(() => POST('/api/adm/penalizaciones', d), 'Penalización aplicada.'); },
  async anular(d, form) { await hacer(() => POST(`/api/adm/penalizaciones/${form.dataset.id}/anular`, d), 'Penalización anulada: se devolvieron los puntos.'); },
  async conflicto(d) { await hacer(() => POST('/api/adm/conflictos', d), 'Conflicto registrado.'); },
  async 'estado-usuario'(d, form) { await hacer(() => POST(`/api/adm/usuarios/${form.dataset.id}/estado`, { estado: form.dataset.e, motivo: d.motivo }), 'Estado actualizado.'); },
  async validar(d, form) {
    await hacer(() => POST('/api/adm/habilitaciones', { id_tutor: Number(form.dataset.t), sigla: form.dataset.s, aprobar: form.dataset.a === '1', observacion: d.observacion }), 'Habilitación registrada.');
  },
  async nota(d) { await hacer(() => POST('/api/adm/notas', d), 'Nota cargada.'); },
  async ascender(d, form) {
    const materias = [...form.querySelectorAll('input[name=materia]:checked')].map((c) => Number(c.value));
    await hacer(() => POST(`/api/adm/tutores/${form.dataset.id}/ascender`, { materias, biografia: d.biografia }), 'Estudiante ascendido a tutor.');
  },
  async degradar(d, form) { await hacer(() => POST(`/api/adm/tutores/${form.dataset.id}/degradar`, { motivo: d.motivo }), 'Tutor degradado: ahora es solo estudiante.'); }
};

/* =========================================================
   Acciones (clic)
   ========================================================= */
const botonesModal = (texto, clase = '') => `<div class="botones"><button class="btn grande ${clase}" type="submit">${texto}</button>
  <button class="btn contorno grande" type="button" data-accion="cerrar-modal">Cancelar</button></div>`;

async function abrirChat(id) {
  try {
    const c = await GET(`/api/chat/${id}`);
    if (!c.mongodb) return abrirModal('Chat', '<div class="aviso error">MongoDB no está conectado: el chat no está disponible.</div>');
    const s = c.solicitud;
    const yo = estado.usuario.id_usuario;
    abrirModal(`Chat · solicitud ${id} (${s.sigla})`, () => `<p class="nota">${esc(s.estudiante)} (estudiante) y ${esc(s.tutor)} (tutor)</p>
      <div class="chat" id="chat">${c.mensajes.map((m) => `<div class="burbuja${m.de === yo ? ' mia' : ''}">${esc(m.texto)}<small>${new Date(m.fecha).toLocaleString('es-BO', { dateStyle: 'short', timeStyle: 'short' })}${m.de === yo ? (m.leido ? ' · leído' : ' · enviado') : ''}</small></div>`).join('') || '<p class="nota">Aún no hay mensajes. Coordinen el tema o lo que deben llevar.</p>'}</div>
      <form data-form="chat" data-id="${id}" style="display:flex;gap:8px;margin-top:10px" novalidate>
        <input name="texto" placeholder="Escribe un mensaje…" autocomplete="off"><button class="btn grande" type="submit">Enviar</button></form>
      <p class="nota">Los mensajes se guardan embebidos en un documento de la colección <b>mensajes</b> (MongoDB).</p>`,
    (f) => { const ch = f.querySelector('#chat'); ch.scrollTop = ch.scrollHeight; f.querySelector('input[name=texto]').focus(); });
  } catch (e) { aviso(e.message, 'error'); }
}

async function abrirMateriales(id, esTutor) {
  try {
    const r = await GET(`/api/materiales/${id}`);
    if (!r.mongodb) return abrirModal('Material de la sesión', '<div class="aviso error">MongoDB no está conectado.</div>');
    const lista = r.lista.map((m) => `<div class="notif"><b>${esc(m.titulo)}</b> ${etiqueta(m.tipo)} <span class="nota">· ${m.descargas} descargas</span>
        <div class="nota">${m.etiquetas.map((e) => `#${esc(e)}`).join(' ')}</div>
        ${m.enlace ? `<div><a href="${esc(m.enlace)}" target="_blank" rel="noopener" data-accion="descarga" data-id="${m._id}">${esc(m.enlace)}</a></div>` : ''}
        ${m.archivo ? `<div><a data-accion="descarga" data-id="${m._id}">Descargar ${esc(m.archivo.nombre)}</a></div>` : ''}
        ${m.ejercicios ? `<ol style="margin:6px 0 0;padding-left:20px">${m.ejercicios.map((e) => `<li>${esc(e.enunciado)}</li>`).join('')}</ol>` : ''}</div>`).join('')
      || '<p class="nota">El tutor aún no compartió material.</p>';
    const form = esTutor ? `<h3 style="margin-top:16px">Compartir material</h3><form data-form="material" data-id="${id}" novalidate><div class="rejilla dos">
        <div class="campo"><label>Tipo</label><select name="tipo"><option value="ENLACE">Enlace</option><option value="EJERCICIOS">Guía de ejercicios</option><option value="PDF">PDF</option></select></div>
        <div class="campo"><label>Título</label><input name="titulo"></div>
        <div class="campo col-todo"><label>Enlace (si es enlace)</label><input name="enlace" placeholder="https://…"></div>
        <div class="campo col-todo"><label>Nombre del archivo (si es PDF)</label><input name="archivo" placeholder="resumen_limites.pdf"></div>
        <div class="campo col-todo"><label>Ejercicios, uno por línea (si es guía)</label><textarea name="ejercicios"></textarea></div>
        <div class="campo col-todo"><label>Etiquetas (separadas por coma)</label><input name="etiquetas" placeholder="limites, derivadas"></div></div>
        <p class="nota">Cada tipo exige sus propios campos: si falta, el validador $jsonSchema de MongoDB rechaza el documento.</p>
        ${botonesModal('Guardar material')}</form>` : '';
    abrirModal('Material de la sesión', () => lista + form);
  } catch (e) { aviso(e.message, 'error'); }
}

const ACCIONES = {
  ir: ({ p }) => ir(p),
  'ir-publico': ({ p }) => { estado.pantalla = p; mostrar(); },
  async salir() {
    if (supabase) await supabase.auth.signOut().catch(() => {});
    else await POST('/api/salir').catch(() => {});
    cerrarSesionLocal();
  },
  'cambiar-clave'() {
    abrirModal('Cambiar mi contraseña', `<form data-form="cambiar-clave" novalidate>
      <div class="campo"><label>Nueva contraseña (mínimo 6)</label><input type="password" name="clave" autocomplete="new-password"></div>
      <div class="campo"><label>Repite la contraseña</label><input type="password" name="repetir" autocomplete="new-password"></div>
      <div class="botones"><button class="btn" type="submit">Guardar</button>
        <button class="btn contorno" type="button" data-accion="cerrar-modal">Cancelar</button></div>
      ${implementa('Supabase Auth · updateUser')}</form>`);
  },
  'cerrar-modal': () => cerrarModal(),
  async notificaciones() {
    try {
      const n = await GET('/api/notificaciones');
      if (!n.mongodb) return abrirModal('Avisos', '<div class="aviso error">MongoDB no está conectado: no hay notificaciones.</div>');
      abrirModal('Avisos', () => (n.lista.map((x) => `<div class="notif${x.leida ? '' : ' nueva'}"><b>${esc(x.titulo)}</b> <span class="nota">· ${new Date(x.fecha).toLocaleString('es-BO')}</span>
        <div>${esc(x.mensaje)}</div></div>`).join('') || '<p class="nota">No tienes avisos.</p>') +
        '<p class="nota" style="margin-top:10px">Colección notificaciones (MongoDB): cada tipo guarda datos distintos y se borran solas a los 2 años (índice TTL).</p><div class="botones"><button class="btn" data-accion="cerrar-modal">Cerrar</button></div>');
      await POST('/api/notificaciones/leer'); estado.sinLeer = 0;
      const c = document.querySelector('.campana .cuenta'); if (c) c.remove();
    } catch (e) { aviso(e.message, 'error'); }
  },
  solicitar: ({ tutor, disp }) => modalSolicitud(Number(tutor), Number(disp)),
  chat: ({ id }) => abrirChat(Number(id)),
  'cancelar-solicitud': ({ id }) => hacer(() => POST(`/api/est/solicitudes/${id}/cancelar`), 'Solicitud cancelada.'),
  contra: ({ id, acepta }) => hacer(() => POST(`/api/est/solicitudes/${id}/contrapropuesta`, { acepta: acepta === '1' }),
    acepta === '1' ? 'Aceptaste el nuevo horario.' : 'Rechazaste el nuevo horario.'),
  valorar: ({ id, tutor }) => abrirModal(`Valorar a ${tutor}`, () => `<form data-form="valorar" data-id="${id}" novalidate>
      ${[['dominio_tema', 'Dominio del tema'], ['claridad', 'Claridad al explicar'], ['puntualidad', 'Puntualidad']].map(([k, t]) => `<div class="campo" style="margin-bottom:10px"><label>${t}</label>
        <select name="${k}">${opciones([5, 4, 3, 2, 1], 5, (x) => x, (x) => `${x} · ${'★'.repeat(x)}`)}</select></div>`).join('')}
      <div class="campo"><label>Comentario (opcional)</label><textarea name="comentario"></textarea></div>
      <p class="nota">La calificación del tutor es por materia: el promedio de los tres criterios.</p>${botonesModal('Enviar valoración')}</form>`),
  'cancelar-sesion': ({ id, inicio }) => {
    const horas = (new Date(inicio.replace(' ', 'T')) - new Date()) / 3600e3;
    abrirModal('Cancelar sesión', () => `<form data-form="cancelar-sesion" data-id="${id}" novalidate>
      ${horas < 2 ? '<div class="aviso error">Faltan menos de 2 horas: si no presentas una justificación aprobada, se aplicará una penalización.</div>' : `<p class="nota">Faltan ${Math.floor(horas)} horas: puedes cancelar sin penalización.</p>`}
      <div class="campo" style="margin-bottom:10px"><label>Motivo</label><input name="motivo" placeholder="Ej.: Tengo examen a esa hora"></div>
      <div class="campo"><label>Justificación</label><select name="justificacion"><option value="NINGUNA">Ninguna</option><option value="MEDICA">Médica</option><option value="FUERZA_MAYOR">Fuerza mayor</option></select></div>
      ${botonesModal('Cancelar sesión', 'peligro')}</form>`);
  },
  reportar: ({ id, denunciado, nombre }) => abrirModal(`Reportar a ${nombre}`, () => `<form data-form="reportar" data-id="${id}" data-denunciado="${denunciado}" novalidate>
      <div class="campo" style="margin-bottom:10px"><label>Motivo</label><select name="motivo">${opciones(['INASISTENCIA', 'CONDUCTA', 'CONTENIDO_INCORRECTO', 'OTRO'], 'INASISTENCIA', (x) => x, (x) => x.replace('_', ' ').toLowerCase())}</select></div>
      <div class="campo"><label>¿Qué pasó?</label><textarea name="descripcion"></textarea></div>${botonesModal('Enviar reporte', 'peligro')}</form>`),
  materiales: ({ id, tutor }) => abrirMateriales(Number(id), tutor === '1'),
  descarga: ({ id }) => { POST(`/api/materiales/descarga/${id}`).catch(() => {}); aviso('Descarga registrada ($inc en MongoDB).'); },
  inscribir: ({ id }) => hacer(() => POST(`/api/est/grupales/${id}/inscribir`), 'Te inscribiste en la sesión grupal.'),
  habilitacion: ({ id }) => hacer(() => POST('/api/tut/habilitacion', { id_materia: Number(id) }), 'Solicitud enviada: el administrador la valida.'),
  'retirar-horario': ({ id }) => hacer(() => POST(`/api/tut/horarios/${id}/retirar`), 'Horario retirado.'),
  aceptar: ({ id, inicio, dur, tipo }) => modalAceptar(id, inicio, dur, tipo),
  rechazar: ({ id }) => abrirModal(`Rechazar solicitud ${id}`, () => `<form data-form="rechazar" data-id="${id}" novalidate>
      <div class="campo"><label>Motivo (lo verá el estudiante)</label><input name="motivo" placeholder="Ej.: Ese día tengo examen"></div>${botonesModal('Rechazar', 'peligro')}</form>`),
  contrapropuesta: ({ id }) => {
    const d = new Date(); d.setDate(d.getDate() + 2);
    abrirModal(`Proponer otro horario · solicitud ${id}`, () => `<form data-form="contrapropuesta" data-id="${id}" novalidate>
      <div class="campo"><label>Nueva fecha y hora</label><input type="datetime-local" name="fecha_hora" value="${fechaLocal(d)}T15:00"></div>
      <p class="nota">El estudiante decide si acepta. Debe ser de lunes a sábado entre 07:00 y 21:00.</p>${botonesModal('Enviar propuesta')}</form>`);
  },
  asistencia: ({ id, est, asistio }) => hacer(() => POST(`/api/tut/sesiones/${id}/asistencia`, { id_estudiante: Number(est), asistio: asistio === '1' }),
    asistio === '1' ? 'Asistencia registrada.' : 'Inasistencia registrada: se aplicó la penalización al estudiante.'),
  finalizar: ({ id }) => hacer(() => POST(`/api/tut/sesiones/${id}/finalizar`), 'Sesión finalizada: se sumaron tus horas.'),
  'nueva-grupal': () => modalGrupal(),
  'habilitar-aula': ({ id, v }) => hacer(() => POST(`/api/adm/aulas/${id}/habilitar`, { habilitada: v === '1' }), 'Aula actualizada.'),
  'estado-usuario': ({ id, e }) => abrirModal(e === 'ACTIVO' ? 'Reactivar cuenta' : 'Suspender cuenta', () => `<form data-form="estado-usuario" data-id="${id}" data-e="${e}" novalidate>
      <div class="campo"><label>Motivo (queda en la bitácora)</label><input name="motivo"></div>${botonesModal(e === 'ACTIVO' ? 'Reactivar' : 'Suspender', e === 'ACTIVO' ? 'exito' : 'peligro')}</form>`),
  ascender: async ({ id }) => {
    const c = await GET(`/api/adm/candidato/${id}`);
    const e = c.estudiante;
    const okSem = e.semestre_actual >= 3 && e.semestre_actual <= 9;
    const lista = c.materias.map((m) => `<label class="check"><input type="checkbox" name="materia" value="${m.id_materia}" ${m.estado === 'RECHAZADO' ? 'disabled' : 'checked'}>
        ${esc(m.sigla)} · ${esc(m.nombre)} — nota <b>${num(m.nota, 0)}</b> ${m.estado ? etiqueta(m.estado) : ''}</label>`).join('');
    abrirModal(`Ascender a tutor: ${e.nombre_completo}`, () => `<form data-form="ascender" data-id="${id}" novalidate>
      <p class="nota">${esc(e.carrera)} · ${e.semestre_actual}° semestre${e.estado_tutor === 'INACTIVO' ? ' · ya fue tutor (se reactiva con su historial)' : ''}</p>
      ${okSem ? '' : '<div class="aviso dorado">Solo se puede ser tutor de 3° a 9° semestre: la base de datos lo va a rechazar.</div>'}
      <div class="campo" style="margin-bottom:10px"><label>Materias que podrá dictar (nota ≥ 80)</label>
        ${lista || '<div class="aviso dorado">No tiene ninguna materia con 80 o más. Primero cargue sus notas en «Cargar notas».</div>'}</div>
      <div class="campo"><label>Presentación del tutor (opcional)</label><textarea name="biografia" placeholder="Ej.: Explica con ejercicios de examen…"></textarea></div>
      ${botonesModal('Ascender a tutor', 'exito')}</form>`);
  },
  degradar: ({ id, n }) => abrirModal(`Degradar tutor: ${n}`, () => `<form data-form="degradar" data-id="${id}" novalidate>
      <p>Deja de ser tutor y queda solo como estudiante. Se retiran sus horarios libres y se rechazan sus solicitudes pendientes.
        Sus sesiones, valoraciones y horas <b>no se borran</b>. Si tiene sesiones programadas, no se puede degradar.</p>
      <div class="campo"><label>Motivo (queda en la bitácora)</label><input name="motivo" placeholder="Ej.: Bajo rendimiento, pidió dejar de ser tutor…"></div>
      ${botonesModal('Degradar', 'peligro')}</form>`),
  'estado-tutor': ({ id, e }) => hacer(() => POST(`/api/adm/tutores/${id}/estado`, { estado: e }), 'Estado del tutor actualizado.'),
  'resolver-reporte': ({ id }) => abrirModal(`Resolver reporte ${id}`, () => `<form data-form="resolver-reporte" data-id="${id}" novalidate>
      <div class="campo" style="margin-bottom:10px"><label>Decisión</label><select name="estado"><option value="RESUELTO">Resuelto (procede)</option><option value="DESCARTADO">Descartado</option><option value="EN_REVISION">En revisión</option></select></div>
      <div class="campo" style="margin-bottom:10px"><label>Resolución</label><textarea name="resolucion"></textarea></div>
      <label class="check"><input type="checkbox" name="penalizar" value="1"> Penalizar al denunciado</label>${botonesModal('Guardar')}</form>`),
  justificacion: ({ id, a }) => hacer(() => POST(`/api/adm/justificaciones/${id}`, { aprobar: a === '1' }), a === '1' ? 'Justificación aprobada: se anuló la penalización.' : 'Justificación rechazada.'),
  anular: ({ id }) => abrirModal('Anular penalización', () => `<form data-form="anular" data-id="${id}" novalidate>
      <div class="campo"><label>Motivo de la anulación</label><input name="motivo"></div>${botonesModal('Anular')}</form>`),
  levantar: ({ e, t }) => hacer(() => POST('/api/adm/conflictos/levantar', { id_estudiante: Number(e), id_tutor: Number(t) }), 'Conflicto levantado.'),
  validar: ({ t, s, a }) => abrirModal(a === '1' ? 'Aprobar habilitación' : 'Rechazar habilitación', () => `<form data-form="validar" data-t="${t}" data-s="${s}" data-a="${a}" novalidate>
      <div class="campo"><label>Observación</label><input name="observacion"></div>${botonesModal(a === '1' ? 'Aprobar' : 'Rechazar', a === '1' ? 'exito' : 'peligro')}</form>`),
  async etl({ mongo }) {
    aviso('Ejecutando el ETL…');
    try {
      const r = await POST('/api/adm/dw/etl', { con_mongo: mongo === '1' });
      aviso(r.busquedas_cargadas !== null ? `ETL terminado con ${r.busquedas_cargadas} búsquedas de MongoDB.` : 'ETL terminado: bronce, plata y oro actualizados.', 'exito');
      mostrar();
    } catch (e) { aviso(e.message, 'error'); }
  }
};

/* ---------------------------------------------------------
   Eventos
   --------------------------------------------------------- */
document.addEventListener('click', (ev) => {
  const el = ev.target.closest('[data-accion]');
  if (ev.target.id === 'fondo-modal') return cerrarModal();
  if (!el) return;
  const fn = ACCIONES[el.dataset.accion];
  if (!fn) return;
  if (!(el.tagName === 'A' && el.getAttribute('href'))) ev.preventDefault();
  fn(el.dataset);
});
document.addEventListener('submit', (ev) => {
  const form = ev.target.closest('form[data-form]');
  if (!form) return;
  ev.preventDefault();
  const fn = FORMULARIOS[form.dataset.form];
  const boton = form.querySelector('button[type=submit]');
  if (boton) boton.disabled = true;
  Promise.resolve(fn(Object.fromEntries(new FormData(form)), form)).finally(() => { if (boton && boton.isConnected) boton.disabled = false; });
});
document.addEventListener('change', (ev) => {
  const c = ev.target.dataset.cambio;
  if (c === 'periodo-aulas') { estado.memoria.aulas.periodo = Number(ev.target.value); mostrar(); }
  if (c === 'filtro-usuarios') { estado.memoria.usuarios.filtro = ev.target.value; mostrar(); }
  if (c === 'buscar-aulas') buscarAulasGrupal();
});
let pausaBusqueda;
document.addEventListener('input', (ev) => {
  if (ev.target.dataset.entrada === 'buscar-usuarios') {
    clearTimeout(pausaBusqueda);
    pausaBusqueda = setTimeout(async () => {
      estado.memoria.usuarios.texto = ev.target.value;
      await mostrar();
      const i = document.querySelector('[data-entrada="buscar-usuarios"]');
      if (i) { i.focus(); i.setSelectionRange(i.value.length, i.value.length); }
    }, 350);
  }
});
document.addEventListener('keydown', (ev) => { if (ev.key === 'Escape' && estado.modal) cerrarModal(); });

/* ---------------------------------------------------------
   Arranque
   --------------------------------------------------------- */
(async () => {
  if (supabase) {
    // El enlace del correo "olvidé mi contraseña" abre una sesión de recuperación
    supabase.auth.onAuthStateChange((evento) => {
      if (evento === 'PASSWORD_RECOVERY') { estado.usuario = null; estado.pantalla = 'nueva-clave'; mostrar(); }
      if (evento === 'SIGNED_OUT' && estado.usuario) { estado.usuario = null; estado.pantalla = 'login'; mostrar(); }
    });
  }
  const haySesion = MODO_WEB ? Boolean(await tokenSupabase()) : Boolean(estado.token);
  if (MODO_WEB && ENLACE_RECUPERACION && haySesion) {
    estado.pantalla = 'nueva-clave';
  } else if (haySesion) {
    try {
      estado.usuario = await GET('/api/yo');
      await Promise.all([catalogos(), GET('/api/estado').then((c) => { estado.conexion = c; }), refrescarAvisos()]);
      estado.pantalla = inicioPorRol();
    } catch (e) {
      estado.token = null; localStorage.removeItem('tm_token'); estado.usuario = null;
      if (supabase) await supabase.auth.signOut({ scope: 'local' }).catch(() => {});
      estado.memoria.errorLogin = e.message;
    }
  }
  mostrar();
  setInterval(async () => { if (estado.usuario) { const antes = estado.sinLeer; await refrescarAvisos(); if (estado.sinLeer !== antes) { const c = document.querySelector('.campana'); if (c) c.innerHTML = `Avisos${estado.sinLeer ? `<span class="cuenta">${estado.sinLeer}</span>` : ''}`; } } }, 30000);
})();
})();

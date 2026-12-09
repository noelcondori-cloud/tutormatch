# Guía de configuración paso a paso: TutorMatch en la web

TutorMatch queda publicado en internet con:

| Servicio | Para qué | Costo |
|---|---|---|
| **Supabase** | Base PostgreSQL (tablas, triggers, procedimientos, DW), inicio de sesión (Auth), la API (Edge Function) y tareas cada 5 min (pg_cron) | Gratis |
| **MongoDB Atlas** | Las 4 colecciones (búsquedas, chat, avisos, material) | Gratis (M0) |
| **GitHub Pages** | La página web | Gratis |

Es la misma forma de trabajo que **teatro-ucb**: un archivo `.env` con las claves, comandos `npm` y GitHub Actions para publicar. Cada paso termina con **✅ Listo cuando…** para saber que salió bien. Todo se escribe en la **terminal de VS Code** (Windows).

> 🔒 **Nunca** pegues contraseñas ni claves secretas en el chat, en capturas o en GitHub. Solo van en el archivo `.env` (que no se sube) y en los paneles de Supabase y Atlas.

---

## 0. Abrir el proyecto en VS Code

1. Descomprime el ZIP en `C:\TutorMatch` (sin espacios ni tildes en la ruta).
2. VS Code → *Archivo → Abrir carpeta…* → `C:\TutorMatch`.
3. *Terminal → Nueva terminal*.

✅ **Listo cuando** la terminal muestra `PS C:\TutorMatch>`.

---

## 1. Instalar los programas

| Programa | Para qué | Cómo |
|---|---|---|
| **Node.js 22 LTS** | Comandos `npm` | Ya lo tienes (`node --version` → v22…) |
| **Git** | Subir el proyecto a GitHub | git-scm.com → *Download for Windows* → siguiente, siguiente |
| **mongosh** (MongoDB Shell) | Cargar las colecciones en Atlas | mongodb.com/try/download/shell → *Windows x64 (msi)* |
| PostgreSQL 16 | Solo para el plan B sin internet (paso 9) | Ya lo tienes |

Cierra y vuelve a abrir VS Code. Después instala las librerías del proyecto:

```bash
npm install
```

✅ **Listo cuando** `npm install` termina sin errores en rojo y `mongosh --version` muestra un número.

---

## 2. Crear el proyecto en Supabase

1. Entra a **supabase.com** → *Start your project* → entra con tu cuenta de **GitHub** (la misma de teatro-ucb).
2. *New project*:
   - **Name:** `tutormatch`
   - **Database Password:** inventa una **solo con letras y números** (sin `@ # / : %`) y anótala en un lugar seguro.
   - **Region:** *South America (São Paulo)*.
3. Espera 1 a 2 minutos a que el proyecto termine de crearse.
4. Copia el archivo `.env.example` y renombra la copia a **`.env`** (en VS Code: clic derecho → *Copiar* / *Pegar* → *Cambiar nombre*).
5. En Supabase, botón **Connect** (arriba) → pestaña **App Frameworks** (o *Project Settings → API Keys*). Copia en el `.env`:
   - `VITE_SUPABASE_URL` = la *Project URL* (`https://xxxx.supabase.co`)
   - `VITE_SUPABASE_PUBLISHABLE_KEY` = la clave **publishable** (`sb_publishable_…`) o la *anon public*.

✅ **Listo cuando** el `.env` tiene esas dos líneas con tus datos.

---

## 3. Crear la base de datos (un solo script)

1. En Supabase → **SQL Editor** → **New query**.
2. En VS Code abre `supabase/schema.sql`, selecciona todo (**Ctrl + A**), copia (**Ctrl + C**) y pégalo en el SQL Editor.
3. Pulsa **RUN** (o **Ctrl + Enter**). Tarda unos segundos. Si pregunta por «operaciones destructivas», confirma: el script borra y crea de nuevo lo de TutorMatch.
4. Compruébalo en el panel de Supabase:
   - **Table Editor** → arriba a la izquierda cambia el esquema `public` por **`tutormatch`**: aparecen las 28 tablas.
   - **Integrations → Cron** (o *Database → Cron Jobs*): aparece **`tutormatch_tareas`** cada 5 minutos.

**Además (para la API en el paso 5):** botón **Connect** → pestaña **Connection String** → **Session pooler** (no *Direct*) → copia la URI en `DATABASE_URL` del `.env` y cambia `[YOUR-PASSWORD]` por la contraseña del paso 2 (sin corchetes).

> Si el SQL Editor no acepta el archivo por su tamaño, con `DATABASE_URL` ya puesta ejecuta `npm run bd` en la terminal: hace lo mismo (pide escribir **SI**).

5. **Crea la cuenta del administrador** (el compañero que hará de administrador). En el SQL Editor, *New query*, cambia los datos y pulsa **RUN**:

```sql
CALL tutormatch.sp_crear_administrador(
  'nombre.apellido@ucb.edu.bo',   -- su correo institucional
  'Nombres', 'Apellido',
  'ADM-001',                      -- un codigo cualquiera (hasta 15 letras o numeros)
  'ClaveInicial1'                 -- su contrasena inicial (minimo 6)
);
```

   Debe decir `Administrador creado: …`. La primera vez que entre a la página, que cambie la contraseña con **Mi contraseña** (arriba a la derecha).

> ⚠️ Volver a ejecutar `schema.sql` **borra todas las cuentas** del equipo: tendrán que registrarse otra vez y habrá que repetir el punto 5.

✅ **Listo cuando** ves las tablas de `tutormatch` y la cuenta del administrador en **Authentication → Users**.

---

## 4. MongoDB Atlas

1. Entra a **mongodb.com/cloud/atlas/register** (puedes usar tu cuenta de Google).
2. *Create a cluster* → **M0 (Free)** → proveedor **AWS**, región **São Paulo (sa-east-1)** → nombre `Cluster0` → *Create*.
3. Te pide crear un **usuario de la base**: usuario `tutormatch` y una contraseña **solo con letras y números**. Anótala.
4. **Network Access** → *Add IP Address* → **Allow access from anywhere** (`0.0.0.0/0`) → *Confirm*. Es necesario porque la API de Supabase no tiene una IP fija.
5. *Database → Connect → Drivers* → copia la cadena `mongodb+srv://…`.
6. Pégala en `MONGODB_URI` del `.env` y cambia `<db_password>` por la contraseña del punto 3.
7. Carga las colecciones y los datos:

```bash
npm run mongo
```

✅ **Listo cuando** termina con `Listo: 01_colecciones_tutormatch.js + 02_datos_tutormatch.js` y en Atlas → *Browse Collections* aparece la base **`tutormatch`** con `busquedas`, `mensajes`, `notificaciones` y `materiales_sesion`.

---

## 5. Subir la API a Supabase (Edge Function)

La API son las mismas rutas `/api/...` de siempre (`supabase/functions/_shared/app.js`). Se sube con la CLI de Supabase, que ya vino con `npm install`.

1. Autoriza la CLI (se hace **una sola vez**; abre el navegador y pulsas *Authorize*):

```bash
npm run supabase:login
```

2. Sube los secretos de la API (la conexión `DATABASE_URL` y `MONGODB_URI` de tu `.env`):

```bash
npm run funcion:secretos
```

3. Despliega la función:

```bash
npm run funcion:desplegar
```

4. Pruébala: abre en el navegador `https://xxxx.supabase.co/functions/v1/api/estado` (con tu Project URL).

✅ **Listo cuando** esa dirección muestra `{"postgres":true,"mongodb":true,"datawarehouse":true,"modo_auth":"supabase"}`. Si `mongodb` sale `false`, mira `mongodb_error` en esa misma respuesta (casi siempre es el punto 4 del paso 4).

---

## 6. Probar la página en tu compu

```bash
npm run dev
```

Se abre **http://localhost:5173**. No hay cuentas de prueba: cada uno entra con la suya.

| Quién | Cómo se crea su cuenta | Qué hace en la demo |
|---|---|---|
| **Compañero A** · Administrador | En el SQL Editor de Supabase con `CALL tutormatch.sp_crear_administrador(...)` (paso 3) | Carga notas, asciende y degrada tutores, aulas, bitácora, Datawarehouse |
| **Compañero B** · Estudiante de 3° a 9° semestre | En la página: **Crear cuenta de estudiante** | El administrador le carga una nota ≥ 80 y lo asciende a tutor |
| **Compañero C** · Estudiante | En la página: **Crear cuenta de estudiante** | Busca tutor y pide la tutoría |

Cada uno usa **su propio correo `@ucb.edu.bo`** y su propia contraseña. Un mismo correo no puede ser estudiante y administrador a la vez (regla de la base), así que el administrador usa un correo distinto al de los estudiantes.

1. B y C pulsan **Crear cuenta de estudiante** y se registran.
2. A entra con el correo y la contraseña del paso 3.

✅ **Listo cuando** C entra, va a **Buscar tutor**, elige *Álgebra Lineal* y salen tutores (los del historial). El menú de la izquierda debe decir **Supabase: conectado** y **MongoDB: conectado**.

> `npm run dev` usa la API de la nube (paso 5). Si quieres que la API corra en tu compu (por ejemplo para ver sus mensajes en la terminal), usa `npm run local` y entra a http://localhost:3000. Para el registro de cuentas nuevas en ese modo, pon en el `.env` la clave **secret** de Supabase en `SUPABASE_SERVICE_ROLE_KEY`.

---

## 7. Publicar la página en GitHub Pages

1. En GitHub → **New repository** → nombre `tutormatch` → **Public** → *Create repository* (sin README).
2. En la terminal de VS Code (cambia `TU-USUARIO`):

```bash
git init
```

```bash
git add .
```

```bash
git commit -m "TutorMatch con Supabase y MongoDB Atlas"
```

```bash
git branch -M main
```

```bash
git remote add origin https://github.com/TU-USUARIO/tutormatch.git
```

```bash
git push -u origin main
```

   El `.env` **no se sube** (está en `.gitignore`).

3. En el repositorio de GitHub:
   - **Settings → Pages → Source:** *GitHub Actions*.
   - **Settings → Secrets and variables → Actions → pestaña Variables → New repository variable**: crea `VITE_SUPABASE_URL` y `VITE_SUPABASE_PUBLISHABLE_KEY` con los mismos valores de tu `.env`.
   - **Actions** → *Publicar en GitHub Pages* → *Run workflow* (o vuelve a ejecutar el que falló antes de crear las variables).
4. En **Supabase → Authentication → URL Configuration**:
   - **Site URL:** `https://TU-USUARIO.github.io/tutormatch/`
   - **Redirect URLs:** agrega `https://TU-USUARIO.github.io/tutormatch/**` y `http://localhost:5173/**` (para «¿Olvidaste tu contraseña?»).

✅ **Listo cuando** `https://TU-USUARIO.github.io/tutormatch/` abre el login y puedes entrar como Administrador. Pon esa dirección en el README (tabla del inicio).

---

## 8. Conectar Power BI

**Opción A (Supabase):**
1. Supabase → **Project Settings → Database → SSL Configuration** → *Download certificate*. Doble clic en el archivo → *Instalar certificado* → *Equipo local* → *Colocar todos los certificados en el siguiente almacén* → **Entidades de certificación raíz de confianza**.
2. Power BI Desktop → *Obtener datos* → **Base de datos PostgreSQL**.
3. Servidor: el *host* de tu Session pooler con el puerto, por ejemplo `aws-0-sa-east-1.pooler.supabase.com:5432` · Base de datos: `postgres` · Modo: *Importar*.
4. Pestaña *Base de datos*: usuario `postgres.xxxx` (el de tu `DATABASE_URL`) y la contraseña de la base.
5. Esquema **`oro`** → marca las vistas **`v_pbi_*`** → *Cargar*.

**Opción B (sin certificado):** usa la base local del plan B (paso 9): servidor `localhost`, base `tutormatch`, usuario `postgres`. Tiene los mismos datos y vistas.

> Antes de actualizar Power BI, ejecuta el ETL desde el sistema (**Administrador → Datawarehouse → Ejecutar ETL**).

✅ **Listo cuando** las vistas `v_pbi_*` aparecen en el panel *Datos* de Power BI.

---

## 9. Plan B sin internet (por si falla la red en la defensa)

El mismo sistema, con el PostgreSQL y el MongoDB de tu compu.

1. En el `.env`, completa `LOCAL_DATABASE_URL` con la contraseña de tu PostgreSQL local.
2. Crea la base local con el mismo script (o pégalo en pgAdmin → Query Tool sobre la base `tutormatch`):

```bash
npm run bd -- --sin-internet
```

3. Carga MongoDB local (servicio *MongoDB Server* encendido):

```bash
npm run mongo -- --sin-internet
```

4. Enciende todo y entra a **http://localhost:3000**:

```bash
npm run local:sin-internet
```

✅ **Listo cuando** la terminal dice `Inicio de sesion: contrasenas de la tabla usuario (sin internet)` y entras. En la base local también hay que crear al administrador (pega el `CALL` del paso 3 en pgAdmin → Query Tool) y los estudiantes se registran en la página. En este modo no hay «Olvidé mi contraseña».

---

## 10. ¿Qué hace cada observación del docente?

| Código | Dónde verlo en el sistema | Dónde está en la base |
|---|---|---|
| C1 Sin pagos | No hay ningún precio en las pantallas; el tutor ve sus **créditos** | `parametro.HORAS_POR_CREDITO` |
| C2 Quién ve las notas | Solo el **Administrador** tiene «Cargar notas» y «Validar materias de tutores» | rol `ADMINISTRADOR`, `historial_academico` (el administrador absorbió el antiguo rol de encargado académico) |
| C3 Semestres | «Ascender a tutor» rechaza fuera de 3°–9°; la búsqueda rechaza desde Taller de Grado I | `fn_puede_recibir_tutoria`, `SEMESTRE_MIN/MAX_TUTOR` |
| C4 Penalizaciones con escala | Administrador → Penalizaciones; Estudiante → Mi confiabilidad | `tipo_penalizacion.gravedad` (1–5), `puntos = gravedad × 5` |
| C5 Calificación objetiva | Valorar con 3 criterios; panel del tutor por materia | tablas `valoracion` y `tutor_materia.calificacion_promedio` |
| C6 Otro horario | Tutor → Solicitudes → *Proponer otro horario* | `sp_proponer_otro_horario`, 48 h para responder |
| C7 Carga del tutor | Panel del tutor: barra de horas de la semana | `MAX_HORAS_SEMANA_TUTOR` = 10 |
| C8 Control del personal | Administrador → Bitácora (incluye ascensos y degradaciones) | `bitacora_admin` |
| C9 Aulas del Centro de Cómputo | Administrador → Aulas y horarios libres; al aceptar solo salen aulas libres | `horario_aula_libre`, `fn_aulas_libres`, `EXCLUDE` |
| C10 El tutor publica, el estudiante elige | Tutor → Mis horarios libres; Estudiante → Buscar tutor → botón de horario | `disponibilidad`, `solicitud_tutoria.id_disponibilidad` |

---

---

## 11. Problemas frecuentes

| Qué pasa | Solución |
|---|---|
| `Falta DATABASE_URL en el archivo .env` | No existe el `.env` o falta esa línea (pasos 2 y 3) |
| `La contrasena de la cadena de conexion (.env) no es correcta` | Revisa la contraseña dentro de `DATABASE_URL` (la del paso 2, sin corchetes) |
| `El usuario de la cadena de conexion no existe` / `Tenant or user not found` | Copia otra vez la URI de **Session pooler** tal cual: el usuario es `postgres.xxxx` |
| `npm run bd` tarda y dice *timeout* | Estás usando la conexión *Direct*: cambia a **Session pooler** |
| `npm` o `mongosh` «no se reconoce como un comando» | Instálalo (paso 1) y **cierra y vuelve a abrir VS Code** |
| `Missing script` | La terminal no está en la carpeta del proyecto: abre `C:\TutorMatch` en VS Code y una terminal nueva |
| `npm run mongo`: *bad auth* | Usuario o contraseña de Atlas equivocados en `MONGODB_URI` (paso 4, punto 3) |
| `npm run mongo` o la API: *timed out* con Atlas | Falta **Network Access → 0.0.0.0/0** (paso 4, punto 4) |
| `npm run funcion:desplegar`: *Access token not provided* | Falta `npm run supabase:login` (paso 5) |
| La página dice «La API de TutorMatch … no respondió. ¿Ya la desplegaste?» | Falta el paso 5, o la URL de `VITE_SUPABASE_URL` es de otro proyecto |
| El menú dice **MongoDB: sin conexión** | Abre `…/functions/v1/api/estado` y mira `mongodb_error`. Corrige el `.env` y repite `npm run funcion:secretos` |
| «Correo o contraseña incorrectos» | Revisa el correo. Si se volvió a ejecutar `schema.sql`, las cuentas se borraron: registrarse de nuevo |
| `duplicate key … uq_usuario_correo` al crear el administrador | Ese correo ya está registrado (por ejemplo, como estudiante). El administrador necesita otro correo |
| «Olvidé mi contraseña» no le llega a un compañero | En el plan gratis, Supabase solo envía correos a los miembros del proyecto: invítalo en *Organization → Team* |
| «Tu cuenta de Supabase no está registrada en TutorMatch» | Creaste el usuario a mano en el panel de Supabase. Las cuentas se crean con «Crear cuenta de estudiante» |
| El enlace de «Olvidé mi contraseña» abre `localhost:3000` | Falta el punto 4 del paso 7 (*URL Configuration*) |
| La página de GitHub Pages sale en blanco o sin estilos | Faltan las variables del punto 3 del paso 7; vuelve a ejecutar el workflow |
| Nada carga y Supabase dice *Project paused* | El plan gratis pausa tras 7 días sin uso: **Restore project** en el panel |
| «No hay aulas libres» al aceptar | La fecha cae después del **12/12/2026** (fin del periodo 2026-2) o el aula ya está ocupada |
| `Error 405` o «La página no está abierta desde el servidor de TutorMatch» | Abriste `index.html` con **Live Server** o con doble clic. Usa `npm run dev` |
| `El puerto 3000 ya esta en uso` | Ya hay otra terminal con `npm run local`: ciérrala con `Ctrl + C` |
| Quiero empezar de cero | volver a ejecutar `supabase/schema.sql` (o `npm run bd`) y luego `npm run mongo` |
| «Degradar»: «tiene sesiones programadas» | Primero se realizan o cancelan esas sesiones; luego se degrada |
| Ascendí a un estudiante y no ve el menú de tutor | Debe cerrar sesión y volver a entrar |

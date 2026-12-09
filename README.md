# 🎓 TutorMatch: tutorías entre pares UCB

**Sistema web de tutorías entre estudiantes** de la UCB, publicado en internet con **Supabase** (PostgreSQL, Auth y Edge Functions), **MongoDB Atlas** y **GitHub Pages**. El estudiante busca un tutor por materia, elige una de las horas libres que el tutor publicó y recibe la tutoría en persona, en un aula que el Centro de Cómputo dejó libre. Los tutores ganan créditos extracurriculares. La universidad mide todo en un Datawarehouse.

> Proyecto final · Base de Datos II (SIS-221) · Universidad Católica Boliviana «San Pablo», La Paz

| | |
|---|---|
| 🧑‍🏫 **Docente** | [nombre del docente] |
| 👥 **Equipo** | Noel Fernando Condori Quispe · [compañeros] |
| 🗓️ **Presentación** | Viernes 11 de diciembre de 2026 |
| 🌐 **Web** | `https://<usuario>.github.io/tutormatch/` (se completa al publicar, ver la guía, paso 7) |

Documentación adicional: **[Guía de configuración paso a paso](GUIA-CONFIGURACION.md)** · [Historias de usuario](docs/historias-usuario.md) · [Guía de la defensa](docs/defensa.md) · **[Acciones del sistema en cada momento](docs/acciones-del-sistema.md)**

---

## Contenido

1. [Correcciones del docente](#1-correcciones-del-docente)
2. [Requerimientos implementados](#2-requerimientos-implementados)
3. [Stack tecnológico](#3-stack-tecnológico)
4. [Arquitectura](#4-arquitectura)
5. [Las 4 etapas del proyecto](#5-las-4-etapas-del-proyecto)
6. [Pantallas y procedimientos](#6-pantallas-y-procedimientos)
7. [Persistencia: qué va en cada base](#7-persistencia-qué-va-en-cada-base)
8. [La base de datos: un solo script](#8-la-base-de-datos-un-solo-script)
9. [Instalación](#9-instalación)
10. [Retos y soluciones](#10-retos-y-soluciones)
11. [Limitaciones conocidas](#11-limitaciones-conocidas)

---

## 1. Correcciones del docente

| Código | Observación | Implementación |
|---|---|---|
| C1 | Quitar todo lo de pagos | Se eliminaron la tabla de pagos, las tarifas y la modalidad de cobro. El servicio es gratuito y el tutor gana **créditos** (1 cada 20 horas dictadas). |
| C2 | ¿Quién ve las notas? | Solo el **Administrador**: carga las notas y aprueba las materias de cada tutor. Los estudiantes no ven notas ajenas. |
| C3 | Límites de semestre | Tutor de **3° a 9°** semestre. Se recibe tutoría hasta antes de **Taller de Grado I**. |
| C4 | Penalizaciones con escala | `tipo_penalizacion` con gravedad 1 a 5 (5 puntos por nivel) y un historial que se puede anular. |
| C5 | Calificación objetiva | 3 criterios (dominio, claridad, puntualidad) y calificación **por materia**. |
| C6 | El tutor no puede a esa hora | El tutor puede proponer **otro horario** (contrapropuesta). |
| C7 | Carga del tutor | Límite de **10 horas por semana** (parámetro). |
| C8 | Control del personal | `bitacora_admin` registra cada acción del personal administrativo. |
| C9 | ¿Dónde se dan las tutorías? | El Centro de Cómputo envía un **PDF de aulas libres**. El administrador las registra y las tutorías solo se programan ahí. Todas son presenciales. |
| C10 | El sistema no debe imponer horarios | El tutor **publica** sus horas libres y el estudiante **elige** una. |
| R1 | Solo dos roles de ingreso | **Estudiante** y **Administrador**. Ser tutor no es otro ingreso: el administrador **asciende** a un estudiante a tutor y lo **degrada** . |
| D1–D9 | Datawarehouse | Medallón por esquemas, constelación de 6 hechos, 11 vistas para Power BI y búsquedas de MongoDB como segunda fuente. |

## 2. Requerimientos implementados

| RF | Módulo | Implementación |
|---|---|---|
| **RF-01** | Cuentas y roles | Registro solo con correo `@ucb.edu.bo` (`CHECK`). Dos roles de ingreso: **estudiante** y **administrador**. El rol tutor lo da y lo quita el administrador (ascender / degradar). Inicio de sesión, registro, **«olvidé mi contraseña»** y cambio de contraseña con **Supabase Auth** (contraseñas cifradas con bcrypt). |
| **RF-02** | Búsqueda de tutores | `fn_buscar_tutores` ordena por calificación **en la materia** y respeta el semestre, los conflictos de interés y el estado del tutor. |
| **RF-03** | Solicitudes | El estudiante elige un horario del tutor. El trigger valida 12 h de anticipación, 3 pendientes como máximo y las 10 h por semana. El tutor tiene 48 h para responder. |
| **RF-04** | Sesiones y aulas | Al aceptar, el tutor recibe solo las aulas libres (`fn_aulas_libres`). Las restricciones `EXCLUDE` impiden choques de aula y de tutor. |
| **RF-05** | Asistencia, valoración y créditos | El tutor marca la asistencia y cierra la sesión. El estudiante valora con 3 criterios. Las horas suman créditos. |
| **RF-06** | Confiabilidad | Índice de 100 puntos. Las faltas restan según su gravedad. Bajo 60, la cuenta se suspende sola. |
| **RF-07** | Administración | Aulas y horarios del PDF, usuarios, reportes, penalizaciones, justificaciones, conflictos de interés y bitácora. |
| **RF-08** | Ascenso de tutores y notas | El administrador carga notas, **asciende** a un estudiante de 3° a 9° a tutor eligiendo las materias con nota ≥ 80, y lo **degrada** (se rechazan sus solicitudes pendientes y se retiran sus horarios; no se puede si tiene sesiones programadas). Todo queda en la bitácora. |
| **RF-09** | Chat, avisos y material | En MongoDB: mensajes embebidos, notificaciones con TTL y material polimórfico. |
| **RF-10** | Datawarehouse | ETL bronce → plata → oro desde el sistema, indicadores, mejores tutores por materia, ocupación de aulas y demanda insatisfecha. |

## 3. Stack tecnológico

| Capa | Tecnología |
|---|---|
| Base transaccional | **PostgreSQL en Supabase**: 28 tablas en 3FN, ENUM, `CHECK`, `EXCLUDE` con `btree_gist`, columnas calculadas, 25 triggers, 46 procedimientos, 43 funciones (19 de ellas de trigger) y 13 vistas, todo creado con un solo script (`supabase/schema.sql`) |
| Autenticación | **Supabase Auth**: login, registro, recuperar y cambiar contraseña (`@supabase/supabase-js`) |
| API | **Supabase Edge Function** `api` (Deno + Hono, con `pg` y el driver oficial de `mongodb`). El mismo código corre en tu compu con Node.js |
| Tareas programadas | **pg_cron** en Supabase: cada 5 minutos vence las solicitudes sin respuesta (48 h) y cierra sesiones olvidadas |
| Base documental | **MongoDB Atlas**: 4 colecciones con validadores `$jsonSchema`, índices TTL y de texto |
| Datawarehouse | Esquemas `etl`, `bronce`, `plata` y `oro` en PostgreSQL, más 11 vistas `oro.v_pbi_*` |
| Interfaz | HTML, CSS y JavaScript (una sola página) compilados con **Vite** y publicados en **GitHub Pages** |
| Dashboard | **Power BI** conectado a las vistas `oro.v_pbi_*` de Supabase |

## 4. Arquitectura

```mermaid
flowchart LR
  UI[Página web<br/>GitHub Pages] -->|signIn / signUp| AUTH[Supabase Auth]
  UI -->|fetch /api + token| S[Edge Function api<br/>Deno + Hono]
  S -->|¿quién es?| AUTH
  S -->|CALL sp_* / SELECT fn_*| PG[(PostgreSQL Supabase<br/>esquema tutormatch)]
  SQL[supabase/schema.sql<br/>SQL Editor] -->|crea| PG
  CRON[pg_cron<br/>cada 5 min] -->|sp_tareas_programadas| PG
  S -->|insert / $push / $inc| MG[(MongoDB Atlas<br/>4 colecciones)]
  PG -->|etl.sp_ejecutar_etl| DW[(bronce → plata → oro)]
  MG -->|búsquedas jsonb| DW
  DW -->|vistas v_pbi_*| PBI[Power BI]
```

Cómo viaja una acción, por ejemplo «Aceptar solicitud»:
1. La página (en GitHub Pages) manda `POST /api/tut/solicitudes/15/responder` a la Edge Function, con el token de Supabase Auth.
2. La API pregunta a Supabase Auth de quién es el token, busca ese correo en `usuario` y revisa que tenga el rol TUTOR.
3. La API ejecuta `CALL sp_responder_solicitud(...)`. Los triggers y el `EXCLUDE` validan todo en PostgreSQL.
4. Si sale bien, la API guarda el aviso para el estudiante en MongoDB Atlas (`notificaciones`). Si un trigger rechaza, su mensaje vuelve tal cual a la pantalla.

Principios aplicados:
- **Las reglas viven en la base de datos.** El servidor no valida nada: llama a los procedimientos. Si un trigger rechaza algo, su mensaje llega tal cual a la pantalla. Así la regla funciona igual desde la web, desde pgAdmin o desde cualquier otro programa.
- **Cada base hace lo suyo.** PostgreSQL guarda lo que tiene reglas y transacciones. MongoDB guarda lo flexible y lo que se escribe mucho. Los documentos guardan los ids de PostgreSQL para cruzar las dos bases.
- **MongoDB es opcional en tiempo de ejecución.** Si no responde, el sistema sigue funcionando sin chat, avisos ni búsquedas.
- **La página nunca toca las tablas.** Los roles públicos de Supabase (`anon`, `authenticated`) no tienen permisos sobre `tutormatch` (`REVOKE` en el script). Todo pasa por la API, que llama a los procedimientos.
- **Un solo código, tres formas de correrlo:** en la nube (Edge Function), en tu compu contra Supabase (`npm run local`) y sin internet contra tu PostgreSQL (`npm run local:sin-internet`), por si falla la red el día de la defensa.

```
TutorMatch/
├── README.md · GUIA-CONFIGURACION.md
├── package.json                    comandos npm (bd, mongo, local, funcion:desplegar…)
├── .env.example                    plantilla del .env (claves de Supabase y MongoDB Atlas)
├── index.html · vite.config.js     la página (Vite)
├── src/
│   ├── main.js                     pantallas y acciones
│   ├── estilos.css
│   ├── config/env.js               variables VITE_
│   └── services/supabase.js        cliente de Supabase Auth
├── supabase/
│   ├── schema.sql                  TODA la base: pegar en SQL Editor → RUN
│   ├── config.toml                 configuración de la CLI de Supabase
│   └── functions/
│       ├── api/index.ts            Edge Function "api" (Deno)
│       └── _shared/app.js          la API: rutas /api/... (la misma en Node)
├── scripts/
│   ├── bd.js                       ejecuta supabase/schema.sql (npm run bd)
│   ├── mongo.js                    carga las colecciones en MongoDB Atlas (mongosh)
│   ├── funcion.js                  sube los secretos y despliega la Edge Function
│   └── api-local.js                la API + la página en tu compu (npm run local)
├── base_de_datos/mongodb/          colecciones, datos y consultas (.js)
├── .github/workflows/deploy.yml    publica la página en GitHub Pages
├── proyecto_por_etapas/            entregables de las etapas 1 a 4 (con diagramas)
└── docs/                           historias de usuario, acciones y guía de la defensa
```

## 5. Las 4 etapas del proyecto

| Etapa | Entregable | Dónde |
|---|---|---|
| 1 · Modelo ER | Esquema en 3FN con las 10 correcciones y diagrama ER | `proyecto_por_etapas/etapa1_modelo_ER/` |
| 2 · Procedimientos y funciones | Triggers, procedimientos, vistas y 100 pruebas automáticas | `proyecto_por_etapas/etapa2_procedimientos_funciones/` |
| 3 · Datawarehouse | Datos históricos (4 semestres), medallón, modelo estrella y control de calidad | `proyecto_por_etapas/etapa3_datawarehouse/` |
| 4 · NoSQL | Colecciones con validadores, datos, 11 consultas y carga al DW | `proyecto_por_etapas/etapa4_nosql_mongodb/` |

## 6. Pantallas y procedimientos

Hay **dos roles de ingreso**. El menú «Como tutor» solo aparece al estudiante que el administrador ascendió.

| Rol | Pantallas |
|---|---|
| Estudiante | Inicio · Buscar tutor · Mis solicitudes (con chat) · Mis sesiones (valorar, cancelar, reportar, material) · Sesiones grupales · Mi confiabilidad · ¿Cómo ser tutor? |
| Estudiante ascendido a tutor (menú extra) | Panel del tutor (10 h, créditos, calificación por materia) · Horarios libres · Solicitudes recibidas · Mis tutorías (asistencia, cierre, grupales, material) · Mis materias |
| Administrador | Panel · Aulas y horarios libres · **Usuarios y tutores (ascender / degradar)** · Reportes · Penalizaciones · Conflictos · Bitácora · Datawarehouse · Cargar notas · Validar materias de tutores |

Cada pantalla tiene una etiqueta gris que nombra lo que usa:

| Pantalla | PostgreSQL | MongoDB |
|---|---|---|
| Crear cuenta | `sp_registrar_estudiante`, trigger de rol, `CHECK` de correo | – |
| Buscar tutor | `fn_buscar_tutores`, `fn_puede_recibir_tutoria` | `busquedas.insertOne` |
| Solicitar | `sp_crear_solicitud` + `tg_solicitud_validar` | `notificaciones`, `busquedas.updateOne` |
| Responder solicitud | `sp_responder_solicitud`, `sp_proponer_otro_horario`, `fn_aulas_libres` | `notificaciones` |
| Contrapropuesta | `sp_responder_contrapropuesta` | `notificaciones` |
| Asistencia y cierre | `sp_marcar_asistencia`, `sp_finalizar_sesion` | `notificaciones` (valorar) |
| Valorar | `sp_valorar_sesion` + `tg_valoracion_promedio` | – |
| Cancelar | `sp_registrar_cancelacion` + triggers de penalización | `notificaciones` |
| Sesión grupal | `sp_crear_sesion_grupal`, `sp_inscribir_estudiante` | – |
| Material | – | `materiales_sesion` (`oneOf`), `$inc` de descargas |
| Chat | – | `mensajes` (`$push`, `arrayFilters`) |
| Aulas | `sp_registrar_horario_libre`, `sp_crear_aula`, `sp_habilitar_aula` | – |
| Usuarios y tutores | **`sp_ascender_tutor`, `sp_degradar_tutor`**, `sp_cambiar_estado_usuario`, `sp_reactivar_usuario`, `sp_revisar_tutor` | – |
| Reportes | `sp_crear_reporte`, `sp_resolver_reporte` | – |
| Penalizaciones | `sp_aplicar_penalizacion`, `sp_anular_penalizacion`, `sp_resolver_justificacion` | `notificaciones` |
| Conflictos | `sp_registrar_conflicto`, `sp_levantar_conflicto` | – |
| Cargar notas y validar materias | `sp_cargar_historial`, `sp_validar_habilitacion` (las hace el administrador) | – |
| Panel | `fn_panel_administrador` | – |
| Datawarehouse | `etl.sp_ejecutar_etl`, vistas `oro.v_pbi_*` | exporta `busquedas` a `bronce.mongo_busqueda` |

## 7. Persistencia: qué va en cada base

| Dónde | Qué se guarda |
|---|---|
| **PostgreSQL** `tutormatch` | Usuarios y roles, carreras y planes, notas, tutores y materias, horarios, solicitudes, sesiones, inscripciones, cancelaciones, penalizaciones, valoraciones, reportes, conflictos, aulas y bitácora |
| **MongoDB** `busquedas` | Cada búsqueda: materia, filtros, tutores mostrados y si terminó en solicitud |
| **MongoDB** `mensajes` | Un documento por solicitud, con el chat embebido |
| **MongoDB** `notificaciones` | Avisos con datos distintos según el tipo. Se borran solos a los 2 años (TTL) |
| **MongoDB** `materiales_sesion` | PDF, enlace o guía de ejercicios: cada tipo exige sus campos (`oneOf`) |
| **PostgreSQL** `bronce`, `plata`, `oro` | Datawarehouse (copia cruda, datos limpios y modelo dimensional) |
| **Supabase Auth** `auth.users` | Correo y contraseña (bcrypt) de cada usuario. Se une con `usuario` por el correo institucional |
| Navegador (`localStorage`) | Solo la sesión de Supabase Auth (token) |

## 8. La base de datos: un solo script

Como en teatro-ucb, toda la base está en **un archivo**: [`supabase/schema.sql`](supabase/schema.sql). Se pega en el **SQL Editor** de Supabase y se pulsa **RUN** (o se ejecuta con `npm run bd`).

| Parte | Contenido |
|---|---|
| 0 | Borra lo anterior: el script se puede ejecutar varias veces y siempre deja la base limpia |
| 1 | Esquema en 3FN: tablas, ENUM, `CHECK`, `EXCLUDE`, índices y parámetros |
| 2 | Funciones y los 25 triggers |
| 3 | Procedimientos |
| 4 | Vistas |
| 5 | Datos base: carreras, materias, aulas del Bloque C y usuarios históricos |
| 6 | **Datos históricos**: 4 semestres. Mientras se cargan se desactivan los triggers (son fechas pasadas) y al final 6 controles de calidad deben dar 0 |
| 7 | Datawarehouse (etl, bronce, plata, oro) y primera carga |
| 8 | Dos roles de ingreso: `sp_ascender_tutor` y `sp_degradar_tutor`, estado `INACTIVO` del tutor |
| 9 | Supabase: hora de La Paz, `sp_tareas_programadas` + **pg_cron** cada 5 min, cuentas de **Supabase Auth** de los usuarios de ejemplo y `REVOKE` a los roles públicos |

- **Todo va en una sola transacción** (`BEGIN … COMMIT`): si algo falla, no queda nada a medias.
- Lo que es solo de Supabase (esquema `auth`, pg_cron, roles `anon`/`authenticated`) se salta en un PostgreSQL normal: el mismo archivo sirve para el plan B sin internet.
- Los scripts originales de cada etapa (tal como se entregaron) siguen en `proyecto_por_etapas/`.

## 9. Instalación

Paso a paso: **[GUIA-CONFIGURACION.md](GUIA-CONFIGURACION.md)**. Versión corta, en la terminal de VS Code (Windows):

1. Crear el proyecto en Supabase y el clúster gratis en MongoDB Atlas, y copiar sus datos en el archivo `.env`.
2. Instalar las dependencias:

```bash
npm install
```

3. Crear la base: pegar `supabase/schema.sql` en el **SQL Editor** de Supabase y pulsar **RUN** (o en la terminal):

```bash
npm run bd
```

4. Cargar las colecciones en MongoDB Atlas:

```bash
npm run mongo
```

5. Subir la API a Supabase (la primera vez, antes `npm run supabase:login`):

```bash
npm run funcion:secretos
```

```bash
npm run funcion:desplegar
```

6. Probar en tu compu (abre http://localhost:5173):

```bash
npm run dev
```

7. Publicar: subir el proyecto a GitHub. El workflow lo compila y lo publica en GitHub Pages.

### Cuentas

No hay cuentas de prueba: el equipo entra con **sus propias cuentas**.

| Quién | Cómo se crea su cuenta | Qué hace en la demo |
|---|---|---|
| **Compañero A** · Administrador | En el SQL Editor de Supabase con `CALL tutormatch.sp_crear_administrador(...)` (paso 3) | Carga notas, asciende y degrada tutores, aulas, bitácora, Datawarehouse |
| **Compañero B** · Estudiante de 3° a 9° semestre | En la página: **Crear cuenta de estudiante** | El administrador le carga una nota ≥ 80 y lo asciende a tutor |
| **Compañero C** · Estudiante | En la página: **Crear cuenta de estudiante** | Busca tutor y pide la tutoría |

Cada uno usa **su propio correo `@ucb.edu.bo`** y su propia contraseña. Un mismo correo no puede ser estudiante y administrador a la vez (regla de la base), así que el administrador usa un correo distinto al de los estudiantes.

Los 94 usuarios de los datos de ejemplo quedan **solo como historial** (correos `hist.…`): sus sesiones y valoraciones alimentan el Datawarehouse, pero nadie entra con ellos.

## 10. Retos y soluciones

| Reto | Solución |
|---|---|
| El docente observó que el sistema imponía horarios | El tutor publica horas libres (`disponibilidad`) y el estudiante elige una. La solicitud guarda cuál eligió |
| Las tutorías no tenían lugar físico | Tabla `horario_aula_libre` cargada desde el PDF del Centro de Cómputo, y `EXCLUDE` para que nadie choque |
| El Datawarehouse anterior mezclaba usuarios y tenía «datos de ejemplo» dibujados | Dimensiones separadas, 6 hechos y datos históricos generados respetando las reglas: los 6 controles dan 0 |
| Los triggers rechazan fechas pasadas y no dejaban cargar el histórico | Durante la carga se desactivan los triggers (`DISABLE TRIGGER USER`), pero los `CHECK`, `UNIQUE` y `EXCLUDE` siguen activos |
| Repetir las reglas en el servidor las desincroniza de la base | El servidor solo llama a procedimientos y muestra el mensaje del trigger |
| Había 4 roles de ingreso y el tutor se registraba solo | 2 roles (parte 8 del script); el administrador asciende y degrada. Degradar no borra el historial: el tutor queda `INACTIVO` y el trigger de roles permite quitarle el rol solo en ese estado |
| Que la base sea la misma en todas las computadoras del equipo | Un solo `schema.sql` que borra y crea todo, en una transacción |
| MongoDB no siempre está disponible | La API reintenta la conexión y el resto del sistema funciona igual |
| Pasar a la nube sin rehacer las reglas | El mismo SQL de las etapas crea la base en Supabase; la parte 9 agrega solo lo propio de Supabase (Auth, pg_cron, permisos) |
| El servidor Node guardaba las sesiones en memoria y hacía las tareas con `setInterval` | Sesión con **Supabase Auth** (token que se valida en cada llamada) y tareas con **pg_cron** dentro de la base |
| Una Edge Function no puede tener contraseñas en el código | Las claves van como **secretos** de Supabase (`npm run funcion:secretos`) y en el `.env`, que no se sube a GitHub |
| Que la defensa no dependa de internet | `npm run local:sin-internet`: el mismo sistema con el PostgreSQL y MongoDB de tu compu |

## 11. Limitaciones conocidas

- Los correos no se envían de verdad: las notificaciones quedan en MongoDB con el canal `CORREO`.
- El correo de Supabase («olvidé mi contraseña») en el plan gratis **solo llega a los miembros del proyecto**: invita a tus compañeros en *Organization → Team*, o configura un SMTP propio.
- Además, ese correo tiene un límite de pocos envíos por hora.
- El plan gratis de Supabase **pausa el proyecto tras 7 días sin uso**: hay que reactivarlo desde el panel antes de la defensa.
- La primera llamada a la Edge Function después de un rato tarda 1 a 3 segundos (arranque en frío).
- Las tutorías solo se pueden pedir dentro del periodo vigente: el 2026-2 termina el **12/12/2026**.

---

Proyecto académico: Base de Datos II (SIS-221), UCB «San Pablo», La Paz, 2026.

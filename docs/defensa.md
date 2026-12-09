# Guía de la defensa: TutorMatch

**Base de Datos II (SIS-221) · viernes 11/12/2026.** Duración sugerida: 15 minutos más las preguntas.

## Checklist (la noche anterior y 30 minutos antes)

- [ ] **El día anterior:** entrar al panel de Supabase y comprobar que el proyecto está activo (el plan gratis lo pausa tras 7 días sin uso).
- [ ] `supabase/schema.sql` ejecutado **el mismo día** en el SQL Editor (los datos quedan limpios).
- [ ] `npm run mongo` ejecutado (colecciones limpias en MongoDB Atlas).
- [ ] La web abre en `https://<usuario>.github.io/tutormatch/` y el menú de la izquierda dice **Supabase: conectado** y **MongoDB: conectado**.
- [ ] Panel de Supabase abierto en: **Table Editor** (esquema `tutormatch`), **Authentication → Users**, **Integrations → Cron** y **Edge Functions → api → Logs**.
- [ ] MongoDB Atlas abierto en **Browse Collections** (o Compass conectado a Atlas).
- [ ] Power BI con el dashboard **actualizado después de ejecutar el ETL**.
- [ ] VS Code abierto con `supabase/functions/_shared/app.js`, y `supabase/schema.sql` en pestañas.
- [ ] Zoom del navegador al 110 % para el proyector.
- [ ] **Plan B sin internet** probado: `npm run local:sin-internet` y http://localhost:3000.
- [ ] **Fecha:** la tutoría de la demo se pide para el **sábado 12/12 a las 09:00** (el periodo 2026-2 termina ese día y se piden con 12 h de anticipación).
- [ ] Cuentas del equipo listas (si se volvió a ejecutar `schema.sql`, rehacerlas): **A** administrador (creado con `sp_crear_administrador`) · **B** estudiante de 3° a 9° (se asciende) · **C** estudiante (pide la tutoría). Cada uno con su correo `@ucb.edu.bo`.
- [ ] Ensayado una vez: A carga a B una nota **≥ 80 en Álgebra Lineal** (Gestión académica → Cargar notas).
- [ ] Plan B: capturas de cada pantalla en una carpeta, por si falla la computadora.

---

## 1. Introducción · 1 min

> «TutorMatch es un sistema de tutorías entre pares para la UCB. El estudiante busca un tutor por materia, **elige una de las horas libres que el tutor publicó** y recibe la tutoría **en persona**, en un aula que el Centro de Cómputo dejó libre. No hay pagos: el tutor gana créditos extracurriculares. Lo construimos en cuatro etapas: modelo relacional, procedimientos y triggers, Datawarehouse y MongoDB. Y todo está unido en un sistema que funciona.»

Mostrar la tabla de **correcciones C1–C10 y R1** del README: cada observación del docente tiene su lugar en la base. Hay **dos roles de ingreso**, Estudiante y Administrador; ser tutor lo decide el administrador.

## 2. Live demo · 5 min

| # | Quién entra | Acción | Qué decir |
|---|---|---|---|
| 1 | Administrador | Aulas y horarios libres → registrar un horario que choca | «Esto viene del PDF del Centro de Cómputo. El choque lo rechaza una restricción `EXCLUDE`, no el programa.» |
| 2 | A (Administrador) | Cargar notas → B, Álgebra Lineal, 85 → Usuarios y tutores → **Ascender a tutor** a B → Álgebra Lineal | «Solo hay dos roles de ingreso. Ser tutor lo decide el administrador: `sp_ascender_tutor`. El trigger `tg_tutor_validar` exige 3° a 9° semestre y solo se listan materias con nota ≥ 80, que es una **columna calculada**.» |
| 3 | B (vuelve a entrar) | Le aparece el menú «Como tutor» → Mis horarios libres → publicar **sábado 09:00–11:00** | «El mismo estudiante, ahora con el rol TUTOR. El tutor **publica** y el estudiante elige: `sp_publicar_disponibilidad`; si choca con otro horario suyo, lo rechaza `ex_disponibilidad_solape`.» |
| 4 | C (Estudiante) | Buscar tutor → Álgebra Lineal → sábado → elegir a B → enviar | «`fn_buscar_tutores` ordena por calificación **en esta materia**. `sp_crear_solicitud`; el trigger `tg_solicitud_validar` revisa 12 h de anticipación, máximo 3 pendientes y las 10 h del tutor.» |
| 5 | B | Solicitudes recibidas → Aceptar | «Solo aparecen las aulas libres a esa hora: `fn_aulas_libres`. Se crean la sesión y la inscripción en una sola transacción.» |
| 6 | A | Usuarios y tutores → **Degradar** a B | «La base lo **rechaza**: tiene una sesión programada. Sin sesiones, `sp_degradar_tutor` le quita el rol, retira sus horarios y rechaza sus solicitudes, pero **no borra** su historial: queda `INACTIVO`. Todo queda en la bitácora.» |
| 7 | Estudiante | Mis sesiones → Cancelar una cercana → Mi confiabilidad | «Cancelar con menos de 2 h genera una penalización. `tg_penalizacion_indice` baja el índice; bajo 60, `tg_estudiante_suspender` suspende la cuenta.» |
| 8 | Administrador | Bitácora → ver ASCENDER_TUTOR, DEGRADAR_TUTOR | «Cada acción del personal queda registrada y la bitácora no se puede modificar (`tg_bitacora_inmutable`).» |
| 9 | Administrador | Datawarehouse → Ejecutar ETL + MongoDB | «Bronce, plata y oro. Las búsquedas de MongoDB entran como segunda fuente y muestran la demanda insatisfecha.» |
| 10 | Cualquiera | Chat de la solicitud | «En MongoDB: un documento por solicitud con los mensajes embebidos y `$push`.» |

Terminar en **Power BI**: KPIs por semestre, mejor tutor por materia y ocupación de aulas.

## 3. Arquitectura en VS Code · 3 min

| Mostrar | Qué decir |
|---|---|
| `README.md` → diagrama | «La página está en GitHub Pages. Inicia sesión con **Supabase Auth** y pide todo a la **Edge Function** `api`, que llama a los procedimientos de PostgreSQL en Supabase y escribe en **MongoDB Atlas**. El DW se alimenta de las dos.» |
| `app.js` → función `auth()` | «Cada llamada trae el token de Supabase Auth. La API pregunta a Supabase de quién es, busca ese correo en `usuario` y revisa su estado y su rol.» |
| `app.js` → ruta `POST /api/est/solicitudes` | «La API **no valida reglas**: llama a `CALL sp_crear_solicitud(...)`. Si un trigger rechaza, su mensaje llega tal cual a la pantalla.» |
| `app.js` → `MENSAJES_RESTRICCION` | «Traducimos los nombres de restricciones (`ex_horario_libre_solape`) a mensajes en español.» |
| Panel de Supabase → **Edge Functions → api → Logs** | «Aquí se ve cada llamada a la API en vivo.» |
| `schema.sql` → parte 9 (Supabase) | «Lo propio de Supabase: hora de La Paz, **pg_cron** que cada 5 minutos vence las solicitudes de más de 48 h, las cuentas de **Supabase Auth** y el `REVOKE` para que la página nunca toque las tablas directo.» |
| `schema.sql` → `tg_solicitud_validar` | «Aquí vive la regla. Funciona igual desde la web, pgAdmin o cualquier otro programa.» |
| `schema.sql` → `EXCLUDE USING gist` | «Dos horarios de la misma aula no pueden solaparse: `timerange(hora_inicio, hora_fin)` con `&&`, gracias a `btree_gist`.» |
| `schema.sql` → `etl.sp_ejecutar_etl` | «Un solo procedimiento carga las 3 capas y deja registro en `etl.log_carga`.» |
| `mongodb/01_colecciones_tutormatch.js` → `oneOf` | «Material polimórfico: un PDF o imagen exige `archivo`, un enlace exige `enlace` y una guía exige `ejercicios`.» |

## 4. Retos y soluciones

| Reto | Solución |
|---|---|
| El sistema imponía horarios | El tutor publica `disponibilidad`; la solicitud guarda cuál eligió el estudiante |
| ¿Dónde se dan las tutorías? | `horario_aula_libre` cargada del PDF + `EXCLUDE` contra choques |
| No duplicar reglas entre la web y la base | La API solo llama a procedimientos y muestra el mensaje del trigger |
| Pasar a la nube sin rehacer nada | El mismo SQL de las etapas en un `schema.sql`; la parte 9 agrega Auth, pg_cron y permisos |
| Sesiones y tareas programadas sin un servidor encendido | Supabase Auth (token) y pg_cron dentro de la base |
| Cargar 4 semestres de historia con triggers que rechazan fechas pasadas | triggers desactivados durante la carga (`DISABLE TRIGGER USER`); `CHECK`, `UNIQUE` y `EXCLUDE` siguen activos |
| Datos de MongoDB en un DW relacional | Exportación a `bronce.mongo_busqueda` como `jsonb`, limpieza en plata y `fact_busqueda` en oro |
| MongoDB puede no responder | La API reintenta cada 15 s y el resto funciona |

## 5. Preguntas teóricas

**¿Por qué las reglas están en triggers y no en la API?**
Porque la base es la única puerta común. Si mañana hay una app móvil o alguien entra por el SQL Editor de Supabase, la regla se sigue cumpliendo. La API queda delgada.

**¿Qué es Supabase y qué usan de él?**
Es PostgreSQL administrado en la nube, con servicios alrededor. Usamos cuatro: la **base PostgreSQL** (con todas nuestras tablas, triggers y procedimientos), **Auth** (inicio de sesión y recuperar contraseña), **Edge Functions** (nuestra API) y **pg_cron** (tareas cada 5 minutos). No usamos la API REST automática de Supabase sobre las tablas: la cerramos con `REVOKE` para que todo pase por los procedimientos.

**¿Cómo sabe la base quién es el usuario?**
Supabase Auth entrega un token al iniciar sesión. La página lo manda en cada llamada; la API pregunta a Supabase de quién es (correo), lo busca en `usuario` y pasa su `id_usuario` a los procedimientos, que revisan los roles en `usuario_rol`.

**¿Cómo se crea la base?**
Con un solo archivo, `supabase/schema.sql`, que se pega en el SQL Editor de Supabase. Va entero en una transacción (`BEGIN … COMMIT`): si algo falla, no queda nada a medias. Empieza borrando lo anterior, así siempre deja la base limpia.

**¿Cómo cargaron los datos históricos?**
La parte 6 carga 4 semestres pasados. Los triggers validan «desde ahora» y rechazarían fechas de 2025, así que el script los desactiva mientras carga (`ALTER TABLE … DISABLE TRIGGER USER`) y los vuelve a activar al final. Los `CHECK`, `UNIQUE` y `EXCLUDE` siguen activos, y al final 6 controles deben dar 0; si no, el script falla y no queda nada a medias.

**¿Qué diferencia hay entre un procedimiento y una función?**
La función devuelve un valor y se usa dentro de un `SELECT` (`fn_buscar_tutores`, `fn_aulas_libres`). El procedimiento se llama con `CALL`, puede hacer `COMMIT` y agrupa varias escrituras (`sp_responder_solicitud` crea la sesión y la inscripción).

**¿BEFORE o AFTER?**
`BEFORE` para validar o corregir la fila antes de guardarla (`tg_solicitud_validar`). `AFTER` para reaccionar cuando ya está guardada (`tg_valoracion_promedio` recalcula el promedio del tutor).

**¿Por qué `EXCLUDE` y no un trigger para los choques de horario?**
Es declarativo, usa un índice GiST y es seguro con transacciones concurrentes: dos personas que reservan a la vez no pueden pasar las dos. Un trigger que hace `SELECT` y luego `INSERT` sí puede fallar en ese caso.

**¿Está en 3FN?**
Sí. Cada atributo depende solo de la clave. Por ejemplo, la calificación está en `tutor_materia` (depende del tutor **y** de la materia), y los puntos de una penalización salen de `tipo_penalizacion` (`gravedad × 5`, columna calculada), no se repiten en cada penalización.

**¿Qué es la arquitectura medallón?**
Bronce: copia cruda de las fuentes. Plata: datos limpios, con tipos y sin duplicados, y un control de calidad. Oro: modelo dimensional listo para analizar. Cada capa se puede volver a construir desde la anterior.

**¿Estrella o constelación?**
Constelación: 6 tablas de hechos (sesión, valoración, solicitud, penalización, horario libre, búsqueda) que comparten dimensiones (fecha, hora, periodo, tutor, estudiante, materia, aula).

**¿Por qué MongoDB para el chat y no PostgreSQL?**
Los mensajes siempre se leen juntos y crecen sin esquema fijo: un documento con un arreglo embebido es una sola lectura. Las notificaciones cambian de forma según el tipo y caducan (TTL). Lo que tiene reglas y relaciones se queda en PostgreSQL.

**¿Embeber o referenciar?**
Embebemos los mensajes dentro de la conversación (siempre juntos, cantidad acotada). Referenciamos usuarios y sesiones por su id de PostgreSQL, porque viven allí.

**¿Cómo se valida en MongoDB si no hay esquema?**
Con `$jsonSchema` en la colección: tipos, campos obligatorios y `oneOf` para el material polimórfico.

## Preguntas probables

| Pregunta | Respuesta corta |
|---|---|
| ¿Cómo agregarían una columna mañana? | Con un `ALTER TABLE` en el SQL Editor, y lo agregamos también a `schema.sql` para que una instalación nueva lo tenga |
| ¿Dónde está la base? | En Supabase (PostgreSQL 17, región São Paulo). El mismo `schema.sql` la crea también en un PostgreSQL local |
| ¿Qué pasa si se cae internet? | `npm run local:sin-internet`: el mismo código con el PostgreSQL y MongoDB de la compu |
| ¿Qué pasa si el script falla a la mitad? | Se deshace completo (una sola transacción) y se puede corregir y volver a ejecutar |
| ¿Por qué no hay pagos? | Observación C1: el servicio es gratuito; el incentivo son créditos (1 cada 20 h) |
| ¿Y si el tutor no puede a esa hora? | Propone otro horario (C6); el estudiante acepta o rechaza en 48 h |
| ¿Quién registra las aulas? | El administrador, a mano, desde el PDF del Centro de Cómputo (C9) |
| ¿Hasta qué semestre recibe tutoría un estudiante? | Hasta antes de Taller de Grado I; la función `fn_puede_recibir_tutoria` lo calcula según el plan de su carrera |
| ¿Quién puede ser tutor? | Un estudiante de 3° a 9° semestre con nota ≥ 80 en la materia, **ascendido por el administrador** |
| ¿Por qué solo dos roles? | El tutor es un estudiante: no necesita otra cuenta. El rol TUTOR se agrega y se quita sobre la misma cuenta (`usuario_rol`); el administrador concentra notas y validación (C2) |
| ¿Degradar borra al tutor? | No. El perfil queda `INACTIVO`, sus sesiones y valoraciones siguen en la base y en el DW. Solo pierde el rol y sus horarios |
| ¿Cómo se evita que un tutor se sobrecargue? | `MAX_HORAS_SEMANA_TUTOR` = 10, revisado en el trigger de la solicitud |
| ¿Se puede borrar un usuario? | No: `tg_usuario_no_borrar`. Se suspende o inactiva; el historial queda |
| ¿Qué hace el personal administrativo y cómo se controla? | Todo queda en `bitacora_admin`, que no se puede modificar (`tg_bitacora_inmutable`) |
| ¿De dónde salen los datos del DW? | De 4 semestres de historia generados respetando las reglas, más las búsquedas de MongoDB |
| ¿Por qué el administrador no se registra en la página? | Es personal de la UCB, no un estudiante: lo crea `sp_crear_administrador` desde la base. Así nadie puede darse permisos de administrador solo |
| ¿Qué son los usuarios `hist.…`? | Los 94 usuarios de los 4 semestres de historia. Quedan para el Datawarehouse, sin acceso al sistema |
| ¿Las contraseñas? | Las guarda Supabase Auth cifradas con bcrypt (`auth.users`); nosotros nunca las vemos. No hay cuentas de prueba: cada integrante usa la suya |

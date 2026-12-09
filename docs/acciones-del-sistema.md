# Acciones del sistema: qué pasa en cada momento

Cada acción dice **quién** la hace, **qué pasa si todo sale bien**, **qué pasa si algo no se cumple** y **qué parte de la base de datos lo decide**. Los rechazos los hace PostgreSQL (triggers, `CHECK`, `EXCLUDE`), no la página: el mensaje que aparece en rojo es el de la base.

Cuentas: no hay usuarios de prueba. Los estudiantes se registran en la página; el administrador se crea en el SQL Editor con `CALL tutormatch.sp_crear_administrador(...)`. Los 94 usuarios de ejemplo son solo historial (correos `hist.…`) y nadie entra con ellos.

---

## 1. Cuenta e ingreso

| # | Acción | Si se cumple | Si no se cumple | Lo decide |
|---|---|---|---|---|
| 1.1 | Crear cuenta de estudiante | Se crea el usuario con rol ESTUDIANTE y su cuenta de **Supabase Auth**, en la misma transacción, y entra directo | Si Supabase Auth rechaza la cuenta, tampoco queda el usuario | `sp_registrar_estudiante`, `tg_estudiante_rol`, Supabase Auth |
| 1.2 | Registrarse con un correo `@gmail.com` | — | Rechazado: el correo debe ser institucional | `CHECK ck_usuario_correo` |
| 1.3 | Registrarse con un código universitario o correo que ya existe | — | Rechazado: ya está registrado | `UNIQUE` |
| 1.4 | Contraseña de menos de 6 caracteres | — | Rechazado | API y Supabase Auth |
| 1.5 | Entrar con correo o contraseña equivocados | — | «Correo o contraseña incorrectos» | Supabase Auth |
| 1.6 | Entrar con una cuenta **suspendida** | — | No entra: «Tu cuenta está SUSPENDIDO…» (Supabase acepta la contraseña, pero la API revisa `usuario.estado`) | `usuario.estado` |
| 1.7 | Entrar con un estudiante ascendido a tutor | Ve dos menús: «Como estudiante» y «Como tutor» | — | `usuario_rol` |
| 1.8 | **¿Olvidaste tu contraseña?** | Supabase manda un correo con un enlace; al abrirlo, la página pide la nueva contraseña y entra | Si el correo no es `@ucb.edu.bo`, ni se envía | Supabase Auth (`resetPasswordForEmail`) |
| 1.9 | **Mi contraseña** (arriba, ya dentro) | Cambia la contraseña; la próxima vez entra con la nueva | Si las dos no son iguales o tiene menos de 6 | Supabase Auth (`updateUser`) |
| 1.10 | Recargar la página o volver mañana | Sigue dentro: Supabase guarda la sesión y la renueva sola | Si la sesión venció: «Tu sesión expiró» | Supabase Auth |
| 1.12 | Crear el administrador (`CALL tutormatch.sp_crear_administrador(...)` en el SQL Editor) | Se crea su usuario, su perfil de administrador y su cuenta de Supabase Auth | Si el correo ya existe o la contraseña tiene menos de 6: no se crea | `sp_crear_administrador`, `sp_registrar_personal` |
| 1.13 | Entrar con un usuario del historial (`hist.…`) | — | «Correo o contraseña incorrectos»: no tienen acceso | `contrasena_hash = 'sin-acceso'` |
| 1.11 | Alguien con cuenta en Supabase Auth que no está en `usuario` | — | «Tu cuenta de Supabase no está registrada en TutorMatch» | API |

## 2. Ser tutor (lo decide el administrador)

| # | Acción | Si se cumple | Si no se cumple | Lo decide |
|---|---|---|---|---|
| 2.1 | Estudiante → **¿Cómo ser tutor?** | Ve si cumple: semestre 3° a 9° y materias con 80 o más | — | `historial_academico.habilita_tutoria` (columna calculada) |
| 2.2 | Admin → **Cargar notas** (80 o más) | La materia queda «puede ser tutor» | Con menos de 80 queda registrada pero no habilita | `sp_cargar_historial` |
| 2.3 | Admin → **Ascender a tutor** | Rol TUTOR, materias APROBADAS, queda en la bitácora | — | `sp_ascender_tutor` |
| 2.4 | Ascender a alguien de 1° o 2° semestre | — | Rechazado: se requiere semestre 3 a 9 | `tg_tutor_validar` |
| 2.5 | Ascender a alguien sin notas de 80 o más | — | La ventana avisa que no hay materias; si se fuerza, la base lo rechaza | `sp_solicitar_habilitacion` |
| 2.6 | Admin → **Degradar** (sin sesiones programadas) | Pierde el rol TUTOR, se retiran sus horarios, sus solicitudes pendientes pasan a RECHAZADA y deja de salir en las búsquedas. Su historial **no** se borra | — | `sp_degradar_tutor` |
| 2.7 | Degradar a un tutor **con sesiones programadas** | — | Rechazado: primero se realizan o cancelan | `sp_degradar_tutor` |
| 2.8 | Degradar sin escribir el motivo | — | Rechazado: hay que indicar el motivo | `sp_degradar_tutor` |
| 2.9 | Volver a ascender a un degradado | Recupera el rol con sus horas, créditos y calificaciones | — | `sp_ascender_tutor` |
| 2.10 | Tutor → **Mis materias** → pedir otra materia (nota ≥ 80) | Queda PENDIENTE; el admin la aprueba o rechaza en «Validar materias de tutores» | Sin 80: rechazado | `sp_solicitar_habilitacion`, `sp_validar_habilitacion` |
| 2.11 | Admin → Poner en revisión / Rehabilitar tutor | El tutor en revisión no aparece en las búsquedas | — | `sp_revisar_tutor` |
| 2.12 | Un tutor junta 5 valoraciones o más con promedio menor a 3 | Pasa **solo** a EN_REVISION | — | `tg_valoracion_promedio` |

## 3. El tutor publica sus horas libres

| # | Acción | Si se cumple | Si no se cumple | Lo decide |
|---|---|---|---|---|
| 3.1 | Tutor → **Mis horarios libres** → publicar (ej. sábado 09:00–11:00) | Aparece en las búsquedas de sus materias | — | `sp_publicar_disponibilidad` |
| 3.2 | Publicar un horario que se cruza con otro suyo (ej. sábado 10:00–12:00) | — | Rechazado: se cruza | `EXCLUDE ex_disponibilidad_solape` |
| 3.3 | Retirar un horario | Deja de salir en las búsquedas; las solicitudes ya hechas no se pierden | — | `sp_retirar_disponibilidad` |

## 4. El estudiante busca y pide tutoría

| # | Acción | Si se cumple | Si no se cumple | Lo decide |
|---|---|---|---|---|
| 4.1 | **Buscar tutor** por materia (y día) | Tutores ordenados por su calificación **en esa materia**, con sus horarios | Materia sin tutores: lista vacía (con MongoDB queda como **demanda insatisfecha** en el DW) | `fn_buscar_tutores` |
| 4.2 | Buscar teniendo un conflicto de interés con un tutor | Ese tutor no aparece | — | `conflicto_interes` |
| 4.3 | Buscar estando ya en Taller de Grado I | — | Ya no recibe tutoría | `fn_puede_recibir_tutoria` |
| 4.4 | Elegir horario → **Enviar solicitud** con 12 h o más de anticipación | Queda PENDIENTE; el tutor tiene **48 h** para responder | — | `sp_crear_solicitud`, `tg_solicitud_validar` |
| 4.5 | Pedir con menos de 12 h | — | Rechazado: al menos 12 horas de anticipación | `SOLICITUD_MIN_HORAS` |
| 4.6 | Pedir con más de 30 días | — | Rechazado: máximo 30 días | `SOLICITUD_MAX_DIAS` |
| 4.7 | Pedir una 4.ª solicitud teniendo 3 abiertas | — | Rechazado: máximo 3 abiertas | `SOLICITUD_MAX_PENDIENTES` |
| 4.8 | Pedir a un tutor que ya tiene 10 h esa semana | — | Rechazado: superaría su límite de 10 horas | `MAX_HORAS_SEMANA_TUTOR` |
| 4.9 | Pedir una fecha después del fin del periodo (12/12/2026) | La pantalla no ofrece esas fechas | Si se fuerza, no habrá aula libre al aceptar | `periodo_academico` |
| 4.10 | Cancelar una solicitud propia aún pendiente | Pasa a CANCELADA, sin penalización | — | `sp_cancelar_solicitud` |

## 5. El tutor responde

| # | Acción | Si se cumple | Si no se cumple | Lo decide |
|---|---|---|---|---|
| 5.1 | **Aceptar** | Solo salen las aulas **libres** a esa hora; se crean la sesión y la inscripción juntas | Sin aulas libres: el botón no deja aceptar; puede proponer otro horario | `fn_aulas_libres`, `sp_responder_solicitud` |
| 5.2 | Dos tutorías en la misma aula y hora | — | Imposible: la segunda se rechaza | `EXCLUDE ex_sesion_aula_horario` |
| 5.3 | **Rechazar** | Pasa a RECHAZADA con el motivo; el estudiante recibe un aviso | — | `sp_responder_solicitud` |
| 5.4 | **Proponer otro horario** | Pasa a CONTRAPROPUESTA; el estudiante acepta o rechaza en 48 h | Con menos de 12 h: rechazado | `sp_proponer_otro_horario`, `sp_responder_contrapropuesta` |
| 5.5 | El tutor **no responde en 48 h** (o la fecha ya pasó) | La solicitud pasa sola a EXPIRADA | — | `sp_expirar_solicitudes` (el servidor lo ejecuta cada 5 min) |
| 5.6 | Responder una solicitud ya respondida o vencida | — | Rechazado: ya está en otro estado | `tg_solicitud_validar` |

## 6. Durante y después de la tutoría

| # | Acción | Si se cumple | Si no se cumple | Lo decide |
|---|---|---|---|---|
| 6.1 | Tutor → **Marcar asistencia** una vez que empezó la sesión | ASISTIO / NO_ASISTIO por estudiante | Antes de que empiece: rechazado | `sp_marcar_asistencia` |
| 6.2 | Tutor → **Finalizar** después de la hora de fin | Sesión REALIZADA; suma sus horas (1 crédito cada 20 h); el estudiante recibe aviso para valorar | Antes de la hora de fin: rechazado | `sp_finalizar_sesion`, `tg_sesion_estado` |
| 6.3 | Nadie cierra una sesión hasta 24 h después | Se cierra sola: REALIZADA si hubo asistencia, NO_REALIZADA si no | — | `sp_cerrar_sesiones_vencidas` (cada 5 min) |
| 6.4 | Estudiante → **Valorar** (dominio, claridad, puntualidad) dentro de 7 días | Se actualiza la calificación del tutor **en esa materia** | Sin haber asistido, después de 7 días o por segunda vez: rechazado | `tg_valoracion_validar`, `tg_valoracion_promedio` |
| 6.5 | **Reportar** al tutor o al estudiante de una sesión | Queda ABIERTO para el administrador | — | `sp_crear_reporte` |

## 7. Cancelar y penalizaciones

| # | Acción | Si se cumple | Si no se cumple | Lo decide |
|---|---|---|---|---|
| 7.1 | Cancelar una sesión con **2 h o más** de anticipación | Se cancela sin penalización | — | `tg_cancelacion_despues` |
| 7.2 | Cancelar con **menos de 2 h** | Se cancela **y** se penaliza: CANCELACION_TARDIA, gravedad 2, −10 puntos | — | `CANCEL_MIN_HORAS`, `fn_penalizar` |
| 7.3 | Cancela el **tutor** | Se cancela la sesión para todos los inscritos | — | `tg_cancelacion_despues` |
| 7.4 | Cancelar una sesión que ya empezó | — | Rechazado | `tg_cancelacion_antes` |
| 7.5 | El índice de confiabilidad baja de **60** | La cuenta se **suspende sola** | — | `tg_estudiante_suspender` |
| 7.6 | Admin → **Anular** una penalización | Se devuelven los puntos (queda el historial) | Anular dos veces: rechazado | `sp_anular_penalizacion` |
| 7.7 | Admin → aprobar una **justificación** de cancelación | Se anula la penalización de esa cancelación | — | `sp_resolver_justificacion` |
| 7.8 | Admin → **Reactivar** una cuenta suspendida | Vuelve a entrar; si la penalizan de nuevo, se suspende otra vez | — | `sp_reactivar_usuario` |
| 7.9 | Admin → resolver un reporte **con penalización** | Se cierra y se penaliza al denunciado | Un reporte cerrado no se reabre | `sp_resolver_reporte` |

## 8. Sesiones grupales

| # | Acción | Si se cumple | Si no se cumple | Lo decide |
|---|---|---|---|---|
| 8.1 | Tutor → crear sesión grupal (cupo 2 a 10) | Aparece en «Sesiones grupales»; solo se ofrecen aulas libres con capacidad suficiente | Cupo mayor que el aula: rechazado | `sp_crear_sesion_grupal` |
| 8.2 | Estudiante → inscribirse | Queda INSCRITO | Cupo lleno, horario cruzado con otra sesión suya o conflicto de interés: rechazado | `tg_inscripcion_validar` |
| 8.3 | El tutor intenta inscribirse en su propia sesión | — | Rechazado | `tg_inscripcion_validar` |

## 9. Administración

| # | Acción | Si se cumple | Si no se cumple | Lo decide |
|---|---|---|---|---|
| 9.1 | **Aulas y horarios libres**: registrar lo que dice el PDF del Centro de Cómputo (ej. C9, sábado 08:00–12:00) | Esa aula queda disponible para tutorías en ese horario | Se cruza con otro horario de la misma aula: rechazado | `sp_registrar_horario_libre`, `EXCLUDE ex_horario_libre_solape` |
| 9.2 | Deshabilitar un aula | Ya no se ofrece al aceptar | — | `sp_habilitar_aula` |
| 9.3 | **Conflictos de interés**: registrar (ej. son parientes) | El tutor deja de salirle a ese estudiante | — | `sp_registrar_conflicto` |
| 9.4 | **Panel** | Muestra las tareas pendientes con un enlace «Atender» | — | `fn_panel_administrador` |
| 9.5 | **Bitácora** | Cada acción del personal: quién, qué y cuándo | Modificarla o borrarla: imposible | `tg_bitacora_inmutable` |
| 9.6 | Intentar borrar un usuario, una sesión o una valoración (desde pgAdmin) | — | Rechazado: el historial se conserva | `tg_usuario_no_borrar` y otros |
| 9.7 | **Datawarehouse → Ejecutar ETL** | Carga bronce → plata → oro y muestra los indicadores | — | `etl.sp_ejecutar_etl` |
| 9.8 | **ETL + MongoDB** | Además trae las búsquedas y muestra la demanda insatisfecha | Sin MongoDB: «MongoDB no está conectado: no se pueden traer las búsquedas» (el ETL normal sí funciona) | `bronce.mongo_busqueda` |

## 10. MongoDB (si está encendido)

| # | Acción | Qué pasa | Dónde |
|---|---|---|---|
| 10.1 | El estudiante busca | Se guarda la búsqueda; si termina en solicitud, se marca | `busquedas` |
| 10.2 | Chat de una solicitud | Los mensajes se agregan dentro de un solo documento | `mensajes` (`$push`) |
| 10.3 | Aceptar, rechazar, finalizar… | Llega un aviso a «Avisos»; se borran solos a los 2 años | `notificaciones` (TTL) |
| 10.4 | El tutor comparte material | PDF o imagen exige archivo, enlace exige URL, guía exige ejercicios | `materiales_sesion` (`oneOf`) |
| 10.5 | MongoDB Atlas no responde | Todo lo demás funciona; chat, avisos y material dicen «sin conexión» | API |

## 11. Técnico (instalar, publicar y arrancar)

| # | Situación | Qué pasa | Qué hacer |
|---|---|---|---|
| 11.1 | Ejecutar `supabase/schema.sql` (SQL Editor o `npm run bd`) | Borra lo de TutorMatch y crea todo limpio, **sin cuentas** (los usuarios de ejemplo quedan como historial) | Solo para empezar limpio: **borra las cuentas creadas** |
| 11.2 | El script tiene un error | No se aplica nada (una sola transacción); muestra la línea | Corregir y volver a ejecutar |
| 11.6 | Contraseña equivocada en `DATABASE_URL` | «La contraseña de la cadena de conexión (.env) no es correcta» | Corregir el `.env` |
| 11.7 | La conexión «Direct» de Supabase tarda y falla | «Cambia a Session pooler» | Copiar la URI de **Session pooler** |
| 11.8 | La Edge Function no está desplegada | La página dice «La API de TutorMatch no respondió. ¿Ya la desplegaste?» | `npm run funcion:desplegar` |
| 11.9 | Falta `MONGODB_URI` en los secretos | El menú dice «MongoDB: sin conexión» | `npm run funcion:secretos` |
| 11.10 | Pasaron 48 h sin respuesta | **pg_cron** marca la solicitud como EXPIRADA (cada 5 min) | — |
| 11.11 | Proyecto de Supabase pausado (7 días sin uso) | La página no carga datos | Panel de Supabase → **Restore project** |
| 11.12 | Sin internet el día de la defensa | — | `npm run local:sin-internet` (PostgreSQL y MongoDB de tu compu) |
| 11.13 | Abrir la página local con Live Server | «La página no está abierta desde el servidor de TutorMatch» | Usar `npm run dev` o `npm run local` |

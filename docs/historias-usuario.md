# Historias de usuario: TutorMatch

Formato: **Como** [rol] **quiero** [acción] **para** [beneficio]. Cada historia tiene criterios de aceptación en Gherkin (*Dado que / cuando / entonces*) y dice qué objeto de la base la cumple.

Hay **dos roles de ingreso**: **Estudiante** y **Administrador**. El **tutor** no es otra cuenta: es un estudiante que el administrador ascendió (y que puede degradar).

---

## HU-01 · Crear cuenta

**Como** estudiante de la UCB **quiero** crear mi cuenta con mi correo institucional **para** usar el sistema.

- **Dado que** ingreso un correo `@ucb.edu.bo` y mis datos, **cuando** pulso «Crear cuenta», **entonces** se crea mi usuario con el rol ESTUDIANTE y la contraseña cifrada.
- **Dado que** ingreso un correo `@gmail.com`, **cuando** pulso «Crear cuenta», **entonces** el sistema lo rechaza: «El correo debe ser institucional».

*Base:* `sp_registrar_estudiante`, `CHECK ck_usuario_correo`, `tg_estudiante_rol`.

## HU-02 · Buscar tutor por materia

**Como** estudiante **quiero** buscar tutores de una materia, filtrando por día y franja, **para** encontrar uno que me sirva.

- **Dado que** elijo Álgebra Lineal y el sábado, **cuando** busco, **entonces** veo los tutores ordenados por su calificación **en esa materia**, con sus horarios libres de ese día.
- **Dado que** tengo un conflicto de interés registrado con un tutor, **cuando** busco, **entonces** ese tutor no aparece.
- **Dado que** ya curso Taller de Grado I, **cuando** busco, **entonces** el sistema me avisa que ya no recibo tutorías.

*Base:* `fn_buscar_tutores`, `fn_puede_recibir_tutoria`. *MongoDB:* `busquedas`.

## HU-03 · Pedir una tutoría en un horario publicado

**Como** estudiante **quiero** elegir una de las horas libres que publicó el tutor **para** pedirle una tutoría sin que el sistema me imponga el horario.

- **Dado que** elijo un horario con al menos 12 h de anticipación, **cuando** envío la solicitud con el tema, **entonces** queda PENDIENTE y el tutor recibe un aviso.
- **Dado que** ya tengo 3 solicitudes pendientes, **cuando** envío otra, **entonces** el sistema la rechaza.
- **Dado que** el tutor ya completó sus 10 horas de esa semana, **cuando** envío la solicitud, **entonces** el sistema la rechaza.

*Base:* `sp_crear_solicitud`, `tg_solicitud_validar`, `disponibilidad`.

## HU-04 · Publicar horas libres

**Como** tutor **quiero** publicar mis horas libres por día **para** que los estudiantes elijan cuándo recibir tutoría.

- **Dado que** publico el sábado de 09:00 a 11:00, **cuando** guardo, **entonces** el horario aparece en las búsquedas.
- **Dado que** ya publiqué el sábado de 09:00 a 11:00, **cuando** publico de 10:00 a 12:00, **entonces** el sistema lo rechaza por choque de horario.

*Base:* `disponibilidad`, `EXCLUDE ex_disponibilidad_solape`.

## HU-05 · Responder una solicitud

**Como** tutor **quiero** aceptar, rechazar o proponer otro horario **para** organizar mis tutorías.

- **Dado que** tengo una solicitud pendiente, **cuando** pulso «Aceptar», **entonces** solo veo las aulas libres a esa hora y, al elegir una, se crean la sesión y la inscripción.
- **Dado que** no puedo a esa hora, **cuando** propongo otro horario, **entonces** el estudiante recibe la contrapropuesta y puede aceptarla o rechazarla.
- **Dado que** pasaron 48 h sin respuesta, **entonces** la solicitud vence.

*Base:* `sp_responder_solicitud`, `sp_proponer_otro_horario`, `sp_responder_contrapropuesta`, `fn_aulas_libres`, `EXCLUDE ex_sesion_aula_horario`.

## HU-06 · Registrar las aulas del Centro de Cómputo

**Como** administrador **quiero** registrar los horarios libres de las aulas que manda el Centro de Cómputo en PDF **para** que las tutorías presenciales tengan un lugar.

- **Dado que** el PDF dice «C9, sábado 08:00–12:00», **cuando** lo registro, **entonces** aparece en la rejilla del periodo.
- **Dado que** C9 ya tiene un horario el sábado de 08:00 a 12:00, **cuando** registro de 10:00 a 13:00, **entonces** el sistema lo rechaza.

*Base:* `sp_registrar_horario_libre`, `horario_aula_libre`, `EXCLUDE ex_horario_libre_solape`.

## HU-07 · Asistencia y cierre de la sesión

**Como** tutor **quiero** marcar la asistencia y cerrar la sesión **para** que cuenten mis horas y créditos.

- **Dado que** la sesión terminó, **cuando** marco a los asistentes y la finalizo, **entonces** suma mis horas y el estudiante recibe un aviso para valorarla.
- **Dado que** llego a 20 horas dictadas, **entonces** gano 1 crédito extracurricular.

*Base:* `sp_marcar_asistencia`, `sp_finalizar_sesion`, `fn_creditos_tutor`.

## HU-08 · Valorar al tutor

**Como** estudiante **quiero** valorar la sesión con criterios claros **para** que la calificación del tutor sea objetiva.

- **Dado que** asistí a una sesión finalizada hace menos de 7 días, **cuando** califico dominio, claridad y puntualidad (1 a 5), **entonces** se actualiza el promedio del tutor **en esa materia**.
- **Dado que** ya valoré esa sesión, **cuando** intento valorarla otra vez, **entonces** el sistema lo rechaza.

*Base:* `sp_valorar_sesion`, `tg_valoracion_validar`, `tg_valoracion_promedio`.

## HU-09 · Cancelar y penalización

**Como** estudiante (o estudiante tutor) **quiero** cancelar una sesión **para** liberar el horario si no puedo asistir.

- **Dado que** faltan más de 2 h, **cuando** cancelo, **entonces** no hay penalización.
- **Dado que** faltan menos de 2 h, **cuando** cancelo, **entonces** se registra una penalización y mi índice de confiabilidad baja.
- **Dado que** mi índice baja de 60, **entonces** mi cuenta se suspende sola.

*Base:* `sp_registrar_cancelacion`, `tg_cancelacion_antes`, `tg_penalizacion_indice`, `tg_estudiante_suspender`.

## HU-10 · Gestionar penalizaciones

**Como** administrador **quiero** aplicar, anular penalizaciones y resolver justificaciones **para** que la escala sea justa.

- **Dado que** una falta es de gravedad 3, **cuando** la aplico, **entonces** resta 15 puntos.
- **Dado que** el estudiante justificó la falta, **cuando** apruebo la justificación o anulo la penalización, **entonces** se devuelven los puntos.

*Base:* `sp_aplicar_penalizacion`, `sp_anular_penalizacion`, `sp_resolver_justificacion`, `tipo_penalizacion`.

## HU-11 · Ascender a un estudiante a tutor

**Como** administrador **quiero** ascender a un estudiante a tutor eligiendo las materias que dictará **para** que solo enseñen estudiantes que dominan la materia.

- **Dado que** el estudiante está en 3° a 9° semestre y tiene 80 o más en Álgebra Lineal, **cuando** lo asciendo marcando esa materia, **entonces** recibe el rol TUTOR, la materia queda APROBADA y, al volver a entrar, ve el menú «Como tutor».
- **Dado que** el estudiante está en 1° semestre, **cuando** intento ascenderlo, **entonces** la base lo rechaza.
- **Dado que** no tiene ninguna materia con 80 o más, **cuando** abro «Ascender a tutor», **entonces** el sistema me pide cargar primero sus notas.
- **Dado que** un estudiante intenta registrarse solo como tutor, **entonces** la base lo rechaza: solo el administrador asciende.

*Base:* `sp_ascender_tutor`, `tg_tutor_validar`, columna calculada `habilita_tutoria`, `sp_cargar_historial`, `sp_validar_habilitacion`.

## HU-12 · Degradar a un tutor

**Como** administrador **quiero** degradar a un tutor a solo estudiante **para** retirarlo del servicio sin perder su historial.

- **Dado que** el tutor no tiene sesiones programadas, **cuando** lo degrado indicando el motivo, **entonces** pierde el rol TUTOR, se retiran sus horarios libres, se rechazan sus solicitudes pendientes y deja de aparecer en las búsquedas.
- **Dado que** tiene una sesión programada, **cuando** intento degradarlo, **entonces** la base lo rechaza hasta que la sesión se realice o se cancele.
- **Dado que** fue degradado, **cuando** lo vuelvo a ascender, **entonces** recupera el rol y conserva sus horas, créditos y calificaciones.
- **Dado que** no escribo el motivo, **entonces** la base lo rechaza.

*Base:* `sp_degradar_tutor`, estado `INACTIVO` del tutor, `trg_usuario_rol_validar`, `bitacora_admin`.

## HU-13 · Sesiones grupales

**Como** tutor **quiero** abrir una sesión grupal **para** atender a varios estudiantes a la vez.

- **Dado que** elijo una materia, fecha, hora y aula libre, **cuando** creo la sesión, **entonces** los estudiantes pueden inscribirse hasta llenar el cupo.
- **Dado que** el cupo está lleno, **cuando** otro estudiante intenta inscribirse, **entonces** el sistema lo rechaza.

*Base:* `sp_crear_sesion_grupal`, `sp_inscribir_estudiante`, `tg_inscripcion_validar`.

## HU-14 · Chat, avisos y material

**Como** estudiante o tutor **quiero** conversar sobre la solicitud, recibir avisos y compartir material **para** prepararnos antes de la sesión.

- **Dado que** tengo una solicitud, **cuando** escribo en el chat, **entonces** el mensaje se agrega a la conversación.
- **Dado que** el tutor acepta mi solicitud, **entonces** recibo un aviso.
- **Dado que** el tutor comparte una guía de ejercicios sin ejercicios, **entonces** MongoDB la rechaza.

*MongoDB:* `mensajes` (`$push`), `notificaciones` (TTL), `materiales_sesion` (`$jsonSchema` con `oneOf`).

## HU-15 · Control del personal

**Como** universidad **quiero** que cada acción del personal quede registrada **para** auditarla.

- **Dado que** un administrador anula una penalización, **entonces** queda una fila en la bitácora con quién, qué y cuándo.
- **Dado que** alguien intenta modificar o borrar la bitácora, **entonces** la base lo impide.

*Base:* `bitacora_admin`, `fn_registrar_bitacora`, `tg_bitacora_inmutable`.

## HU-16 · Datawarehouse

**Como** dirección académica **quiero** ver indicadores por semestre, materia, tutor y aula **para** decidir dónde hacen falta tutores.

- **Dado que** ejecuto el ETL, **entonces** se cargan bronce, plata y oro y el control de calidad da 0 errores.
- **Dado que** incluyo MongoDB, **entonces** veo la demanda insatisfecha: materias buscadas sin tutor disponible.

*Base:* `etl.sp_ejecutar_etl`, vistas `oro.v_pbi_*`, `oro.fact_busqueda`.

## HU-17 · Recuperar y cambiar mi contraseña

**Como** usuario **quiero** recuperar mi contraseña si la olvido y cambiarla cuando quiera **para** no perder el acceso a mi cuenta.

- **Dado que** pulso «¿Olvidaste tu contraseña?» y escribo mi correo `@ucb.edu.bo`, **entonces** Supabase me envía un enlace.
- **Dado que** abro el enlace, **entonces** la página me pide la nueva contraseña (dos veces) y entro directo al sistema.
- **Dado que** ya estoy dentro y pulso «Mi contraseña», **entonces** la cambio; la anterior deja de funcionar.
- **Dado que** las dos contraseñas no coinciden o tienen menos de 6 caracteres, **entonces** no se cambia y veo el motivo.

*Servicio:* Supabase Auth (`resetPasswordForEmail`, `updateUser`). La contraseña nunca llega a la API ni a las tablas de TutorMatch.

## HU-18 · Solicitudes que vencen solas

**Como** estudiante **quiero** que mi solicitud no quede esperando para siempre **para** poder buscar otro tutor.

- **Dado que** el tutor no responde en 48 horas (o la fecha pedida ya pasó), **entonces** la solicitud pasa a EXPIRADA sin que nadie haga nada.
- **Dado que** una sesión programada terminó hace más de 24 horas y nadie la cerró, **entonces** se cierra sola.

*Base:* `sp_tareas_programadas`, ejecutado por **pg_cron** cada 5 minutos en Supabase.

---

## Validaciones de interfaz

| Pantalla | Validación |
|---|---|
| Crear cuenta | Correo con `@ucb.edu.bo`; contraseña de 6 caracteres o más; semestre de 1 a 10 |
| Nueva contraseña | 6 caracteres o más, escrita dos veces igual |
| Solicitar tutoría | Solo fechas que caen en el día del horario elegido y dentro del periodo vigente; tema obligatorio |
| Aceptar solicitud | El botón se desactiva si no hay aulas libres a esa hora |
| Valorar | Los 3 criterios son obligatorios (1 a 5) |
| Horarios | La hora de fin debe ser posterior a la de inicio |
| Todas | Los mensajes de error de la base se muestran tal cual, en español, en un aviso rojo |

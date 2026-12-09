# TutorMatch – Etapa 2: Procedimientos y Funciones – Registro de cambios

## Orden de ejecución
Usar la base de datos `tutormatch` recién creada y ejecutar en este orden:

1. `../etapa1_modelo_ER/01_esquema_tutormatch.sql` (tablas)
2. `02_funciones_triggers.sql` (funciones auxiliares y triggers)
3. `03_procedimientos.sql` (procedimientos almacenados y panel del administrador)
4. `04_vistas_y_consultas.sql` (búsqueda de tutores, aulas libres y vistas)
5. `05_datos_prueba_y_pruebas.sql` (opcional): 100 pruebas automáticas. Ejecutarlo con superusuario y sobre la base vacía. Al terminar deshace todo.
6. `../etapa1_modelo_ER/01b_datos_ejemplo_bloque_c.sql` (opcional): datos de ejemplo del Bloque C.

**Resultado de las pruebas:** `=== TODAS LAS PRUEBAS PASARON ===` (100 de 100, en PostgreSQL 16).

**Contenido:** 25 triggers, 43 procedimientos, 29 funciones y 13 vistas.

---

## Qué se quitó
- **Pagos:** `trg_pago_validar`, `sp_registrar_pago`, `sp_confirmar_pago`, `sp_cambiar_tarifa`, los reembolsos al cancelar y el filtro por modalidad en la búsqueda.
- **Matching por cruce de horarios** (`fn_horario_comun`): ahora el tutor publica sus horarios y el estudiante elige.

## Qué cambió y qué se agregó

| Código | Regla | Dónde está |
|---|---|---|
| C2 | Solo el **encargado académico** carga notas y valida tutores. El **administrador** gestiona aulas, reportes, sanciones y conflictos. | `fn_exigir_rol`, `fn_exigir_encargado`, `sp_registrar_personal`, `sp_cargar_historial`, `sp_validar_habilitacion`, trigger `tg_usuario_rol_validar` |
| C3 | El tutor debe estar **entre 3er y 9no semestre**. Se recibe tutoría **hasta antes de Taller de Grado I** (según el plan de la carrera). | `fn_semestre_valido_tutor`, `fn_semestre_limite_recibe`, `fn_puede_recibir_tutoria`, triggers de tutor, solicitud, sesión e inscripción |
| C4 | Toda penalización queda en el **historial** con su tipo (gravedad 1 a 5). El índice se **recalcula** desde ahí. Se puede **anular** (devuelve los puntos). Si el índice baja de 60, el usuario se suspende; si reincide estando debajo de 60, se suspende otra vez. | `fn_penalizar`, `fn_recalcular_indice`, `tg_penalizacion_indice`, `tg_penalizacion_validar`, `sp_aplicar_penalizacion`, `sp_anular_penalizacion`, `sp_resolver_justificacion` |
| C4 | Penalizaciones automáticas: **cancelación tardía** (gravedad 2), **inasistencia del estudiante** (4), **inasistencia del tutor** (5) y **conducta** confirmada en un reporte (3). | Triggers de cancelación, inscripción y sesión; `sp_resolver_reporte(..., p_penalizar => true)` |
| C5 | Valoración con **3 criterios** y promedio **por materia** en `TUTOR_MATERIA`. El tutor pasa a revisión si tiene promedio bajo. | `sp_valorar_sesion`, `tg_valoracion_promedio` |
| C6 | **Contrapropuesta:** el tutor propone otro horario y el estudiante acepta o rechaza. Si acepta, se crea la sesión con un aula libre. | `sp_proponer_otro_horario`, `sp_responder_contrapropuesta`, `tg_solicitud_validar`, `sp_expirar_solicitudes` |
| C7 | **Máximo 10 horas por semana** por tutor (parámetro). | `fn_minutos_semana_tutor`, `tg_sesion_validar`, vista `v_carga_semanal_tutor` |
| C8 | **Bitácora** automática de cada acción del personal (no se puede modificar ni borrar). **Panel del administrador** con todo lo pendiente. | `fn_registrar_bitacora`, `fn_panel_administrador`, vista `v_bitacora_admin` |
| C9 | El administrador registra los **horarios libres de las aulas** (desde el PDF). Una sesión **solo se programa dentro de un horario libre**. Si no se indica aula, el sistema asigna la más pequeña que alcance. | `sp_registrar_horario_libre`, `fn_aula_en_horario_libre`, `fn_primera_aula_libre`, `fn_aulas_libres`, vista `v_horarios_aulas_libres` |
| C10 | El tutor **publica** sus horarios libres. El estudiante **ve** los tutores de una materia con sus horarios y calificación en esa materia, y **elige** uno. La fecha pedida debe caer dentro de ese horario. | `sp_publicar_disponibilidad`, `sp_retirar_disponibilidad`, `fn_buscar_tutores`, `sp_crear_solicitud`, vista `v_disponibilidad_tutores` |

## Se mantiene (sin cambios de lógica)
- Roles automáticos.
- Un usuario no puede ser estudiante y personal UCB a la vez.
- Conflictos de interés.
- Cupos, y choques de horario de aula, tutor y estudiante.
- Estados válidos de sesiones e inscripciones.
- Créditos por horas dictadas.
- Reportes.
- Prohibición del borrado físico.
- Cierre automático de sesiones vencidas.

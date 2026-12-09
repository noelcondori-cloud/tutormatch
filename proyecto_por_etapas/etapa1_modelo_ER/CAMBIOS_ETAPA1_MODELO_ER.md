# TutorMatch – Etapa 1: Modelo Transaccional (ER) – Registro de cambios

**Archivos**
- `01_esquema_tutormatch.sql`: script de creación (probado en PostgreSQL 16, sin errores).
- `modelo_er_tutormatch.png`: diagrama ER.
- `modelo_er_tutormatch.mermaid`: código del diagrama.
- `01b_datos_ejemplo_bloque_c.sql`: ejemplo del Bloque C (aulas C9, C10 y C11, con 3 horarios libres cada una).

**Antes eran 25 tablas, ahora son 28.**
- Se quita: `PAGO`.
- Se agregan: `TIPO_PENALIZACION`, `PENALIZACION`, `BITACORA_ADMIN` y `HORARIO_AULA_LIBRE`.

| Código | Observación | Cambio en el modelo |
|---|---|---|
| C1 | Eliminar pagos | Se quitan la tabla `PAGO`, `tarifa_hora`, la modalidad de cobro, los tipos `metodo_pago` y `estado_pago`, el motivo `COBRO_INDEBIDO` y el parámetro `TARIFA_MAX_HORA`. |
| C2 | Encargado con acceso a la información de los estudiantes | Nuevo rol `ENCARGADO_ACADEMICO`. Las columnas pasan a llamarse `id_encargado_carga` (en `HISTORIAL_ACADEMICO`) e `id_encargado_validador` (en `TUTOR_MATERIA`). |
| C3 | Hasta qué semestre se da y se recibe tutoría | Parámetros `SEMESTRE_MAX_TUTOR = 9` y `SEMESTRE_MAX_RECIBE = 8`, y la nueva columna `MATERIA.es_taller_grado`. |
| C4 | Penalizaciones de 1 a 5 y tabla de penalizaciones | Nuevas tablas `TIPO_PENALIZACION` (gravedad 1 a 5, puntos = gravedad × 5) y `PENALIZACION` (historial). Se quita `CANCELACION.puntos_penalizacion`. |
| C5 | Calificación más objetiva y por materia | `VALORACION` con 3 criterios (`dominio_tema`, `claridad`, `puntualidad`) y la `puntuacion` calculada. El promedio pasa de `TUTOR` a `TUTOR_MATERIA`. |
| C6 | Aceptar solicitudes en otros horarios | Nuevo estado `CONTRAPROPUESTA` y columna `fecha_hora_contrapropuesta`. El plazo de respuesta pasa de 24 h a 48 h. |
| C7 | Límite de carga horaria del tutor | Parámetro `MAX_HORAS_SEMANA_TUTOR = 10`. |
| C8 | Relacionar al administrador con todo | Nueva tabla `BITACORA_ADMIN`. |
| C9 | Aulas libres según el PDF del Centro de Cómputo | Nueva tabla `HORARIO_AULA_LIBRE` (aula, periodo, día, hora de inicio y fin, y el administrador que lo registró). Un `EXCLUDE` impide bloques superpuestos en la misma aula. |
| C10 | El tutor publica sus horas libres y el estudiante elige | `DISPONIBILIDAD` ahora pertenece al tutor (`id_tutor`, `activo`). `SOLICITUD_TUTORIA` guarda el horario elegido (`id_disponibilidad`). |

**Por confirmar con el equipo**
- En qué semestre está Taller de Grado I en la malla oficial (se asumió 9no).
- Qué límite de tiempo pidió quitar el docente.

**Aviso:** los scripts 02 a 05 anteriores no son compatibles con este esquema. Se actualizan en la Etapa 2.

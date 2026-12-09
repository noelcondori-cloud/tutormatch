-- =====================================================================
-- TUTORMATCH - Script 04: BUSQUEDA DE TUTORES, VISTAS Y CONSULTAS
-- Ejecutar despues de los scripts 01, 02 y 03.
-- =====================================================================
SET search_path = tutormatch, public;

-- =====================================================================
-- 1. BUSQUEDA (lo que ve el estudiante interesado) [C10]
-- =====================================================================
-- Horarios libres publicados por tutores habilitados en una materia.
-- El estudiante elige uno; el sistema no asigna nada por su cuenta.
-- Excluye: tutores inactivos o fuera de rango de semestre, conflictos de
-- interes, al propio estudiante, y si el estudiante ya no recibe tutoria.
CREATE OR REPLACE FUNCTION fn_buscar_tutores(p_id_estudiante integer, p_id_materia smallint)
RETURNS TABLE (
    id_tutor integer, tutor text, semestre smallint,
    calificacion_materia numeric, valoraciones_materia integer,
    id_disponibilidad integer, dia text, hora_inicio time, hora_fin time)
LANGUAGE sql STABLE AS $$
    SELECT t.id_tutor,
           u.nombres || ' ' || u.apellido_paterno,
           e.semestre_actual,
           tm.calificacion_promedio, tm.total_valoraciones,
           d.id_disponibilidad,
           (ARRAY['Lunes','Martes','Miercoles','Jueves','Viernes','Sabado'])[d.dia_semana],
           d.hora_inicio, d.hora_fin
      FROM tutor_materia tm
      JOIN tutor t          ON t.id_tutor = tm.id_tutor
      JOIN estudiante e     ON e.id_estudiante = t.id_tutor
      JOIN usuario u        ON u.id_usuario = t.id_tutor
      JOIN disponibilidad d ON d.id_tutor = t.id_tutor AND d.activo
     WHERE tm.id_materia = p_id_materia
       AND tm.estado_validacion = 'APROBADO'
       AND t.estado = 'ACTIVO'
       AND u.estado = 'ACTIVO'
       AND fn_semestre_valido_tutor(t.id_tutor)
       AND t.id_tutor <> p_id_estudiante
       AND NOT fn_hay_conflicto(p_id_estudiante, t.id_tutor)
       AND fn_puede_recibir_tutoria(p_id_estudiante)
     ORDER BY tm.calificacion_promedio DESC, tm.total_valoraciones DESC, d.dia_semana, d.hora_inicio;
$$;

-- [C9] Aulas habilitadas, libres segun el PDF del Centro de Computo y sin otra sesion
CREATE OR REPLACE FUNCTION fn_aulas_libres(
    p_inicio timestamp, p_duracion smallint, p_capacidad_min smallint DEFAULT 1, p_tipo tipo_aula DEFAULT NULL)
RETURNS TABLE (id_aula smallint, codigo varchar, bloque varchar, piso smallint, capacidad smallint, tipo tipo_aula)
LANGUAGE sql STABLE AS $$
    SELECT a.id_aula, a.codigo, e.nombre, a.piso, a.capacidad, a.tipo
      FROM aula a JOIN edificio e ON e.id_edificio = a.id_edificio
     WHERE a.habilitada
       AND a.capacidad >= p_capacidad_min
       AND (p_tipo IS NULL OR a.tipo = p_tipo)
       AND fn_aula_en_horario_libre(a.id_aula, p_inicio, p_duracion)
       AND NOT EXISTS (
            SELECT 1 FROM sesion s
             WHERE s.id_aula = a.id_aula AND s.estado <> 'CANCELADA'
               AND tsrange(s.fecha_hora_inicio, s.fecha_hora_fin)
                && tsrange(p_inicio, p_inicio + make_interval(mins => p_duracion)))
     ORDER BY a.capacidad, a.codigo;
$$;

-- Materias del plan en las que el estudiante aun no tiene nota aprobatoria (>= 51)
CREATE OR REPLACE FUNCTION fn_materias_pendientes(p_id_estudiante integer)
RETURNS TABLE (id_materia smallint, sigla varchar, nombre varchar, semestre smallint, es_critica boolean)
LANGUAGE sql STABLE AS $$
    SELECT m.id_materia, m.sigla, m.nombre, pe.semestre, m.es_critica
      FROM estudiante e
      JOIN plan_estudio pe ON pe.id_carrera = e.id_carrera
      JOIN materia m ON m.id_materia = pe.id_materia AND m.activa AND NOT m.es_taller_grado
     WHERE e.id_estudiante = p_id_estudiante
       AND NOT EXISTS (SELECT 1 FROM historial_academico h
                        WHERE h.id_estudiante = e.id_estudiante AND h.id_materia = m.id_materia
                          AND h.nota_final >= 51)
     ORDER BY pe.semestre, m.sigla;
$$;

-- Agenda de un usuario (sesiones como tutor o como estudiante)
CREATE OR REPLACE FUNCTION fn_agenda_usuario(p_id_usuario integer, p_desde timestamp DEFAULT now())
RETURNS TABLE (id_sesion integer, rol text, inicio timestamp, fin timestamp, materia varchar,
               aula varchar, tipo tipo_sesion, estado estado_sesion)
LANGUAGE sql STABLE AS $$
    SELECT s.id_sesion, 'TUTOR', s.fecha_hora_inicio, s.fecha_hora_fin, m.sigla, a.codigo, s.tipo, s.estado
      FROM sesion s JOIN materia m ON m.id_materia = s.id_materia JOIN aula a ON a.id_aula = s.id_aula
     WHERE s.id_tutor = p_id_usuario AND s.fecha_hora_fin >= p_desde AND s.estado <> 'CANCELADA'
    UNION ALL
    SELECT s.id_sesion, 'ESTUDIANTE', s.fecha_hora_inicio, s.fecha_hora_fin, m.sigla, a.codigo, s.tipo, s.estado
      FROM inscripcion_sesion i
      JOIN sesion s ON s.id_sesion = i.id_sesion
      JOIN materia m ON m.id_materia = s.id_materia JOIN aula a ON a.id_aula = s.id_aula
     WHERE i.id_estudiante = p_id_usuario AND i.estado IN ('INSCRITO','ASISTIO')
       AND s.fecha_hora_fin >= p_desde AND s.estado <> 'CANCELADA'
    ORDER BY 3;
$$;

-- =====================================================================
-- 2. VISTAS OPERATIVAS
-- =====================================================================
CREATE OR REPLACE VIEW v_usuario_roles AS
SELECT u.id_usuario, u.codigo_universitario,
       u.nombres || ' ' || u.apellido_paterno || COALESCE(' ' || u.apellido_materno, '') AS nombre_completo,
       u.correo_institucional, u.estado,
       array_agg(r.nombre ORDER BY r.nombre) AS roles
  FROM usuario u
  LEFT JOIN usuario_rol ur ON ur.id_usuario = u.id_usuario
  LEFT JOIN rol r ON r.id_rol = ur.id_rol
 GROUP BY u.id_usuario;

-- Tutores habilitados con su calificacion POR MATERIA [C5]
CREATE OR REPLACE VIEW v_tutores_habilitados AS
SELECT t.id_tutor, u.nombres || ' ' || u.apellido_paterno AS tutor, c.nombre AS carrera,
       e.semestre_actual, m.sigla, m.nombre AS materia,
       tm.calificacion_promedio, tm.total_valoraciones, t.estado AS estado_tutor
  FROM tutor_materia tm
  JOIN tutor t ON t.id_tutor = tm.id_tutor
  JOIN estudiante e ON e.id_estudiante = t.id_tutor
  JOIN carrera c ON c.id_carrera = e.id_carrera
  JOIN usuario u ON u.id_usuario = t.id_tutor
  JOIN materia m ON m.id_materia = tm.id_materia
 WHERE tm.estado_validacion = 'APROBADO';

CREATE OR REPLACE VIEW v_habilitaciones_pendientes AS
SELECT tm.id_tutor, u.nombres || ' ' || u.apellido_paterno AS tutor, m.sigla, m.nombre AS materia,
       h.nota_final, tm.fecha_solicitud
  FROM tutor_materia tm
  JOIN usuario u ON u.id_usuario = tm.id_tutor
  JOIN materia m ON m.id_materia = tm.id_materia
  JOIN historial_academico h ON h.id_historial = tm.id_historial
 WHERE tm.estado_validacion = 'PENDIENTE'
 ORDER BY tm.fecha_solicitud;

-- [C9] Horarios libres de las aulas (lo registrado desde el PDF)
CREATE OR REPLACE VIEW v_horarios_aulas_libres AS
SELECT p.gestion, p.numero AS periodo, e.nombre AS bloque, a.codigo AS aula, a.piso, a.capacidad, a.tipo,
       (ARRAY['Lunes','Martes','Miercoles','Jueves','Viernes','Sabado'])[h.dia_semana] AS dia,
       h.dia_semana, h.hora_inicio, h.hora_fin,
       u.nombres || ' ' || u.apellido_paterno AS registrado_por
  FROM horario_aula_libre h
  JOIN aula a ON a.id_aula = h.id_aula
  JOIN edificio e ON e.id_edificio = a.id_edificio
  JOIN periodo_academico p ON p.id_periodo = h.id_periodo
  JOIN usuario u ON u.id_usuario = h.id_admin_registro;

-- [C10] Horarios libres publicados por cada tutor
CREATE OR REPLACE VIEW v_disponibilidad_tutores AS
SELECT d.id_disponibilidad, d.id_tutor, u.nombres || ' ' || u.apellido_paterno AS tutor,
       (ARRAY['Lunes','Martes','Miercoles','Jueves','Viernes','Sabado'])[d.dia_semana] AS dia,
       d.dia_semana, d.hora_inicio, d.hora_fin
  FROM disponibilidad d JOIN usuario u ON u.id_usuario = d.id_tutor
 WHERE d.activo;

CREATE OR REPLACE VIEW v_sesion_detalle AS
SELECT s.id_sesion, s.fecha_hora_inicio, s.fecha_hora_fin, s.duracion_min, s.tipo, s.estado,
       m.sigla, m.nombre AS materia,
       ut.nombres || ' ' || ut.apellido_paterno AS tutor,
       a.codigo AS aula, ed.nombre AS bloque,
       s.cupo_maximo,
       count(i.id_estudiante) FILTER (WHERE i.estado <> 'CANCELADO') AS inscritos,
       s.cupo_maximo - count(i.id_estudiante) FILTER (WHERE i.estado <> 'CANCELADO') AS cupos_libres
  FROM sesion s
  JOIN materia m ON m.id_materia = s.id_materia
  JOIN usuario ut ON ut.id_usuario = s.id_tutor
  JOIN aula a ON a.id_aula = s.id_aula
  JOIN edificio ed ON ed.id_edificio = a.id_edificio
  LEFT JOIN inscripcion_sesion i ON i.id_sesion = s.id_sesion
 GROUP BY s.id_sesion, m.id_materia, ut.id_usuario, a.id_aula, ed.id_edificio;

-- La anticipacion se deriva (no se guarda); la penalizacion se lee de PENALIZACION
CREATE OR REPLACE VIEW v_cancelacion_detalle AS
SELECT c.*, round(EXTRACT(EPOCH FROM (s.fecha_hora_inicio - c.fecha_hora)) / 3600.0, 2) AS anticipacion_horas,
       (c.id_usuario = s.id_tutor) AS cancelo_tutor,
       p.estado AS estado_penalizacion, tp.puntos AS puntos_penalizacion
  FROM cancelacion c
  JOIN sesion s ON s.id_sesion = c.id_sesion
  LEFT JOIN penalizacion p ON p.id_cancelacion = c.id_cancelacion
  LEFT JOIN tipo_penalizacion tp ON tp.id_tipo_penalizacion = p.id_tipo_penalizacion;

-- [C4] Historial de penalizaciones: por que bajo el indice de cada estudiante
CREATE OR REPLACE VIEW v_penalizacion_detalle AS
SELECT p.id_penalizacion, p.id_estudiante, u.nombres || ' ' || u.apellido_paterno AS estudiante,
       tp.codigo, tp.nombre AS tipo, tp.gravedad, tp.puntos, p.fecha, p.id_sesion, p.detalle,
       p.estado, p.motivo_anulacion
  FROM penalizacion p
  JOIN tipo_penalizacion tp ON tp.id_tipo_penalizacion = p.id_tipo_penalizacion
  JOIN usuario u ON u.id_usuario = p.id_estudiante;

-- [C7] Carga horaria semanal de cada tutor contra su limite
CREATE OR REPLACE VIEW v_carga_semanal_tutor AS
SELECT s.id_tutor, u.nombres || ' ' || u.apellido_paterno AS tutor,
       date_trunc('week', s.fecha_hora_inicio)::date AS semana,
       round(sum(s.duracion_min) / 60.0, 1) AS horas_programadas,
       fn_param('MAX_HORAS_SEMANA_TUTOR') AS limite_horas
  FROM sesion s JOIN usuario u ON u.id_usuario = s.id_tutor
 WHERE s.estado <> 'CANCELADA'
 GROUP BY s.id_tutor, u.nombres, u.apellido_paterno, date_trunc('week', s.fecha_hora_inicio);

-- Creditos extracurriculares por tutor (RN-33)
CREATE OR REPLACE VIEW v_creditos_tutor AS
SELECT t.id_tutor, u.nombres || ' ' || u.apellido_paterno AS tutor, t.total_horas_dictadas,
       floor(t.total_horas_dictadas / fn_param('HORAS_POR_CREDITO'))::integer AS creditos
  FROM tutor t JOIN usuario u ON u.id_usuario = t.id_tutor;

CREATE OR REPLACE VIEW v_reportes_abiertos AS
SELECT r.id_reporte, r.motivo, r.estado, r.fecha_reporte,
       ud.nombres || ' ' || ud.apellido_paterno AS denunciante,
       uo.nombres || ' ' || uo.apellido_paterno AS denunciado,
       r.id_sesion, r.descripcion
  FROM reporte r
  JOIN usuario ud ON ud.id_usuario = r.id_denunciante
  JOIN usuario uo ON uo.id_usuario = r.id_denunciado
 WHERE r.estado IN ('ABIERTO','EN_REVISION')
 ORDER BY r.fecha_reporte;

-- [C8] Bitacora legible: quien hizo que y cuando
CREATE OR REPLACE VIEW v_bitacora_admin AS
SELECT b.id_bitacora, b.fecha, u.nombres || ' ' || u.apellido_paterno AS personal, a.cargo,
       b.accion, b.tabla_afectada, b.id_registro, b.detalle
  FROM bitacora_admin b
  JOIN administrador a ON a.id_administrador = b.id_administrador
  JOIN usuario u ON u.id_usuario = b.id_administrador
 ORDER BY b.fecha DESC, b.id_bitacora DESC;

-- Usuarios en riesgo (indice bajo, a punto de suspension)
CREATE OR REPLACE VIEW v_usuarios_en_riesgo AS
SELECT e.id_estudiante, u.nombres || ' ' || u.apellido_paterno AS estudiante,
       e.indice_confiabilidad, u.estado,
       (SELECT count(*) FROM penalizacion p WHERE p.id_estudiante = e.id_estudiante AND p.estado = 'VIGENTE') AS penalizaciones_vigentes
  FROM estudiante e JOIN usuario u ON u.id_usuario = e.id_estudiante
 WHERE e.indice_confiabilidad < 80 OR u.estado = 'SUSPENDIDO'
 ORDER BY e.indice_confiabilidad;

-- =====================================================================
-- TUTORMATCH - Script 02: FUNCIONES AUXILIARES Y TRIGGERS
-- Ejecutar despues del script 01.
-- Version 2: adaptado al modelo corregido (sin pagos, penalizaciones con
-- historial, valoracion por criterios y por materia, horarios libres de
-- aulas, disponibilidad del tutor, limites de semestre y carga horaria).
-- =====================================================================
SET search_path = tutormatch, public;

-- ---------------------------------------------------------------------
-- A. FUNCIONES AUXILIARES
-- ---------------------------------------------------------------------

-- Lee un parametro de negocio de la tabla PARAMETRO
CREATE OR REPLACE FUNCTION fn_param(p_clave varchar)
RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT valor FROM parametro WHERE clave = p_clave;
$$;

-- TRUE si el usuario existe y esta ACTIVO
CREATE OR REPLACE FUNCTION fn_usuario_activo(p_id integer)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT estado = 'ACTIVO' FROM usuario WHERE id_usuario = p_id), false);
$$;

-- TRUE si el usuario tiene asignado el rol indicado (tabla USUARIO_ROL)
CREATE OR REPLACE FUNCTION fn_tiene_rol(p_id integer, p_rol varchar)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM usuario_rol ur JOIN rol r ON r.id_rol = ur.id_rol
                    WHERE ur.id_usuario = p_id AND r.nombre = upper(p_rol));
$$;

-- TRUE si existe conflicto de interes entre estudiante y tutor (en cualquier sentido)
CREATE OR REPLACE FUNCTION fn_hay_conflicto(p_a integer, p_b integer)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM conflicto_interes
                   WHERE (id_estudiante = p_a AND id_tutor = p_b)
                      OR (id_estudiante = p_b AND id_tutor = p_a));
$$;

-- Horas de una sesion
CREATE OR REPLACE FUNCTION fn_horas_sesion(p_id_sesion integer)
RETURNS numeric LANGUAGE sql STABLE AS $$
    SELECT duracion_min / 60.0 FROM sesion WHERE id_sesion = p_id_sesion;
$$;

-- Creditos extracurriculares acumulados por un tutor (RN-33)
CREATE OR REPLACE FUNCTION fn_creditos_tutor(p_id_tutor integer)
RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT floor(total_horas_dictadas / fn_param('HORAS_POR_CREDITO'))::integer
    FROM tutor WHERE id_tutor = p_id_tutor;
$$;

-- [C3] Semestre desde el cual un estudiante YA NO recibe tutoria:
-- el semestre de Taller de Grado I en el plan de su carrera; si la carrera
-- no lo tiene registrado, SEMESTRE_MAX_RECIBE + 1.
CREATE OR REPLACE FUNCTION fn_semestre_limite_recibe(p_id_estudiante integer)
RETURNS smallint LANGUAGE sql STABLE AS $$
    SELECT COALESCE(
        (SELECT min(pe.semestre)
           FROM estudiante e
           JOIN plan_estudio pe ON pe.id_carrera = e.id_carrera
           JOIN materia m ON m.id_materia = pe.id_materia AND m.es_taller_grado
          WHERE e.id_estudiante = p_id_estudiante),
        (fn_param('SEMESTRE_MAX_RECIBE') + 1)::smallint);
$$;

-- [C3] TRUE si el estudiante esta en un semestre que puede recibir tutoria
CREATE OR REPLACE FUNCTION fn_puede_recibir_tutoria(p_id_estudiante integer)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT semestre_actual < fn_semestre_limite_recibe(p_id_estudiante)
                       FROM estudiante WHERE id_estudiante = p_id_estudiante), false);
$$;

-- [C3] TRUE si el semestre del estudiante esta en el rango para ser tutor (3 a 9)
CREATE OR REPLACE FUNCTION fn_semestre_valido_tutor(p_id_estudiante integer)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT COALESCE((SELECT semestre_actual BETWEEN fn_param('SEMESTRE_MIN_TUTOR') AND fn_param('SEMESTRE_MAX_TUTOR')
                       FROM estudiante WHERE id_estudiante = p_id_estudiante), false);
$$;

-- [C7] Minutos ya programados por el tutor en la semana de una fecha (sin canceladas)
CREATE OR REPLACE FUNCTION fn_minutos_semana_tutor(p_id_tutor integer, p_fecha timestamp, p_excluir integer DEFAULT NULL)
RETURNS integer LANGUAGE sql STABLE AS $$
    SELECT COALESCE(sum(duracion_min), 0)::integer
      FROM sesion
     WHERE id_tutor = p_id_tutor
       AND estado <> 'CANCELADA'
       AND date_trunc('week', fecha_hora_inicio) = date_trunc('week', p_fecha)
       AND id_sesion IS DISTINCT FROM p_excluir;
$$;

-- [C9] TRUE si el aula esta LIBRE (segun el PDF del Centro de Computo) en ese horario
CREATE OR REPLACE FUNCTION fn_aula_en_horario_libre(p_id_aula smallint, p_inicio timestamp, p_duracion smallint)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (
        SELECT 1
          FROM horario_aula_libre h
          JOIN periodo_academico p ON p.id_periodo = h.id_periodo
         WHERE h.id_aula = p_id_aula
           AND p_inicio::date BETWEEN p.fecha_inicio AND p.fecha_fin
           AND h.dia_semana = EXTRACT(ISODOW FROM p_inicio)
           AND p_inicio::time >= h.hora_inicio
           AND (p_inicio + make_interval(mins => p_duracion))::time <= h.hora_fin);
$$;

-- [C4] Recalcula el indice: 100 menos los puntos de las penalizaciones VIGENTES
CREATE OR REPLACE FUNCTION fn_recalcular_indice(p_id_estudiante integer)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    UPDATE estudiante
       SET indice_confiabilidad = GREATEST(0, 100 - COALESCE((
               SELECT sum(tp.puntos)
                 FROM penalizacion p
                 JOIN tipo_penalizacion tp ON tp.id_tipo_penalizacion = p.id_tipo_penalizacion
                WHERE p.id_estudiante = p_id_estudiante AND p.estado = 'VIGENTE'), 0))
     WHERE id_estudiante = p_id_estudiante;
END $$;

-- [C4] Registra una penalizacion por su codigo de tipo. Devuelve su id.
-- El trigger de PENALIZACION recalcula el indice y, si corresponde, suspende.
CREATE OR REPLACE FUNCTION fn_penalizar(
    p_id_estudiante integer, p_codigo_tipo varchar,
    p_id_sesion integer DEFAULT NULL, p_id_cancelacion integer DEFAULT NULL,
    p_detalle varchar DEFAULT NULL)
RETURNS integer LANGUAGE plpgsql AS $$
DECLARE
    v_tipo smallint;
    v_id   integer;
BEGIN
    SELECT id_tipo_penalizacion INTO v_tipo
      FROM tipo_penalizacion WHERE codigo = upper(p_codigo_tipo) AND activo;
    IF v_tipo IS NULL THEN
        RAISE EXCEPTION 'Tipo de penalizacion % no existe o esta inactivo', p_codigo_tipo;
    END IF;
    INSERT INTO penalizacion (id_estudiante, id_tipo_penalizacion, id_sesion, id_cancelacion, detalle)
    VALUES (p_id_estudiante, v_tipo, p_id_sesion, p_id_cancelacion, p_detalle)
    RETURNING id_penalizacion INTO v_id;
    RETURN v_id;
END $$;

-- [C8] Registra una accion del personal administrativo en la BITACORA_ADMIN
CREATE OR REPLACE FUNCTION fn_registrar_bitacora(
    p_id_admin integer, p_accion varchar, p_tabla varchar,
    p_id_registro text DEFAULT NULL, p_detalle varchar DEFAULT NULL)
RETURNS void LANGUAGE sql AS $$
    INSERT INTO bitacora_admin (id_administrador, accion, tabla_afectada, id_registro, detalle)
    VALUES (p_id_admin, upper(p_accion), p_tabla, p_id_registro, p_detalle);
$$;

-- ---------------------------------------------------------------------
-- B. ROLES
-- ---------------------------------------------------------------------
-- Al crear un ESTUDIANTE o un TUTOR se asigna su rol automaticamente.
-- (Al personal UCB se le asigna ADMINISTRADOR o ENCARGADO_ACADEMICO en su
--  procedimiento de registro, porque depende de su funcion.)
CREATE OR REPLACE FUNCTION trg_asignar_rol_subtipo()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_rol varchar;
    v_id  integer;
BEGIN
    IF TG_TABLE_NAME = 'estudiante' THEN
        v_rol := 'ESTUDIANTE'; v_id := NEW.id_estudiante;
    ELSE
        v_rol := 'TUTOR';      v_id := NEW.id_tutor;
    END IF;

    INSERT INTO usuario_rol (id_usuario, id_rol)
    SELECT v_id, id_rol FROM rol WHERE nombre = v_rol
    ON CONFLICT DO NOTHING;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_estudiante_rol AFTER INSERT ON estudiante FOR EACH ROW EXECUTE FUNCTION trg_asignar_rol_subtipo();
CREATE TRIGGER tg_tutor_rol      AFTER INSERT ON tutor      FOR EACH ROW EXECUTE FUNCTION trg_asignar_rol_subtipo();

-- Coherencia de roles:
--  - ESTUDIANTE y TUTOR solo si existe el perfil; no se quitan mientras exista.
--  - ADMINISTRADOR y ENCARGADO_ACADEMICO solo para personal UCB (subtipo ADMINISTRADOR).
CREATE OR REPLACE FUNCTION trg_usuario_rol_validar()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_rol varchar;
    v_id  integer;
BEGIN
    v_id := CASE WHEN TG_OP = 'DELETE' THEN OLD.id_usuario ELSE NEW.id_usuario END;
    SELECT nombre INTO v_rol FROM rol
     WHERE id_rol = CASE WHEN TG_OP = 'DELETE' THEN OLD.id_rol ELSE NEW.id_rol END;

    IF TG_OP = 'INSERT' THEN
        IF v_rol IN ('ADMINISTRADOR','ENCARGADO_ACADEMICO')
           AND NOT EXISTS (SELECT 1 FROM administrador WHERE id_administrador = v_id) THEN
            RAISE EXCEPTION 'El rol % es solo para personal UCB (usuario %)', v_rol, v_id;
        END IF;
        IF v_rol = 'ESTUDIANTE' AND NOT EXISTS (SELECT 1 FROM estudiante WHERE id_estudiante = v_id)
        OR v_rol = 'TUTOR'      AND NOT EXISTS (SELECT 1 FROM tutor      WHERE id_tutor      = v_id) THEN
            RAISE EXCEPTION 'El usuario % no tiene el perfil necesario para el rol %', v_id, v_rol;
        END IF;
        RETURN NEW;
    END IF;

    -- DELETE
    IF (v_rol = 'ESTUDIANTE' AND EXISTS (SELECT 1 FROM estudiante WHERE id_estudiante = v_id))
    OR (v_rol = 'TUTOR'      AND EXISTS (SELECT 1 FROM tutor      WHERE id_tutor      = v_id)) THEN
        RAISE EXCEPTION 'No se puede quitar el rol % mientras el usuario % conserve ese perfil', v_rol, v_id;
    END IF;
    RETURN OLD;
END $$;

CREATE TRIGGER tg_usuario_rol_validar BEFORE INSERT OR DELETE ON usuario_rol
    FOR EACH ROW EXECUTE FUNCTION trg_usuario_rol_validar();

-- Un usuario no puede ser estudiante y personal administrativo a la vez (RN-02)
CREATE OR REPLACE FUNCTION trg_exclusion_estudiante_admin()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_TABLE_NAME = 'estudiante' THEN
        IF EXISTS (SELECT 1 FROM administrador WHERE id_administrador = NEW.id_estudiante) THEN
            RAISE EXCEPTION 'El usuario % ya es personal administrativo', NEW.id_estudiante;
        END IF;
    ELSE
        IF EXISTS (SELECT 1 FROM estudiante WHERE id_estudiante = NEW.id_administrador) THEN
            RAISE EXCEPTION 'El usuario % ya es estudiante', NEW.id_administrador;
        END IF;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_estudiante_excl    BEFORE INSERT ON estudiante    FOR EACH ROW EXECUTE FUNCTION trg_exclusion_estudiante_admin();
CREATE TRIGGER tg_administrador_excl BEFORE INSERT ON administrador FOR EACH ROW EXECUTE FUNCTION trg_exclusion_estudiante_admin();

-- ---------------------------------------------------------------------
-- C. TUTORES
-- ---------------------------------------------------------------------
-- RN-05 [C3]: solo estudiantes ACTIVOS entre 3er y 9no semestre pueden ser tutores
CREATE OR REPLACE FUNCTION trg_tutor_validar()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_sem smallint;
BEGIN
    SELECT semestre_actual INTO v_sem FROM estudiante WHERE id_estudiante = NEW.id_tutor;
    IF NOT fn_semestre_valido_tutor(NEW.id_tutor) THEN
        RAISE EXCEPTION 'Para ser tutor se requiere estar entre el semestre % y el % (actual: %)',
            fn_param('SEMESTRE_MIN_TUTOR')::int, fn_param('SEMESTRE_MAX_TUTOR')::int, v_sem;
    END IF;
    IF NOT fn_usuario_activo(NEW.id_tutor) THEN
        RAISE EXCEPTION 'El usuario % no esta ACTIVO', NEW.id_tutor;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_tutor_validar BEFORE INSERT ON tutor
    FOR EACH ROW EXECUTE FUNCTION trg_tutor_validar();

-- RN-07: una habilitacion RECHAZADA no se reabre (el tutor debe usar otro historial)
CREATE OR REPLACE FUNCTION trg_tutor_materia_validar()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.estado_validacion = 'RECHAZADO' AND NEW.estado_validacion <> 'RECHAZADO' THEN
        RAISE EXCEPTION 'Una habilitacion RECHAZADA no se puede reabrir: el tutor debe usar otro historial';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_tutor_materia_validar BEFORE UPDATE ON tutor_materia
    FOR EACH ROW EXECUTE FUNCTION trg_tutor_materia_validar();

-- ---------------------------------------------------------------------
-- D. PENALIZACIONES Y CONFIABILIDAD [C4] (RN-25 a RN-27)
-- ---------------------------------------------------------------------
-- Solo se permite pasar de VIGENTE a ANULADA (y una ANULADA no vuelve)
CREATE OR REPLACE FUNCTION trg_penalizacion_validar()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF (NEW.id_estudiante, NEW.id_tipo_penalizacion, NEW.id_sesion, NEW.id_cancelacion, NEW.fecha)
       IS DISTINCT FROM (OLD.id_estudiante, OLD.id_tipo_penalizacion, OLD.id_sesion, OLD.id_cancelacion, OLD.fecha) THEN
        RAISE EXCEPTION 'Los datos de una penalizacion no se modifican; solo puede anularse';
    END IF;
    IF OLD.estado = 'ANULADA' AND NEW.estado <> 'ANULADA' THEN
        RAISE EXCEPTION 'La penalizacion % ya fue anulada', OLD.id_penalizacion;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_penalizacion_validar BEFORE UPDATE ON penalizacion
    FOR EACH ROW EXECUTE FUNCTION trg_penalizacion_validar();

-- Toda penalizacion nueva o anulada recalcula el indice del estudiante
CREATE OR REPLACE FUNCTION trg_penalizacion_indice()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_recalcular_indice(NEW.id_estudiante);
    RETURN NEW;
END $$;

CREATE TRIGGER tg_penalizacion_indice AFTER INSERT OR UPDATE OF estado ON penalizacion
    FOR EACH ROW EXECUTE FUNCTION trg_penalizacion_indice();

-- RN-27: si el indice baja de 60 (o sigue bajando estando bajo 60) el usuario se suspende
CREATE OR REPLACE FUNCTION trg_estudiante_suspender()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.indice_confiabilidad < fn_param('INDICE_SUSPENSION')
       AND NEW.indice_confiabilidad < OLD.indice_confiabilidad THEN
        UPDATE usuario SET estado = 'SUSPENDIDO'
         WHERE id_usuario = NEW.id_estudiante AND estado = 'ACTIVO';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_estudiante_suspender AFTER UPDATE OF indice_confiabilidad ON estudiante
    FOR EACH ROW EXECUTE FUNCTION trg_estudiante_suspender();

-- ---------------------------------------------------------------------
-- E. SOLICITUDES DE TUTORIA [C3] [C6] [C10]
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_solicitud_validar()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_validacion   estado_validacion;
    v_estado_tutor estado_tutor;
    v_disp         disponibilidad%ROWTYPE;
BEGIN
    IF TG_OP = 'INSERT' THEN
        -- RN-04: usuarios activos
        IF NOT fn_usuario_activo(NEW.id_estudiante) THEN
            RAISE EXCEPTION 'El estudiante % no esta ACTIVO y no puede enviar solicitudes', NEW.id_estudiante;
        END IF;
        IF NOT fn_usuario_activo(NEW.id_tutor) THEN
            RAISE EXCEPTION 'El tutor % no esta ACTIVO', NEW.id_tutor;
        END IF;
        -- [C3] el estudiante debe estar antes de Taller de Grado I
        IF NOT fn_puede_recibir_tutoria(NEW.id_estudiante) THEN
            RAISE EXCEPTION 'El estudiante % ya no recibe tutoria: desde el semestre % cursa Taller de Grado',
                NEW.id_estudiante, fn_semestre_limite_recibe(NEW.id_estudiante);
        END IF;
        -- RN-08: materia aprobada y tutor activo
        SELECT tm.estado_validacion, t.estado INTO v_validacion, v_estado_tutor
          FROM tutor_materia tm JOIN tutor t ON t.id_tutor = tm.id_tutor
         WHERE tm.id_tutor = NEW.id_tutor AND tm.id_materia = NEW.id_materia;
        IF v_validacion <> 'APROBADO' OR v_estado_tutor <> 'ACTIVO' THEN
            RAISE EXCEPTION 'El tutor no esta habilitado (APROBADO y ACTIVO) en esa materia';
        END IF;
        -- RN-15: conflicto de intereses
        IF fn_hay_conflicto(NEW.id_estudiante, NEW.id_tutor) THEN
            RAISE EXCEPTION 'Existe un conflicto de intereses entre el estudiante y el tutor';
        END IF;
        -- [C10] el horario elegido debe ser uno ACTIVO publicado por ese tutor,
        -- y la fecha/hora pedida debe caer dentro de ese bloque
        SELECT * INTO v_disp FROM disponibilidad WHERE id_disponibilidad = NEW.id_disponibilidad;
        IF v_disp.id_tutor <> NEW.id_tutor OR NOT v_disp.activo THEN
            RAISE EXCEPTION 'El horario % no es un horario libre vigente del tutor %', NEW.id_disponibilidad, NEW.id_tutor;
        END IF;
        IF EXTRACT(ISODOW FROM NEW.fecha_hora_propuesta) <> v_disp.dia_semana
           OR NEW.fecha_hora_propuesta::time < v_disp.hora_inicio
           OR (NEW.fecha_hora_propuesta + make_interval(mins => NEW.duracion_min))::time > v_disp.hora_fin THEN
            RAISE EXCEPTION 'La fecha pedida no cae dentro del horario libre del tutor (dia %, % a %)',
                v_disp.dia_semana, v_disp.hora_inicio, v_disp.hora_fin;
        END IF;
        -- RN-16: anticipacion
        IF NEW.fecha_hora_propuesta < now() + make_interval(hours => fn_param('SOLICITUD_MIN_HORAS')::int) THEN
            RAISE EXCEPTION 'La solicitud requiere al menos % horas de anticipacion', fn_param('SOLICITUD_MIN_HORAS')::int;
        END IF;
        IF NEW.fecha_hora_propuesta > now() + make_interval(days => fn_param('SOLICITUD_MAX_DIAS')::int) THEN
            RAISE EXCEPTION 'La solicitud admite como maximo % dias de anticipacion', fn_param('SOLICITUD_MAX_DIAS')::int;
        END IF;
        -- RN-18: maximo de solicitudes abiertas
        IF (SELECT count(*) FROM solicitud_tutoria
             WHERE id_estudiante = NEW.id_estudiante AND estado IN ('PENDIENTE','CONTRAPROPUESTA'))
           >= fn_param('SOLICITUD_MAX_PENDIENTES') THEN
            RAISE EXCEPTION 'Maximo % solicitudes abiertas simultaneas', fn_param('SOLICITUD_MAX_PENDIENTES')::int;
        END IF;
        NEW.estado := 'PENDIENTE';
        NEW.fecha_hora_contrapropuesta := NULL;
    ELSE
        IF NEW.estado <> OLD.estado THEN
            -- Transiciones validas:
            --   PENDIENTE       -> CONTRAPROPUESTA | ACEPTADA | RECHAZADA | EXPIRADA | CANCELADA
            --   CONTRAPROPUESTA -> ACEPTADA | RECHAZADA | EXPIRADA | CANCELADA
            IF OLD.estado NOT IN ('PENDIENTE','CONTRAPROPUESTA')
               OR (OLD.estado = 'CONTRAPROPUESTA' AND NEW.estado IN ('PENDIENTE','CONTRAPROPUESTA')) THEN
                RAISE EXCEPTION 'La solicitud % ya esta % y no puede pasar a %', OLD.id_solicitud, OLD.estado, NEW.estado;
            END IF;
            -- [C6] la contrapropuesta debe ser futura y con la anticipacion minima
            IF NEW.estado = 'CONTRAPROPUESTA'
               AND NEW.fecha_hora_contrapropuesta < now() + make_interval(hours => fn_param('SOLICITUD_MIN_HORAS')::int) THEN
                RAISE EXCEPTION 'El nuevo horario requiere al menos % horas de anticipacion', fn_param('SOLICITUD_MIN_HORAS')::int;
            END IF;
            NEW.fecha_respuesta := now();
        END IF;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_solicitud_validar BEFORE INSERT OR UPDATE ON solicitud_tutoria
    FOR EACH ROW EXECUTE FUNCTION trg_solicitud_validar();

-- ---------------------------------------------------------------------
-- F. SESIONES [C3] [C7] [C9]
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_sesion_validar()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_validacion   estado_validacion;
    v_estado_tutor estado_tutor;
    v_aula         RECORD;
    v_minutos      integer;
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NOT fn_usuario_activo(NEW.id_tutor) THEN
            RAISE EXCEPTION 'El tutor % no esta ACTIVO y no puede dictar sesiones', NEW.id_tutor;
        END IF;
        IF NOT fn_semestre_valido_tutor(NEW.id_tutor) THEN                         -- [C3]
            RAISE EXCEPTION 'El tutor % ya no esta en el rango de semestres para dictar tutorias', NEW.id_tutor;
        END IF;
        SELECT tm.estado_validacion, t.estado INTO v_validacion, v_estado_tutor
          FROM tutor_materia tm JOIN tutor t ON t.id_tutor = tm.id_tutor
         WHERE tm.id_tutor = NEW.id_tutor AND tm.id_materia = NEW.id_materia;
        IF v_validacion <> 'APROBADO' OR v_estado_tutor <> 'ACTIVO' THEN
            RAISE EXCEPTION 'El tutor no esta habilitado (APROBADO y ACTIVO) en esa materia';
        END IF;
        SELECT habilitada, capacidad, codigo INTO v_aula FROM aula WHERE id_aula = NEW.id_aula;
        IF NOT v_aula.habilitada THEN
            RAISE EXCEPTION 'El aula % no esta habilitada', v_aula.codigo;                 -- RN-12
        END IF;
        IF NEW.cupo_maximo > v_aula.capacidad THEN
            RAISE EXCEPTION 'El cupo (%) supera la capacidad del aula (%)', NEW.cupo_maximo, v_aula.capacidad;  -- RN-20
        END IF;
        IF NEW.fecha_hora_inicio < now() THEN
            RAISE EXCEPTION 'No se puede programar una sesion en el pasado';
        END IF;
        -- [C9] el aula debe estar libre segun el horario del Centro de Computo
        IF NOT fn_aula_en_horario_libre(NEW.id_aula, NEW.fecha_hora_inicio, NEW.duracion_min) THEN
            RAISE EXCEPTION 'El aula % no tiene un horario libre registrado para % (% min)',
                v_aula.codigo, NEW.fecha_hora_inicio, NEW.duracion_min;
        END IF;
        -- [C7] limite de carga horaria semanal del tutor
        v_minutos := fn_minutos_semana_tutor(NEW.id_tutor, NEW.fecha_hora_inicio);
        IF v_minutos + NEW.duracion_min > fn_param('MAX_HORAS_SEMANA_TUTOR') * 60 THEN
            RAISE EXCEPTION 'El tutor superaria su limite de % horas semanales (ya tiene % h programadas)',
                fn_param('MAX_HORAS_SEMANA_TUTOR')::int, round(v_minutos / 60.0, 1);
        END IF;
        NEW.estado := 'PROGRAMADA';      -- una sesion nueva nace siempre PROGRAMADA
    ELSE
        -- RN-23: transiciones validas
        IF OLD.estado <> NEW.estado THEN
            IF OLD.estado <> 'PROGRAMADA' THEN
                RAISE EXCEPTION 'La sesion % esta % y ya no cambia de estado', OLD.id_sesion, OLD.estado;
            END IF;
            IF NEW.estado IN ('REALIZADA','NO_REALIZADA') AND now() < OLD.fecha_hora_fin THEN
                RAISE EXCEPTION 'Solo se puede marcar % despues de la hora de fin (%)', NEW.estado, OLD.fecha_hora_fin;
            END IF;
        END IF;
        -- Una sesion con inscritos no cambia de tutor, aula u horario por UPDATE directo
        IF (NEW.id_tutor, NEW.id_materia, NEW.id_aula, NEW.fecha_hora_inicio, NEW.duracion_min)
           IS DISTINCT FROM (OLD.id_tutor, OLD.id_materia, OLD.id_aula, OLD.fecha_hora_inicio, OLD.duracion_min)
           AND EXISTS (SELECT 1 FROM inscripcion_sesion WHERE id_sesion = OLD.id_sesion AND estado <> 'CANCELADO') THEN
            RAISE EXCEPTION 'No se puede modificar tutor, aula u horario de una sesion con inscritos';
        END IF;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_sesion_validar BEFORE INSERT OR UPDATE ON sesion
    FOR EACH ROW EXECUTE FUNCTION trg_sesion_validar();

-- Efectos al cambiar el estado de la sesion
CREATE OR REPLACE FUNCTION trg_sesion_estado()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.estado = OLD.estado THEN RETURN NEW; END IF;

    IF NEW.estado = 'REALIZADA' THEN                       -- RN-33: suma horas (creditos)
        UPDATE tutor SET total_horas_dictadas = total_horas_dictadas + NEW.duracion_min / 60.0
         WHERE id_tutor = NEW.id_tutor;
    ELSIF NEW.estado = 'NO_REALIZADA' THEN                 -- RN-26: el tutor no se presento
        PERFORM fn_penalizar(NEW.id_tutor, 'INASISTENCIA_TUTOR', NEW.id_sesion, NULL,
                             'Sesion sin asistencia registrada');
        UPDATE inscripcion_sesion SET estado = 'CANCELADO'
         WHERE id_sesion = NEW.id_sesion AND estado = 'INSCRITO';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_sesion_estado AFTER UPDATE OF estado ON sesion
    FOR EACH ROW EXECUTE FUNCTION trg_sesion_estado();

-- ---------------------------------------------------------------------
-- G. INSCRIPCIONES
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_inscripcion_validar()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_s sesion%ROWTYPE;
    v_inscritos integer;
BEGIN
    IF TG_OP = 'INSERT' THEN
        -- Bloquea la fila de la sesion para que dos inscripciones simultaneas no pasen el cupo
        SELECT * INTO v_s FROM sesion WHERE id_sesion = NEW.id_sesion FOR UPDATE;

        IF v_s.estado <> 'PROGRAMADA' THEN
            RAISE EXCEPTION 'La sesion % esta % y no admite inscripciones', v_s.id_sesion, v_s.estado;
        END IF;
        IF NOT fn_usuario_activo(NEW.id_estudiante) THEN                          -- RN-04
            RAISE EXCEPTION 'El estudiante % no esta ACTIVO', NEW.id_estudiante;
        END IF;
        IF NOT fn_puede_recibir_tutoria(NEW.id_estudiante) THEN                   -- [C3]
            RAISE EXCEPTION 'El estudiante % ya no recibe tutoria (cursa Taller de Grado)', NEW.id_estudiante;
        END IF;
        IF NEW.id_estudiante = v_s.id_tutor THEN                                  -- RN-14
            RAISE EXCEPTION 'Un tutor no puede inscribirse en su propia sesion';
        END IF;
        IF fn_hay_conflicto(NEW.id_estudiante, v_s.id_tutor) THEN                 -- RN-15
            RAISE EXCEPTION 'Existe un conflicto de intereses con el tutor de la sesion';
        END IF;
        SELECT count(*) INTO v_inscritos FROM inscripcion_sesion
         WHERE id_sesion = NEW.id_sesion AND estado <> 'CANCELADO';
        IF v_inscritos >= v_s.cupo_maximo THEN                                    -- RN-20
            RAISE EXCEPTION 'La sesion % ya no tiene cupo (% de %)', v_s.id_sesion, v_inscritos, v_s.cupo_maximo;
        END IF;
        -- RN-21: el estudiante no puede tener dos sesiones que se crucen
        IF EXISTS (
            SELECT 1 FROM inscripcion_sesion i JOIN sesion o ON o.id_sesion = i.id_sesion
             WHERE i.id_estudiante = NEW.id_estudiante
               AND i.estado IN ('INSCRITO','ASISTIO')
               AND o.estado <> 'CANCELADA'
               AND tsrange(o.fecha_hora_inicio, o.fecha_hora_fin) && tsrange(v_s.fecha_hora_inicio, v_s.fecha_hora_fin)) THEN
            RAISE EXCEPTION 'El estudiante ya esta inscrito en otra sesion que se cruza en horario';
        END IF;
        -- tampoco puede estar dictando una sesion que se cruce
        IF EXISTS (
            SELECT 1 FROM sesion o
             WHERE o.id_tutor = NEW.id_estudiante AND o.estado <> 'CANCELADA'
               AND tsrange(o.fecha_hora_inicio, o.fecha_hora_fin) && tsrange(v_s.fecha_hora_inicio, v_s.fecha_hora_fin)) THEN
            RAISE EXCEPTION 'El estudiante dicta una sesion que se cruza en horario';
        END IF;
        NEW.estado := 'INSCRITO';
    ELSE
        IF OLD.estado IN ('CANCELADO','ASISTIO','NO_ASISTIO') AND NEW.estado <> OLD.estado THEN
            RAISE EXCEPTION 'La inscripcion ya esta % y no puede cambiar', OLD.estado;
        END IF;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_inscripcion_validar BEFORE INSERT OR UPDATE ON inscripcion_sesion
    FOR EACH ROW EXECUTE FUNCTION trg_inscripcion_validar();

-- RN-26 [C4]: estudiante que no asiste sin cancelar -> penalizacion gravedad 4
CREATE OR REPLACE FUNCTION trg_inscripcion_estado()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.estado = 'NO_ASISTIO' AND OLD.estado <> 'NO_ASISTIO' THEN
        PERFORM fn_penalizar(NEW.id_estudiante, 'INASISTENCIA_ESTUDIANTE', NEW.id_sesion);
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_inscripcion_estado AFTER UPDATE OF estado ON inscripcion_sesion
    FOR EACH ROW EXECUTE FUNCTION trg_inscripcion_estado();

-- ---------------------------------------------------------------------
-- H. CANCELACIONES (RN-25 y RN-28)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_cancelacion_antes()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_s sesion%ROWTYPE;
BEGIN
    SELECT * INTO v_s FROM sesion WHERE id_sesion = NEW.id_sesion FOR UPDATE;
    IF v_s.estado <> 'PROGRAMADA' THEN
        RAISE EXCEPTION 'Solo se pueden cancelar sesiones PROGRAMADAS (estado actual: %)', v_s.estado;
    END IF;
    -- Solo cancela el tutor o un estudiante inscrito
    IF NEW.id_usuario <> v_s.id_tutor AND NOT EXISTS (
        SELECT 1 FROM inscripcion_sesion
         WHERE id_sesion = NEW.id_sesion AND id_estudiante = NEW.id_usuario AND estado = 'INSCRITO') THEN
        RAISE EXCEPTION 'El usuario % no es el tutor ni un inscrito vigente de la sesion', NEW.id_usuario;
    END IF;
    IF NEW.fecha_hora > v_s.fecha_hora_inicio THEN
        RAISE EXCEPTION 'La sesion ya comenzo y no se puede cancelar';
    END IF;
    -- La justificacion nace sin aprobar: solo un administrador la aprueba despues
    NEW.justificacion_aprobada := false;
    NEW.id_admin_aprobador := NULL;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_cancelacion_antes BEFORE INSERT ON cancelacion
    FOR EACH ROW EXECUTE FUNCTION trg_cancelacion_antes();

CREATE OR REPLACE FUNCTION trg_cancelacion_despues()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_s sesion%ROWTYPE;
    v_horas numeric;
BEGIN
    SELECT * INTO v_s FROM sesion WHERE id_sesion = NEW.id_sesion;
    v_horas := EXTRACT(EPOCH FROM (v_s.fecha_hora_inicio - NEW.fecha_hora)) / 3600.0;

    -- RN-25 [C4]: cancelar con menos de 2 h -> penalizacion CANCELACION_TARDIA (gravedad 2)
    IF v_horas < fn_param('CANCEL_MIN_HORAS') THEN
        PERFORM fn_penalizar(NEW.id_usuario, 'CANCELACION_TARDIA', NEW.id_sesion, NEW.id_cancelacion,
                             format('Cancelo con %s h de anticipacion', round(v_horas, 1)));
    END IF;

    IF NEW.id_usuario = v_s.id_tutor THEN
        -- RN-28: cancela el tutor -> se cancela la sesion y todas sus inscripciones
        UPDATE sesion SET estado = 'CANCELADA' WHERE id_sesion = NEW.id_sesion;
        UPDATE inscripcion_sesion SET estado = 'CANCELADO'
         WHERE id_sesion = NEW.id_sesion AND estado = 'INSCRITO';
    ELSE
        -- cancela un estudiante: solo su inscripcion
        UPDATE inscripcion_sesion SET estado = 'CANCELADO'
         WHERE id_sesion = NEW.id_sesion AND id_estudiante = NEW.id_usuario;
        -- una sesion individual sin inscritos queda cancelada
        IF v_s.tipo = 'INDIVIDUAL' AND NOT EXISTS (
            SELECT 1 FROM inscripcion_sesion WHERE id_sesion = NEW.id_sesion AND estado = 'INSCRITO') THEN
            UPDATE sesion SET estado = 'CANCELADA' WHERE id_sesion = NEW.id_sesion;
        END IF;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_cancelacion_despues AFTER INSERT ON cancelacion
    FOR EACH ROW EXECUTE FUNCTION trg_cancelacion_despues();

-- ---------------------------------------------------------------------
-- I. VALORACIONES [C5] (RN-29 y RN-30)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_valoracion_validar()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_ins estado_inscripcion;
    v_s sesion%ROWTYPE;
BEGIN
    SELECT i.estado INTO v_ins FROM inscripcion_sesion i
     WHERE i.id_sesion = NEW.id_sesion AND i.id_estudiante = NEW.id_estudiante;
    SELECT * INTO v_s FROM sesion WHERE id_sesion = NEW.id_sesion;

    IF v_ins <> 'ASISTIO' OR v_s.estado <> 'REALIZADA' THEN
        RAISE EXCEPTION 'Solo valora quien ASISTIO a una sesion REALIZADA';
    END IF;
    IF NEW.fecha > v_s.fecha_hora_fin + make_interval(days => fn_param('VALORACION_MAX_DIAS')::int) THEN
        RAISE EXCEPTION 'El plazo de % dias para valorar ya vencio', fn_param('VALORACION_MAX_DIAS')::int;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_valoracion_validar BEFORE INSERT ON valoracion
    FOR EACH ROW EXECUTE FUNCTION trg_valoracion_validar();

-- Actualiza el promedio del tutor EN ESA MATERIA y revisa su estado global (RN-30)
CREATE OR REPLACE FUNCTION trg_valoracion_promedio()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    v_tutor   integer;
    v_materia smallint;
    v_prom    numeric(3,2);
    v_total   integer;
BEGIN
    SELECT id_tutor, id_materia INTO v_tutor, v_materia FROM sesion WHERE id_sesion = NEW.id_sesion;

    -- promedio por materia
    SELECT round(avg(v.puntuacion), 2), count(*) INTO v_prom, v_total
      FROM valoracion v JOIN sesion s ON s.id_sesion = v.id_sesion
     WHERE s.id_tutor = v_tutor AND s.id_materia = v_materia;
    UPDATE tutor_materia
       SET calificacion_promedio = v_prom, total_valoraciones = v_total
     WHERE id_tutor = v_tutor AND id_materia = v_materia;

    -- revision global del tutor: muchas valoraciones con promedio bajo
    SELECT round(avg(v.puntuacion), 2), count(*) INTO v_prom, v_total
      FROM valoracion v JOIN sesion s ON s.id_sesion = v.id_sesion
     WHERE s.id_tutor = v_tutor;
    IF v_total >= fn_param('TUTOR_REVISION_MIN_VALORACIONES') AND v_prom < fn_param('TUTOR_REVISION_PROMEDIO') THEN
        UPDATE tutor SET estado = 'EN_REVISION' WHERE id_tutor = v_tutor AND estado = 'ACTIVO';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_valoracion_promedio AFTER INSERT ON valoracion
    FOR EACH ROW EXECUTE FUNCTION trg_valoracion_promedio();

-- ---------------------------------------------------------------------
-- J. REPORTES
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_reporte_validar()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND OLD.estado IN ('RESUELTO','DESCARTADO') AND NEW.estado <> OLD.estado THEN
        RAISE EXCEPTION 'El reporte % ya esta cerrado', OLD.id_reporte;
    END IF;
    IF NEW.estado IN ('RESUELTO','DESCARTADO') AND NEW.fecha_resolucion IS NULL THEN
        NEW.fecha_resolucion := now();
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER tg_reporte_validar BEFORE INSERT OR UPDATE ON reporte
    FOR EACH ROW EXECUTE FUNCTION trg_reporte_validar();

-- ---------------------------------------------------------------------
-- K. RN-03: PROHIBIR BORRADO FISICO (se cambia el estado, no se borra)
--    y BITACORA inmutable (no se modifica ni se borra)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION trg_no_borrar()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'No se permite % en %: el historial se conserva', TG_OP, TG_TABLE_NAME;
END $$;

CREATE TRIGGER tg_usuario_no_borrar      BEFORE DELETE ON usuario      FOR EACH ROW EXECUTE FUNCTION trg_no_borrar();
CREATE TRIGGER tg_sesion_no_borrar       BEFORE DELETE ON sesion       FOR EACH ROW EXECUTE FUNCTION trg_no_borrar();
CREATE TRIGGER tg_valoracion_no_borrar   BEFORE DELETE ON valoracion   FOR EACH ROW EXECUTE FUNCTION trg_no_borrar();
CREATE TRIGGER tg_penalizacion_no_borrar BEFORE DELETE ON penalizacion FOR EACH ROW EXECUTE FUNCTION trg_no_borrar();
CREATE TRIGGER tg_bitacora_inmutable     BEFORE UPDATE OR DELETE ON bitacora_admin FOR EACH ROW EXECUTE FUNCTION trg_no_borrar();

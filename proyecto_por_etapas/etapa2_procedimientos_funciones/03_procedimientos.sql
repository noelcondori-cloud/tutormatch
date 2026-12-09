-- =====================================================================
-- TUTORMATCH - Script 03: PROCEDIMIENTOS ALMACENADOS
-- Ejecutar despues de los scripts 01 y 02. Se invocan con CALL.
-- Cada procedimiento es una transaccion atomica: si algo falla, no queda
-- nada a medias. Las reglas finas las garantizan los triggers del script 02.
-- Toda accion del personal administrativo queda en BITACORA_ADMIN [C8].
-- =====================================================================
SET search_path = tutormatch, public;

-- Verifica que quien invoca sea personal UCB ACTIVO con el rol indicado [C2]
CREATE OR REPLACE FUNCTION fn_exigir_rol(p_id integer, p_rol varchar)
RETURNS void LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM administrador a JOIN usuario u ON u.id_usuario = a.id_administrador
                    WHERE a.id_administrador = p_id AND u.estado = 'ACTIVO')
       OR NOT fn_tiene_rol(p_id, p_rol) THEN
        RAISE EXCEPTION 'El usuario % no tiene el rol % (o no esta activo)', p_id, upper(p_rol);
    END IF;
END $$;

CREATE OR REPLACE FUNCTION fn_exigir_admin(p_id integer)
RETURNS void LANGUAGE sql STABLE AS $$ SELECT fn_exigir_rol(p_id, 'ADMINISTRADOR'); $$;

CREATE OR REPLACE FUNCTION fn_exigir_encargado(p_id integer)
RETURNS void LANGUAGE sql STABLE AS $$ SELECT fn_exigir_rol(p_id, 'ENCARGADO_ACADEMICO'); $$;

-- =====================================================================
-- 1. CATALOGOS
-- =====================================================================
CREATE OR REPLACE PROCEDURE sp_crear_facultad(p_nombre varchar, INOUT p_id smallint DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO facultad (nombre) VALUES (trim(p_nombre)) RETURNING id_facultad INTO p_id;
END $$;

CREATE OR REPLACE PROCEDURE sp_crear_carrera(p_nombre varchar, p_id_facultad smallint, INOUT p_id smallint DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO carrera (nombre, id_facultad) VALUES (trim(p_nombre), p_id_facultad)
    RETURNING id_carrera INTO p_id;
END $$;

-- p_es_taller_grado = true para Taller de Grado I [C3]
CREATE OR REPLACE PROCEDURE sp_crear_materia(
    p_sigla varchar, p_nombre varchar, p_es_critica boolean DEFAULT false,
    p_es_taller_grado boolean DEFAULT false, INOUT p_id smallint DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO materia (sigla, nombre, es_critica, es_taller_grado)
    VALUES (upper(trim(p_sigla)), trim(p_nombre), p_es_critica, p_es_taller_grado)
    RETURNING id_materia INTO p_id;
END $$;

-- Agrega (o corrige) una materia al plan de estudio de una carrera
CREATE OR REPLACE PROCEDURE sp_asignar_materia_plan(p_id_carrera smallint, p_id_materia smallint, p_semestre smallint)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO plan_estudio (id_carrera, id_materia, semestre)
    VALUES (p_id_carrera, p_id_materia, p_semestre)
    ON CONFLICT (id_carrera, id_materia) DO UPDATE SET semestre = EXCLUDED.semestre;
END $$;

CREATE OR REPLACE PROCEDURE sp_crear_periodo(
    p_gestion smallint, p_numero smallint, p_inicio date, p_fin date, INOUT p_id smallint DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO periodo_academico (gestion, numero, fecha_inicio, fecha_fin)
    VALUES (p_gestion, p_numero, p_inicio, p_fin) RETURNING id_periodo INTO p_id;
END $$;

-- Registra un aula del bloque indicado (crea el bloque/edificio si no existe)
CREATE OR REPLACE PROCEDURE sp_crear_aula(
    p_id_admin integer, p_codigo varchar, p_edificio varchar, p_piso smallint, p_capacidad smallint,
    p_tipo tipo_aula, INOUT p_id smallint DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE v_edif smallint;
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    INSERT INTO edificio (nombre) VALUES (trim(p_edificio)) ON CONFLICT (nombre) DO NOTHING;
    SELECT id_edificio INTO v_edif FROM edificio WHERE nombre = trim(p_edificio);

    INSERT INTO aula (codigo, id_edificio, piso, capacidad, tipo)
    VALUES (upper(trim(p_codigo)), v_edif, p_piso, p_capacidad, p_tipo)
    RETURNING id_aula INTO p_id;
    PERFORM fn_registrar_bitacora(p_id_admin, 'CREAR_AULA', 'aula', p_id::text, upper(trim(p_codigo)));
END $$;

CREATE OR REPLACE PROCEDURE sp_habilitar_aula(p_id_admin integer, p_id_aula smallint, p_habilitada boolean)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    UPDATE aula SET habilitada = p_habilitada WHERE id_aula = p_id_aula;
    IF NOT FOUND THEN RAISE EXCEPTION 'Aula % no existe', p_id_aula; END IF;
    PERFORM fn_registrar_bitacora(p_id_admin, CASE WHEN p_habilitada THEN 'HABILITAR_AULA' ELSE 'DESHABILITAR_AULA' END,
                                  'aula', p_id_aula::text);
END $$;

-- [C9] El administrador registra un horario libre del aula (copiado del PDF del Centro de Computo)
CREATE OR REPLACE PROCEDURE sp_registrar_horario_libre(
    p_id_admin integer, p_id_aula smallint, p_id_periodo smallint, p_dia smallint,
    p_inicio time, p_fin time, INOUT p_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    INSERT INTO horario_aula_libre (id_aula, id_periodo, dia_semana, hora_inicio, hora_fin, id_admin_registro)
    VALUES (p_id_aula, p_id_periodo, p_dia, p_inicio, p_fin, p_id_admin)
    RETURNING id_horario_libre INTO p_id;
    PERFORM fn_registrar_bitacora(p_id_admin, 'REGISTRAR_HORARIO_LIBRE', 'horario_aula_libre', p_id::text,
                                  format('aula %s, dia %s, %s-%s', p_id_aula, p_dia, p_inicio, p_fin));
END $$;

-- =====================================================================
-- 2. USUARIOS Y ROLES
-- =====================================================================
CREATE OR REPLACE PROCEDURE sp_registrar_estudiante(
    p_codigo varchar, p_nombres varchar, p_ap_paterno varchar, p_ap_materno varchar,
    p_correo varchar, p_telefono varchar, p_contrasena_hash varchar,
    p_id_carrera smallint, p_semestre smallint,
    INOUT p_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO usuario (codigo_universitario, nombres, apellido_paterno, apellido_materno,
                         correo_institucional, telefono, contrasena_hash)
    VALUES (trim(p_codigo), trim(p_nombres), trim(p_ap_paterno), NULLIF(trim(p_ap_materno), ''),
            lower(trim(p_correo)), p_telefono, p_contrasena_hash)
    RETURNING id_usuario INTO p_id;

    INSERT INTO estudiante (id_estudiante, id_carrera, semestre_actual)
    VALUES (p_id, p_id_carrera, p_semestre);          -- el trigger asigna el rol ESTUDIANTE
END $$;

-- Registra personal UCB con su rol: ADMINISTRADOR o ENCARGADO_ACADEMICO [C2]
CREATE OR REPLACE PROCEDURE sp_registrar_personal(
    p_codigo varchar, p_nombres varchar, p_ap_paterno varchar, p_ap_materno varchar,
    p_correo varchar, p_telefono varchar, p_contrasena_hash varchar, p_cargo varchar,
    p_rol varchar DEFAULT 'ADMINISTRADOR', INOUT p_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    IF upper(p_rol) NOT IN ('ADMINISTRADOR','ENCARGADO_ACADEMICO') THEN
        RAISE EXCEPTION 'El personal UCB solo puede tener rol ADMINISTRADOR o ENCARGADO_ACADEMICO';
    END IF;
    INSERT INTO usuario (codigo_universitario, nombres, apellido_paterno, apellido_materno,
                         correo_institucional, telefono, contrasena_hash)
    VALUES (trim(p_codigo), trim(p_nombres), trim(p_ap_paterno), NULLIF(trim(p_ap_materno), ''),
            lower(trim(p_correo)), p_telefono, p_contrasena_hash)
    RETURNING id_usuario INTO p_id;

    INSERT INTO administrador (id_administrador, cargo) VALUES (p_id, p_cargo);
    INSERT INTO usuario_rol (id_usuario, id_rol) SELECT p_id, id_rol FROM rol WHERE nombre = upper(p_rol);
END $$;

-- Asigna un rol adicional (solo administrador). El trigger valida que tenga el perfil.
CREATE OR REPLACE PROCEDURE sp_asignar_rol(p_id_admin integer, p_id_usuario integer, p_rol varchar)
LANGUAGE plpgsql AS $$
DECLARE v_rol smallint;
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    SELECT id_rol INTO v_rol FROM rol WHERE nombre = upper(p_rol);
    IF v_rol IS NULL THEN RAISE EXCEPTION 'El rol % no existe', p_rol; END IF;
    INSERT INTO usuario_rol (id_usuario, id_rol) VALUES (p_id_usuario, v_rol) ON CONFLICT DO NOTHING;
    PERFORM fn_registrar_bitacora(p_id_admin, 'ASIGNAR_ROL', 'usuario_rol', p_id_usuario::text, upper(p_rol));
END $$;

CREATE OR REPLACE PROCEDURE sp_revocar_rol(p_id_admin integer, p_id_usuario integer, p_rol varchar)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    DELETE FROM usuario_rol
     WHERE id_usuario = p_id_usuario AND id_rol = (SELECT id_rol FROM rol WHERE nombre = upper(p_rol));
    PERFORM fn_registrar_bitacora(p_id_admin, 'REVOCAR_ROL', 'usuario_rol', p_id_usuario::text, upper(p_rol));
END $$;

CREATE OR REPLACE PROCEDURE sp_cambiar_estado_usuario(p_id_admin integer, p_id_usuario integer, p_estado estado_usuario)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    UPDATE usuario SET estado = p_estado WHERE id_usuario = p_id_usuario;
    IF NOT FOUND THEN RAISE EXCEPTION 'Usuario % no existe', p_id_usuario; END IF;
    PERFORM fn_registrar_bitacora(p_id_admin, 'CAMBIAR_ESTADO_USUARIO', 'usuario', p_id_usuario::text, p_estado::text);
END $$;

-- RN-27: el administrador revisa a un usuario SUSPENDIDO y lo reactiva.
-- Sus penalizaciones siguen en el historial: si vuelve a ser penalizado, se suspende otra vez.
CREATE OR REPLACE PROCEDURE sp_reactivar_usuario(p_id_admin integer, p_id_usuario integer, p_motivo varchar DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    UPDATE usuario SET estado = 'ACTIVO' WHERE id_usuario = p_id_usuario AND estado = 'SUSPENDIDO';
    IF NOT FOUND THEN RAISE EXCEPTION 'El usuario % no esta SUSPENDIDO', p_id_usuario; END IF;
    PERFORM fn_registrar_bitacora(p_id_admin, 'REACTIVAR_USUARIO', 'usuario', p_id_usuario::text, p_motivo);
END $$;

-- Login: devuelve hash y roles; la aplicacion compara el hash (bcrypt/argon2)
CREATE OR REPLACE FUNCTION fn_login(p_correo varchar)
RETURNS TABLE (id_usuario integer, contrasena_hash varchar, estado estado_usuario, roles text[])
LANGUAGE sql STABLE AS $$
    SELECT u.id_usuario, u.contrasena_hash, u.estado,
           COALESCE(array_agg(r.nombre ORDER BY r.nombre) FILTER (WHERE r.nombre IS NOT NULL), '{}')
      FROM usuario u
      LEFT JOIN usuario_rol ur ON ur.id_usuario = u.id_usuario
      LEFT JOIN rol r ON r.id_rol = ur.id_rol
     WHERE u.correo_institucional = lower(trim(p_correo))
     GROUP BY u.id_usuario;
$$;

CREATE OR REPLACE PROCEDURE sp_actualizar_perfil_estudiante(
    p_id_estudiante integer, p_telefono varchar, p_id_carrera smallint, p_semestre smallint)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE usuario SET telefono = p_telefono WHERE id_usuario = p_id_estudiante;
    UPDATE estudiante SET id_carrera = p_id_carrera, semestre_actual = p_semestre
     WHERE id_estudiante = p_id_estudiante;
    IF NOT FOUND THEN RAISE EXCEPTION 'Estudiante % no existe', p_id_estudiante; END IF;
END $$;

-- =====================================================================
-- 3. HISTORIAL ACADEMICO Y TUTORES (encargado academico) [C2]
-- =====================================================================
CREATE OR REPLACE PROCEDURE sp_cargar_historial(
    p_id_encargado integer, p_id_estudiante integer, p_id_materia smallint, p_id_periodo smallint,
    p_nota numeric, INOUT p_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_encargado(p_id_encargado);
    INSERT INTO historial_academico (id_estudiante, id_materia, id_periodo, nota_final, id_encargado_carga)
    VALUES (p_id_estudiante, p_id_materia, p_id_periodo, p_nota, p_id_encargado)
    ON CONFLICT (id_estudiante, id_materia, id_periodo)
    DO UPDATE SET nota_final = EXCLUDED.nota_final, id_encargado_carga = EXCLUDED.id_encargado_carga, fecha_carga = now()
    RETURNING id_historial INTO p_id;
    PERFORM fn_registrar_bitacora(p_id_encargado, 'CARGAR_NOTA', 'historial_academico', p_id::text,
                                  format('estudiante %s, materia %s, nota %s', p_id_estudiante, p_id_materia, p_nota));
END $$;

CREATE OR REPLACE PROCEDURE sp_registrar_tutor(p_id_estudiante integer, p_biografia text DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO tutor (id_tutor, biografia) VALUES (p_id_estudiante, p_biografia);
END $$;

-- El tutor pide dictar una materia; el sistema busca su mejor nota aprobatoria (>= 80)
CREATE OR REPLACE PROCEDURE sp_solicitar_habilitacion(p_id_tutor integer, p_id_materia smallint)
LANGUAGE plpgsql AS $$
DECLARE v_hist integer;
BEGIN
    SELECT id_historial INTO v_hist
      FROM historial_academico
     WHERE id_estudiante = p_id_tutor AND id_materia = p_id_materia AND habilita_tutoria
     ORDER BY nota_final DESC, id_periodo DESC LIMIT 1;
    IF v_hist IS NULL THEN
        RAISE EXCEPTION 'El tutor % no tiene nota >= 80 en la materia %', p_id_tutor, p_id_materia;
    END IF;
    INSERT INTO tutor_materia (id_tutor, id_materia, id_historial) VALUES (p_id_tutor, p_id_materia, v_hist);
END $$;

CREATE OR REPLACE PROCEDURE sp_validar_habilitacion(
    p_id_encargado integer, p_id_tutor integer, p_id_materia smallint, p_aprobar boolean,
    p_observacion varchar DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_encargado(p_id_encargado);
    UPDATE tutor_materia
       SET estado_validacion      = CASE WHEN p_aprobar THEN 'APROBADO'::estado_validacion ELSE 'RECHAZADO' END,
           id_encargado_validador = p_id_encargado,
           fecha_validacion       = now(),
           observacion            = p_observacion
     WHERE id_tutor = p_id_tutor AND id_materia = p_id_materia AND estado_validacion = 'PENDIENTE';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No hay una habilitacion PENDIENTE para el tutor % y la materia %', p_id_tutor, p_id_materia;
    END IF;
    PERFORM fn_registrar_bitacora(p_id_encargado, CASE WHEN p_aprobar THEN 'APROBAR_TUTOR' ELSE 'RECHAZAR_TUTOR' END,
                                  'tutor_materia', format('%s-%s', p_id_tutor, p_id_materia), p_observacion);
END $$;

-- Revision de un tutor EN_REVISION o SUSPENDIDO (RN-30)
CREATE OR REPLACE PROCEDURE sp_revisar_tutor(p_id_admin integer, p_id_tutor integer, p_nuevo_estado estado_tutor)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    UPDATE tutor SET estado = p_nuevo_estado WHERE id_tutor = p_id_tutor;
    IF NOT FOUND THEN RAISE EXCEPTION 'Tutor % no existe', p_id_tutor; END IF;
    PERFORM fn_registrar_bitacora(p_id_admin, 'REVISAR_TUTOR', 'tutor', p_id_tutor::text, p_nuevo_estado::text);
END $$;

-- =====================================================================
-- 4. HORARIOS LIBRES DEL TUTOR [C10]
-- =====================================================================
CREATE OR REPLACE PROCEDURE sp_publicar_disponibilidad(
    p_id_tutor integer, p_dia smallint, p_inicio time, p_fin time, INOUT p_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM tutor WHERE id_tutor = p_id_tutor AND estado = 'ACTIVO')
       OR NOT fn_usuario_activo(p_id_tutor) THEN
        RAISE EXCEPTION 'Solo un tutor ACTIVO puede publicar horarios';
    END IF;
    INSERT INTO disponibilidad (id_tutor, dia_semana, hora_inicio, hora_fin)
    VALUES (p_id_tutor, p_dia, p_inicio, p_fin) RETURNING id_disponibilidad INTO p_id;
END $$;

-- No se borra: se desactiva (las solicitudes antiguas siguen apuntando al bloque)
CREATE OR REPLACE PROCEDURE sp_retirar_disponibilidad(p_id_tutor integer, p_id_disponibilidad integer)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE disponibilidad SET activo = false
     WHERE id_disponibilidad = p_id_disponibilidad AND id_tutor = p_id_tutor AND activo;
    IF NOT FOUND THEN RAISE EXCEPTION 'Horario % no existe, no es del tutor o ya fue retirado', p_id_disponibilidad; END IF;
END $$;

-- =====================================================================
-- 5. SOLICITUDES Y SESIONES
-- =====================================================================
-- Primera aula habilitada, con capacidad y libre (segun PDF y sin otra sesion)
CREATE OR REPLACE FUNCTION fn_primera_aula_libre(p_inicio timestamp, p_duracion smallint, p_capacidad smallint)
RETURNS smallint LANGUAGE sql STABLE AS $$
    SELECT a.id_aula
      FROM aula a
     WHERE a.habilitada AND a.capacidad >= p_capacidad
       AND fn_aula_en_horario_libre(a.id_aula, p_inicio, p_duracion)
       AND NOT EXISTS (SELECT 1 FROM sesion s
                        WHERE s.id_aula = a.id_aula AND s.estado <> 'CANCELADA'
                          AND tsrange(s.fecha_hora_inicio, s.fecha_hora_fin)
                           && tsrange(p_inicio, p_inicio + make_interval(mins => p_duracion)))
     ORDER BY a.capacidad, a.codigo
     LIMIT 1;
$$;

-- El estudiante elige un horario libre publicado por el tutor [C10]
CREATE OR REPLACE PROCEDURE sp_crear_solicitud(
    p_id_estudiante integer, p_id_disponibilidad integer, p_id_materia smallint,
    p_fecha_hora timestamp, p_duracion smallint, p_tipo tipo_sesion, p_tema varchar,
    INOUT p_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE v_tutor integer;
BEGIN
    SELECT id_tutor INTO v_tutor FROM disponibilidad WHERE id_disponibilidad = p_id_disponibilidad;
    IF v_tutor IS NULL THEN RAISE EXCEPTION 'El horario % no existe', p_id_disponibilidad; END IF;

    INSERT INTO solicitud_tutoria (id_estudiante, id_tutor, id_materia, id_disponibilidad,
                                   fecha_hora_propuesta, duracion_min, tipo, tema)
    VALUES (p_id_estudiante, v_tutor, p_id_materia, p_id_disponibilidad, p_fecha_hora, p_duracion, p_tipo, p_tema)
    RETURNING id_solicitud INTO p_id;
END $$;

CREATE OR REPLACE PROCEDURE sp_cancelar_solicitud(p_id_solicitud integer, p_id_estudiante integer)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE solicitud_tutoria SET estado = 'CANCELADA'
     WHERE id_solicitud = p_id_solicitud AND id_estudiante = p_id_estudiante;
    IF NOT FOUND THEN RAISE EXCEPTION 'Solicitud % no existe o no es del estudiante', p_id_solicitud; END IF;
END $$;

-- Crea la sesion y la inscripcion de una solicitud aceptada (uso interno)
CREATE OR REPLACE PROCEDURE sp_generar_sesion_de_solicitud(
    p_id_solicitud integer, p_inicio timestamp, p_id_aula smallint, p_cupo smallint)
LANGUAGE plpgsql AS $$
DECLARE
    v_sol solicitud_tutoria%ROWTYPE;
    v_cupo smallint;
    v_aula smallint;
    v_sesion integer;
BEGIN
    SELECT * INTO v_sol FROM solicitud_tutoria WHERE id_solicitud = p_id_solicitud;
    v_cupo := CASE WHEN v_sol.tipo = 'INDIVIDUAL' THEN 1 ELSE COALESCE(p_cupo, 2) END;
    -- si no se indica aula, el sistema asigna la primera libre que alcance [C9]
    v_aula := COALESCE(p_id_aula, fn_primera_aula_libre(p_inicio, v_sol.duracion_min, v_cupo));
    IF v_aula IS NULL THEN
        RAISE EXCEPTION 'No hay aulas libres para % (% min)', p_inicio, v_sol.duracion_min;
    END IF;

    INSERT INTO sesion (id_tutor, id_materia, id_aula, fecha_hora_inicio, duracion_min, tipo, cupo_maximo, tema)
    VALUES (v_sol.id_tutor, v_sol.id_materia, v_aula, p_inicio, v_sol.duracion_min, v_sol.tipo, v_cupo, v_sol.tema)
    RETURNING id_sesion INTO v_sesion;

    UPDATE solicitud_tutoria SET estado = 'ACEPTADA' WHERE id_solicitud = p_id_solicitud;

    INSERT INTO inscripcion_sesion (id_sesion, id_estudiante, id_solicitud)
    VALUES (v_sesion, v_sol.id_estudiante, p_id_solicitud);
END $$;

-- El tutor responde: acepta (con aula opcional) o rechaza
CREATE OR REPLACE PROCEDURE sp_responder_solicitud(
    p_id_solicitud integer, p_id_tutor integer, p_aceptar boolean,
    p_id_aula smallint DEFAULT NULL, p_cupo_maximo smallint DEFAULT NULL,
    p_motivo_rechazo varchar DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE v_sol solicitud_tutoria%ROWTYPE;
BEGIN
    SELECT * INTO v_sol FROM solicitud_tutoria
     WHERE id_solicitud = p_id_solicitud AND id_tutor = p_id_tutor FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'La solicitud % no existe o no es para el tutor %', p_id_solicitud, p_id_tutor;
    END IF;
    IF v_sol.estado <> 'PENDIENTE' THEN
        RAISE EXCEPTION 'La solicitud ya esta %', v_sol.estado;
    END IF;

    IF NOT p_aceptar THEN
        UPDATE solicitud_tutoria
           SET estado = 'RECHAZADA', motivo_rechazo = COALESCE(p_motivo_rechazo, 'Sin motivo indicado')
         WHERE id_solicitud = p_id_solicitud;
        RETURN;
    END IF;
    IF v_sol.fecha_hora_propuesta < now() THEN
        RAISE EXCEPTION 'La fecha propuesta ya paso; la solicitud debe expirar';
    END IF;
    CALL sp_generar_sesion_de_solicitud(p_id_solicitud, v_sol.fecha_hora_propuesta, p_id_aula, p_cupo_maximo);
END $$;

-- [C6] El tutor no puede a esa hora: propone otro horario
CREATE OR REPLACE PROCEDURE sp_proponer_otro_horario(
    p_id_solicitud integer, p_id_tutor integer, p_nueva_fecha_hora timestamp)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE solicitud_tutoria
       SET estado = 'CONTRAPROPUESTA', fecha_hora_contrapropuesta = p_nueva_fecha_hora
     WHERE id_solicitud = p_id_solicitud AND id_tutor = p_id_tutor AND estado = 'PENDIENTE';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No hay una solicitud PENDIENTE % para el tutor %', p_id_solicitud, p_id_tutor;
    END IF;
END $$;

-- [C6] El estudiante acepta o rechaza el horario propuesto por el tutor.
-- Si acepta, se crea la sesion y el sistema asigna un aula libre.
CREATE OR REPLACE PROCEDURE sp_responder_contrapropuesta(
    p_id_solicitud integer, p_id_estudiante integer, p_acepta boolean)
LANGUAGE plpgsql AS $$
DECLARE v_sol solicitud_tutoria%ROWTYPE;
BEGIN
    SELECT * INTO v_sol FROM solicitud_tutoria
     WHERE id_solicitud = p_id_solicitud AND id_estudiante = p_id_estudiante FOR UPDATE;
    IF NOT FOUND OR v_sol.estado <> 'CONTRAPROPUESTA' THEN
        RAISE EXCEPTION 'La solicitud % no tiene una contrapropuesta para el estudiante %', p_id_solicitud, p_id_estudiante;
    END IF;

    IF NOT p_acepta THEN
        UPDATE solicitud_tutoria SET estado = 'RECHAZADA', motivo_rechazo = 'El estudiante no acepto el nuevo horario'
         WHERE id_solicitud = p_id_solicitud;
        RETURN;
    END IF;
    CALL sp_generar_sesion_de_solicitud(p_id_solicitud, v_sol.fecha_hora_contrapropuesta, NULL, NULL);
END $$;

-- Proceso programado (RN-19): ejecutar cada hora (pg_cron o Programador de tareas).
-- Expira lo que no se respondio a tiempo o cuya fecha ya paso.
CREATE OR REPLACE PROCEDURE sp_expirar_solicitudes()
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE solicitud_tutoria
       SET estado = 'EXPIRADA'
     WHERE (estado = 'PENDIENTE'
            AND (fecha_solicitud + make_interval(hours => fn_param('SOLICITUD_EXPIRA_HORAS')::int) < now()
                 OR fecha_hora_propuesta < now()))
        OR (estado = 'CONTRAPROPUESTA'
            AND (fecha_respuesta + make_interval(hours => fn_param('SOLICITUD_EXPIRA_HORAS')::int) < now()
                 OR fecha_hora_contrapropuesta < now()));
END $$;

-- El tutor abre una sesion grupal (aula opcional: si es NULL, el sistema elige una libre)
CREATE OR REPLACE PROCEDURE sp_crear_sesion_grupal(
    p_id_tutor integer, p_id_materia smallint, p_id_aula smallint, p_inicio timestamp,
    p_duracion smallint, p_cupo smallint, p_tema varchar, INOUT p_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE v_aula smallint;
BEGIN
    v_aula := COALESCE(p_id_aula, fn_primera_aula_libre(p_inicio, p_duracion, p_cupo));
    IF v_aula IS NULL THEN RAISE EXCEPTION 'No hay aulas libres para % (% min)', p_inicio, p_duracion; END IF;
    INSERT INTO sesion (id_tutor, id_materia, id_aula, fecha_hora_inicio, duracion_min, tipo, cupo_maximo, tema)
    VALUES (p_id_tutor, p_id_materia, v_aula, p_inicio, p_duracion, 'GRUPAL', p_cupo, p_tema)
    RETURNING id_sesion INTO p_id;
END $$;

CREATE OR REPLACE PROCEDURE sp_inscribir_estudiante(p_id_sesion integer, p_id_estudiante integer)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO inscripcion_sesion (id_sesion, id_estudiante) VALUES (p_id_sesion, p_id_estudiante);
END $$;

-- Cancela una sesion (tutor) o la inscripcion propia (estudiante). La penalizacion
-- y los efectos en cascada (RN-25, RN-28) los aplica el trigger de CANCELACION.
CREATE OR REPLACE PROCEDURE sp_registrar_cancelacion(
    p_id_sesion integer, p_id_usuario integer, p_motivo varchar,
    p_justificacion tipo_justificacion DEFAULT 'NINGUNA', INOUT p_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO cancelacion (id_sesion, id_usuario, motivo, justificacion)
    VALUES (p_id_sesion, p_id_usuario, p_motivo, p_justificacion)
    RETURNING id_cancelacion INTO p_id;
END $$;

-- El administrador aprueba la justificacion: la penalizacion asociada se ANULA
-- y el trigger devuelve los puntos al indice [C4]
CREATE OR REPLACE PROCEDURE sp_resolver_justificacion(p_id_admin integer, p_id_cancelacion integer, p_aprobar boolean)
LANGUAGE plpgsql AS $$
DECLARE c cancelacion%ROWTYPE;
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    SELECT * INTO c FROM cancelacion WHERE id_cancelacion = p_id_cancelacion FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Cancelacion % no existe', p_id_cancelacion; END IF;
    IF c.justificacion = 'NINGUNA' THEN RAISE EXCEPTION 'La cancelacion no declaro justificacion'; END IF;
    IF c.justificacion_aprobada THEN RAISE EXCEPTION 'La justificacion ya fue aprobada'; END IF;

    IF p_aprobar THEN
        UPDATE cancelacion SET justificacion_aprobada = true, id_admin_aprobador = p_id_admin
         WHERE id_cancelacion = p_id_cancelacion;
        UPDATE penalizacion
           SET estado = 'ANULADA', id_admin_anulacion = p_id_admin, fecha_anulacion = now(),
               motivo_anulacion = 'Justificacion ' || c.justificacion || ' aprobada'
         WHERE id_cancelacion = p_id_cancelacion AND estado = 'VIGENTE';
    END IF;
    PERFORM fn_registrar_bitacora(p_id_admin, CASE WHEN p_aprobar THEN 'APROBAR_JUSTIFICACION' ELSE 'RECHAZAR_JUSTIFICACION' END,
                                  'cancelacion', p_id_cancelacion::text);
END $$;

-- Asistencia: solo el tutor de la sesion, una vez iniciada
CREATE OR REPLACE PROCEDURE sp_marcar_asistencia(
    p_id_sesion integer, p_id_tutor integer, p_id_estudiante integer, p_asistio boolean)
LANGUAGE plpgsql AS $$
DECLARE v_s sesion%ROWTYPE;
BEGIN
    SELECT * INTO v_s FROM sesion WHERE id_sesion = p_id_sesion AND id_tutor = p_id_tutor;
    IF NOT FOUND THEN RAISE EXCEPTION 'La sesion % no pertenece al tutor %', p_id_sesion, p_id_tutor; END IF;
    IF now() < v_s.fecha_hora_inicio THEN RAISE EXCEPTION 'La sesion aun no comienza'; END IF;

    UPDATE inscripcion_sesion
       SET estado = CASE WHEN p_asistio THEN 'ASISTIO'::estado_inscripcion ELSE 'NO_ASISTIO' END
     WHERE id_sesion = p_id_sesion AND id_estudiante = p_id_estudiante AND estado = 'INSCRITO';
    IF NOT FOUND THEN RAISE EXCEPTION 'No hay inscripcion vigente del estudiante % en la sesion %', p_id_estudiante, p_id_sesion; END IF;
END $$;

-- El tutor cierra su sesion una vez terminada
CREATE OR REPLACE PROCEDURE sp_finalizar_sesion(p_id_sesion integer, p_id_tutor integer)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE sesion SET estado = 'REALIZADA'
     WHERE id_sesion = p_id_sesion AND id_tutor = p_id_tutor AND estado = 'PROGRAMADA';
    IF NOT FOUND THEN RAISE EXCEPTION 'No hay una sesion PROGRAMADA % para el tutor %', p_id_sesion, p_id_tutor; END IF;
END $$;

-- Proceso programado: cierra sesiones vencidas hace mas de 24 h que nadie cerro.
--  - con al menos una asistencia -> REALIZADA (inscritos sin marcar -> NO_ASISTIO)
--  - sin asistencias            -> NO_REALIZADA (penaliza al tutor)
CREATE OR REPLACE PROCEDURE sp_cerrar_sesiones_vencidas()
LANGUAGE plpgsql AS $$
DECLARE s RECORD;
BEGIN
    FOR s IN SELECT id_sesion FROM sesion
              WHERE estado = 'PROGRAMADA' AND fecha_hora_fin < now() - interval '24 hours'
              FOR UPDATE SKIP LOCKED
    LOOP
        IF EXISTS (SELECT 1 FROM inscripcion_sesion WHERE id_sesion = s.id_sesion AND estado = 'ASISTIO') THEN
            UPDATE inscripcion_sesion SET estado = 'NO_ASISTIO'
             WHERE id_sesion = s.id_sesion AND estado = 'INSCRITO';
            UPDATE sesion SET estado = 'REALIZADA' WHERE id_sesion = s.id_sesion;
        ELSE
            UPDATE sesion SET estado = 'NO_REALIZADA' WHERE id_sesion = s.id_sesion;
        END IF;
    END LOOP;
END $$;

-- =====================================================================
-- 6. VALORACIONES [C5]
-- =====================================================================
CREATE OR REPLACE PROCEDURE sp_valorar_sesion(
    p_id_sesion integer, p_id_estudiante integer,
    p_dominio_tema smallint, p_claridad smallint, p_puntualidad smallint,
    p_comentario varchar DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO valoracion (id_sesion, id_estudiante, dominio_tema, claridad, puntualidad, comentario)
    VALUES (p_id_sesion, p_id_estudiante, p_dominio_tema, p_claridad, p_puntualidad, p_comentario);
END $$;

-- =====================================================================
-- 7. PENALIZACIONES MANUALES [C4]
-- =====================================================================
-- El administrador registra una penalizacion (ej. LLEGADA_TARDE, CONDUCTA_INAPROPIADA)
CREATE OR REPLACE PROCEDURE sp_aplicar_penalizacion(
    p_id_admin integer, p_id_estudiante integer, p_codigo_tipo varchar,
    p_id_sesion integer DEFAULT NULL, p_detalle varchar DEFAULT NULL, INOUT p_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    p_id := fn_penalizar(p_id_estudiante, p_codigo_tipo, p_id_sesion, NULL, p_detalle);
    PERFORM fn_registrar_bitacora(p_id_admin, 'APLICAR_PENALIZACION', 'penalizacion', p_id::text,
                                  format('estudiante %s, %s', p_id_estudiante, upper(p_codigo_tipo)));
END $$;

CREATE OR REPLACE PROCEDURE sp_anular_penalizacion(p_id_admin integer, p_id_penalizacion integer, p_motivo varchar)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    UPDATE penalizacion
       SET estado = 'ANULADA', id_admin_anulacion = p_id_admin, fecha_anulacion = now(), motivo_anulacion = p_motivo
     WHERE id_penalizacion = p_id_penalizacion AND estado = 'VIGENTE';
    IF NOT FOUND THEN RAISE EXCEPTION 'No hay una penalizacion VIGENTE con id %', p_id_penalizacion; END IF;
    PERFORM fn_registrar_bitacora(p_id_admin, 'ANULAR_PENALIZACION', 'penalizacion', p_id_penalizacion::text, p_motivo);
END $$;

-- =====================================================================
-- 8. CONFLICTOS DE INTERES Y REPORTES
-- =====================================================================
CREATE OR REPLACE PROCEDURE sp_registrar_conflicto(
    p_id_admin integer, p_id_estudiante integer, p_id_tutor integer,
    p_tipo tipo_conflicto, p_descripcion varchar DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    INSERT INTO conflicto_interes (id_estudiante, id_tutor, tipo, descripcion, id_admin_registro)
    VALUES (p_id_estudiante, p_id_tutor, p_tipo, p_descripcion, p_id_admin);

    -- las solicitudes abiertas entre ambos dejan de ser validas
    UPDATE solicitud_tutoria SET estado = 'CANCELADA'
     WHERE estado IN ('PENDIENTE','CONTRAPROPUESTA')
       AND ((id_estudiante = p_id_estudiante AND id_tutor = p_id_tutor)
         OR (id_estudiante = p_id_tutor AND id_tutor = p_id_estudiante));
    PERFORM fn_registrar_bitacora(p_id_admin, 'REGISTRAR_CONFLICTO', 'conflicto_interes',
                                  format('%s-%s', p_id_estudiante, p_id_tutor), p_tipo::text);
END $$;

CREATE OR REPLACE PROCEDURE sp_levantar_conflicto(p_id_admin integer, p_id_estudiante integer, p_id_tutor integer)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    DELETE FROM conflicto_interes WHERE id_estudiante = p_id_estudiante AND id_tutor = p_id_tutor;
    IF NOT FOUND THEN RAISE EXCEPTION 'No existe ese conflicto de intereses'; END IF;
    PERFORM fn_registrar_bitacora(p_id_admin, 'LEVANTAR_CONFLICTO', 'conflicto_interes',
                                  format('%s-%s', p_id_estudiante, p_id_tutor));
END $$;

CREATE OR REPLACE PROCEDURE sp_crear_reporte(
    p_id_denunciante integer, p_id_denunciado integer, p_id_sesion integer,
    p_motivo motivo_reporte, p_descripcion text, INOUT p_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO reporte (id_denunciante, id_denunciado, id_sesion, motivo, descripcion)
    VALUES (p_id_denunciante, p_id_denunciado, p_id_sesion, p_motivo, p_descripcion)
    RETURNING id_reporte INTO p_id;
END $$;

-- Resuelve un reporte. Si se confirma una falla de CONDUCTA, puede penalizar al denunciado.
CREATE OR REPLACE PROCEDURE sp_resolver_reporte(
    p_id_admin integer, p_id_reporte integer, p_estado estado_reporte, p_resolucion text DEFAULT NULL,
    p_penalizar boolean DEFAULT false)
LANGUAGE plpgsql AS $$
DECLARE r reporte%ROWTYPE;
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    IF p_estado = 'ABIERTO' THEN RAISE EXCEPTION 'Un reporte en gestion pasa a EN_REVISION, RESUELTO o DESCARTADO'; END IF;
    IF p_estado IN ('RESUELTO','DESCARTADO') AND p_resolucion IS NULL THEN
        RAISE EXCEPTION 'Debe escribir la resolucion';
    END IF;
    UPDATE reporte SET estado = p_estado, id_admin = p_id_admin, resolucion = p_resolucion
     WHERE id_reporte = p_id_reporte
    RETURNING * INTO r;
    IF NOT FOUND THEN RAISE EXCEPTION 'Reporte % no existe', p_id_reporte; END IF;

    IF p_penalizar AND p_estado = 'RESUELTO' THEN
        PERFORM fn_penalizar(r.id_denunciado, 'CONDUCTA_INAPROPIADA', r.id_sesion, NULL,
                             'Reporte ' || r.id_reporte || ' confirmado');
    END IF;
    PERFORM fn_registrar_bitacora(p_id_admin, 'RESOLVER_REPORTE', 'reporte', p_id_reporte::text, p_estado::text);
END $$;

-- =====================================================================
-- 9. PANEL DEL ADMINISTRADOR [C8]
-- Funcion que relaciona al administrador con todo lo que debe atender.
-- =====================================================================
CREATE OR REPLACE FUNCTION fn_panel_administrador(p_id_admin integer)
RETURNS TABLE (tarea text, responsable text, cantidad bigint)
LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF NOT (fn_tiene_rol(p_id_admin, 'ADMINISTRADOR') OR fn_tiene_rol(p_id_admin, 'ENCARGADO_ACADEMICO')) THEN
        RAISE EXCEPTION 'El usuario % no es personal administrativo', p_id_admin;
    END IF;
    RETURN QUERY
    SELECT 'Habilitaciones de tutores por validar', 'ENCARGADO_ACADEMICO',
           (SELECT count(*) FROM tutor_materia WHERE estado_validacion = 'PENDIENTE')
    UNION ALL
    SELECT 'Justificaciones de cancelacion por revisar', 'ADMINISTRADOR',
           (SELECT count(*) FROM cancelacion WHERE justificacion <> 'NINGUNA' AND NOT justificacion_aprobada)
    UNION ALL
    SELECT 'Reportes abiertos', 'ADMINISTRADOR',
           (SELECT count(*) FROM reporte WHERE estado IN ('ABIERTO','EN_REVISION'))
    UNION ALL
    SELECT 'Usuarios suspendidos por bajo indice', 'ADMINISTRADOR',
           (SELECT count(*) FROM usuario WHERE estado = 'SUSPENDIDO')
    UNION ALL
    SELECT 'Tutores en revision por calificacion baja', 'ADMINISTRADOR',
           (SELECT count(*) FROM tutor WHERE estado = 'EN_REVISION')
    UNION ALL
    SELECT 'Aulas sin horario libre en el periodo vigente', 'ADMINISTRADOR',
           (SELECT count(*) FROM aula a
             WHERE a.habilitada AND NOT EXISTS (
                   SELECT 1 FROM horario_aula_libre h JOIN periodo_academico p ON p.id_periodo = h.id_periodo
                    WHERE h.id_aula = a.id_aula AND current_date BETWEEN p.fecha_inicio AND p.fecha_fin));
END $$;

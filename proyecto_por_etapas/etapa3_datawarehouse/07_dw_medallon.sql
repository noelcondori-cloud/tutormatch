-- =====================================================================
-- TUTORMATCH - Script 07: DATAWAREHOUSE (ARQUITECTURA MEDALLON)
-- Base de Datos II (SIS-221) - UCB "San Pablo", La Paz
-- Ejecutar en la MISMA base "tutormatch", despues de los scripts 01 a 06.
--
--   tutormatch (OLTP) --> BRONCE --> PLATA --> ORO (estrella) --> Power BI
--                         copia     limpia    hechos y
--                         cruda     y valida  dimensiones
--
--   Una sola llamada carga todo:   CALL etl.sp_ejecutar_etl();
--
-- Correcciones respecto a la pre-defensa:
--   [D1] La calificacion se analiza POR TUTOR Y POR MATERIA (fact_valoracion
--        con los 3 criterios), no como un promedio global del tutor.
--   [D2] Las graficas salen de la base (vistas oro.v_pbi_*), no de imagenes.
--   [D3] El bronce copia el modelo corregido (sin pagos, con penalizaciones,
--        criterios de valoracion, horarios libres de aulas, contrapropuestas).
--   [D4] El DW NUNCA guarda contrasenas (contrasena_hash no se copia).
--   [D5] Esquemas separados: etl, bronce, plata y oro.
--   [D6] Dimensiones separadas por rol: estudiante y tutor (los
--        administradores no participan en las sesiones).
--   [D7] Tipo y estado de la sesion son atributos distintos del hecho.
--   [D8] Constelacion de hechos: sesion, valoracion, solicitud y
--        penalizacion, que comparten dimensiones (fecha, periodo, materia...).
--   [D9] Segunda fuente: las busquedas de MongoDB (bronce.mongo_busqueda,
--        en jsonb) llegan a oro.fact_busqueda (demanda insatisfecha).
-- =====================================================================

DROP SCHEMA IF EXISTS oro    CASCADE;
DROP SCHEMA IF EXISTS plata  CASCADE;
DROP SCHEMA IF EXISTS bronce CASCADE;
DROP SCHEMA IF EXISTS etl    CASCADE;
CREATE SCHEMA etl;
CREATE SCHEMA bronce;
CREATE SCHEMA plata;
CREATE SCHEMA oro;

-- =====================================================================
-- 0. ETL: CONTROL Y TRAZABILIDAD
-- =====================================================================
-- Tablas del sistema transaccional que se copian al bronce
CREATE TABLE etl.tabla_origen (
    tabla                varchar(40) PRIMARY KEY,
    orden                smallint    NOT NULL,
    columnas_excluidas   text[]      NOT NULL DEFAULT '{}'
);
INSERT INTO etl.tabla_origen (tabla, orden, columnas_excluidas) VALUES
    ('facultad', 1, '{}'), ('carrera', 2, '{}'), ('materia', 3, '{}'), ('plan_estudio', 4, '{}'),
    ('periodo_academico', 5, '{}'), ('edificio', 6, '{}'), ('aula', 7, '{}'),
    ('horario_aula_libre', 8, '{}'), ('parametro', 9, '{}'), ('tipo_penalizacion', 10, '{}'),
    ('usuario', 11, '{contrasena_hash}'),                  -- [D4] la contrasena no sale del OLTP
    ('estudiante', 12, '{}'), ('tutor', 13, '{}'), ('tutor_materia', 14, '{}'),
    ('disponibilidad', 15, '{}'), ('solicitud_tutoria', 16, '{}'), ('sesion', 17, '{}'),
    ('inscripcion_sesion', 18, '{}'), ('cancelacion', 19, '{}'), ('penalizacion', 20, '{}'),
    ('valoracion', 21, '{}'), ('reporte', 22, '{}');

-- Registro de cada carga: que capa, que tabla, cuantas filas, cuando
CREATE TABLE etl.log_carga (
    id_log        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_ejecucion  bigint       NOT NULL,
    capa          varchar(10)  NOT NULL,
    tabla         varchar(60)  NOT NULL,
    filas         integer      NOT NULL,
    fecha         timestamp    NOT NULL DEFAULT clock_timestamp()
);
CREATE SEQUENCE etl.seq_ejecucion;

CREATE OR REPLACE PROCEDURE etl.sp_log(p_ejec bigint, p_capa text, p_tabla text, p_filas integer)
LANGUAGE sql AS $$
    INSERT INTO etl.log_carga (id_ejecucion, capa, tabla, filas) VALUES (p_ejec, p_capa, p_tabla, p_filas);
$$;

-- Lista de columnas de una tabla origen: los ENUM se copian como texto
-- y se omiten las columnas excluidas (contrasena).
CREATE OR REPLACE FUNCTION etl.fn_columnas_origen(p_tabla text)
RETURNS text LANGUAGE sql STABLE AS $$
    SELECT string_agg(CASE WHEN c.data_type = 'USER-DEFINED'
                           THEN format('%I::text AS %I', c.column_name, c.column_name)
                           ELSE format('%I', c.column_name) END, ', ' ORDER BY c.ordinal_position)
      FROM information_schema.columns c
      JOIN etl.tabla_origen t ON t.tabla = c.table_name
     WHERE c.table_schema = 'tutormatch' AND c.table_name = p_tabla
       AND NOT (c.column_name = ANY (t.columnas_excluidas));
$$;

-- =====================================================================
-- 1. CAPA BRONCE: copia cruda y trazable (no limpia ni valida)
--    Cada tabla = mismas columnas del OLTP + fecha_carga + fuente
-- =====================================================================
DO $$
DECLARE r record;
BEGIN
    FOR r IN SELECT tabla FROM etl.tabla_origen ORDER BY orden LOOP
        EXECUTE format(
            'CREATE TABLE bronce.%I AS SELECT %s, now()::timestamp AS fecha_carga, '
            '''OLTP''::varchar(20) AS fuente FROM tutormatch.%I WITH NO DATA',
            r.tabla, etl.fn_columnas_origen(r.tabla), r.tabla);
    END LOOP;
END $$;

-- Fuente 2: MongoDB. Cada busqueda llega como documento JSON (salida de
-- mongoexport) y se guarda TAL CUAL en una columna jsonb. Se carga con
-- \copy (ver etapa4_nosql_mongodb/04_cargar_busquedas_en_dw.sql); si
-- todavia no se cargo, queda vacia y el DW funciona igual.
CREATE TABLE bronce.mongo_busqueda (
    documento    jsonb       NOT NULL,
    fecha_carga  timestamp   NOT NULL DEFAULT now(),
    fuente       varchar(20) NOT NULL DEFAULT 'MONGODB'
);

CREATE OR REPLACE PROCEDURE bronce.sp_cargar_bronce(p_ejec bigint)
LANGUAGE plpgsql AS $$
DECLARE
    r       record;
    v_filas integer;
BEGIN
    FOR r IN SELECT tabla FROM etl.tabla_origen ORDER BY orden LOOP
        EXECUTE format('TRUNCATE bronce.%I', r.tabla);
        EXECUTE format('INSERT INTO bronce.%I SELECT %s, now(), ''OLTP'' FROM tutormatch.%I',
                       r.tabla, etl.fn_columnas_origen(r.tabla), r.tabla);
        GET DIAGNOSTICS v_filas = ROW_COUNT;
        CALL etl.sp_log(p_ejec, 'BRONCE', r.tabla, v_filas);
    END LOOP;
    SELECT count(*) INTO v_filas FROM bronce.mongo_busqueda;
    CALL etl.sp_log(p_ejec, 'BRONCE', 'mongo_busqueda', v_filas);
END $$;

-- =====================================================================
-- 2. CAPA PLATA: datos limpios, estandarizados y validados
--    Lo que no pasa la validacion va a plata.rechazo con su motivo.
-- =====================================================================
CREATE TABLE plata.rechazo (
    id_rechazo   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tabla        varchar(40)  NOT NULL,
    id_registro  varchar(40)  NOT NULL,
    regla        varchar(60)  NOT NULL,
    valor        varchar(200),
    accion       varchar(20)  NOT NULL,     -- DESCARTADO o CORREGIDO
    fecha        timestamp    NOT NULL DEFAULT now()
);

CREATE TABLE plata.periodo (
    id_periodo   smallint PRIMARY KEY,
    periodo      varchar(10) NOT NULL,       -- '2025-1'
    gestion      smallint    NOT NULL,
    numero       smallint    NOT NULL,
    nombre       varchar(30) NOT NULL,       -- '1er semestre 2025'
    fecha_inicio date        NOT NULL,
    fecha_fin    date        NOT NULL
);

CREATE TABLE plata.materia (
    id_materia          smallint PRIMARY KEY,
    sigla               varchar(10)  NOT NULL UNIQUE,
    nombre              varchar(100) NOT NULL,
    area                varchar(30)  NOT NULL,
    es_critica          boolean      NOT NULL,
    es_taller_grado     boolean      NOT NULL,
    semestre_referencia smallint
);

CREATE TABLE plata.aula (
    id_aula     smallint PRIMARY KEY,
    codigo      varchar(15) NOT NULL UNIQUE,
    edificio    varchar(50) NOT NULL,
    piso        smallint    NOT NULL,
    capacidad   smallint    NOT NULL,
    tipo        varchar(20) NOT NULL,
    habilitada  boolean     NOT NULL
);

CREATE TABLE plata.horario_libre (
    id_horario_libre integer PRIMARY KEY,
    id_aula          smallint NOT NULL,
    id_periodo       smallint NOT NULL,
    dia_semana       smallint NOT NULL,
    hora_inicio      time     NOT NULL,
    hora_fin         time     NOT NULL,
    horas            numeric(5,2) NOT NULL
);

CREATE TABLE plata.estudiante (
    id_estudiante    integer PRIMARY KEY,
    codigo           varchar(15)  NOT NULL,
    nombre_completo  varchar(150) NOT NULL,
    correo           varchar(100) NOT NULL,
    telefono         varchar(15),
    carrera          varchar(100) NOT NULL,
    facultad         varchar(100) NOT NULL,
    semestre_actual  smallint     NOT NULL,
    indice           numeric(5,2) NOT NULL,
    estado           varchar(20)  NOT NULL,
    es_tutor         boolean      NOT NULL,
    fecha_registro   timestamp    NOT NULL
);

CREATE TABLE plata.tutor (
    id_tutor        integer PRIMARY KEY,
    nombre_completo varchar(150) NOT NULL,
    carrera         varchar(100) NOT NULL,
    semestre_actual smallint     NOT NULL,
    estado          varchar(20)  NOT NULL,
    fecha_alta      date         NOT NULL,
    horas_dictadas  numeric(7,2) NOT NULL,
    creditos        integer      NOT NULL
);

CREATE TABLE plata.sesion (
    id_sesion       integer PRIMARY KEY,
    id_tutor        integer   NOT NULL,
    id_materia      smallint  NOT NULL,
    id_aula         smallint  NOT NULL,
    id_periodo      smallint  NOT NULL,
    fecha           date      NOT NULL,
    hora            smallint  NOT NULL,
    inicio          timestamp NOT NULL,
    fin             timestamp NOT NULL,
    duracion_min    smallint  NOT NULL,
    tipo            varchar(15) NOT NULL,
    estado          varchar(15) NOT NULL,
    cupo_maximo     smallint  NOT NULL,
    inscritos       smallint  NOT NULL,
    asistentes      smallint  NOT NULL,
    inasistentes    smallint  NOT NULL,
    cancelaciones   smallint  NOT NULL
);

CREATE TABLE plata.valoracion (
    id_sesion        integer  NOT NULL,
    id_estudiante    integer  NOT NULL,
    id_tutor         integer  NOT NULL,
    id_materia       smallint NOT NULL,
    id_periodo       smallint NOT NULL,
    fecha            date     NOT NULL,
    dominio_tema     smallint NOT NULL,
    claridad         smallint NOT NULL,
    puntualidad      smallint NOT NULL,
    puntuacion       numeric(3,2) NOT NULL,
    dias_para_valorar smallint NOT NULL,
    tiene_comentario boolean  NOT NULL,
    PRIMARY KEY (id_sesion, id_estudiante)
);

CREATE TABLE plata.solicitud (
    id_solicitud          integer PRIMARY KEY,
    id_estudiante         integer  NOT NULL,
    id_tutor              integer  NOT NULL,
    id_materia            smallint NOT NULL,
    id_periodo            smallint NOT NULL,
    fecha                 date     NOT NULL,
    hora_propuesta        smallint NOT NULL,
    estado                varchar(20) NOT NULL,
    hubo_contrapropuesta  boolean  NOT NULL,
    horas_respuesta       numeric(7,2),
    horas_anticipacion    numeric(7,2) NOT NULL,
    duracion_min          smallint NOT NULL
);

CREATE TABLE plata.penalizacion (
    id_penalizacion  integer PRIMARY KEY,
    id_estudiante    integer  NOT NULL,
    rol              varchar(10) NOT NULL,     -- TUTOR si era el tutor de esa sesion, si no ESTUDIANTE
    id_tipo          smallint NOT NULL,
    id_periodo       smallint NOT NULL,
    fecha            date     NOT NULL,
    origen           varchar(20) NOT NULL,     -- SESION, CANCELACION o ADMINISTRADOR
    estado           varchar(10) NOT NULL,
    gravedad         smallint NOT NULL,
    puntos           smallint NOT NULL
);

CREATE TABLE plata.tipo_penalizacion (
    id_tipo   smallint PRIMARY KEY,
    codigo    varchar(30)  NOT NULL,
    nombre    varchar(100) NOT NULL,
    gravedad  smallint     NOT NULL,
    puntos    smallint     NOT NULL
);

-- Busquedas de tutores (vienen de MongoDB)
CREATE TABLE plata.busqueda (
    id_busqueda        varchar(24) PRIMARY KEY,      -- _id de MongoDB
    id_estudiante      integer     NOT NULL,
    id_materia         smallint    NOT NULL,
    id_periodo         smallint    NOT NULL,
    fecha              timestamp   NOT NULL,         -- hora de La Paz
    franja_filtro      varchar(10),
    dia_filtro         smallint,
    dispositivo        varchar(10) NOT NULL,
    total_resultados   smallint    NOT NULL,
    id_solicitud       integer
);

-- Periodo al que pertenece una fecha (el ultimo que empezo antes o ese dia)
CREATE OR REPLACE FUNCTION plata.fn_periodo_de(p_fecha timestamp)
RETURNS smallint LANGUAGE sql STABLE AS $$
    SELECT id_periodo FROM plata.periodo
     WHERE fecha_inicio <= p_fecha::date ORDER BY fecha_inicio DESC LIMIT 1;
$$;

CREATE OR REPLACE PROCEDURE plata.sp_cargar_plata(p_ejec bigint)
LANGUAGE plpgsql AS $$
DECLARE
    v_filas integer;
    v_horas_credito numeric := COALESCE((SELECT valor FROM bronce.parametro WHERE clave = 'HORAS_POR_CREDITO'), 20);
BEGIN
    TRUNCATE plata.rechazo, plata.periodo, plata.materia, plata.aula, plata.horario_libre,
             plata.estudiante, plata.tutor, plata.sesion, plata.valoracion, plata.solicitud,
             plata.penalizacion, plata.tipo_penalizacion, plata.busqueda;

    -- ---------- PERIODOS
    INSERT INTO plata.periodo
    SELECT DISTINCT ON (id_periodo) id_periodo, gestion || '-' || numero, gestion, numero,
           CASE numero WHEN 1 THEN '1er semestre ' WHEN 2 THEN '2do semestre '
                       WHEN 3 THEN 'Verano ' ELSE 'Invierno ' END || gestion,
           fecha_inicio, fecha_fin
      FROM bronce.periodo_academico ORDER BY id_periodo, fecha_carga DESC;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'PLATA', 'periodo', v_filas);

    -- ---------- MATERIAS: sigla en mayusculas, nombre sin espacios sobrantes, area por prefijo
    INSERT INTO plata.materia
    SELECT DISTINCT ON (m.id_materia) m.id_materia, upper(trim(m.sigla)),
           regexp_replace(trim(m.nombre), '\s+', ' ', 'g'),
           CASE split_part(upper(trim(m.sigla)), '-', 1)
                WHEN 'MAT' THEN 'Matematicas'  WHEN 'FIS' THEN 'Fisica'
                WHEN 'SIS' THEN 'Sistemas'     WHEN 'IND' THEN 'Industrial'
                WHEN 'CIV' THEN 'Civil'        WHEN 'TGR' THEN 'Titulacion' ELSE 'Otra' END,
           m.es_critica, m.es_taller_grado,
           (SELECT min(pe.semestre) FROM bronce.plan_estudio pe WHERE pe.id_materia = m.id_materia)
      FROM bronce.materia m ORDER BY m.id_materia, m.fecha_carga DESC;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'PLATA', 'materia', v_filas);

    -- ---------- AULAS
    INSERT INTO plata.aula
    SELECT DISTINCT ON (a.id_aula) a.id_aula, upper(trim(a.codigo)), e.nombre, a.piso, a.capacidad, a.tipo, a.habilitada
      FROM bronce.aula a JOIN bronce.edificio e ON e.id_edificio = a.id_edificio
     ORDER BY a.id_aula, a.fecha_carga DESC;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'PLATA', 'aula', v_filas);

    INSERT INTO plata.horario_libre
    SELECT id_horario_libre, id_aula, id_periodo, dia_semana, hora_inicio, hora_fin,
           round(EXTRACT(EPOCH FROM hora_fin - hora_inicio) / 3600.0, 2)
      FROM bronce.horario_aula_libre;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'PLATA', 'horario_libre', v_filas);

    INSERT INTO plata.tipo_penalizacion
    SELECT id_tipo_penalizacion, codigo, nombre, gravedad, puntos FROM bronce.tipo_penalizacion;

    -- ---------- ESTUDIANTES: reglas de calidad
    CREATE TEMP TABLE tmp_est ON COMMIT DROP AS
    SELECT DISTINCT ON (u.id_usuario)
           u.id_usuario, u.codigo_universitario,
           initcap(regexp_replace(trim(u.nombres || ' ' || u.apellido_paterno || ' ' || COALESCE(u.apellido_materno, '')), '\s+', ' ', 'g')) AS nombre,
           lower(trim(u.correo_institucional)) AS correo,
           regexp_replace(COALESCE(u.telefono, ''), '[\s-]', '', 'g') AS telefono,
           u.estado, u.fecha_registro, e.semestre_actual, e.indice_confiabilidad,
           c.nombre AS carrera, f.nombre AS facultad,
           EXISTS (SELECT 1 FROM bronce.tutor t WHERE t.id_tutor = e.id_estudiante) AS es_tutor
      FROM bronce.usuario u
      JOIN bronce.estudiante e ON e.id_estudiante = u.id_usuario
      LEFT JOIN bronce.carrera c  ON c.id_carrera = e.id_carrera
      LEFT JOIN bronce.facultad f ON f.id_facultad = c.id_facultad
     ORDER BY u.id_usuario, u.fecha_carga DESC;

    INSERT INTO plata.rechazo (tabla, id_registro, regla, valor, accion)
    SELECT 'estudiante', id_usuario::text, 'Correo que no es @ucb.edu.bo', correo, 'DESCARTADO'
      FROM tmp_est WHERE correo !~ '^[a-z0-9._-]+@ucb\.edu\.bo$'
    UNION ALL
    SELECT 'estudiante', id_usuario::text, 'Semestre fuera de rango (1 a 10)', semestre_actual::text, 'DESCARTADO'
      FROM tmp_est WHERE semestre_actual NOT BETWEEN 1 AND 10
    UNION ALL
    SELECT 'estudiante', id_usuario::text, 'Estudiante sin carrera', NULL, 'DESCARTADO'
      FROM tmp_est WHERE carrera IS NULL
    UNION ALL
    SELECT 'estudiante', id_usuario::text, 'Telefono con caracteres no numericos', telefono, 'CORREGIDO'
      FROM tmp_est WHERE telefono <> '' AND telefono !~ '^[0-9]{7,8}$';

    INSERT INTO plata.estudiante
    SELECT id_usuario, codigo_universitario, nombre, correo,
           CASE WHEN telefono ~ '^[0-9]{7,8}$' THEN telefono END,          -- invalido -> NULL
           carrera, facultad, semestre_actual, indice_confiabilidad, estado, es_tutor, fecha_registro
      FROM tmp_est
     WHERE correo ~ '^[a-z0-9._-]+@ucb\.edu\.bo$'
       AND semestre_actual BETWEEN 1 AND 10
       AND carrera IS NOT NULL;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'PLATA', 'estudiante', v_filas);

    -- ---------- TUTORES (solo si el estudiante paso la validacion)
    INSERT INTO plata.rechazo (tabla, id_registro, regla, valor, accion)
    SELECT 'tutor', t.id_tutor::text, 'Tutor sin estudiante valido', NULL, 'DESCARTADO'
      FROM bronce.tutor t WHERE NOT EXISTS (SELECT 1 FROM plata.estudiante e WHERE e.id_estudiante = t.id_tutor);

    INSERT INTO plata.tutor
    SELECT t.id_tutor, e.nombre_completo, e.carrera, e.semestre_actual, t.estado, t.fecha_alta,
           t.total_horas_dictadas, floor(t.total_horas_dictadas / v_horas_credito)::integer
      FROM bronce.tutor t JOIN plata.estudiante e ON e.id_estudiante = t.id_tutor;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'PLATA', 'tutor', v_filas);

    -- ---------- SESIONES con sus totales de inscripcion
    INSERT INTO plata.rechazo (tabla, id_registro, regla, valor, accion)
    SELECT 'sesion', s.id_sesion::text,
           CASE WHEN s.duracion_min <= 0 THEN 'Duracion no valida'
                ELSE 'Tutor no valido en plata' END,
           s.duracion_min::text, 'DESCARTADO'
      FROM bronce.sesion s
     WHERE s.duracion_min <= 0 OR NOT EXISTS (SELECT 1 FROM plata.tutor t WHERE t.id_tutor = s.id_tutor);

    INSERT INTO plata.sesion
    SELECT s.id_sesion, s.id_tutor, s.id_materia, s.id_aula, plata.fn_periodo_de(s.fecha_hora_inicio),
           s.fecha_hora_inicio::date, EXTRACT(HOUR FROM s.fecha_hora_inicio)::smallint,
           s.fecha_hora_inicio, s.fecha_hora_fin, s.duracion_min, s.tipo, s.estado, s.cupo_maximo,
           count(i.id_estudiante),
           count(*) FILTER (WHERE i.estado = 'ASISTIO'),
           count(*) FILTER (WHERE i.estado = 'NO_ASISTIO'),
           count(*) FILTER (WHERE i.estado = 'CANCELADO')
      FROM bronce.sesion s
      LEFT JOIN bronce.inscripcion_sesion i ON i.id_sesion = s.id_sesion
     WHERE s.duracion_min > 0 AND EXISTS (SELECT 1 FROM plata.tutor t WHERE t.id_tutor = s.id_tutor)
     GROUP BY s.id_sesion, s.id_tutor, s.id_materia, s.id_aula, s.fecha_hora_inicio, s.fecha_hora_fin,
              s.duracion_min, s.tipo, s.estado, s.cupo_maximo;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'PLATA', 'sesion', v_filas);

    -- ---------- VALORACIONES (criterios de 1 a 5)
    INSERT INTO plata.rechazo (tabla, id_registro, regla, valor, accion)
    SELECT 'valoracion', v.id_sesion || '-' || v.id_estudiante, 'Criterio fuera de 1 a 5',
           v.dominio_tema || '/' || v.claridad || '/' || v.puntualidad, 'DESCARTADO'
      FROM bronce.valoracion v
     WHERE v.dominio_tema NOT BETWEEN 1 AND 5 OR v.claridad NOT BETWEEN 1 AND 5 OR v.puntualidad NOT BETWEEN 1 AND 5;

    INSERT INTO plata.valoracion
    SELECT v.id_sesion, v.id_estudiante, s.id_tutor, s.id_materia, s.id_periodo, v.fecha::date,
           v.dominio_tema, v.claridad, v.puntualidad,
           round((v.dominio_tema + v.claridad + v.puntualidad) / 3.0, 2),
           greatest(0, v.fecha::date - s.fecha),
           v.comentario IS NOT NULL AND trim(v.comentario) <> ''
      FROM bronce.valoracion v JOIN plata.sesion s ON s.id_sesion = v.id_sesion
     WHERE v.dominio_tema BETWEEN 1 AND 5 AND v.claridad BETWEEN 1 AND 5 AND v.puntualidad BETWEEN 1 AND 5;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'PLATA', 'valoracion', v_filas);

    -- ---------- SOLICITUDES
    INSERT INTO plata.solicitud
    SELECT s.id_solicitud, s.id_estudiante, s.id_tutor, s.id_materia,
           plata.fn_periodo_de(s.fecha_hora_propuesta), s.fecha_solicitud::date,
           EXTRACT(HOUR FROM s.fecha_hora_propuesta)::smallint, s.estado,
           s.fecha_hora_contrapropuesta IS NOT NULL,
           round(EXTRACT(EPOCH FROM s.fecha_respuesta - s.fecha_solicitud) / 3600.0, 2),
           round(EXTRACT(EPOCH FROM s.fecha_hora_propuesta - s.fecha_solicitud) / 3600.0, 2),
           s.duracion_min
      FROM bronce.solicitud_tutoria s;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'PLATA', 'solicitud', v_filas);

    -- ---------- PENALIZACIONES (con gravedad y puntos del catalogo)
    INSERT INTO plata.penalizacion
    SELECT p.id_penalizacion, p.id_estudiante,
           CASE WHEN EXISTS (SELECT 1 FROM bronce.sesion s
                              WHERE s.id_sesion = p.id_sesion AND s.id_tutor = p.id_estudiante)
                THEN 'TUTOR' ELSE 'ESTUDIANTE' END,
           p.id_tipo_penalizacion,
           COALESCE((SELECT s.id_periodo FROM plata.sesion s WHERE s.id_sesion = p.id_sesion), plata.fn_periodo_de(p.fecha)),
           p.fecha::date,
           CASE WHEN p.id_cancelacion IS NOT NULL THEN 'CANCELACION'
                WHEN tp.codigo IN ('LLEGADA_TARDE','CONDUCTA_INAPROPIADA') THEN 'ADMINISTRADOR'
                ELSE 'SESION' END,
           p.estado, tp.gravedad, tp.puntos
      FROM bronce.penalizacion p JOIN bronce.tipo_penalizacion tp ON tp.id_tipo_penalizacion = p.id_tipo_penalizacion;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'PLATA', 'penalizacion', v_filas);

    -- ---------- BUSQUEDAS (MongoDB): se leen los campos del JSON y se validan
    CREATE TEMP TABLE tmp_bus ON COMMIT DROP AS
    SELECT DISTINCT ON (b.documento->'_id'->>'$oid')
           b.documento->'_id'->>'$oid'                                        AS id,
           (b.documento->>'id_estudiante')::numeric::integer                  AS id_estudiante,
           upper(trim(b.documento->'materia'->>'sigla'))                      AS sigla,
           ((b.documento->'fecha'->>'$date')::timestamptz AT TIME ZONE 'America/La_Paz') AS fecha,
           b.documento->'filtros'->>'franja'                                  AS franja,
           (b.documento->'filtros'->>'dia_semana')::numeric::smallint         AS dia,
           COALESCE(b.documento->>'dispositivo', 'DESCONOCIDO')               AS dispositivo,
           (b.documento->>'total_resultados')::numeric::smallint              AS total,
           (b.documento->>'id_solicitud')::numeric::integer                   AS id_solicitud
      FROM bronce.mongo_busqueda b
     ORDER BY b.documento->'_id'->>'$oid', b.fecha_carga DESC;

    INSERT INTO plata.rechazo (tabla, id_registro, regla, valor, accion)
    SELECT 'busqueda', t.id, 'Estudiante que no existe en PostgreSQL', t.id_estudiante::text, 'DESCARTADO'
      FROM tmp_bus t WHERE NOT EXISTS (SELECT 1 FROM plata.estudiante e WHERE e.id_estudiante = t.id_estudiante)
    UNION ALL
    SELECT 'busqueda', t.id, 'Materia que no existe', t.sigla, 'DESCARTADO'
      FROM tmp_bus t WHERE NOT EXISTS (SELECT 1 FROM plata.materia m WHERE m.sigla = t.sigla);

    INSERT INTO plata.busqueda
    SELECT t.id, t.id_estudiante, m.id_materia, plata.fn_periodo_de(t.fecha), t.fecha, t.franja, t.dia,
           t.dispositivo, t.total, t.id_solicitud
      FROM tmp_bus t
      JOIN plata.materia m ON m.sigla = t.sigla
     WHERE EXISTS (SELECT 1 FROM plata.estudiante e WHERE e.id_estudiante = t.id_estudiante);
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'PLATA', 'busqueda', v_filas);

    SELECT count(*) INTO v_filas FROM plata.rechazo;
    CALL etl.sp_log(p_ejec, 'PLATA', 'rechazo', v_filas);
END $$;

-- =====================================================================
-- 3. CAPA ORO: MODELO DIMENSIONAL (constelacion de hechos)
-- =====================================================================
-- ---------- DIMENSIONES
CREATE TABLE oro.dim_fecha (
    sk_fecha          integer PRIMARY KEY,           -- AAAAMMDD
    fecha             date        NOT NULL UNIQUE,
    anio              smallint    NOT NULL,
    mes               smallint    NOT NULL,
    nombre_mes        varchar(12) NOT NULL,
    anio_mes          integer     NOT NULL,          -- 202503 (para ordenar)
    etiqueta_mes      varchar(10) NOT NULL,          -- 'Mar 2025'
    trimestre         smallint    NOT NULL,
    semana_iso        smallint    NOT NULL,
    dia_semana        smallint    NOT NULL,          -- 1=lunes ... 7=domingo
    nombre_dia        varchar(10) NOT NULL,
    periodo           varchar(10),                   -- '2025-1' (NULL en vacaciones)
    semana_periodo    smallint                       -- semana 1, 2, ... del semestre
);

CREATE TABLE oro.dim_hora (
    sk_hora   smallint PRIMARY KEY,                  -- 7 ... 20
    etiqueta  varchar(5)  NOT NULL,                  -- '07:00'
    franja    varchar(10) NOT NULL                   -- Manana / Tarde / Noche
);

CREATE TABLE oro.dim_periodo (
    sk_periodo    smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_periodo    smallint    NOT NULL UNIQUE,
    periodo       varchar(10) NOT NULL,
    nombre        varchar(30) NOT NULL,
    gestion       smallint    NOT NULL,
    numero        smallint    NOT NULL,
    fecha_inicio  date        NOT NULL,
    fecha_fin     date        NOT NULL,
    semanas       smallint    NOT NULL
);

CREATE TABLE oro.dim_estudiante (
    sk_estudiante   integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_estudiante   integer      NOT NULL UNIQUE,
    codigo          varchar(15)  NOT NULL,
    nombre          varchar(150) NOT NULL,
    carrera         varchar(100) NOT NULL,
    facultad        varchar(100) NOT NULL,
    semestre_actual smallint     NOT NULL,
    nivel           varchar(25)  NOT NULL,           -- Basico / Intermedio / Avanzado
    indice          numeric(5,2) NOT NULL,
    rango_indice    varchar(25)  NOT NULL,
    estado          varchar(20)  NOT NULL,
    es_tutor        boolean      NOT NULL
);

CREATE TABLE oro.dim_tutor (
    sk_tutor        integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_tutor        integer      NOT NULL UNIQUE,
    nombre          varchar(150) NOT NULL,
    nombre_corto    varchar(60)  NOT NULL,           -- 'Valeria R.'
    carrera         varchar(100) NOT NULL,
    semestre_actual smallint     NOT NULL,
    estado          varchar(20)  NOT NULL,
    fecha_alta      date         NOT NULL,
    horas_dictadas  numeric(7,2) NOT NULL,
    creditos        integer      NOT NULL
);

CREATE TABLE oro.dim_materia (
    sk_materia          integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_materia          smallint     NOT NULL UNIQUE,
    sigla               varchar(10)  NOT NULL,
    nombre              varchar(100) NOT NULL,
    area                varchar(30)  NOT NULL,
    es_critica          boolean      NOT NULL,
    semestre_referencia smallint
);

CREATE TABLE oro.dim_aula (
    sk_aula      integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_aula      smallint    NOT NULL UNIQUE,
    codigo       varchar(15) NOT NULL,
    edificio     varchar(50) NOT NULL,
    piso         smallint    NOT NULL,
    capacidad    smallint    NOT NULL,
    tipo         varchar(20) NOT NULL,
    descripcion  varchar(80) NOT NULL                -- 'Bloque C - C9 (piso 2)'
);

CREATE TABLE oro.dim_tipo_penalizacion (
    sk_tipo   smallint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_tipo   smallint     NOT NULL UNIQUE,
    codigo    varchar(30)  NOT NULL,
    nombre    varchar(100) NOT NULL,
    gravedad  smallint     NOT NULL,
    puntos    smallint     NOT NULL
);

-- ---------- HECHOS
-- Grano: una sesion de tutoria
CREATE TABLE oro.fact_sesion (
    id_sesion        integer PRIMARY KEY,            -- dimension degenerada
    sk_fecha         integer  NOT NULL REFERENCES oro.dim_fecha,
    sk_hora          smallint NOT NULL REFERENCES oro.dim_hora,
    sk_periodo       smallint NOT NULL REFERENCES oro.dim_periodo,
    sk_tutor         integer  NOT NULL REFERENCES oro.dim_tutor,
    sk_materia       integer  NOT NULL REFERENCES oro.dim_materia,
    sk_aula          integer  NOT NULL REFERENCES oro.dim_aula,
    tipo             varchar(15) NOT NULL,           -- INDIVIDUAL / GRUPAL      [D7]
    estado           varchar(15) NOT NULL,           -- REALIZADA / CANCELADA ...
    duracion_min     smallint NOT NULL,
    horas_programadas numeric(5,2) NOT NULL,
    horas_dictadas   numeric(5,2) NOT NULL,          -- 0 si no se realizo
    cupo_maximo      smallint NOT NULL,
    inscritos        smallint NOT NULL,
    asistentes       smallint NOT NULL,
    inasistentes     smallint NOT NULL,
    cancelaciones    smallint NOT NULL,
    ocupacion_cupo   numeric(5,2) NOT NULL           -- % del cupo que se lleno
);

-- Grano: una valoracion de un estudiante a una sesion            [D1]
CREATE TABLE oro.fact_valoracion (
    id_sesion        integer  NOT NULL,
    sk_estudiante    integer  NOT NULL REFERENCES oro.dim_estudiante,
    sk_tutor         integer  NOT NULL REFERENCES oro.dim_tutor,
    sk_materia       integer  NOT NULL REFERENCES oro.dim_materia,
    sk_fecha         integer  NOT NULL REFERENCES oro.dim_fecha,
    sk_periodo       smallint NOT NULL REFERENCES oro.dim_periodo,
    dominio_tema     smallint NOT NULL,
    claridad         smallint NOT NULL,
    puntualidad      smallint NOT NULL,
    puntuacion       numeric(3,2) NOT NULL,
    dias_para_valorar smallint NOT NULL,
    tiene_comentario boolean  NOT NULL,
    PRIMARY KEY (id_sesion, sk_estudiante)
);

-- Grano: una solicitud de tutoria
CREATE TABLE oro.fact_solicitud (
    id_solicitud         integer PRIMARY KEY,
    sk_fecha             integer  NOT NULL REFERENCES oro.dim_fecha,
    sk_hora              smallint NOT NULL REFERENCES oro.dim_hora,
    sk_periodo           smallint NOT NULL REFERENCES oro.dim_periodo,
    sk_estudiante        integer  NOT NULL REFERENCES oro.dim_estudiante,
    sk_tutor             integer  NOT NULL REFERENCES oro.dim_tutor,
    sk_materia           integer  NOT NULL REFERENCES oro.dim_materia,
    estado               varchar(20) NOT NULL,
    hubo_contrapropuesta boolean  NOT NULL,
    horas_respuesta      numeric(7,2),
    horas_anticipacion   numeric(7,2) NOT NULL,
    aceptada             smallint NOT NULL,          -- 1/0 para sumar en Power BI
    rechazada            smallint NOT NULL,
    expirada             smallint NOT NULL,
    cancelada            smallint NOT NULL
);

-- Grano: una penalizacion aplicada
CREATE TABLE oro.fact_penalizacion (
    id_penalizacion  integer PRIMARY KEY,
    sk_fecha         integer  NOT NULL REFERENCES oro.dim_fecha,
    sk_periodo       smallint NOT NULL REFERENCES oro.dim_periodo,
    sk_estudiante    integer  NOT NULL REFERENCES oro.dim_estudiante,   -- penalizado
    sk_tipo          smallint NOT NULL REFERENCES oro.dim_tipo_penalizacion,
    rol              varchar(10) NOT NULL,       -- TUTOR o ESTUDIANTE en esa sesion
    origen           varchar(20) NOT NULL,
    estado           varchar(10) NOT NULL,
    gravedad         smallint NOT NULL,
    puntos           smallint NOT NULL,
    puntos_vigentes  smallint NOT NULL                -- 0 si fue anulada
);

-- Horas libres de cada aula por semana del periodo (base para ocupacion)
CREATE TABLE oro.fact_horario_libre (
    sk_aula       integer  NOT NULL REFERENCES oro.dim_aula,
    sk_periodo    smallint NOT NULL REFERENCES oro.dim_periodo,
    dia_semana    smallint NOT NULL,
    hora_inicio   time     NOT NULL,
    horas_semana  numeric(5,2) NOT NULL,
    horas_periodo numeric(7,2) NOT NULL,               -- horas_semana x semanas del periodo
    PRIMARY KEY (sk_aula, sk_periodo, dia_semana, hora_inicio)
);

-- Grano: una busqueda de tutores hecha en la aplicacion (fuente: MongoDB)
CREATE TABLE oro.fact_busqueda (
    id_busqueda       varchar(24) PRIMARY KEY,
    sk_fecha          integer  NOT NULL REFERENCES oro.dim_fecha,
    sk_hora           smallint,                      -- hora en que busco (puede ser fuera de 7-20)
    sk_periodo        smallint NOT NULL REFERENCES oro.dim_periodo,
    sk_estudiante     integer  NOT NULL REFERENCES oro.dim_estudiante,
    sk_materia        integer  NOT NULL REFERENCES oro.dim_materia,
    franja_filtro     varchar(10),
    dispositivo       varchar(10) NOT NULL,
    total_resultados  smallint NOT NULL,
    sin_resultado     smallint NOT NULL,             -- 1 si no aparecio ningun tutor
    con_solicitud     smallint NOT NULL              -- 1 si termino en una solicitud
);

CREATE INDEX ix_fs_tutor_materia ON oro.fact_sesion (sk_tutor, sk_materia);
CREATE INDEX ix_fs_fecha         ON oro.fact_sesion (sk_fecha);
CREATE INDEX ix_fv_tutor_materia ON oro.fact_valoracion (sk_tutor, sk_materia);
CREATE INDEX ix_fsol_materia     ON oro.fact_solicitud (sk_materia);
CREATE INDEX ix_fp_tipo          ON oro.fact_penalizacion (sk_tipo);

CREATE OR REPLACE PROCEDURE oro.sp_cargar_oro(p_ejec bigint)
LANGUAGE plpgsql AS $$
DECLARE
    v_filas integer;
    v_desde date;
    v_hasta date;
BEGIN
    TRUNCATE oro.fact_sesion, oro.fact_valoracion, oro.fact_solicitud, oro.fact_penalizacion,
             oro.fact_horario_libre, oro.fact_busqueda, oro.dim_fecha, oro.dim_hora, oro.dim_periodo, oro.dim_estudiante,
             oro.dim_tutor, oro.dim_materia, oro.dim_aula, oro.dim_tipo_penalizacion RESTART IDENTITY;

    -- ---------- DIM_FECHA: un dia por fila, desde la primera hasta la ultima fecha con datos
    SELECT least(min(fecha_inicio), (SELECT min(fecha) FROM plata.solicitud), (SELECT min(fecha)::date FROM plata.busqueda)),
           greatest(max(fecha_fin), (SELECT max(fecha) FROM plata.valoracion), (SELECT max(fecha) FROM plata.penalizacion),
                    (SELECT max(fecha)::date FROM plata.busqueda))
      INTO v_desde, v_hasta
      FROM plata.periodo
     WHERE id_periodo IN (SELECT id_periodo FROM plata.sesion);

    INSERT INTO oro.dim_fecha
    SELECT to_char(d, 'YYYYMMDD')::integer, d,
           EXTRACT(YEAR FROM d), EXTRACT(MONTH FROM d),
           (ARRAY['Enero','Febrero','Marzo','Abril','Mayo','Junio','Julio','Agosto',
                  'Septiembre','Octubre','Noviembre','Diciembre'])[EXTRACT(MONTH FROM d)],
           to_char(d, 'YYYYMM')::integer,
           (ARRAY['Ene','Feb','Mar','Abr','May','Jun','Jul','Ago','Sep','Oct','Nov','Dic'])[EXTRACT(MONTH FROM d)]
               || ' ' || EXTRACT(YEAR FROM d),
           EXTRACT(QUARTER FROM d), EXTRACT(WEEK FROM d), EXTRACT(ISODOW FROM d),
           (ARRAY['Lunes','Martes','Miercoles','Jueves','Viernes','Sabado','Domingo'])[EXTRACT(ISODOW FROM d)],
           p.periodo,
           CASE WHEN p.periodo IS NOT NULL THEN ((d - p.fecha_inicio) / 7 + 1)::smallint END
      FROM generate_series(v_desde, v_hasta, interval '1 day') g(dt)
      CROSS JOIN LATERAL (SELECT g.dt::date AS d) x
      LEFT JOIN plata.periodo p ON x.d BETWEEN p.fecha_inicio AND p.fecha_fin;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'dim_fecha', v_filas);

    INSERT INTO oro.dim_hora
    SELECT h, lpad(h::text, 2, '0') || ':00',
           CASE WHEN h < 12 THEN 'Manana' WHEN h < 18 THEN 'Tarde' ELSE 'Noche' END
      FROM generate_series(7, 20) h;

    INSERT INTO oro.dim_periodo (id_periodo, periodo, nombre, gestion, numero, fecha_inicio, fecha_fin, semanas)
    SELECT id_periodo, periodo, nombre, gestion, numero, fecha_inicio, fecha_fin,
           ceil((fecha_fin - fecha_inicio + 1) / 7.0)::smallint
      FROM plata.periodo ORDER BY fecha_inicio;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'dim_periodo', v_filas);

    INSERT INTO oro.dim_estudiante (id_estudiante, codigo, nombre, carrera, facultad, semestre_actual,
                                    nivel, indice, rango_indice, estado, es_tutor)
    SELECT id_estudiante, codigo, nombre_completo, carrera, facultad, semestre_actual,
           CASE WHEN semestre_actual <= 3 THEN '1. Basico (1-3)'
                WHEN semestre_actual <= 6 THEN '2. Intermedio (4-6)'
                ELSE '3. Avanzado (7-10)' END,
           indice,
           CASE WHEN indice >= 90 THEN '1. Confiable (90-100)'
                WHEN indice >= 60 THEN '2. En observacion (60-89)'
                ELSE '3. Suspendido (<60)' END,
           estado, es_tutor
      FROM plata.estudiante ORDER BY id_estudiante;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'dim_estudiante', v_filas);

    INSERT INTO oro.dim_tutor (id_tutor, nombre, nombre_corto, carrera, semestre_actual, estado,
                               fecha_alta, horas_dictadas, creditos)
    SELECT t.id_tutor, t.nombre_completo,
           split_part(t.nombre_completo, ' ', 1) || ' ' || left(split_part(t.nombre_completo, ' ', 2), 1) || '.',
           t.carrera, t.semestre_actual, t.estado, t.fecha_alta, t.horas_dictadas, t.creditos
      FROM plata.tutor t ORDER BY t.id_tutor;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'dim_tutor', v_filas);

    INSERT INTO oro.dim_materia (id_materia, sigla, nombre, area, es_critica, semestre_referencia)
    SELECT id_materia, sigla, nombre, area, es_critica, semestre_referencia
      FROM plata.materia ORDER BY id_materia;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'dim_materia', v_filas);

    INSERT INTO oro.dim_aula (id_aula, codigo, edificio, piso, capacidad, tipo, descripcion)
    SELECT id_aula, codigo, edificio, piso, capacidad, tipo,
           edificio || ' - ' || codigo || ' (piso ' || piso || ')'
      FROM plata.aula ORDER BY id_aula;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'dim_aula', v_filas);

    INSERT INTO oro.dim_tipo_penalizacion (id_tipo, codigo, nombre, gravedad, puntos)
    SELECT id_tipo, codigo, nombre, gravedad, puntos FROM plata.tipo_penalizacion ORDER BY gravedad;

    -- ---------- FACT_SESION
    INSERT INTO oro.fact_sesion
    SELECT s.id_sesion, to_char(s.fecha, 'YYYYMMDD')::integer, s.hora, dp.sk_periodo, dt.sk_tutor,
           dm.sk_materia, da.sk_aula, s.tipo, s.estado, s.duracion_min,
           round(s.duracion_min / 60.0, 2),
           CASE WHEN s.estado = 'REALIZADA' THEN round(s.duracion_min / 60.0, 2) ELSE 0 END,
           s.cupo_maximo, s.inscritos, s.asistentes, s.inasistentes, s.cancelaciones,
           round(100.0 * (s.inscritos - s.cancelaciones) / s.cupo_maximo, 2)
      FROM plata.sesion s
      JOIN oro.dim_periodo dp ON dp.id_periodo = s.id_periodo
      JOIN oro.dim_tutor   dt ON dt.id_tutor   = s.id_tutor
      JOIN oro.dim_materia dm ON dm.id_materia = s.id_materia
      JOIN oro.dim_aula    da ON da.id_aula    = s.id_aula;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'fact_sesion', v_filas);

    -- ---------- FACT_VALORACION
    INSERT INTO oro.fact_valoracion
    SELECT v.id_sesion, de.sk_estudiante, dt.sk_tutor, dm.sk_materia,
           to_char(v.fecha, 'YYYYMMDD')::integer, dp.sk_periodo,
           v.dominio_tema, v.claridad, v.puntualidad, v.puntuacion, v.dias_para_valorar, v.tiene_comentario
      FROM plata.valoracion v
      JOIN oro.dim_estudiante de ON de.id_estudiante = v.id_estudiante
      JOIN oro.dim_tutor      dt ON dt.id_tutor      = v.id_tutor
      JOIN oro.dim_materia    dm ON dm.id_materia    = v.id_materia
      JOIN oro.dim_periodo    dp ON dp.id_periodo    = v.id_periodo;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'fact_valoracion', v_filas);

    -- ---------- FACT_SOLICITUD
    INSERT INTO oro.fact_solicitud
    SELECT s.id_solicitud, to_char(s.fecha, 'YYYYMMDD')::integer, s.hora_propuesta, dp.sk_periodo,
           de.sk_estudiante, dt.sk_tutor, dm.sk_materia, s.estado, s.hubo_contrapropuesta,
           s.horas_respuesta, s.horas_anticipacion,
           (s.estado = 'ACEPTADA')::int, (s.estado = 'RECHAZADA')::int,
           (s.estado = 'EXPIRADA')::int, (s.estado = 'CANCELADA')::int
      FROM plata.solicitud s
      JOIN oro.dim_periodo    dp ON dp.id_periodo    = s.id_periodo
      JOIN oro.dim_estudiante de ON de.id_estudiante = s.id_estudiante
      JOIN oro.dim_tutor      dt ON dt.id_tutor      = s.id_tutor
      JOIN oro.dim_materia    dm ON dm.id_materia    = s.id_materia;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'fact_solicitud', v_filas);

    -- ---------- FACT_PENALIZACION
    INSERT INTO oro.fact_penalizacion
    SELECT p.id_penalizacion, to_char(p.fecha, 'YYYYMMDD')::integer, dp.sk_periodo, de.sk_estudiante,
           dtp.sk_tipo, p.rol, p.origen, p.estado, p.gravedad, p.puntos,
           CASE WHEN p.estado = 'VIGENTE' THEN p.puntos ELSE 0 END
      FROM plata.penalizacion p
      JOIN oro.dim_periodo           dp  ON dp.id_periodo     = p.id_periodo
      JOIN oro.dim_estudiante        de  ON de.id_estudiante  = p.id_estudiante
      JOIN oro.dim_tipo_penalizacion dtp ON dtp.id_tipo       = p.id_tipo;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'fact_penalizacion', v_filas);

    -- ---------- FACT_HORARIO_LIBRE
    INSERT INTO oro.fact_horario_libre
    SELECT da.sk_aula, dp.sk_periodo, h.dia_semana, h.hora_inicio, h.horas, h.horas * dp.semanas
      FROM plata.horario_libre h
      JOIN oro.dim_aula    da ON da.id_aula    = h.id_aula
      JOIN oro.dim_periodo dp ON dp.id_periodo = h.id_periodo;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'fact_horario_libre', v_filas);

    -- ---------- FACT_BUSQUEDA (MongoDB)
    INSERT INTO oro.fact_busqueda
    SELECT b.id_busqueda, to_char(b.fecha, 'YYYYMMDD')::integer,
           CASE WHEN EXTRACT(HOUR FROM b.fecha) BETWEEN 7 AND 20 THEN EXTRACT(HOUR FROM b.fecha)::smallint END,
           dp.sk_periodo, de.sk_estudiante, dm.sk_materia, b.franja_filtro, b.dispositivo, b.total_resultados,
           (b.total_resultados = 0)::int, (b.id_solicitud IS NOT NULL)::int
      FROM plata.busqueda b
      JOIN oro.dim_periodo    dp ON dp.id_periodo    = b.id_periodo
      JOIN oro.dim_estudiante de ON de.id_estudiante = b.id_estudiante
      JOIN oro.dim_materia    dm ON dm.id_materia    = b.id_materia;
    GET DIAGNOSTICS v_filas = ROW_COUNT; CALL etl.sp_log(p_ejec, 'ORO', 'fact_busqueda', v_filas);
END $$;

-- =====================================================================
-- 4. ORQUESTADOR: una sola llamada ejecuta las tres capas en orden
-- =====================================================================
CREATE OR REPLACE PROCEDURE etl.sp_ejecutar_etl()
LANGUAGE plpgsql AS $$
DECLARE
    v_ejec bigint := nextval('etl.seq_ejecucion');
BEGIN
    CALL bronce.sp_cargar_bronce(v_ejec);
    CALL plata.sp_cargar_plata(v_ejec);
    CALL oro.sp_cargar_oro(v_ejec);
    RAISE NOTICE 'ETL % terminado: % tablas cargadas, % registros rechazados',
        v_ejec, (SELECT count(*) FROM etl.log_carga WHERE id_ejecucion = v_ejec),
        (SELECT count(*) FROM plata.rechazo);
END $$;

-- Resumen de la ultima carga
CREATE OR REPLACE VIEW etl.v_ultima_carga AS
SELECT capa, tabla, filas, fecha
  FROM etl.log_carga
 WHERE id_ejecucion = (SELECT max(id_ejecucion) FROM etl.log_carga)
 ORDER BY id_log;

-- =====================================================================
-- 5. VISTAS PARA POWER BI (cada una responde una pregunta de negocio)
-- =====================================================================
-- [D1] Calificacion de cada tutor EN CADA MATERIA, con sus 3 criterios.
-- Solo se rankea con 3 valoraciones o mas (con 1 sola no es representativo).
CREATE OR REPLACE VIEW oro.v_pbi_calificacion_tutor_materia AS
SELECT dm.sigla, dm.nombre AS materia, dt.nombre_corto AS tutor, dt.nombre AS tutor_completo,
       dt.estado AS estado_tutor,
       count(*)                               AS valoraciones,
       round(avg(fv.dominio_tema), 2)         AS dominio_tema,
       round(avg(fv.claridad), 2)             AS claridad,
       round(avg(fv.puntualidad), 2)          AS puntualidad,
       round(avg(fv.puntuacion), 2)           AS calificacion,
       CASE WHEN count(*) >= 3 THEN
            rank() OVER (PARTITION BY dm.sigla, count(*) >= 3 ORDER BY avg(fv.puntuacion) DESC) END
                                              AS puesto_en_la_materia
  FROM oro.fact_valoracion fv
  JOIN oro.dim_tutor   dt ON dt.sk_tutor   = fv.sk_tutor
  JOIN oro.dim_materia dm ON dm.sk_materia = fv.sk_materia
 GROUP BY dm.sigla, dm.nombre, dt.nombre_corto, dt.nombre, dt.estado;

-- Horas de tutoria dictadas por mes (separado por semestre)
CREATE OR REPLACE VIEW oro.v_pbi_horas_por_mes AS
SELECT dp.periodo, f.anio_mes, f.etiqueta_mes,
       count(*) FILTER (WHERE fs.estado = 'REALIZADA') AS sesiones_realizadas,
       sum(fs.horas_dictadas)                          AS horas_dictadas,
       sum(fs.asistentes)                              AS estudiantes_atendidos
  FROM oro.fact_sesion fs
  JOIN oro.dim_fecha   f  ON f.sk_fecha = fs.sk_fecha
  JOIN oro.dim_periodo dp ON dp.sk_periodo = fs.sk_periodo
 GROUP BY dp.periodo, f.anio_mes, f.etiqueta_mes;

-- Demanda vs oferta por materia: donde faltan tutores
CREATE OR REPLACE VIEW oro.v_pbi_demanda_materia AS
SELECT dm.sigla, dm.nombre AS materia, dm.area, dm.es_critica,
       (SELECT count(*) FROM oro.fact_solicitud x WHERE x.sk_materia = dm.sk_materia)              AS solicitudes,
       (SELECT count(*) FROM oro.fact_solicitud x WHERE x.sk_materia = dm.sk_materia AND x.aceptada = 1) AS solicitudes_aceptadas,
       count(fs.id_sesion) FILTER (WHERE fs.estado = 'REALIZADA')                                 AS sesiones_realizadas,
       COALESCE(sum(fs.horas_dictadas), 0)                                                        AS horas_dictadas,
       COALESCE(sum(fs.asistentes), 0)                                                            AS estudiantes_atendidos,
       count(DISTINCT fs.sk_tutor)                                                                AS tutores_activos,
       round(COALESCE(sum(fs.asistentes), 0)::numeric / NULLIF(count(DISTINCT fs.sk_tutor), 0), 1) AS estudiantes_por_tutor
  FROM oro.dim_materia dm
  LEFT JOIN oro.fact_sesion fs ON fs.sk_materia = dm.sk_materia
 GROUP BY dm.sk_materia, dm.sigla, dm.nombre, dm.area, dm.es_critica;

-- Sesiones por estado y periodo
CREATE OR REPLACE VIEW oro.v_pbi_sesiones_por_estado AS
SELECT dp.periodo, fs.estado, fs.tipo, count(*) AS sesiones,
       round(100.0 * count(*) / sum(count(*)) OVER (PARTITION BY dp.periodo), 1) AS porcentaje_del_periodo
  FROM oro.fact_sesion fs JOIN oro.dim_periodo dp ON dp.sk_periodo = fs.sk_periodo
 GROUP BY dp.periodo, fs.estado, fs.tipo;

-- Ocupacion de las aulas: horas usadas / horas libres que dio el Centro de Computo
CREATE OR REPLACE VIEW oro.v_pbi_ocupacion_aulas AS
WITH libres AS (
    SELECT sk_aula, sk_periodo, sum(horas_periodo) AS horas_libres
      FROM oro.fact_horario_libre GROUP BY sk_aula, sk_periodo),
usadas AS (
    SELECT sk_aula, sk_periodo, sum(horas_programadas) FILTER (WHERE estado <> 'CANCELADA') AS horas_usadas
      FROM oro.fact_sesion GROUP BY sk_aula, sk_periodo)
SELECT dp.periodo, da.descripcion AS aula, da.tipo, da.capacidad,
       l.horas_libres, COALESCE(u.horas_usadas, 0) AS horas_usadas,
       round(100.0 * COALESCE(u.horas_usadas, 0) / l.horas_libres, 1) AS porcentaje_ocupacion
  FROM libres l
  JOIN oro.dim_aula    da ON da.sk_aula = l.sk_aula
  JOIN oro.dim_periodo dp ON dp.sk_periodo = l.sk_periodo
  LEFT JOIN usadas u ON u.sk_aula = l.sk_aula AND u.sk_periodo = l.sk_periodo;

-- Penalizaciones por tipo y gravedad (1 a 5)
CREATE OR REPLACE VIEW oro.v_pbi_penalizaciones AS
SELECT dp.periodo, dtp.nombre AS tipo, dtp.gravedad,
       fp.rol AS a_quien,
       count(*)                                     AS penalizaciones,
       count(*) FILTER (WHERE fp.estado = 'ANULADA') AS anuladas,
       sum(fp.puntos_vigentes)                      AS puntos_descontados
  FROM oro.fact_penalizacion fp
  JOIN oro.dim_tipo_penalizacion dtp ON dtp.sk_tipo = fp.sk_tipo
  JOIN oro.dim_periodo dp ON dp.sk_periodo = fp.sk_periodo
 GROUP BY dp.periodo, dtp.nombre, dtp.gravedad, fp.rol;

-- Embudo de solicitudes y tiempo de respuesta del tutor
CREATE OR REPLACE VIEW oro.v_pbi_solicitudes AS
SELECT dp.periodo, fs.estado, fs.hubo_contrapropuesta, count(*) AS solicitudes,
       round(avg(fs.horas_respuesta), 1)    AS horas_promedio_respuesta,
       round(avg(fs.horas_anticipacion), 1) AS horas_promedio_anticipacion
  FROM oro.fact_solicitud fs JOIN oro.dim_periodo dp ON dp.sk_periodo = fs.sk_periodo
 GROUP BY dp.periodo, fs.estado, fs.hubo_contrapropuesta;

-- Carga semanal de cada tutor frente al limite de 10 horas
CREATE OR REPLACE VIEW oro.v_pbi_carga_semanal_tutor AS
SELECT dt.nombre_corto AS tutor, dp.periodo, f.semana_periodo,
       sum(fs.horas_programadas) FILTER (WHERE fs.estado <> 'CANCELADA') AS horas_semana,
       10 AS limite_horas
  FROM oro.fact_sesion fs
  JOIN oro.dim_tutor dt   ON dt.sk_tutor = fs.sk_tutor
  JOIN oro.dim_fecha f    ON f.sk_fecha  = fs.sk_fecha
  JOIN oro.dim_periodo dp ON dp.sk_periodo = fs.sk_periodo
 GROUP BY dt.nombre_corto, dp.periodo, f.semana_periodo;

-- Mapa de calor: que dia y a que hora se piden mas tutorias
CREATE OR REPLACE VIEW oro.v_pbi_demanda_dia_hora AS
SELECT f.nombre_dia, f.dia_semana, h.etiqueta AS hora, h.franja, count(*) AS sesiones,
       sum(fs.asistentes) AS estudiantes
  FROM oro.fact_sesion fs
  JOIN oro.dim_fecha f ON f.sk_fecha = fs.sk_fecha
  JOIN oro.dim_hora  h ON h.sk_hora  = fs.sk_hora
 WHERE fs.estado = 'REALIZADA'
 GROUP BY f.nombre_dia, f.dia_semana, h.etiqueta, h.franja;

-- Indicadores principales por periodo (tarjetas del dashboard)
CREATE OR REPLACE VIEW oro.v_pbi_kpi_periodo AS
SELECT dp.periodo, dp.nombre,
       count(*) FILTER (WHERE fs.estado = 'REALIZADA')                     AS sesiones_realizadas,
       sum(fs.horas_dictadas)                                             AS horas_dictadas,
       sum(fs.asistentes)                                                 AS estudiantes_atendidos,
       round(100.0 * count(*) FILTER (WHERE fs.estado = 'REALIZADA') / count(*), 1) AS pct_sesiones_realizadas,
       round(100.0 * sum(fs.inasistentes) / NULLIF(sum(fs.asistentes + fs.inasistentes), 0), 1) AS pct_inasistencia,
       (SELECT round(avg(fv.puntuacion), 2) FROM oro.fact_valoracion fv WHERE fv.sk_periodo = dp.sk_periodo) AS calificacion_promedio,
       (SELECT count(DISTINCT x.sk_tutor) FROM oro.fact_sesion x WHERE x.sk_periodo = dp.sk_periodo AND x.estado = 'REALIZADA') AS tutores_activos
  FROM oro.fact_sesion fs JOIN oro.dim_periodo dp ON dp.sk_periodo = fs.sk_periodo
 GROUP BY dp.sk_periodo, dp.periodo, dp.nombre;

-- Demanda insatisfecha (MongoDB + PostgreSQL): busquedas sin ningun tutor
-- y cuantas busquedas terminan en una solicitud, por materia
CREATE OR REPLACE VIEW oro.v_pbi_demanda_insatisfecha AS
SELECT dm.sigla, dm.nombre AS materia, dm.area,
       count(fb.id_busqueda)                    AS busquedas,
       COALESCE(sum(fb.sin_resultado), 0)       AS busquedas_sin_tutor,
       round(100.0 * sum(fb.sin_resultado) / NULLIF(count(fb.id_busqueda), 0), 1) AS pct_sin_tutor,
       COALESCE(sum(fb.con_solicitud), 0)       AS terminaron_en_solicitud,
       round(100.0 * sum(fb.con_solicitud) / NULLIF(count(fb.id_busqueda), 0), 1) AS pct_conversion,
       count(DISTINCT fb.sk_estudiante) FILTER (WHERE fb.sin_resultado = 1)       AS estudiantes_sin_tutor
  FROM oro.dim_materia dm
  LEFT JOIN oro.fact_busqueda fb ON fb.sk_materia = dm.sk_materia
 GROUP BY dm.sigla, dm.nombre, dm.area;

-- =====================================================================
-- 6. PRIMERA CARGA
-- =====================================================================
CALL etl.sp_ejecutar_etl();
SELECT * FROM etl.v_ultima_carga;

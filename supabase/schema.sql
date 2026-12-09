-- =====================================================================
--  TUTORMATCH · Base de datos completa para Supabase
--  Base de Datos II (SIS-221) · UCB "San Pablo", La Paz
--
--  Como usarlo:
--    1. Crea un proyecto nuevo en https://supabase.com
--    2. Abre  SQL Editor -> New query, pega TODO este archivo y pulsa RUN.
--       (o en la terminal:  npm run bd)
--    3. Se puede ejecutar varias veces: cada vez BORRA los datos de
--       TutorMatch y la vuelve a crear limpia. OJO: tambien borra las
--       cuentas que el equipo creo (tendran que registrarse de nuevo).
--
--  Crea: esquema tutormatch (28 tablas en 3FN, 25 triggers, procedimientos
--  sp_*, funciones fn_*, vistas), datos de ejemplo y 4 semestres de
--  historia, el Datawarehouse (etl, bronce, plata, oro), la tarea de
--  pg_cron cada 5 minutos. Los usuarios de ejemplo quedan SOLO como
--  historial. Los estudiantes se registran en la pagina; el administrador
--  se crea aqui, en el SQL Editor (ver sp_crear_administrador, parte 9):
--      CALL tutormatch.sp_crear_administrador('correo@ucb.edu.bo',
--           'Nombres', 'Apellido', 'ADM-001', 'ClaveInicial1');
--
--  Todo corre en UNA transaccion: si algo falla, no queda nada a medias.
-- =====================================================================

-- Sin limite de tiempo: el script tarda unos segundos y no debe cortarse.
SET statement_timeout = 0;
BEGIN;

-- ---------------------------------------------------------------------
-- 0. Borrar lo anterior (si ya se ejecuto antes)
-- ---------------------------------------------------------------------
DROP SCHEMA IF EXISTS oro, plata, bronce, etl, tutormatch CASCADE;
DO $$ BEGIN
  IF to_regclass('cron.job') IS NOT NULL THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname LIKE 'tutormatch%';
  END IF;
  IF to_regclass('auth.users') IS NOT NULL THEN
    DELETE FROM auth.users WHERE email LIKE '%@ucb.edu.bo';
  END IF;
END $$;


-- #####################################################################
-- 1. Esquema: tablas, ENUM, CHECK, EXCLUDE e indices
-- #####################################################################

-- =====================================================================
-- TUTORMATCH - Script 01: ESQUEMA NORMALIZADO (3FN) PARA POSTGRESQL
-- Base de Datos II (SIS-221) - UCB "San Pablo", La Paz
-- Requiere PostgreSQL 14 o superior.
-- Ejecutar conectado a la base de datos "tutormatch".
--
-- VERSION 2 (presentacion final). Cambios por observaciones del docente:
--   [C1] Se elimina TODO lo de pagos (tabla PAGO, tarifas, modalidad de
--        cobro). TutorMatch es un servicio gratuito entre estudiantes UCB;
--        el tutor recibe creditos extracurriculares por horas dictadas.
--   [C2] Encargado academico: el rol ENCARGADO_ACADEMICO (tabla ROL) es el
--        unico que carga notas y valida tutores (acceso a datos academicos).
--   [C3] Limites de semestre: tutor de 3 a 9 semestre; recibe tutoria del
--        1 hasta antes del semestre de Taller de Grado I de su carrera.
--   [C4] Tablas TIPO_PENALIZACION (gravedad 1 a 5) y PENALIZACION (historial).
--   [C5] Valoracion objetiva por criterios y calificacion POR MATERIA.
--   [C6] Solicitudes: el tutor puede proponer otro horario (CONTRAPROPUESTA).
--   [C7] Limite de carga horaria semanal del tutor (parametro).
--   [C8] BITACORA_ADMIN: registra cada accion del personal administrativo.
--   [C9] HORARIO_AULA_LIBRE: horarios libres por aula que el Centro de
--        Computo envia en PDF y el administrador registra. Las tutorias son
--        presenciales y solo se programan dentro de esos bloques.
--   [C10] DISPONIBILIDAD es del TUTOR: publica sus horas libres y el
--        estudiante interesado elige una (la solicitud guarda cual eligio).
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS btree_gist;   -- necesaria para los EXCLUDE

CREATE SCHEMA tutormatch;
SET search_path = tutormatch, public;

-- ---------------------------------------------------------------------
-- 1. TIPOS (ENUM): valores cerrados, ocupan 4 bytes y se validan solos
-- ---------------------------------------------------------------------
CREATE TYPE estado_usuario      AS ENUM ('ACTIVO','INACTIVO','SUSPENDIDO');
CREATE TYPE estado_tutor        AS ENUM ('ACTIVO','EN_REVISION','SUSPENDIDO');
CREATE TYPE estado_validacion   AS ENUM ('PENDIENTE','APROBADO','RECHAZADO');
CREATE TYPE tipo_aula           AS ENUM ('AULA','SALA_ESTUDIO','LABORATORIO');
CREATE TYPE tipo_sesion         AS ENUM ('INDIVIDUAL','GRUPAL');
-- [C6] CONTRAPROPUESTA: el tutor propone otro horario y el estudiante decide
CREATE TYPE estado_solicitud    AS ENUM ('PENDIENTE','CONTRAPROPUESTA','ACEPTADA','RECHAZADA','EXPIRADA','CANCELADA');
CREATE TYPE estado_sesion       AS ENUM ('PROGRAMADA','REALIZADA','CANCELADA','NO_REALIZADA');
CREATE TYPE estado_inscripcion  AS ENUM ('INSCRITO','CANCELADO','ASISTIO','NO_ASISTIO');
CREATE TYPE tipo_justificacion  AS ENUM ('NINGUNA','MEDICA','FUERZA_MAYOR');
CREATE TYPE tipo_conflicto      AS ENUM ('FAMILIAR','PAREJA','AUXILIAR_DOCENCIA','OTRO');
CREATE TYPE motivo_reporte      AS ENUM ('INASISTENCIA','CONDUCTA','CONTENIDO_INCORRECTO','OTRO');
CREATE TYPE estado_reporte      AS ENUM ('ABIERTO','EN_REVISION','RESUELTO','DESCARTADO');
CREATE TYPE estado_penalizacion AS ENUM ('VIGENTE','ANULADA');                -- [C4]
CREATE TYPE timerange           AS RANGE (subtype = time);   -- para disponibilidad

-- ---------------------------------------------------------------------
-- 2. CATALOGOS Y ESTRUCTURA ACADEMICA
-- ---------------------------------------------------------------------
CREATE TABLE facultad (
    id_facultad  smallint GENERATED ALWAYS AS IDENTITY,
    nombre       varchar(100) NOT NULL,
    CONSTRAINT pk_facultad        PRIMARY KEY (id_facultad),
    CONSTRAINT uq_facultad_nombre UNIQUE (nombre)
);

CREATE TABLE carrera (
    id_carrera   smallint GENERATED ALWAYS AS IDENTITY,
    nombre       varchar(100) NOT NULL,
    id_facultad  smallint     NOT NULL,
    CONSTRAINT pk_carrera         PRIMARY KEY (id_carrera),
    CONSTRAINT uq_carrera_nombre  UNIQUE (nombre),
    CONSTRAINT fk_carrera_facultad FOREIGN KEY (id_facultad)
        REFERENCES facultad (id_facultad) ON DELETE RESTRICT ON UPDATE CASCADE
);

CREATE TABLE materia (
    id_materia      smallint GENERATED ALWAYS AS IDENTITY,
    sigla           varchar(10)  NOT NULL,
    nombre          varchar(100) NOT NULL,
    es_critica      boolean      NOT NULL DEFAULT false,
    -- [C3] marca Taller de Grado I: desde su semestre el estudiante ya no recibe tutoria
    es_taller_grado boolean      NOT NULL DEFAULT false,
    activa          boolean      NOT NULL DEFAULT true,
    CONSTRAINT pk_materia       PRIMARY KEY (id_materia),
    CONSTRAINT uq_materia_sigla UNIQUE (sigla)
);

-- Resuelve la relacion N:M carrera-materia. El semestre depende de la
-- pareja (carrera, materia), por eso ya no vive en MATERIA (2FN/3FN).
CREATE TABLE plan_estudio (
    id_carrera   smallint NOT NULL,
    id_materia   smallint NOT NULL,
    semestre     smallint NOT NULL,
    CONSTRAINT pk_plan_estudio PRIMARY KEY (id_carrera, id_materia),
    CONSTRAINT fk_plan_estudio_carrera FOREIGN KEY (id_carrera)
        REFERENCES carrera (id_carrera) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_plan_estudio_materia FOREIGN KEY (id_materia)
        REFERENCES materia (id_materia) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_plan_estudio_semestre CHECK (semestre BETWEEN 1 AND 10)
);

CREATE TABLE periodo_academico (
    id_periodo    smallint GENERATED ALWAYS AS IDENTITY,
    gestion       smallint NOT NULL,
    numero        smallint NOT NULL,           -- 1, 2, 3=verano, 4=invierno
    fecha_inicio  date     NOT NULL,
    fecha_fin     date     NOT NULL,
    CONSTRAINT pk_periodo_academico PRIMARY KEY (id_periodo),
    CONSTRAINT uq_periodo_gestion_numero UNIQUE (gestion, numero),
    CONSTRAINT ck_periodo_gestion CHECK (gestion >= 2000),
    CONSTRAINT ck_periodo_numero  CHECK (numero BETWEEN 1 AND 4),
    CONSTRAINT ck_periodo_fechas  CHECK (fecha_fin > fecha_inicio)
);

CREATE TABLE edificio (
    id_edificio  smallint GENERATED ALWAYS AS IDENTITY,
    nombre       varchar(50) NOT NULL,
    CONSTRAINT pk_edificio        PRIMARY KEY (id_edificio),
    CONSTRAINT uq_edificio_nombre UNIQUE (nombre)
);

CREATE TABLE aula (
    id_aula      smallint GENERATED ALWAYS AS IDENTITY,
    codigo       varchar(15) NOT NULL,
    id_edificio  smallint    NOT NULL,
    piso         smallint    NOT NULL,
    capacidad    smallint    NOT NULL,
    tipo         tipo_aula   NOT NULL,
    habilitada   boolean     NOT NULL DEFAULT true,
    CONSTRAINT pk_aula        PRIMARY KEY (id_aula),
    CONSTRAINT uq_aula_codigo UNIQUE (codigo),
    CONSTRAINT fk_aula_edificio FOREIGN KEY (id_edificio)
        REFERENCES edificio (id_edificio) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_aula_capacidad CHECK (capacidad > 0)
);

-- [C9] Horarios LIBRES de cada aula en un periodo. El Centro de Computo
-- envia un PDF (ej. "Bloque C, piso 2: C9, C10, C11 libres en estos horarios")
-- y el ADMINISTRADOR los registra aqui. Las tutorias son presenciales y solo
-- pueden programarse dentro de uno de estos bloques libres.
CREATE TABLE horario_aula_libre (
    id_horario_libre  integer GENERATED ALWAYS AS IDENTITY,
    id_aula           smallint  NOT NULL,
    id_periodo        smallint  NOT NULL,
    dia_semana        smallint  NOT NULL,   -- 1=lunes ... 6=sabado
    hora_inicio       time      NOT NULL,
    hora_fin          time      NOT NULL,
    id_admin_registro integer   NOT NULL,   -- quien lo anoto desde el PDF
    fecha_registro    timestamp NOT NULL DEFAULT now(),
    CONSTRAINT pk_horario_aula_libre PRIMARY KEY (id_horario_libre),
    CONSTRAINT fk_horario_libre_aula FOREIGN KEY (id_aula)
        REFERENCES aula (id_aula) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_horario_libre_periodo FOREIGN KEY (id_periodo)
        REFERENCES periodo_academico (id_periodo) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_horario_libre_dia   CHECK (dia_semana BETWEEN 1 AND 6),
    CONSTRAINT ck_horario_libre_horas CHECK (hora_inicio >= '07:00' AND hora_fin <= '21:00' AND hora_fin > hora_inicio),
    -- un aula no puede tener dos bloques libres superpuestos el mismo dia y periodo
    CONSTRAINT ex_horario_libre_solape EXCLUDE USING gist (
        id_aula WITH =, id_periodo WITH =, dia_semana WITH =, timerange(hora_inicio, hora_fin) WITH &&)
);

-- Parametros de negocio: los valores de las reglas no estan "quemados" en el codigo
CREATE TABLE parametro (
    clave        varchar(40)   NOT NULL,
    valor        numeric(10,2) NOT NULL,
    descripcion  varchar(200)  NOT NULL,
    CONSTRAINT pk_parametro PRIMARY KEY (clave)
);

-- [C4] Catalogo de penalizaciones. Escala de gravedad 1 a 5:
-- cada nivel equivale a 5 puntos del indice de confiabilidad (1=5 ... 5=25).
CREATE TABLE tipo_penalizacion (
    id_tipo_penalizacion  smallint GENERATED ALWAYS AS IDENTITY,
    codigo                varchar(30)  NOT NULL,
    nombre                varchar(100) NOT NULL,
    gravedad              smallint     NOT NULL,
    puntos                smallint GENERATED ALWAYS AS (gravedad * 5) STORED,
    activo                boolean      NOT NULL DEFAULT true,
    CONSTRAINT pk_tipo_penalizacion        PRIMARY KEY (id_tipo_penalizacion),
    CONSTRAINT uq_tipo_penalizacion_codigo UNIQUE (codigo),
    CONSTRAINT ck_tipo_penalizacion_codigo CHECK (codigo = upper(codigo)),
    CONSTRAINT ck_tipo_penalizacion_grav   CHECK (gravedad BETWEEN 1 AND 5)
);

-- ---------------------------------------------------------------------
-- 3. USUARIOS, ROLES Y SUBTIPOS (estudiante / administrador / tutor)
-- ---------------------------------------------------------------------
CREATE TABLE rol (
    id_rol       smallint GENERATED ALWAYS AS IDENTITY,
    nombre       varchar(20)  NOT NULL,
    descripcion  varchar(100) NOT NULL,
    CONSTRAINT pk_rol        PRIMARY KEY (id_rol),
    CONSTRAINT uq_rol_nombre UNIQUE (nombre),
    CONSTRAINT ck_rol_nombre CHECK (nombre = upper(nombre))
);

-- Datos comunes a toda persona que ingresa al sistema (cuenta)
CREATE TABLE usuario (
    id_usuario            integer GENERATED ALWAYS AS IDENTITY,
    codigo_universitario  varchar(15)  NOT NULL,
    nombres               varchar(60)  NOT NULL,
    apellido_paterno      varchar(40)  NOT NULL,
    apellido_materno      varchar(40),
    correo_institucional  varchar(100) NOT NULL,
    telefono              varchar(15),
    contrasena_hash       varchar(255) NOT NULL,
    estado                estado_usuario NOT NULL DEFAULT 'ACTIVO',
    fecha_registro        timestamp NOT NULL DEFAULT now(),
    CONSTRAINT pk_usuario        PRIMARY KEY (id_usuario),
    CONSTRAINT uq_usuario_codigo UNIQUE (codigo_universitario),
    CONSTRAINT uq_usuario_correo UNIQUE (correo_institucional),
    CONSTRAINT ck_usuario_correo CHECK (correo_institucional = lower(correo_institucional)
        AND correo_institucional ~ '^[^@[:space:]]+@ucb\.edu\.bo$')
);

-- TABLA INTERMEDIA usuario <-> rol (N:M): un usuario puede tener varios roles
CREATE TABLE usuario_rol (
    id_usuario        integer   NOT NULL,
    id_rol            smallint  NOT NULL,
    fecha_asignacion  timestamp NOT NULL DEFAULT now(),
    CONSTRAINT pk_usuario_rol PRIMARY KEY (id_usuario, id_rol),
    CONSTRAINT fk_usuario_rol_usuario FOREIGN KEY (id_usuario)
        REFERENCES usuario (id_usuario) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_usuario_rol_rol FOREIGN KEY (id_rol)
        REFERENCES rol (id_rol) ON DELETE RESTRICT ON UPDATE CASCADE
);

-- Subtipo: ESTUDIANTE
CREATE TABLE estudiante (
    id_estudiante         integer      NOT NULL,
    id_carrera            smallint     NOT NULL,
    semestre_actual       smallint     NOT NULL,
    -- valor acumulado: 100 menos las penalizaciones VIGENTES (lo mantiene un trigger)
    indice_confiabilidad  numeric(5,2) NOT NULL DEFAULT 100,
    CONSTRAINT pk_estudiante PRIMARY KEY (id_estudiante),
    CONSTRAINT fk_estudiante_usuario FOREIGN KEY (id_estudiante)
        REFERENCES usuario (id_usuario) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_estudiante_carrera FOREIGN KEY (id_carrera)
        REFERENCES carrera (id_carrera) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_estudiante_semestre CHECK (semestre_actual BETWEEN 1 AND 10),
    CONSTRAINT ck_estudiante_indice   CHECK (indice_confiabilidad BETWEEN 0 AND 100)
);

-- Subtipo: ADMINISTRADOR = personal universitario (no estudiante).
-- Lo que puede hacer lo define su ROL: ADMINISTRADOR (gestion del servicio)
-- y/o ENCARGADO_ACADEMICO (acceso a notas: carga historial y valida tutores). [C2]
CREATE TABLE administrador (
    id_administrador   integer     NOT NULL,
    cargo              varchar(60) NOT NULL,
    fecha_designacion  date        NOT NULL DEFAULT current_date,
    CONSTRAINT pk_administrador PRIMARY KEY (id_administrador),
    CONSTRAINT fk_administrador_usuario FOREIGN KEY (id_administrador)
        REFERENCES usuario (id_usuario) ON DELETE RESTRICT ON UPDATE CASCADE
);

ALTER TABLE horario_aula_libre ADD CONSTRAINT fk_horario_libre_admin FOREIGN KEY (id_admin_registro)
    REFERENCES administrador (id_administrador) ON DELETE RESTRICT ON UPDATE CASCADE;

-- Subtipo: TUTOR (es un ESTUDIANTE habilitado).
-- [C5] La calificacion ya no vive aqui: se guarda POR MATERIA en TUTOR_MATERIA.
CREATE TABLE tutor (
    id_tutor               integer       NOT NULL,
    biografia              text,
    fecha_alta             date          NOT NULL DEFAULT current_date,
    total_horas_dictadas   numeric(7,2)  NOT NULL DEFAULT 0,   -- base de los creditos
    estado                 estado_tutor  NOT NULL DEFAULT 'ACTIVO',
    CONSTRAINT pk_tutor PRIMARY KEY (id_tutor),
    CONSTRAINT fk_tutor_estudiante FOREIGN KEY (id_tutor)
        REFERENCES estudiante (id_estudiante) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_tutor_horas CHECK (total_horas_dictadas >= 0)
);

-- ---------------------------------------------------------------------
-- 4. HISTORIAL Y HABILITACION DE TUTORES
-- ---------------------------------------------------------------------
CREATE TABLE historial_academico (
    id_historial        integer GENERATED ALWAYS AS IDENTITY,
    id_estudiante       integer      NOT NULL,
    id_materia          smallint     NOT NULL,
    id_periodo          smallint     NOT NULL,
    nota_final          numeric(5,2) NOT NULL,
    -- columna calculada: nota >= 80 habilita para ser tutor (RN-06)
    habilita_tutoria    boolean GENERATED ALWAYS AS (nota_final >= 80) STORED,
    id_encargado_carga  integer      NOT NULL,      -- [C2] quien cargo la nota
    fecha_carga         timestamp    NOT NULL DEFAULT now(),
    CONSTRAINT pk_historial_academico PRIMARY KEY (id_historial),
    CONSTRAINT uq_historial_nota UNIQUE (id_estudiante, id_materia, id_periodo),
    -- clave candidata auxiliar: permite que TUTOR_MATERIA verifique por FK
    -- que el historial es del mismo tutor, de la misma materia y con nota >= 80
    CONSTRAINT uq_historial_respaldo UNIQUE (id_historial, id_estudiante, id_materia, habilita_tutoria),
    CONSTRAINT fk_historial_estudiante FOREIGN KEY (id_estudiante)
        REFERENCES estudiante (id_estudiante) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_historial_materia FOREIGN KEY (id_materia)
        REFERENCES materia (id_materia) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_historial_periodo FOREIGN KEY (id_periodo)
        REFERENCES periodo_academico (id_periodo) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_historial_encargado FOREIGN KEY (id_encargado_carga)
        REFERENCES administrador (id_administrador) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_historial_nota CHECK (nota_final BETWEEN 0 AND 100)
);

-- Materias que un tutor puede dictar. [C1] Sin tarifa ni modalidad de cobro.
-- [C5] calificacion_promedio y total_valoraciones son POR MATERIA.
CREATE TABLE tutor_materia (
    id_tutor                integer  NOT NULL,
    id_materia              smallint NOT NULL,
    id_historial            integer  NOT NULL,
    habilita                boolean  NOT NULL DEFAULT true,  -- siempre true: ver FK compuesta
    estado_validacion       estado_validacion NOT NULL DEFAULT 'PENDIENTE',
    id_encargado_validador  integer,                          -- [C2]
    fecha_validacion        timestamp,
    observacion             varchar(200),
    fecha_solicitud         timestamp    NOT NULL DEFAULT now(),
    calificacion_promedio   numeric(3,2) NOT NULL DEFAULT 0,
    total_valoraciones      integer      NOT NULL DEFAULT 0,
    CONSTRAINT pk_tutor_materia PRIMARY KEY (id_tutor, id_materia),
    CONSTRAINT uq_tutor_materia_historial UNIQUE (id_historial),
    CONSTRAINT fk_tutor_materia_tutor FOREIGN KEY (id_tutor)
        REFERENCES tutor (id_tutor) ON DELETE RESTRICT ON UPDATE CASCADE,
    -- RN-06 declarativa: el historial debe ser del tutor, de la materia y con nota >= 80
    CONSTRAINT fk_tutor_materia_historial FOREIGN KEY (id_historial, id_tutor, id_materia, habilita)
        REFERENCES historial_academico (id_historial, id_estudiante, id_materia, habilita_tutoria)
        ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_tutor_materia_encargado FOREIGN KEY (id_encargado_validador)
        REFERENCES administrador (id_administrador) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_tutor_materia_habilita CHECK (habilita),
    CONSTRAINT ck_tutor_materia_validacion CHECK (
        estado_validacion = 'PENDIENTE'
        OR (id_encargado_validador IS NOT NULL AND fecha_validacion IS NOT NULL)),
    CONSTRAINT ck_tutor_materia_fechas CHECK (fecha_validacion IS NULL OR fecha_validacion >= fecha_solicitud),
    CONSTRAINT ck_tutor_materia_calif  CHECK (calificacion_promedio BETWEEN 0 AND 5),
    CONSTRAINT ck_tutor_materia_total  CHECK (total_valoraciones >= 0)
);

-- ---------------------------------------------------------------------
-- 5. DISPONIBILIDAD, SOLICITUDES, SESIONES
-- ---------------------------------------------------------------------
-- [C10] Horas libres que PUBLICA EL TUTOR. El estudiante interesado elige
-- una de ellas al enviar su solicitud (el sistema no le asigna nada).
-- No se borra un bloque ya usado: se desactiva (activo = false).
CREATE TABLE disponibilidad (
    id_disponibilidad  integer GENERATED ALWAYS AS IDENTITY,
    id_tutor           integer  NOT NULL,
    dia_semana         smallint NOT NULL,   -- 1=lunes ... 6=sabado
    hora_inicio        time     NOT NULL,
    hora_fin           time     NOT NULL,
    activo             boolean  NOT NULL DEFAULT true,
    CONSTRAINT pk_disponibilidad PRIMARY KEY (id_disponibilidad),
    CONSTRAINT fk_disponibilidad_tutor FOREIGN KEY (id_tutor)
        REFERENCES tutor (id_tutor) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_disponibilidad_dia   CHECK (dia_semana BETWEEN 1 AND 6),
    CONSTRAINT ck_disponibilidad_horas CHECK (hora_inicio >= '07:00' AND hora_fin <= '21:00' AND hora_fin > hora_inicio),
    -- RN-11: el tutor no publica bloques superpuestos el mismo dia
    CONSTRAINT ex_disponibilidad_solape EXCLUDE USING gist (
        id_tutor WITH =, dia_semana WITH =, timerange(hora_inicio, hora_fin) WITH &&) WHERE (activo)
);

CREATE TABLE solicitud_tutoria (
    id_solicitud               integer GENERATED ALWAYS AS IDENTITY,
    id_estudiante              integer  NOT NULL,
    id_tutor                   integer  NOT NULL,
    id_materia                 smallint NOT NULL,
    id_disponibilidad          integer  NOT NULL,     -- [C10] horario del tutor que eligio el estudiante
    fecha_hora_propuesta       timestamp NOT NULL,    -- fecha concreta dentro de ese horario
    -- [C6] horario alternativo que propone el tutor (si no puede en el pedido)
    fecha_hora_contrapropuesta timestamp,
    duracion_min               smallint  NOT NULL,
    tipo                       tipo_sesion NOT NULL DEFAULT 'INDIVIDUAL',
    tema                       varchar(200) NOT NULL,
    estado                     estado_solicitud NOT NULL DEFAULT 'PENDIENTE',
    fecha_solicitud            timestamp NOT NULL DEFAULT now(),
    fecha_respuesta            timestamp,
    motivo_rechazo             varchar(200),
    CONSTRAINT pk_solicitud_tutoria PRIMARY KEY (id_solicitud),
    CONSTRAINT fk_solicitud_estudiante FOREIGN KEY (id_estudiante)
        REFERENCES estudiante (id_estudiante) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_solicitud_tutor_materia FOREIGN KEY (id_tutor, id_materia)
        REFERENCES tutor_materia (id_tutor, id_materia) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_solicitud_disponibilidad FOREIGN KEY (id_disponibilidad)
        REFERENCES disponibilidad (id_disponibilidad) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_solicitud_distintos CHECK (id_estudiante <> id_tutor),
    CONSTRAINT ck_solicitud_duracion CHECK (duracion_min BETWEEN 30 AND 180 AND duracion_min % 30 = 0),
    CONSTRAINT ck_solicitud_horario CHECK (
        EXTRACT(ISODOW FROM fecha_hora_propuesta) BETWEEN 1 AND 6
        AND fecha_hora_propuesta::time >= '07:00'
        AND (fecha_hora_propuesta + make_interval(mins => duracion_min))::time <= '21:00'
        AND (fecha_hora_propuesta + make_interval(mins => duracion_min))::date = fecha_hora_propuesta::date),
    -- [C6] la contrapropuesta respeta el mismo horario institucional
    CONSTRAINT ck_solicitud_contrapropuesta CHECK (
        fecha_hora_contrapropuesta IS NULL OR (
            EXTRACT(ISODOW FROM fecha_hora_contrapropuesta) BETWEEN 1 AND 6
            AND fecha_hora_contrapropuesta::time >= '07:00'
            AND (fecha_hora_contrapropuesta + make_interval(mins => duracion_min))::time <= '21:00'
            AND (fecha_hora_contrapropuesta + make_interval(mins => duracion_min))::date = fecha_hora_contrapropuesta::date)),
    CONSTRAINT ck_solicitud_estado_contra CHECK (
        estado <> 'CONTRAPROPUESTA' OR fecha_hora_contrapropuesta IS NOT NULL),
    CONSTRAINT ck_solicitud_respuesta CHECK (fecha_respuesta IS NULL OR fecha_respuesta >= fecha_solicitud),
    CONSTRAINT ck_solicitud_rechazo CHECK (estado <> 'RECHAZADA' OR motivo_rechazo IS NOT NULL)
);

CREATE TABLE sesion (
    id_sesion          integer GENERATED ALWAYS AS IDENTITY,
    id_tutor           integer  NOT NULL,
    id_materia         smallint NOT NULL,
    id_aula            smallint NOT NULL,
    fecha_hora_inicio  timestamp NOT NULL,
    duracion_min       smallint  NOT NULL,
    -- fecha_hora_fin se calcula: no se guarda un dato derivado editable
    fecha_hora_fin     timestamp GENERATED ALWAYS AS
                       (fecha_hora_inicio + make_interval(mins => duracion_min)) STORED,
    tipo               tipo_sesion NOT NULL,
    cupo_maximo        smallint    NOT NULL,
    tema               varchar(200) NOT NULL,
    estado             estado_sesion NOT NULL DEFAULT 'PROGRAMADA',
    fecha_creacion     timestamp NOT NULL DEFAULT now(),
    CONSTRAINT pk_sesion PRIMARY KEY (id_sesion),
    CONSTRAINT fk_sesion_tutor_materia FOREIGN KEY (id_tutor, id_materia)
        REFERENCES tutor_materia (id_tutor, id_materia) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_sesion_aula FOREIGN KEY (id_aula)
        REFERENCES aula (id_aula) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_sesion_duracion CHECK (duracion_min BETWEEN 30 AND 180 AND duracion_min % 30 = 0),
    CONSTRAINT ck_sesion_cupo CHECK (
        (tipo = 'INDIVIDUAL' AND cupo_maximo = 1) OR (tipo = 'GRUPAL' AND cupo_maximo BETWEEN 2 AND 10)),
    CONSTRAINT ck_sesion_horario CHECK (
        EXTRACT(ISODOW FROM fecha_hora_inicio) BETWEEN 1 AND 6
        AND fecha_hora_inicio::time >= '07:00'
        AND fecha_hora_fin::time <= '21:00'
        AND fecha_hora_fin::date = fecha_hora_inicio::date),
    -- RN-13: un aula no puede tener dos sesiones activas que se crucen
    CONSTRAINT ex_sesion_aula_horario EXCLUDE USING gist (
        id_aula WITH =, tsrange(fecha_hora_inicio, fecha_hora_fin) WITH &&)
        WHERE (estado <> 'CANCELADA'),
    -- RN-21: un tutor no puede dictar dos sesiones que se crucen
    CONSTRAINT ex_sesion_tutor_horario EXCLUDE USING gist (
        id_tutor WITH =, tsrange(fecha_hora_inicio, fecha_hora_fin) WITH &&)
        WHERE (estado <> 'CANCELADA')
);

CREATE TABLE inscripcion_sesion (
    id_sesion          integer NOT NULL,
    id_estudiante      integer NOT NULL,
    id_solicitud       integer,
    fecha_inscripcion  timestamp NOT NULL DEFAULT now(),
    estado             estado_inscripcion NOT NULL DEFAULT 'INSCRITO',
    CONSTRAINT pk_inscripcion_sesion PRIMARY KEY (id_sesion, id_estudiante),
    CONSTRAINT uq_inscripcion_solicitud UNIQUE (id_solicitud),
    CONSTRAINT fk_inscripcion_sesion FOREIGN KEY (id_sesion)
        REFERENCES sesion (id_sesion) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_inscripcion_estudiante FOREIGN KEY (id_estudiante)
        REFERENCES estudiante (id_estudiante) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_inscripcion_solicitud FOREIGN KEY (id_solicitud)
        REFERENCES solicitud_tutoria (id_solicitud) ON DELETE RESTRICT ON UPDATE CASCADE
);

-- ---------------------------------------------------------------------
-- 6. CANCELACIONES, PENALIZACIONES Y VALORACIONES
-- ---------------------------------------------------------------------
-- [C4] Ya no guarda puntos: la penalizacion (si corresponde) va a PENALIZACION.
CREATE TABLE cancelacion (
    id_cancelacion         integer GENERATED ALWAYS AS IDENTITY,
    id_sesion              integer NOT NULL,
    id_usuario             integer NOT NULL,   -- quien cancela (tutor o estudiante)
    fecha_hora             timestamp NOT NULL DEFAULT now(),
    motivo                 varchar(200) NOT NULL,
    justificacion          tipo_justificacion NOT NULL DEFAULT 'NINGUNA',
    justificacion_aprobada boolean NOT NULL DEFAULT false,
    id_admin_aprobador     integer,
    CONSTRAINT pk_cancelacion PRIMARY KEY (id_cancelacion),
    CONSTRAINT uq_cancelacion_sesion_usuario UNIQUE (id_sesion, id_usuario),
    CONSTRAINT fk_cancelacion_sesion FOREIGN KEY (id_sesion)
        REFERENCES sesion (id_sesion) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_cancelacion_estudiante FOREIGN KEY (id_usuario)
        REFERENCES estudiante (id_estudiante) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_cancelacion_admin FOREIGN KEY (id_admin_aprobador)
        REFERENCES administrador (id_administrador) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_cancelacion_justif CHECK (
        NOT justificacion_aprobada OR (justificacion <> 'NINGUNA' AND id_admin_aprobador IS NOT NULL))
);

-- [C4] Historial de penalizaciones: responde "por que bajo el indice de este estudiante".
-- Los puntos se leen del tipo (no se repiten aqui: 3FN). Si se anula, se devuelven.
CREATE TABLE penalizacion (
    id_penalizacion       integer GENERATED ALWAYS AS IDENTITY,
    id_estudiante         integer   NOT NULL,           -- penalizado (estudiante o tutor)
    id_tipo_penalizacion  smallint  NOT NULL,
    id_sesion             integer,                      -- sesion que la origino (si aplica)
    id_cancelacion        integer,                      -- cancelacion que la origino (si aplica)
    fecha                 timestamp NOT NULL DEFAULT now(),
    detalle               varchar(200),
    estado                estado_penalizacion NOT NULL DEFAULT 'VIGENTE',
    id_admin_anulacion    integer,
    fecha_anulacion       timestamp,
    motivo_anulacion      varchar(200),
    CONSTRAINT pk_penalizacion PRIMARY KEY (id_penalizacion),
    CONSTRAINT uq_penalizacion_cancelacion UNIQUE (id_cancelacion),
    CONSTRAINT fk_penalizacion_estudiante FOREIGN KEY (id_estudiante)
        REFERENCES estudiante (id_estudiante) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_penalizacion_tipo FOREIGN KEY (id_tipo_penalizacion)
        REFERENCES tipo_penalizacion (id_tipo_penalizacion) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_penalizacion_sesion FOREIGN KEY (id_sesion)
        REFERENCES sesion (id_sesion) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_penalizacion_cancelacion FOREIGN KEY (id_cancelacion)
        REFERENCES cancelacion (id_cancelacion) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_penalizacion_admin FOREIGN KEY (id_admin_anulacion)
        REFERENCES administrador (id_administrador) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_penalizacion_anulada CHECK (
        estado = 'VIGENTE'
        OR (id_admin_anulacion IS NOT NULL AND fecha_anulacion IS NOT NULL AND motivo_anulacion IS NOT NULL))
);

-- [C5] Valoracion objetiva: tres criterios concretos de 1 a 5 en vez de una
-- sola nota subjetiva. La puntuacion final se CALCULA (promedio de criterios).
CREATE TABLE valoracion (
    id_sesion        integer  NOT NULL,
    id_estudiante    integer  NOT NULL,
    dominio_tema     smallint NOT NULL,   -- explico correctamente el contenido
    claridad         smallint NOT NULL,   -- se le entendio, resolvio dudas
    puntualidad      smallint NOT NULL,   -- llego a tiempo y cumplio la duracion
    puntuacion       numeric(3,2) GENERATED ALWAYS AS
                     (round((dominio_tema + claridad + puntualidad) / 3.0, 2)) STORED,
    comentario       varchar(300),
    fecha            timestamp NOT NULL DEFAULT now(),
    CONSTRAINT pk_valoracion PRIMARY KEY (id_sesion, id_estudiante),
    CONSTRAINT fk_valoracion_inscripcion FOREIGN KEY (id_sesion, id_estudiante)
        REFERENCES inscripcion_sesion (id_sesion, id_estudiante) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_valoracion_criterios CHECK (
        dominio_tema BETWEEN 1 AND 5 AND claridad BETWEEN 1 AND 5 AND puntualidad BETWEEN 1 AND 5)
);

-- ---------------------------------------------------------------------
-- 7. CONFLICTOS DE INTERES, REPORTES Y BITACORA
-- ---------------------------------------------------------------------
CREATE TABLE conflicto_interes (
    id_estudiante      integer NOT NULL,
    id_tutor           integer NOT NULL,
    tipo               tipo_conflicto NOT NULL,
    descripcion        varchar(200),
    id_admin_registro  integer NOT NULL,
    fecha_registro     timestamp NOT NULL DEFAULT now(),
    CONSTRAINT pk_conflicto_interes PRIMARY KEY (id_estudiante, id_tutor),
    CONSTRAINT fk_conflicto_estudiante FOREIGN KEY (id_estudiante)
        REFERENCES estudiante (id_estudiante) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_conflicto_tutor FOREIGN KEY (id_tutor)
        REFERENCES tutor (id_tutor) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_conflicto_admin FOREIGN KEY (id_admin_registro)
        REFERENCES administrador (id_administrador) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_conflicto_distintos CHECK (id_estudiante <> id_tutor)
);

CREATE TABLE reporte (
    id_reporte        integer GENERATED ALWAYS AS IDENTITY,
    id_denunciante    integer NOT NULL,
    id_denunciado     integer NOT NULL,
    id_sesion         integer,
    motivo            motivo_reporte NOT NULL,
    descripcion       text    NOT NULL,
    estado            estado_reporte NOT NULL DEFAULT 'ABIERTO',
    id_admin          integer,
    resolucion        text,
    fecha_reporte     timestamp NOT NULL DEFAULT now(),
    fecha_resolucion  timestamp,
    CONSTRAINT pk_reporte PRIMARY KEY (id_reporte),
    CONSTRAINT fk_reporte_denunciante FOREIGN KEY (id_denunciante)
        REFERENCES usuario (id_usuario) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_reporte_denunciado FOREIGN KEY (id_denunciado)
        REFERENCES usuario (id_usuario) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_reporte_sesion FOREIGN KEY (id_sesion)
        REFERENCES sesion (id_sesion) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT fk_reporte_admin FOREIGN KEY (id_admin)
        REFERENCES administrador (id_administrador) ON DELETE RESTRICT ON UPDATE CASCADE,
    CONSTRAINT ck_reporte_distintos CHECK (id_denunciante <> id_denunciado),
    CONSTRAINT ck_reporte_resolucion CHECK (
        estado NOT IN ('RESUELTO','DESCARTADO')
        OR (id_admin IS NOT NULL AND resolucion IS NOT NULL AND fecha_resolucion IS NOT NULL)),
    CONSTRAINT ck_reporte_fechas CHECK (fecha_resolucion IS NULL OR fecha_resolucion >= fecha_reporte)
);

-- [C8] Bitacora: TODA accion del personal administrativo queda registrada
-- (quien, que hizo, sobre que tabla y registro, cuando). Relaciona al
-- administrador con todas las demas tablas que gestiona.
CREATE TABLE bitacora_admin (
    id_bitacora       bigint GENERATED ALWAYS AS IDENTITY,
    id_administrador  integer     NOT NULL,
    accion            varchar(60) NOT NULL,
    tabla_afectada    varchar(40) NOT NULL,
    id_registro       varchar(40),
    detalle           varchar(300),
    fecha             timestamp   NOT NULL DEFAULT now(),
    CONSTRAINT pk_bitacora_admin PRIMARY KEY (id_bitacora),
    CONSTRAINT fk_bitacora_admin FOREIGN KEY (id_administrador)
        REFERENCES administrador (id_administrador) ON DELETE RESTRICT ON UPDATE CASCADE
);

-- ---------------------------------------------------------------------
-- 8. INDICES (PostgreSQL NO indexa las claves foraneas automaticamente)
-- ---------------------------------------------------------------------
CREATE INDEX ix_carrera_facultad       ON carrera (id_facultad);
CREATE INDEX ix_plan_estudio_materia   ON plan_estudio (id_materia);
CREATE INDEX ix_aula_edificio          ON aula (id_edificio);
CREATE INDEX ix_aula_libres            ON aula (tipo, capacidad) WHERE habilitada;
CREATE INDEX ix_horario_libre_periodo  ON horario_aula_libre (id_periodo, dia_semana);
CREATE INDEX ix_horario_libre_admin    ON horario_aula_libre (id_admin_registro);
CREATE INDEX ix_usuario_rol_rol        ON usuario_rol (id_rol);
CREATE INDEX ix_estudiante_carrera     ON estudiante (id_carrera);
CREATE INDEX ix_usuario_estado         ON usuario (estado) WHERE estado <> 'ACTIVO';
CREATE INDEX ix_historial_materia      ON historial_academico (id_materia);
CREATE INDEX ix_historial_periodo      ON historial_academico (id_periodo);
CREATE INDEX ix_tutor_materia_materia  ON tutor_materia (id_materia) WHERE estado_validacion = 'APROBADO';
CREATE INDEX ix_tutor_materia_pend     ON tutor_materia (fecha_solicitud) WHERE estado_validacion = 'PENDIENTE';
CREATE INDEX ix_disponibilidad_tutor   ON disponibilidad (id_tutor, dia_semana) WHERE activo;
CREATE INDEX ix_solicitud_disponib     ON solicitud_tutoria (id_disponibilidad);
CREATE INDEX ix_solicitud_estudiante   ON solicitud_tutoria (id_estudiante, estado);
CREATE INDEX ix_solicitud_tutor        ON solicitud_tutoria (id_tutor, id_materia);
CREATE INDEX ix_solicitud_pendientes   ON solicitud_tutoria (fecha_solicitud) WHERE estado IN ('PENDIENTE','CONTRAPROPUESTA');
CREATE INDEX ix_sesion_tutor_materia   ON sesion (id_tutor, id_materia);
CREATE INDEX ix_sesion_inicio          ON sesion (fecha_hora_inicio);
CREATE INDEX ix_sesion_programadas     ON sesion (fecha_hora_fin) WHERE estado = 'PROGRAMADA';
CREATE INDEX ix_inscripcion_estudiante ON inscripcion_sesion (id_estudiante, estado);
CREATE INDEX ix_cancelacion_usuario    ON cancelacion (id_usuario);
CREATE INDEX ix_penalizacion_estudiante ON penalizacion (id_estudiante) WHERE estado = 'VIGENTE';
CREATE INDEX ix_penalizacion_tipo      ON penalizacion (id_tipo_penalizacion);
CREATE INDEX ix_penalizacion_sesion    ON penalizacion (id_sesion);
CREATE INDEX ix_valoracion_estudiante  ON valoracion (id_estudiante);
CREATE INDEX ix_conflicto_tutor        ON conflicto_interes (id_tutor);
CREATE INDEX ix_reporte_denunciante    ON reporte (id_denunciante);
CREATE INDEX ix_reporte_denunciado     ON reporte (id_denunciado);
CREATE INDEX ix_reporte_abiertos       ON reporte (fecha_reporte) WHERE estado IN ('ABIERTO','EN_REVISION');
CREATE INDEX ix_bitacora_admin_fecha   ON bitacora_admin (id_administrador, fecha);

-- ---------------------------------------------------------------------
-- 9. DATOS BASE
-- ---------------------------------------------------------------------
INSERT INTO rol (nombre, descripcion) VALUES
    ('ESTUDIANTE',          'Estudiante UCB que busca apoyo academico'),
    ('TUTOR',               'Estudiante UCB habilitado para dar tutorias'),
    ('ADMINISTRADOR',       'Personal UCB que gestiona el servicio (aulas, reportes, sanciones)'),
    ('ENCARGADO_ACADEMICO', 'Personal UCB con acceso a notas: carga historial y valida tutores');

-- [C4] Escala de gravedad 1 a 5 (puntos = gravedad x 5)
INSERT INTO tipo_penalizacion (codigo, nombre, gravedad) VALUES
    ('LLEGADA_TARDE',           'Llego tarde a la sesion',                         1),
    ('CANCELACION_TARDIA',      'Cancelo con menos de 2 horas de anticipacion',    2),
    ('CONDUCTA_INAPROPIADA',    'Reporte de conducta confirmado por el admin',     3),
    ('INASISTENCIA_ESTUDIANTE', 'Estudiante inscrito que no asistio sin cancelar', 4),
    ('INASISTENCIA_TUTOR',      'Tutor que no se presento a su sesion',            5);

INSERT INTO parametro (clave, valor, descripcion) VALUES
    ('SEMESTRE_MIN_TUTOR',       3,   'Semestre minimo para ser tutor (RN-05)'),
    ('SEMESTRE_MAX_TUTOR',       9,   'Semestre maximo para ser tutor; en 10mo cursa Taller de Grado II (RN-05b) [C3]'),
    ('SEMESTRE_MAX_RECIBE',      8,   'Ultimo semestre que recibe tutoria si la carrera no tiene Taller de Grado I definido [C3]'),
    ('SOLICITUD_MIN_HORAS',      12,  'Anticipacion minima de una solicitud en horas (RN-16)'),
    ('SOLICITUD_MAX_DIAS',       30,  'Anticipacion maxima de una solicitud en dias (RN-16)'),
    ('SOLICITUD_MAX_PENDIENTES', 3,   'Solicitudes pendientes simultaneas por estudiante (RN-18)'),
    ('SOLICITUD_EXPIRA_HORAS',   48,  'Horas que tiene el tutor para responder (RN-19) [C6]'),
    ('CANCEL_MIN_HORAS',         2,   'Horas minimas para cancelar sin penalizacion (RN-25)'),
    ('INDICE_SUSPENSION',        60,  'Por debajo de este indice se suspende al usuario (RN-27)'),
    ('VALORACION_MAX_DIAS',      7,   'Dias para valorar una sesion (RN-29)'),
    ('TUTOR_REVISION_PROMEDIO',  3.0, 'Promedio bajo el cual el tutor pasa a revision (RN-30)'),
    ('TUTOR_REVISION_MIN_VALORACIONES', 5, 'Valoraciones minimas para evaluar al tutor (RN-30)'),
    ('MAX_HORAS_SEMANA_TUTOR',   10,  'Horas maximas de tutoria por semana por tutor (RN-34) [C7]'),
    ('HORAS_POR_CREDITO',        20,  'Horas realizadas que equivalen a 1 credito extracurricular (RN-33)');


-- #####################################################################
-- 2. Funciones y triggers
-- #####################################################################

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


-- #####################################################################
-- 3. Procedimientos
-- #####################################################################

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


-- #####################################################################
-- 4. Vistas y consultas
-- #####################################################################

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


-- #####################################################################
-- 5. Datos base (carreras, materias, aulas del Bloque C, usuarios)
-- #####################################################################

-- =====================================================================
-- TUTORMATCH - Script 01b: DATOS DE EJEMPLO - HORARIOS LIBRES DEL BLOQUE C
-- Ejecutar despues del script 01.
-- Supuesto: el Centro de Computo envio un PDF que dice que en el Bloque C,
-- piso 2, las aulas C9, C10 y C11 no tienen clases en estos horarios.
-- El administrador los registra en el sistema.
-- =====================================================================
SET search_path = tutormatch, public;

-- Periodo academico vigente
INSERT INTO periodo_academico (gestion, numero, fecha_inicio, fecha_fin)
VALUES (2026, 2, DATE '2026-07-27', DATE '2026-12-12');

-- Administrador que registra los horarios (personal UCB)
INSERT INTO usuario (codigo_universitario, nombres, apellido_paterno, apellido_materno,
                     correo_institucional, telefono, contrasena_hash)
VALUES ('ADM001', 'Marta', 'Rios', 'Lopez', 'marta.rios@ucb.edu.bo', '70000000', 'hash');
INSERT INTO administrador (id_administrador, cargo)
SELECT id_usuario, 'Administradora de TutorMatch' FROM usuario WHERE codigo_universitario = 'ADM001';
INSERT INTO usuario_rol (id_usuario, id_rol)
SELECT u.id_usuario, r.id_rol FROM usuario u, rol r
 WHERE u.codigo_universitario = 'ADM001' AND r.nombre = 'ADMINISTRADOR'
ON CONFLICT DO NOTHING;

-- Bloque C, piso 2: aulas C9, C10 y C11
INSERT INTO edificio (nombre) VALUES ('Bloque C');
INSERT INTO aula (codigo, id_edificio, piso, capacidad, tipo)
SELECT a.codigo, e.id_edificio, 2, a.capacidad, 'AULA'::tipo_aula
  FROM edificio e,
       (VALUES ('C9', 35), ('C10', 35), ('C11', 25)) AS a(codigo, capacidad)
 WHERE e.nombre = 'Bloque C';

-- Horarios libres segun el PDF (3 por aula)
INSERT INTO horario_aula_libre (id_aula, id_periodo, dia_semana, hora_inicio, hora_fin, id_admin_registro)
SELECT au.id_aula, p.id_periodo, h.dia, h.inicio::time, h.fin::time, ad.id_administrador
  FROM (VALUES
        ('C9',  1, '09:00', '11:00'),   -- lunes
        ('C9',  3, '14:00', '16:00'),   -- miercoles
        ('C9',  5, '10:00', '12:00'),   -- viernes
        ('C10', 2, '07:00', '09:00'),   -- martes
        ('C10', 4, '11:00', '13:00'),   -- jueves
        ('C10', 6, '09:00', '12:00'),   -- sabado
        ('C11', 1, '15:00', '17:00'),   -- lunes
        ('C11', 3, '08:00', '10:00'),   -- miercoles
        ('C11', 5, '16:00', '18:00')    -- viernes
       ) AS h(codigo, dia, inicio, fin)
  JOIN aula au ON au.codigo = h.codigo
  JOIN periodo_academico p ON p.gestion = 2026 AND p.numero = 2
  JOIN administrador ad ON ad.id_administrador =
       (SELECT id_usuario FROM usuario WHERE codigo_universitario = 'ADM001');

-- Consulta: horarios libres del Bloque C
SELECT e.nombre AS bloque, a.codigo AS aula, a.piso,
       CASE h.dia_semana WHEN 1 THEN 'Lunes' WHEN 2 THEN 'Martes' WHEN 3 THEN 'Miercoles'
                         WHEN 4 THEN 'Jueves' WHEN 5 THEN 'Viernes' ELSE 'Sabado' END AS dia,
       h.hora_inicio, h.hora_fin
  FROM horario_aula_libre h
  JOIN aula a     ON a.id_aula = h.id_aula
  JOIN edificio e ON e.id_edificio = a.id_edificio
 ORDER BY length(a.codigo), a.codigo, h.dia_semana, h.hora_inicio;


-- #####################################################################
-- 6. Datos historicos (4 semestres)
-- #####################################################################

-- =====================================================================
-- TUTORMATCH - Script 06: DATOS HISTORICOS (4 semestres: 2025-1 a 2026-2)
-- Version reducida: 15 sesiones de ejemplo y lo que depende de ellas.
-- Generado por generar_datos_historicos.py (semilla fija: siempre igual).
-- Ejecutar DESPUES de 01, 02, 03, 04 y 01b, sobre la base sin otras pruebas.
--
-- Por que se desactivan los triggers: son datos PASADOS. Los
-- triggers validan "desde ahora" (anticipacion, plazos, fecha actual) y
-- rechazarian fechas de 2025. El generador ya aplica las mismas reglas, y al
-- final del script hay CONTROLES que verifican que se cumplen (deben dar 0).
-- Las restricciones CHECK, UNIQUE y EXCLUDE siguen activas durante la carga.
-- =====================================================================
SET search_path = tutormatch, public;
-- Los triggers validan "desde ahora": mientras se carga la historia se desactivan
DO $$ DECLARE t regclass; BEGIN
  FOR t IN SELECT c.oid::regclass FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'tutormatch' AND c.relkind = 'r' LOOP
    EXECUTE format('ALTER TABLE %s DISABLE TRIGGER USER', t);
  END LOOP; END $$;

-- Periodos anteriores (para notas e historial de uso)
INSERT INTO periodo_academico (gestion, numero, fecha_inicio, fecha_fin) VALUES
    (2026, 1, '2026-02-02', '2026-06-20'),
    (2025, 2, '2025-07-28', '2025-12-12'),
    (2025, 1, '2025-02-03', '2025-06-20'),
    (2024, 2, '2024-07-29', '2024-12-12'),
    (2024, 1, '2024-02-05', '2024-06-20'),
    (2023, 2, '2023-07-31', '2023-12-12'),
    (2023, 1, '2023-02-06', '2023-06-20'),
    (2022, 2, '2022-07-25', '2022-12-12'),
    (2022, 1, '2022-02-07', '2022-06-20');

-- Estructura academica
INSERT INTO facultad (nombre) VALUES ('Facultad de Ingenieria');
INSERT INTO carrera (nombre, id_facultad) SELECT c, f.id_facultad FROM facultad f, (VALUES ('Ingenieria de Sistemas'), ('Ingenieria Industrial'), ('Ingenieria Civil')) v(c) WHERE f.nombre = 'Facultad de Ingenieria';
INSERT INTO materia (sigla, nombre, es_critica, es_taller_grado) VALUES
    ('MAT-131', 'Calculo I', true, false),
    ('MAT-133', 'Algebra Lineal', true, false),
    ('SIS-111', 'Introduccion a la Programacion', true, false),
    ('MAT-132', 'Calculo II', true, false),
    ('FIS-111', 'Fisica I', true, false),
    ('SIS-112', 'Programacion Orientada a Objetos', false, false),
    ('MAT-134', 'Ecuaciones Diferenciales', true, false),
    ('FIS-112', 'Fisica II', false, false),
    ('SIS-211', 'Estructuras de Datos', true, false),
    ('MAT-251', 'Probabilidad y Estadistica', false, false),
    ('SIS-220', 'Base de Datos I', false, false),
    ('SIS-221', 'Base de Datos II', false, false),
    ('IND-231', 'Investigacion Operativa I', false, false),
    ('CIV-241', 'Resistencia de Materiales', true, false),
    ('TGR-901', 'Taller de Grado I', false, true);
INSERT INTO plan_estudio (id_carrera, id_materia, semestre)
SELECT c.id_carrera, m.id_materia, v.s FROM (VALUES
    ('Ingenieria de Sistemas', 'MAT-131', 1),
    ('Ingenieria Industrial', 'MAT-131', 1),
    ('Ingenieria Civil', 'MAT-131', 1),
    ('Ingenieria de Sistemas', 'MAT-133', 1),
    ('Ingenieria Industrial', 'MAT-133', 1),
    ('Ingenieria Civil', 'MAT-133', 1),
    ('Ingenieria de Sistemas', 'SIS-111', 1),
    ('Ingenieria Industrial', 'SIS-111', 2),
    ('Ingenieria de Sistemas', 'MAT-132', 2),
    ('Ingenieria Industrial', 'MAT-132', 2),
    ('Ingenieria Civil', 'MAT-132', 2),
    ('Ingenieria de Sistemas', 'FIS-111', 2),
    ('Ingenieria Industrial', 'FIS-111', 2),
    ('Ingenieria Civil', 'FIS-111', 2),
    ('Ingenieria de Sistemas', 'SIS-112', 2),
    ('Ingenieria de Sistemas', 'MAT-134', 3),
    ('Ingenieria Industrial', 'MAT-134', 3),
    ('Ingenieria Civil', 'MAT-134', 3),
    ('Ingenieria de Sistemas', 'FIS-112', 3),
    ('Ingenieria Industrial', 'FIS-112', 3),
    ('Ingenieria Civil', 'FIS-112', 3),
    ('Ingenieria de Sistemas', 'SIS-211', 3),
    ('Ingenieria de Sistemas', 'MAT-251', 4),
    ('Ingenieria Industrial', 'MAT-251', 4),
    ('Ingenieria Civil', 'MAT-251', 4),
    ('Ingenieria de Sistemas', 'SIS-220', 4),
    ('Ingenieria Industrial', 'SIS-220', 5),
    ('Ingenieria de Sistemas', 'SIS-221', 5),
    ('Ingenieria Industrial', 'IND-231', 5),
    ('Ingenieria de Sistemas', 'IND-231', 6),
    ('Ingenieria Civil', 'CIV-241', 5),
    ('Ingenieria de Sistemas', 'TGR-901', 9),
    ('Ingenieria Industrial', 'TGR-901', 9),
    ('Ingenieria Civil', 'TGR-901', 9)
) v(car, sig, s) JOIN carrera c ON c.nombre = v.car JOIN materia m ON m.sigla = v.sig;

-- Bloque A (el Bloque C con C9, C10 y C11 ya lo creo el script 01b)
INSERT INTO edificio (nombre) VALUES ('Bloque A');
INSERT INTO aula (codigo, id_edificio, piso, capacidad, tipo) VALUES
    ('A12', (SELECT id_edificio FROM edificio WHERE nombre='Bloque A'), 1, 12, 'SALA_ESTUDIO'),
    ('A14', (SELECT id_edificio FROM edificio WHERE nombre='Bloque A'), 1, 30, 'LABORATORIO');

-- Encargado academico (personal UCB con acceso a notas)
INSERT INTO usuario (id_usuario, codigo_universitario, nombres, apellido_paterno, apellido_materno,
                     correo_institucional, telefono, contrasena_hash, fecha_registro) OVERRIDING SYSTEM VALUE
VALUES (5001, 'ENC001', 'Jorge', 'Salinas', 'Vera', 'jorge.salinas@ucb.edu.bo', '70011223', 'hash', '2024-12-15 09:00');
INSERT INTO administrador (id_administrador, cargo, fecha_designacion) VALUES (5001, 'Encargado de Registros Academicos', '2024-12-15');
INSERT INTO usuario_rol (id_usuario, id_rol, fecha_asignacion)
SELECT 5001, id_rol, '2024-12-15 09:05' FROM rol WHERE nombre = 'ENCARGADO_ACADEMICO';

-- Horarios libres que el admin registro desde el PDF del Centro de Computo, en cada periodo
INSERT INTO horario_aula_libre (id_aula, id_periodo, dia_semana, hora_inicio, hora_fin, id_admin_registro, fecha_registro) VALUES
    ((SELECT id_aula FROM aula WHERE codigo='C9'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 1, '09:00', '11:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C9'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 3, '14:00', '16:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C9'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 5, '10:00', '12:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C10'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 2, '07:00', '09:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C10'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 4, '11:00', '13:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C10'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 6, '09:00', '12:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C11'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 1, '15:00', '17:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C11'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 3, '08:00', '10:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C11'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 5, '16:00', '18:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 2, '14:00', '17:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 4, '14:00', '17:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 6, '08:00', '11:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 1, '18:00', '20:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 3, '18:00', '20:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 5, '08:00', '10:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-01-30 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C9'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 1, '09:00', '11:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C9'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 3, '14:00', '16:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C9'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 5, '10:00', '12:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C10'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 2, '07:00', '09:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C10'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 4, '11:00', '13:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C10'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 6, '09:00', '12:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C11'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 1, '15:00', '17:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C11'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 3, '08:00', '10:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C11'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 5, '16:00', '18:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 2, '14:00', '17:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 4, '14:00', '17:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 6, '08:00', '11:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 1, '18:00', '20:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 3, '18:00', '20:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=2), 5, '08:00', '10:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-07-24 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C9'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 1, '09:00', '11:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C9'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 3, '14:00', '16:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C9'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 5, '10:00', '12:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C10'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 2, '07:00', '09:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C10'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 4, '11:00', '13:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C10'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 6, '09:00', '12:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C11'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 1, '15:00', '17:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C11'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 3, '08:00', '10:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='C11'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 5, '16:00', '18:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 2, '14:00', '17:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 4, '14:00', '17:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 6, '08:00', '11:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 1, '18:00', '20:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 3, '18:00', '20:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 5, '08:00', '10:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-01-29 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=2), 2, '14:00', '17:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-07-23 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=2), 4, '14:00', '17:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-07-23 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A12'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=2), 6, '08:00', '11:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-07-23 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=2), 1, '18:00', '20:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-07-23 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=2), 3, '18:00', '20:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-07-23 10:00:00'),
    ((SELECT id_aula FROM aula WHERE codigo='A14'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=2), 5, '08:00', '10:00', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2026-07-23 10:00:00');

-- Estudiantes
INSERT INTO usuario (id_usuario, codigo_universitario, nombres, apellido_paterno, apellido_materno, correo_institucional, telefono, contrasena_hash, estado, fecha_registro) OVERRIDING SYSTEM VALUE VALUES
    (1002, '61002', 'Ivan', 'Navarro', 'Paredes', 'ivan.navarro2@ucb.edu.bo', '79236009', 'hash', 'ACTIVO', '2023-07-14 00:00:00'),
    (1004, '61004', 'Camila', 'Rios', 'Fernandez', 'camila.rios4@ucb.edu.bo', NULL, 'hash', 'ACTIVO', '2025-07-14 00:00:00'),
    (1006, '61006', 'Micaela', 'Alvarez', 'Morales', 'micaela.alvarez6@ucb.edu.bo', '77188185', 'hash', 'ACTIVO', '2024-01-22 00:00:00'),
    (1007, '61007', 'Carla', 'Rios', 'Limachi', 'carla.rios7@ucb.edu.bo', NULL, 'hash', 'ACTIVO', '2024-07-13 00:00:00'),
    (1008, '61008', 'Gabriela', 'Zeballos', 'Ticona', 'gabriela.zeballos8@ucb.edu.bo', '79802211', 'hash', 'ACTIVO', '2023-01-26 00:00:00'),
    (1009, '61009', 'Natalia', 'Aguilar', 'Castro', 'natalia.aguilar9@ucb.edu.bo', '74766902', 'hash', 'ACTIVO', '2025-01-27 00:00:00'),
    (1010, '61010', 'Adriana', 'Castro', 'Herrera', 'adriana.castro10@ucb.edu.bo', '78885968', 'hash', 'ACTIVO', '2026-07-20 00:00:00'),
    (1012, '61012', 'Daniela', 'Herrera', 'Torrez', 'daniela.herrera12@ucb.edu.bo', '79034489', 'hash', 'ACTIVO', '2024-07-14 00:00:00'),
    (1013, '61013', 'Mateo', 'Pinto', 'Fernandez', 'mateo.pinto13@ucb.edu.bo', '78687780', 'hash', 'ACTIVO', '2026-07-08 00:00:00'),
    (1014, '61014', 'Rodrigo', 'Choque', 'Fernandez', 'rodrigo.choque14@ucb.edu.bo', '79340912', 'hash', 'ACTIVO', '2024-01-20 00:00:00'),
    (1015, '61015', 'Javier', 'Quispe', 'Pinto', 'javier.quispe15@ucb.edu.bo', '72650441', 'hash', 'ACTIVO', '2025-07-11 00:00:00'),
    (1016, '61016', 'Hugo', 'Castro', 'Fernandez', 'hugo.castro16@ucb.edu.bo', NULL, 'hash', 'ACTIVO', '2025-01-18 00:00:00'),
    (1017, '61017', 'Marco', 'Flores', 'Alvarez', 'marco.flores17@ucb.edu.bo', '72621728', 'hash', 'ACTIVO', '2026-01-24 00:00:00'),
    (1023, '61023', 'Hugo', 'Vargas', 'Castro', 'hugo.vargas23@ucb.edu.bo', '72780632', 'hash', 'ACTIVO', '2023-01-22 00:00:00'),
    (1024, '61024', 'Luis', 'Pinto', 'Mendoza', 'luis.pinto24@ucb.edu.bo', NULL, 'hash', 'ACTIVO', '2024-02-02 00:00:00'),
    (1026, '61026', 'Natalia', 'Ticona', 'Calle', 'natalia.ticona26@ucb.edu.bo', '74472642', 'hash', 'ACTIVO', '2026-01-17 00:00:00'),
    (1029, '61029', 'Gabriela', 'Alvarez', 'Choque', 'gabriela.alvarez29@ucb.edu.bo', '71343426', 'hash', 'ACTIVO', '2025-01-27 00:00:00'),
    (1030, '61030', 'Camila', 'Calle', 'Castro', 'camila.calle30@ucb.edu.bo', '74120649', 'hash', 'ACTIVO', '2022-07-10 00:00:00'),
    (1033, '61033', 'Diego', 'Castro', 'Calle', 'diego.castro33@ucb.edu.bo', '72586554', 'hash', 'ACTIVO', '2024-07-20 00:00:00'),
    (1034, '61034', 'Carla', 'Salazar', 'Alvarez', 'carla.salazar34@ucb.edu.bo', '74061027', 'hash', 'ACTIVO', '2025-07-25 00:00:00'),
    (1037, '61037', 'Valeria', 'Rojas', 'Calle', 'valeria.rojas37@ucb.edu.bo', NULL, 'hash', 'ACTIVO', '2026-01-25 00:00:00'),
    (1040, '61040', 'Sergio', 'Zeballos', 'Arce', 'sergio.zeballos40@ucb.edu.bo', NULL, 'hash', 'ACTIVO', '2026-01-29 00:00:00'),
    (1044, '61044', 'Pablo', 'Fernandez', 'Rios', 'pablo.fernandez44@ucb.edu.bo', '71966882', 'hash', 'ACTIVO', '2025-07-12 00:00:00'),
    (1047, '61047', 'Bruno', 'Rojas', 'Gutierrez', 'bruno.rojas47@ucb.edu.bo', '73108593', 'hash', 'ACTIVO', '2024-07-10 00:00:00'),
    (1052, '61052', 'Natalia', 'Flores', 'Pinto', 'natalia.flores52@ucb.edu.bo', '79624272', 'hash', 'ACTIVO', '2026-01-22 00:00:00'),
    (1053, '61053', 'Fernanda', 'Arce', 'Siles', 'fernanda.arce53@ucb.edu.bo', '71191416', 'hash', 'ACTIVO', '2025-07-18 00:00:00'),
    (1054, '61054', 'Andres', 'Herrera', 'Castro', 'andres.herrera54@ucb.edu.bo', NULL, 'hash', 'ACTIVO', '2023-01-22 00:00:00'),
    (1056, '61056', 'Mariana', 'Salazar', 'Navarro', 'mariana.salazar56@ucb.edu.bo', NULL, 'hash', 'ACTIVO', '2023-01-25 00:00:00'),
    (1058, '61058', 'Hugo', 'Quispe', 'Alvarez', 'hugo.quispe58@ucb.edu.bo', '75446211', 'hash', 'ACTIVO', '2026-01-26 00:00:00'),
    (1059, '61059', 'Diego', 'Mamani', 'Navarro', 'diego.mamani59@ucb.edu.bo', '76145748', 'hash', 'ACTIVO', '2026-01-29 00:00:00'),
    (1060, '61060', 'Daniela', 'Navarro', 'Castro', 'daniela.navarro60@ucb.edu.bo', '79535601', 'hash', 'ACTIVO', '2023-01-31 00:00:00'),
    (1061, '61061', 'Bruno', 'Rios', 'Condori', 'bruno.rios61@ucb.edu.bo', '74183925', 'hash', 'ACTIVO', '2024-07-21 00:00:00'),
    (1063, '61063', 'Mariana', 'Mamani', 'Zeballos', 'mariana.mamani63@ucb.edu.bo', '78090939', 'hash', 'ACTIVO', '2024-07-15 00:00:00'),
    (1064, '61064', 'Micaela', 'Arce', 'Navarro', 'micaela.arce64@ucb.edu.bo', '74013575', 'hash', 'ACTIVO', '2026-01-20 00:00:00'),
    (1068, '61068', 'Mariana', 'Rojas', 'Mendoza', 'mariana.rojas68@ucb.edu.bo', '79706475', 'hash', 'ACTIVO', '2025-01-24 00:00:00'),
    (1070, '61070', 'Gabriela', 'Torrez', 'Fernandez', 'gabriela.torrez70@ucb.edu.bo', '76452629', 'hash', 'ACTIVO', '2023-07-15 00:00:00'),
    (1072, '61072', 'Paola', 'Lopez', 'Zeballos', 'paola.lopez72@ucb.edu.bo', '76873777', 'hash', 'ACTIVO', '2024-01-20 00:00:00'),
    (1075, '61075', 'Mariana', 'Fernandez', 'Lopez', 'mariana.fernandez75@ucb.edu.bo', '73067560', 'hash', 'ACTIVO', '2025-07-17 00:00:00'),
    (1080, '61080', 'Luis', 'Arce', 'Lopez', 'luis.arce80@ucb.edu.bo', '75507101', 'hash', 'ACTIVO', '2024-01-23 00:00:00'),
    (1081, '61081', 'Camila', 'Calle', 'Salazar', 'camila.calle81@ucb.edu.bo', '77198079', 'hash', 'ACTIVO', '2025-01-29 00:00:00'),
    (1086, '61086', 'Sofia', 'Ticona', 'Aguilar', 'sofia.ticona86@ucb.edu.bo', NULL, 'hash', 'SUSPENDIDO', '2026-01-22 00:00:00'),
    (1087, '61087', 'Marco', 'Vargas', 'Mamani', 'marco.vargas87@ucb.edu.bo', '78820145', 'hash', 'ACTIVO', '2025-01-25 00:00:00');
INSERT INTO estudiante (id_estudiante, id_carrera, semestre_actual) VALUES
    (1002, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 7),
    (1004, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 3),
    (1006, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 6),
    (1007, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 5),
    (1008, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 8),
    (1009, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 4),
    (1010, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 1),
    (1012, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 5),
    (1013, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 1),
    (1014, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 6),
    (1015, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 3),
    (1016, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 4),
    (1017, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 2),
    (1023, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 8),
    (1024, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 6),
    (1026, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 2),
    (1029, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 4),
    (1030, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 9),
    (1033, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 5),
    (1034, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 3),
    (1037, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 2),
    (1040, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 2),
    (1044, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria de Sistemas'), 3),
    (1047, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 5),
    (1052, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 2),
    (1053, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 3),
    (1054, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 8),
    (1056, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 8),
    (1058, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 2),
    (1059, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 2),
    (1060, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 8),
    (1061, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 5),
    (1063, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 5),
    (1064, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 2),
    (1068, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 4),
    (1070, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 7),
    (1072, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Industrial'), 6),
    (1075, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Civil'), 3),
    (1080, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Civil'), 6),
    (1081, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Civil'), 4),
    (1086, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Civil'), 2),
    (1087, (SELECT id_carrera FROM carrera WHERE nombre='Ingenieria Civil'), 4);
INSERT INTO usuario_rol (id_usuario, id_rol, fecha_asignacion)
SELECT e.id_estudiante, r.id_rol, u.fecha_registro FROM estudiante e JOIN usuario u ON u.id_usuario = e.id_estudiante, rol r WHERE r.nombre = 'ESTUDIANTE';

-- Notas cargadas por el encargado academico (kardex)
INSERT INTO historial_academico (id_historial, id_estudiante, id_materia, id_periodo, nota_final, id_encargado_carga, fecha_carga) OVERRIDING SYSTEM VALUE VALUES
    (1001, 1012, (SELECT id_materia FROM materia WHERE sigla='SIS-220'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 92.6, 5001, '2026-06-30 10:00:00'),
    (1002, 1012, (SELECT id_materia FROM materia WHERE sigla='MAT-133'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2024 AND numero=2), 96.3, 5001, '2024-12-22 10:00:00'),
    (1010, 1061, (SELECT id_materia FROM materia WHERE sigla='SIS-111'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 91.9, 5001, '2025-06-30 10:00:00'),
    (1011, 1061, (SELECT id_materia FROM materia WHERE sigla='FIS-111'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 97.1, 5001, '2025-06-30 10:00:00'),
    (1021, 1014, (SELECT id_materia FROM materia WHERE sigla='MAT-133'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2024 AND numero=1), 93.8, 5001, '2024-06-30 10:00:00'),
    (1022, 1014, (SELECT id_materia FROM materia WHERE sigla='MAT-131'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2024 AND numero=1), 93.5, 5001, '2024-06-30 10:00:00'),
    (1023, 1006, (SELECT id_materia FROM materia WHERE sigla='FIS-112'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 89.0, 5001, '2025-06-30 10:00:00'),
    (1024, 1006, (SELECT id_materia FROM materia WHERE sigla='SIS-221'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2026 AND numero=1), 85.1, 5001, '2026-06-30 10:00:00'),
    (1025, 1033, (SELECT id_materia FROM materia WHERE sigla='MAT-132'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 82.9, 5001, '2025-06-30 10:00:00'),
    (1026, 1033, (SELECT id_materia FROM materia WHERE sigla='SIS-111'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2024 AND numero=2), 87.5, 5001, '2024-12-22 10:00:00'),
    (1027, 1023, (SELECT id_materia FROM materia WHERE sigla='SIS-221'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 89.9, 5001, '2025-06-30 10:00:00'),
    (1028, 1023, (SELECT id_materia FROM materia WHERE sigla='SIS-211'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2024 AND numero=1), 88.3, 5001, '2024-06-30 10:00:00'),
    (1029, 1023, (SELECT id_materia FROM materia WHERE sigla='FIS-111'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2023 AND numero=2), 81.4, 5001, '2023-12-22 10:00:00'),
    (1030, 1056, (SELECT id_materia FROM materia WHERE sigla='MAT-133'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2023 AND numero=1), 82.3, 5001, '2023-06-30 10:00:00'),
    (1031, 1056, (SELECT id_materia FROM materia WHERE sigla='MAT-131'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2023 AND numero=1), 87.9, 5001, '2023-06-30 10:00:00'),
    (1032, 1030, (SELECT id_materia FROM materia WHERE sigla='MAT-251'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2024 AND numero=1), 85.5, 5001, '2024-06-30 10:00:00'),
    (1033, 1030, (SELECT id_materia FROM materia WHERE sigla='MAT-132'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2023 AND numero=1), 89.9, 5001, '2023-06-30 10:00:00'),
    (1034, 1080, (SELECT id_materia FROM materia WHERE sigla='MAT-133'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2024 AND numero=1), 87.0, 5001, '2024-06-30 10:00:00'),
    (1035, 1080, (SELECT id_materia FROM materia WHERE sigla='FIS-112'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 97.3, 5001, '2025-06-30 10:00:00'),
    (1036, 1080, (SELECT id_materia FROM materia WHERE sigla='MAT-131'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2024 AND numero=1), 97.1, 5001, '2024-06-30 10:00:00'),
    (1039, 1002, (SELECT id_materia FROM materia WHERE sigla='MAT-131'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2023 AND numero=2), 87.8, 5001, '2023-12-22 11:00:00'),
    (1042, 1016, (SELECT id_materia FROM materia WHERE sigla='MAT-131'), (SELECT id_periodo FROM periodo_academico WHERE gestion=2025 AND numero=1), 90.6, 5001, '2025-06-30 11:00:00');

-- Tutores y materias que pueden dictar (validadas por el encargado)
INSERT INTO tutor (id_tutor, biografia, fecha_alta, estado) VALUES
    (1012, 'Estudiante de Ingenieria de Sistemas', '2025-07-18', 'ACTIVO'),
    (1061, 'Estudiante de Ingenieria Industrial', '2025-07-18', 'ACTIVO'),
    (1014, 'Estudiante de Ingenieria de Sistemas', '2025-01-24', 'ACTIVO'),
    (1006, 'Estudiante de Ingenieria de Sistemas', '2025-07-18', 'ACTIVO'),
    (1033, 'Estudiante de Ingenieria de Sistemas', '2025-07-18', 'ACTIVO'),
    (1023, 'Estudiante de Ingenieria de Sistemas', '2025-01-24', 'ACTIVO'),
    (1056, 'Estudiante de Ingenieria Industrial', '2025-01-24', 'EN_REVISION'),
    (1030, 'Estudiante de Ingenieria de Sistemas', '2025-01-24', 'ACTIVO'),
    (1080, 'Estudiante de Ingenieria Civil', '2025-01-24', 'ACTIVO'),
    (1002, 'Estudiante de Ingenieria de Sistemas', '2026-12-01', 'ACTIVO'),
    (1016, 'Estudiante de Ingenieria de Sistemas', '2026-12-04', 'ACTIVO');
INSERT INTO usuario_rol (id_usuario, id_rol, fecha_asignacion)
SELECT t.id_tutor, r.id_rol, t.fecha_alta FROM tutor t, rol r WHERE r.nombre = 'TUTOR';
INSERT INTO tutor_materia (id_tutor, id_materia, id_historial, estado_validacion, id_encargado_validador, fecha_validacion, observacion, fecha_solicitud) VALUES
    (1012, (SELECT id_materia FROM materia WHERE sigla='SIS-220'), 1001, 'APROBADO', 5001, '2026-07-17 12:00:00', 'Nota verificada en kardex', '2026-07-15 09:00:00'),
    (1012, (SELECT id_materia FROM materia WHERE sigla='MAT-133'), 1002, 'APROBADO', 5001, '2025-07-18 12:00:00', 'Nota verificada en kardex', '2025-07-16 09:00:00'),
    (1061, (SELECT id_materia FROM materia WHERE sigla='SIS-111'), 1010, 'APROBADO', 5001, '2025-07-18 12:00:00', 'Nota verificada en kardex', '2025-07-16 09:00:00'),
    (1061, (SELECT id_materia FROM materia WHERE sigla='FIS-111'), 1011, 'APROBADO', 5001, '2025-07-18 12:00:00', 'Nota verificada en kardex', '2025-07-16 09:00:00'),
    (1014, (SELECT id_materia FROM materia WHERE sigla='MAT-133'), 1021, 'APROBADO', 5001, '2025-01-24 12:00:00', 'Nota verificada en kardex', '2025-01-22 09:00:00'),
    (1014, (SELECT id_materia FROM materia WHERE sigla='MAT-131'), 1022, 'APROBADO', 5001, '2025-01-24 12:00:00', 'Nota verificada en kardex', '2025-01-22 09:00:00'),
    (1006, (SELECT id_materia FROM materia WHERE sigla='FIS-112'), 1023, 'APROBADO', 5001, '2025-07-18 12:00:00', 'Nota verificada en kardex', '2025-07-16 09:00:00'),
    (1006, (SELECT id_materia FROM materia WHERE sigla='SIS-221'), 1024, 'APROBADO', 5001, '2026-07-17 12:00:00', 'Nota verificada en kardex', '2026-07-15 09:00:00'),
    (1033, (SELECT id_materia FROM materia WHERE sigla='MAT-132'), 1025, 'APROBADO', 5001, '2025-07-18 12:00:00', 'Nota verificada en kardex', '2025-07-16 09:00:00'),
    (1033, (SELECT id_materia FROM materia WHERE sigla='SIS-111'), 1026, 'APROBADO', 5001, '2025-07-18 12:00:00', 'Nota verificada en kardex', '2025-07-16 09:00:00'),
    (1023, (SELECT id_materia FROM materia WHERE sigla='SIS-221'), 1027, 'APROBADO', 5001, '2025-07-18 12:00:00', 'Nota verificada en kardex', '2025-07-16 09:00:00'),
    (1023, (SELECT id_materia FROM materia WHERE sigla='SIS-211'), 1028, 'APROBADO', 5001, '2025-01-24 12:00:00', 'Nota verificada en kardex', '2025-01-22 09:00:00'),
    (1023, (SELECT id_materia FROM materia WHERE sigla='FIS-111'), 1029, 'APROBADO', 5001, '2025-01-24 12:00:00', 'Nota verificada en kardex', '2025-01-22 09:00:00'),
    (1056, (SELECT id_materia FROM materia WHERE sigla='MAT-133'), 1030, 'APROBADO', 5001, '2025-01-24 12:00:00', 'Nota verificada en kardex', '2025-01-22 09:00:00'),
    (1056, (SELECT id_materia FROM materia WHERE sigla='MAT-131'), 1031, 'APROBADO', 5001, '2025-01-24 12:00:00', 'Nota verificada en kardex', '2025-01-22 09:00:00'),
    (1030, (SELECT id_materia FROM materia WHERE sigla='MAT-251'), 1032, 'APROBADO', 5001, '2025-01-24 12:00:00', 'Nota verificada en kardex', '2025-01-22 09:00:00'),
    (1030, (SELECT id_materia FROM materia WHERE sigla='MAT-132'), 1033, 'APROBADO', 5001, '2025-01-24 12:00:00', 'Nota verificada en kardex', '2025-01-22 09:00:00'),
    (1080, (SELECT id_materia FROM materia WHERE sigla='MAT-133'), 1034, 'APROBADO', 5001, '2025-01-24 12:00:00', 'Nota verificada en kardex', '2025-01-22 09:00:00'),
    (1080, (SELECT id_materia FROM materia WHERE sigla='FIS-112'), 1035, 'APROBADO', 5001, '2025-07-18 12:00:00', 'Nota verificada en kardex', '2025-07-16 09:00:00'),
    (1080, (SELECT id_materia FROM materia WHERE sigla='MAT-131'), 1036, 'APROBADO', 5001, '2025-01-24 12:00:00', 'Nota verificada en kardex', '2025-01-22 09:00:00'),
    (1002, (SELECT id_materia FROM materia WHERE sigla='MAT-131'), 1039, 'PENDIENTE', NULL, NULL, NULL, '2026-12-02 10:15:00'),
    (1016, (SELECT id_materia FROM materia WHERE sigla='MAT-131'), 1042, 'RECHAZADO', 5001, '2026-12-06 10:15:00', 'Tiene un conflicto de interes como auxiliar de la materia', '2026-12-05 10:15:00');

-- Horas libres que publico cada tutor
INSERT INTO disponibilidad (id_disponibilidad, id_tutor, dia_semana, hora_inicio, hora_fin, activo) OVERRIDING SYSTEM VALUE VALUES
    (1001, 1012, 3, '08:00', '10:00', true),
    (1002, 1012, 5, '16:00', '18:00', true),
    (1003, 1012, 1, '09:00', '11:00', true),
    (1013, 1061, 5, '10:00', '12:00', true),
    (1015, 1061, 2, '14:00', '17:00', true),
    (1028, 1014, 6, '09:00', '12:00', true),
    (1032, 1006, 1, '18:00', '20:00', true),
    (1033, 1006, 2, '07:00', '09:00', true),
    (1034, 1033, 1, '15:00', '17:00', true),
    (1039, 1023, 3, '14:00', '16:00', true),
    (1040, 1056, 5, '10:00', '12:00', true),
    (1045, 1030, 4, '11:00', '13:00', true),
    (1047, 1080, 3, '14:00', '16:00', true);

-- Conflictos de interes registrados por el admin
INSERT INTO conflicto_interes (id_estudiante, id_tutor, tipo, descripcion, id_admin_registro, fecha_registro) VALUES
    (1047, 1056, 'FAMILIAR', 'Declarado por el estudiante', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-02-10 11:00:00');

-- Solicitudes
INSERT INTO solicitud_tutoria (id_solicitud, id_estudiante, id_tutor, id_materia, id_disponibilidad, fecha_hora_propuesta, fecha_hora_contrapropuesta, duracion_min, tipo, tema, estado, fecha_solicitud, fecha_respuesta, motivo_rechazo) OVERRIDING SYSTEM VALUE VALUES
    (1118, 1080, 1030, (SELECT id_materia FROM materia WHERE sigla='MAT-251'), 1045, '2025-09-25 11:00:00', NULL, 90, 'INDIVIDUAL', 'Repaso para el parcial', 'ACEPTADA', '2025-09-21 18:00:00', '2025-09-22 13:00:00', NULL),
    (1234, 1002, 1023, (SELECT id_materia FROM materia WHERE sigla='SIS-221'), 1039, '2026-03-25 14:00:00', NULL, 60, 'INDIVIDUAL', 'Repaso para el parcial', 'ACEPTADA', '2026-03-21 08:00:00', '2026-03-22 00:00:00', NULL),
    (1372, 1087, 1006, (SELECT id_materia FROM materia WHERE sigla='FIS-112'), 1032, '2026-06-15 18:00:00', NULL, 90, 'INDIVIDUAL', 'Repaso para el parcial', 'ACEPTADA', '2026-06-08 14:00:00', '2026-06-09 16:00:00', NULL);
INSERT INTO solicitud_tutoria (id_solicitud, id_estudiante, id_tutor, id_materia, id_disponibilidad, fecha_hora_propuesta, fecha_hora_contrapropuesta, duracion_min, tipo, tema, estado, fecha_solicitud, fecha_respuesta, motivo_rechazo) OVERRIDING SYSTEM VALUE VALUES
    (1521, 1044, 1030, (SELECT id_materia FROM materia WHERE sigla='MAT-132'), 1045, '2026-11-19 11:00:00', NULL, 90, 'INDIVIDUAL', 'Dudas para el parcial', 'CANCELADA', '2026-11-13 03:00:00', NULL, NULL),
    (1536, 1064, 1061, (SELECT id_materia FROM materia WHERE sigla='FIS-111'), 1013, '2026-11-27 10:00:00', NULL, 60, 'INDIVIDUAL', 'Dudas para el parcial', 'EXPIRADA', '2026-11-17 02:00:00', NULL, NULL),
    (1538, 1087, 1006, (SELECT id_materia FROM materia WHERE sigla='FIS-112'), 1033, '2026-11-24 07:00:00', NULL, 120, 'INDIVIDUAL', 'Dudas para el parcial', 'RECHAZADA', '2026-11-16 01:00:00', '2026-11-16 07:00:00', 'El tutor ya tiene ese horario ocupado'),
    (1557, 1047, 1012, (SELECT id_materia FROM materia WHERE sigla='SIS-220'), 1003, '2026-12-07 09:00:00', NULL, 60, 'INDIVIDUAL', 'Ejercicios resueltos', 'ACEPTADA', '2026-11-30 00:00:00', '2026-11-30 10:00:00', NULL),
    (1558, 1004, 1080, (SELECT id_materia FROM materia WHERE sigla='FIS-112'), 1047, '2026-12-09 14:00:00', NULL, 90, 'INDIVIDUAL', 'Repaso para el parcial', 'ACEPTADA', '2026-12-01 09:00:00', '2026-12-01 14:00:00', NULL),
    (1565, 1053, 1061, (SELECT id_materia FROM materia WHERE sigla='FIS-111'), 1015, '2026-12-08 14:00:00', NULL, 90, 'INDIVIDUAL', 'Resolucion de la guia', 'ACEPTADA', '2026-12-03 06:00:00', '2026-12-03 08:00:00', NULL),
    (1566, 1037, 1061, (SELECT id_materia FROM materia WHERE sigla='FIS-111'), 1015, '2026-12-08 14:00:00', NULL, 90, 'INDIVIDUAL', 'Dudas para el parcial', 'PENDIENTE', '2026-12-07 12:00:00', NULL, NULL),
    (1569, 1007, 1012, (SELECT id_materia FROM materia WHERE sigla='SIS-220'), 1001, '2026-12-09 08:00:00', NULL, 60, 'INDIVIDUAL', 'Dudas para el examen final', 'PENDIENTE', '2026-12-07 03:00:00', NULL, NULL),
    (1570, 1007, 1012, (SELECT id_materia FROM materia WHERE sigla='SIS-220'), 1002, '2026-12-11 16:00:00', NULL, 60, 'INDIVIDUAL', 'Dudas para el examen final', 'PENDIENTE', '2026-12-07 14:00:00', NULL, NULL);

-- Sesiones
INSERT INTO sesion (id_sesion, id_tutor, id_materia, id_aula, fecha_hora_inicio, duracion_min, tipo, cupo_maximo, tema, estado, fecha_creacion) OVERRIDING SYSTEM VALUE VALUES
    (1006, 1056, (SELECT id_materia FROM materia WHERE sigla='MAT-133'), (SELECT id_aula FROM aula WHERE codigo='C9'), '2025-02-28 10:00:00', 90, 'GRUPAL', 5, 'Repaso para el parcial', 'CANCELADA', '2025-02-24 06:00:00'),
    (1008, 1030, (SELECT id_materia FROM materia WHERE sigla='MAT-251'), (SELECT id_aula FROM aula WHERE codigo='C10'), '2025-02-27 11:00:00', 60, 'GRUPAL', 6, 'Practica guiada', 'REALIZADA', '2025-02-22 07:00:00'),
    (1135, 1030, (SELECT id_materia FROM materia WHERE sigla='MAT-251'), (SELECT id_aula FROM aula WHERE codigo='C10'), '2025-09-25 11:00:00', 90, 'INDIVIDUAL', 1, 'Repaso para el parcial', 'REALIZADA', '2025-09-23 04:00:00'),
    (1223, 1030, (SELECT id_materia FROM materia WHERE sigla='MAT-251'), (SELECT id_aula FROM aula WHERE codigo='C10'), '2026-02-12 11:00:00', 90, 'GRUPAL', 3, 'Ejercicios resueltos', 'REALIZADA', '2026-02-06 04:00:00'),
    (1269, 1023, (SELECT id_materia FROM materia WHERE sigla='SIS-221'), (SELECT id_aula FROM aula WHERE codigo='C9'), '2026-03-25 14:00:00', 60, 'INDIVIDUAL', 1, 'Repaso para el parcial', 'REALIZADA', '2026-03-22 11:00:00'),
    (1362, 1014, (SELECT id_materia FROM materia WHERE sigla='MAT-133'), (SELECT id_aula FROM aula WHERE codigo='A12'), '2026-05-26 14:00:00', 120, 'GRUPAL', 3, 'Resolucion de la guia', 'REALIZADA', '2026-05-20 13:00:00');
INSERT INTO sesion (id_sesion, id_tutor, id_materia, id_aula, fecha_hora_inicio, duracion_min, tipo, cupo_maximo, tema, estado, fecha_creacion) OVERRIDING SYSTEM VALUE VALUES
    (1402, 1006, (SELECT id_materia FROM materia WHERE sigla='FIS-112'), (SELECT id_aula FROM aula WHERE codigo='A14'), '2026-06-15 18:00:00', 90, 'INDIVIDUAL', 1, 'Repaso para el parcial', 'CANCELADA', '2026-06-09 17:00:00'),
    (1455, 1080, (SELECT id_materia FROM materia WHERE sigla='MAT-131'), (SELECT id_aula FROM aula WHERE codigo='C9'), '2026-09-18 10:00:00', 60, 'GRUPAL', 5, 'Preparacion del examen final', 'REALIZADA', '2026-09-12 02:00:00'),
    (1468, 1033, (SELECT id_materia FROM materia WHERE sigla='SIS-111'), (SELECT id_aula FROM aula WHERE codigo='C9'), '2026-09-23 14:00:00', 90, 'GRUPAL', 5, 'Ejercicios resueltos', 'NO_REALIZADA', '2026-09-18 10:00:00'),
    (1472, 1030, (SELECT id_materia FROM materia WHERE sigla='MAT-132'), (SELECT id_aula FROM aula WHERE codigo='C11'), '2026-09-21 15:00:00', 120, 'GRUPAL', 4, 'Repaso para el parcial', 'REALIZADA', '2026-09-16 15:00:00'),
    (1552, 1080, (SELECT id_materia FROM materia WHERE sigla='FIS-112'), (SELECT id_aula FROM aula WHERE codigo='C9'), '2026-11-20 10:00:00', 90, 'GRUPAL', 4, 'Practica guiada', 'REALIZADA', '2026-11-18 04:00:00'),
    (1590, 1012, (SELECT id_materia FROM materia WHERE sigla='SIS-220'), (SELECT id_aula FROM aula WHERE codigo='C9'), '2026-12-07 09:00:00', 60, 'INDIVIDUAL', 1, 'Ejercicios resueltos', 'REALIZADA', '2026-12-02 07:00:00'),
    (1591, 1080, (SELECT id_materia FROM materia WHERE sigla='FIS-112'), (SELECT id_aula FROM aula WHERE codigo='C9'), '2026-12-09 14:00:00', 90, 'INDIVIDUAL', 1, 'Repaso para el parcial', 'PROGRAMADA', '2026-12-04 11:00:00'),
    (1594, 1030, (SELECT id_materia FROM materia WHERE sigla='MAT-132'), (SELECT id_aula FROM aula WHERE codigo='C10'), '2026-12-10 11:00:00', 60, 'GRUPAL', 3, 'Resolucion de la guia', 'PROGRAMADA', '2026-12-07 03:00:00'),
    (1599, 1061, (SELECT id_materia FROM materia WHERE sigla='FIS-111'), (SELECT id_aula FROM aula WHERE codigo='A12'), '2026-12-08 14:00:00', 90, 'INDIVIDUAL', 1, 'Resolucion de la guia', 'PROGRAMADA', '2026-12-04 12:00:00');

-- Inscripciones
INSERT INTO inscripcion_sesion (id_sesion, id_estudiante, id_solicitud, fecha_inscripcion, estado) VALUES
    (1006, 1009, NULL, '2025-02-24 12:00:00', 'CANCELADO'),
    (1006, 1081, NULL, '2025-02-24 09:00:00', 'CANCELADO'),
    (1006, 1063, NULL, '2025-02-24 18:00:00', 'CANCELADO'),
    (1006, 1007, NULL, '2025-02-24 08:00:00', 'CANCELADO'),
    (1008, 1056, NULL, '2025-02-22 09:00:00', 'ASISTIO'),
    (1008, 1054, NULL, '2025-02-23 03:00:00', 'ASISTIO'),
    (1008, 1070, NULL, '2025-02-22 12:00:00', 'ASISTIO'),
    (1008, 1008, NULL, '2025-02-23 02:00:00', 'ASISTIO'),
    (1008, 1023, NULL, '2025-02-23 03:00:00', 'ASISTIO'),
    (1008, 1060, NULL, '2025-02-22 22:00:00', 'ASISTIO'),
    (1135, 1080, 1118, '2025-09-23 04:00:00', 'ASISTIO'),
    (1223, 1024, NULL, '2026-02-06 04:00:00', 'ASISTIO'),
    (1223, 1072, NULL, '2026-02-06 12:00:00', 'ASISTIO');
INSERT INTO inscripcion_sesion (id_sesion, id_estudiante, id_solicitud, fecha_inscripcion, estado) VALUES
    (1269, 1002, 1234, '2026-03-22 11:00:00', 'ASISTIO'),
    (1362, 1052, NULL, '2026-05-20 20:00:00', 'CANCELADO'),
    (1362, 1086, NULL, '2026-05-20 20:00:00', 'NO_ASISTIO'),
    (1362, 1075, NULL, '2026-05-20 16:00:00', 'ASISTIO'),
    (1402, 1087, 1372, '2026-06-09 17:00:00', 'CANCELADO'),
    (1455, 1059, NULL, '2026-09-12 19:00:00', 'ASISTIO'),
    (1455, 1086, NULL, '2026-09-12 15:00:00', 'NO_ASISTIO'),
    (1455, 1058, NULL, '2026-09-12 17:00:00', 'ASISTIO'),
    (1455, 1010, NULL, '2026-09-12 05:00:00', 'ASISTIO'),
    (1468, 1010, NULL, '2026-09-18 20:00:00', 'CANCELADO'),
    (1468, 1026, NULL, '2026-09-19 03:00:00', 'CANCELADO'),
    (1468, 1017, NULL, '2026-09-18 13:00:00', 'CANCELADO'),
    (1468, 1053, NULL, '2026-09-18 13:00:00', 'CANCELADO'),
    (1468, 1013, NULL, '2026-09-19 02:00:00', 'CANCELADO');
INSERT INTO inscripcion_sesion (id_sesion, id_estudiante, id_solicitud, fecha_inscripcion, estado) VALUES
    (1472, 1034, NULL, '2026-09-16 17:00:00', 'ASISTIO'),
    (1472, 1004, NULL, '2026-09-17 00:00:00', 'ASISTIO'),
    (1472, 1040, NULL, '2026-09-16 21:00:00', 'ASISTIO'),
    (1472, 1086, NULL, '2026-09-16 15:00:00', 'NO_ASISTIO'),
    (1552, 1029, NULL, '2026-11-18 21:00:00', 'ASISTIO'),
    (1552, 1068, NULL, '2026-11-18 12:00:00', 'ASISTIO'),
    (1590, 1047, 1557, '2026-12-02 07:00:00', 'ASISTIO'),
    (1591, 1004, 1558, '2026-12-04 11:00:00', 'INSCRITO'),
    (1594, 1015, NULL, '2026-12-07 06:00:00', 'INSCRITO'),
    (1594, 1044, NULL, '2026-12-07 19:00:00', 'INSCRITO'),
    (1599, 1053, 1565, '2026-12-04 12:00:00', 'INSCRITO');

-- Cancelaciones
INSERT INTO cancelacion (id_cancelacion, id_sesion, id_usuario, fecha_hora, motivo, justificacion, justificacion_aprobada, id_admin_aprobador) OVERRIDING SYSTEM VALUE VALUES
    (1002, 1006, 1009, '2025-02-28 09:00:00', 'Tengo examen ese dia', 'FUERZA_MAYOR', true, (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001')),
    (1038, 1362, 1052, '2026-05-26 04:00:00', 'Ya no puedo asistir', 'NINGUNA', false, NULL),
    (1045, 1402, 1087, '2026-06-15 17:00:00', 'Tengo examen ese dia', 'NINGUNA', false, NULL);

-- Penalizaciones (historial)
INSERT INTO penalizacion (id_penalizacion, id_estudiante, id_tipo_penalizacion, id_sesion, id_cancelacion, fecha, detalle, estado, id_admin_anulacion, fecha_anulacion, motivo_anulacion) OVERRIDING SYSTEM VALUE VALUES
    (1002, 1009, (SELECT id_tipo_penalizacion FROM tipo_penalizacion WHERE codigo='CANCELACION_TARDIA'), 1006, 1002, '2025-02-28 09:00:00', 'Cancelo con menos de 2 horas', 'ANULADA', (SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), '2025-03-01 11:00:00', 'Justificacion fuerza_mayor aprobada'),
    (1021, 1023, (SELECT id_tipo_penalizacion FROM tipo_penalizacion WHERE codigo='LLEGADA_TARDE'), 1269, NULL, '2026-03-25 18:00:00', 'Llego 20 minutos tarde (reporte del estudiante)', 'VIGENTE', NULL, NULL, NULL),
    (1030, 1086, (SELECT id_tipo_penalizacion FROM tipo_penalizacion WHERE codigo='INASISTENCIA_ESTUDIANTE'), 1362, NULL, '2026-05-26 16:30:00', 'Inscrito que no asistio', 'VIGENTE', NULL, NULL, NULL),
    (1032, 1087, (SELECT id_tipo_penalizacion FROM tipo_penalizacion WHERE codigo='CANCELACION_TARDIA'), 1402, 1045, '2026-06-15 17:00:00', 'Cancelo con menos de 2 horas', 'VIGENTE', NULL, NULL, NULL),
    (1033, 1086, (SELECT id_tipo_penalizacion FROM tipo_penalizacion WHERE codigo='INASISTENCIA_ESTUDIANTE'), 1455, NULL, '2026-09-18 11:30:00', 'Inscrito que no asistio', 'VIGENTE', NULL, NULL, NULL),
    (1034, 1033, (SELECT id_tipo_penalizacion FROM tipo_penalizacion WHERE codigo='INASISTENCIA_TUTOR'), 1468, NULL, '2026-09-23 15:45:00', 'El tutor no se presento', 'VIGENTE', NULL, NULL, NULL),
    (1035, 1086, (SELECT id_tipo_penalizacion FROM tipo_penalizacion WHERE codigo='INASISTENCIA_ESTUDIANTE'), 1472, NULL, '2026-09-21 17:30:00', 'Inscrito que no asistio', 'VIGENTE', NULL, NULL, NULL);

-- Valoraciones (3 criterios)
INSERT INTO valoracion (id_sesion, id_estudiante, dominio_tema, claridad, puntualidad, fecha, comentario) VALUES
    (1008, 1056, 5, 5, 5, '2025-03-03 17:00:00', 'Llego un poco tarde'),
    (1008, 1054, 5, 4, 4, '2025-03-04 09:00:00', NULL),
    (1008, 1070, 5, 4, 3, '2025-03-01 07:00:00', 'Resolvio todas mis dudas'),
    (1008, 1008, 5, 4, 3, '2025-03-03 19:00:00', 'Explico muy bien'),
    (1008, 1023, 5, 4, 4, '2025-03-02 21:00:00', 'Resolvio todas mis dudas'),
    (1135, 1080, 5, 5, 5, '2025-09-29 19:30:00', 'Muy paciente'),
    (1223, 1024, 5, 5, 4, '2026-02-17 02:30:00', 'Explico muy bien'),
    (1223, 1072, 5, 5, 5, '2026-02-14 10:30:00', 'Muy paciente'),
    (1269, 1002, 5, 4, 4, '2026-03-26 00:00:00', 'Podria traer mas ejercicios');
INSERT INTO valoracion (id_sesion, id_estudiante, dominio_tema, claridad, puntualidad, fecha, comentario) VALUES
    (1455, 1059, 4, 4, 4, '2026-09-21 06:00:00', 'Llego un poco tarde'),
    (1455, 1058, 5, 5, 3, '2026-09-19 15:00:00', 'Resolvio todas mis dudas'),
    (1455, 1010, 4, 4, 5, '2026-09-21 18:00:00', NULL),
    (1472, 1034, 5, 5, 5, '2026-09-25 17:00:00', 'Muy paciente'),
    (1472, 1004, 5, 4, 5, '2026-09-25 21:00:00', 'Explico muy bien'),
    (1472, 1040, 5, 4, 4, '2026-09-26 09:00:00', 'Podria traer mas ejercicios'),
    (1552, 1029, 4, 5, 4, '2026-11-24 16:30:00', 'Llego un poco tarde'),
    (1552, 1068, 4, 4, 4, '2026-11-24 07:30:00', NULL),
    (1590, 1047, 3, 4, 3, '2026-12-12 17:00:00', 'Explico muy bien');

-- Reportes
INSERT INTO reporte (id_reporte, id_denunciante, id_denunciado, id_sesion, motivo, descripcion, estado, id_admin, resolucion, fecha_reporte, fecha_resolucion) OVERRIDING SYSTEM VALUE VALUES
    (1002, 1029, 1080, 1552, 'CONTENIDO_INCORRECTO', 'El contenido explicado no coincide con el de la materia', 'ABIERTO', NULL, NULL, '2026-11-20 17:30:00', NULL);

-- Bitacora del personal
INSERT INTO bitacora_admin (id_administrador, accion, tabla_afectada, id_registro, detalle, fecha) VALUES
    (5001, 'CARGAR_NOTA', 'historial_academico', '1030', 'MAT-133 nota 82.3', '2023-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1031', 'MAT-131 nota 87.9', '2023-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1033', 'MAT-132 nota 89.9', '2023-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1029', 'FIS-111 nota 81.4', '2023-12-22 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1039', 'MAT-131 nota 87.8', '2023-12-22 11:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1021', 'MAT-133 nota 93.8', '2024-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1022', 'MAT-131 nota 93.5', '2024-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1028', 'SIS-211 nota 88.3', '2024-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1032', 'MAT-251 nota 85.5', '2024-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1034', 'MAT-133 nota 87.0', '2024-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1036', 'MAT-131 nota 97.1', '2024-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1002', 'MAT-133 nota 96.3', '2024-12-22 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1026', 'SIS-111 nota 87.5', '2024-12-22 10:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1014-MAT-133', 'Nota verificada en kardex', '2025-01-24 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1014-MAT-131', 'Nota verificada en kardex', '2025-01-24 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1023-SIS-211', 'Nota verificada en kardex', '2025-01-24 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1023-FIS-111', 'Nota verificada en kardex', '2025-01-24 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1056-MAT-133', 'Nota verificada en kardex', '2025-01-24 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1056-MAT-131', 'Nota verificada en kardex', '2025-01-24 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1030-MAT-251', 'Nota verificada en kardex', '2025-01-24 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1030-MAT-132', 'Nota verificada en kardex', '2025-01-24 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1080-MAT-133', 'Nota verificada en kardex', '2025-01-24 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1080-MAT-131', 'Nota verificada en kardex', '2025-01-24 12:00:00'),
    ((SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), 'REGISTRAR_CONFLICTO', 'conflicto_interes', '1047-1056', 'FAMILIAR', '2025-02-10 11:00:00'),
    ((SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), 'APROBAR_JUSTIFICACION', 'cancelacion', '1002', 'FUERZA_MAYOR', '2025-03-01 11:00:00'),
    ((SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), 'ANULAR_PENALIZACION', 'penalizacion', '1002', 'Justificacion fuerza_mayor aprobada', '2025-03-01 11:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1010', 'SIS-111 nota 91.9', '2025-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1011', 'FIS-111 nota 97.1', '2025-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1023', 'FIS-112 nota 89.0', '2025-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1025', 'MAT-132 nota 82.9', '2025-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1027', 'SIS-221 nota 89.9', '2025-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1035', 'FIS-112 nota 97.3', '2025-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1042', 'MAT-131 nota 90.6', '2025-06-30 11:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1012-MAT-133', 'Nota verificada en kardex', '2025-07-18 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1061-SIS-111', 'Nota verificada en kardex', '2025-07-18 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1061-FIS-111', 'Nota verificada en kardex', '2025-07-18 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1006-FIS-112', 'Nota verificada en kardex', '2025-07-18 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1033-MAT-132', 'Nota verificada en kardex', '2025-07-18 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1033-SIS-111', 'Nota verificada en kardex', '2025-07-18 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1023-SIS-221', 'Nota verificada en kardex', '2025-07-18 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1080-FIS-112', 'Nota verificada en kardex', '2025-07-18 12:00:00'),
    ((SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001'), 'APLICAR_PENALIZACION', 'penalizacion', '1021', 'LLEGADA_TARDE', '2026-03-25 18:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1001', 'SIS-220 nota 92.6', '2026-06-30 10:00:00'),
    (5001, 'CARGAR_NOTA', 'historial_academico', '1024', 'SIS-221 nota 85.1', '2026-06-30 10:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1012-SIS-220', 'Nota verificada en kardex', '2026-07-17 12:00:00'),
    (5001, 'APROBAR_TUTOR', 'tutor_materia', '1006-SIS-221', 'Nota verificada en kardex', '2026-07-17 12:00:00'),
    (5001, 'RECHAZAR_TUTOR', 'tutor_materia', '1016-MAT-131', 'Tiene un conflicto de interes como auxiliar de la materia', '2026-12-06 10:15:00');

-- ---------------------------------------------------------------------
-- Datos acumulados: se calculan igual que lo hacen los triggers
-- ---------------------------------------------------------------------
UPDATE tutor_materia tm
   SET calificacion_promedio = x.prom, total_valoraciones = x.total
  FROM (SELECT s.id_tutor, s.id_materia, round(avg(v.puntuacion), 2) AS prom, count(*) AS total
          FROM valoracion v JOIN sesion s ON s.id_sesion = v.id_sesion
         GROUP BY s.id_tutor, s.id_materia) x
 WHERE tm.id_tutor = x.id_tutor AND tm.id_materia = x.id_materia;

UPDATE tutor t
   SET total_horas_dictadas = x.horas
  FROM (SELECT id_tutor, sum(duracion_min) / 60.0 AS horas FROM sesion
         WHERE estado = 'REALIZADA' GROUP BY id_tutor) x
 WHERE t.id_tutor = x.id_tutor;

UPDATE estudiante e
   SET indice_confiabilidad = greatest(0, 100 - COALESCE((
         SELECT sum(tp.puntos) FROM penalizacion p
           JOIN tipo_penalizacion tp ON tp.id_tipo_penalizacion = p.id_tipo_penalizacion
          WHERE p.id_estudiante = e.id_estudiante AND p.estado = 'VIGENTE'), 0));

-- Las identidades continuan despues de los ids cargados

SELECT setval(pg_get_serial_sequence('tutormatch.usuario', 'id_usuario'), (SELECT max(id_usuario) FROM usuario));
SELECT setval(pg_get_serial_sequence('tutormatch.historial_academico', 'id_historial'), (SELECT max(id_historial) FROM historial_academico));
SELECT setval(pg_get_serial_sequence('tutormatch.disponibilidad', 'id_disponibilidad'), (SELECT max(id_disponibilidad) FROM disponibilidad));
SELECT setval(pg_get_serial_sequence('tutormatch.solicitud_tutoria', 'id_solicitud'), (SELECT max(id_solicitud) FROM solicitud_tutoria));
SELECT setval(pg_get_serial_sequence('tutormatch.sesion', 'id_sesion'), (SELECT max(id_sesion) FROM sesion));
SELECT setval(pg_get_serial_sequence('tutormatch.cancelacion', 'id_cancelacion'), (SELECT max(id_cancelacion) FROM cancelacion));
SELECT setval(pg_get_serial_sequence('tutormatch.penalizacion', 'id_penalizacion'), (SELECT max(id_penalizacion) FROM penalizacion));
SELECT setval(pg_get_serial_sequence('tutormatch.reporte', 'id_reporte'), (SELECT max(id_reporte) FROM reporte));


-- ---------------------------------------------------------------------
-- CONTROLES: las reglas del sistema se cumplen en los datos cargados.
-- Si alguna columna no da 0, el script falla y se deshace completo.
-- ---------------------------------------------------------------------
DO $controles$
DECLARE c record;
BEGIN
SELECT
  (SELECT count(*) FROM sesion s
     WHERE NOT EXISTS (SELECT 1 FROM horario_aula_libre h JOIN periodo_academico p ON p.id_periodo = h.id_periodo
                        WHERE h.id_aula = s.id_aula AND s.fecha_hora_inicio::date BETWEEN p.fecha_inicio AND p.fecha_fin
                          AND h.dia_semana = EXTRACT(ISODOW FROM s.fecha_hora_inicio)
                          AND s.fecha_hora_inicio::time >= h.hora_inicio AND s.fecha_hora_fin::time <= h.hora_fin))
      AS sesion_fuera_de_horario_libre,
  (SELECT count(*) FROM (SELECT id_tutor, date_trunc('week', fecha_hora_inicio) FROM sesion
                          WHERE estado <> 'CANCELADA'
                          GROUP BY 1, 2 HAVING sum(duracion_min) > 600) x)        AS tutor_mas_de_10h_semana,
  (SELECT count(*) FROM solicitud_tutoria s JOIN disponibilidad d ON d.id_disponibilidad = s.id_disponibilidad
     WHERE d.id_tutor <> s.id_tutor
        OR EXTRACT(ISODOW FROM s.fecha_hora_propuesta) <> d.dia_semana
        OR s.fecha_hora_propuesta::time < d.hora_inicio
        OR (s.fecha_hora_propuesta + make_interval(mins => s.duracion_min))::time > d.hora_fin)
      AS solicitud_fuera_del_horario_del_tutor,
  (SELECT count(*) FROM tutor t JOIN estudiante e ON e.id_estudiante = t.id_tutor
     WHERE e.semestre_actual NOT BETWEEN 3 AND 9)                                   AS tutor_fuera_de_semestre,
  (SELECT count(*) FROM sesion s JOIN tutor_materia tm USING (id_tutor, id_materia)
     WHERE tm.estado_validacion <> 'APROBADO' OR s.fecha_hora_inicio < tm.fecha_validacion) AS sesion_sin_habilitacion,
  (SELECT count(*) FROM estudiante e JOIN usuario u ON u.id_usuario = e.id_estudiante
     WHERE (e.indice_confiabilidad < 60) <> (u.estado = 'SUSPENDIDO'))             AS indice_y_estado_no_coinciden
  INTO c;
  IF c.sesion_fuera_de_horario_libre + c.tutor_mas_de_10h_semana + c.solicitud_fuera_del_horario_del_tutor + c.tutor_fuera_de_semestre + c.sesion_sin_habilitacion + c.indice_y_estado_no_coinciden > 0 THEN
    RAISE EXCEPTION 'Los datos historicos no cumplen las reglas: %', row_to_json(c);
  END IF;
END
$controles$;

SELECT 'sesiones' AS dato, count(*) FROM sesion
UNION ALL SELECT 'solicitudes', count(*) FROM solicitud_tutoria
UNION ALL SELECT 'inscripciones', count(*) FROM inscripcion_sesion
UNION ALL SELECT 'valoraciones', count(*) FROM valoracion
UNION ALL SELECT 'penalizaciones', count(*) FROM penalizacion
UNION ALL SELECT 'estudiantes', count(*) FROM estudiante
UNION ALL SELECT 'tutores', count(*) FROM tutor;


-- Triggers activos otra vez
DO $$ DECLARE t regclass; BEGIN
  FOR t IN SELECT c.oid::regclass FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'tutormatch' AND c.relkind = 'r' LOOP
    EXECUTE format('ALTER TABLE %s ENABLE TRIGGER USER', t);
  END LOOP; END $$;


-- #####################################################################
-- 7. Datawarehouse: etl, bronce, plata y oro
-- #####################################################################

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


-- #####################################################################
-- 8. Roles: estudiante y administrador; ascender y degradar tutores
-- #####################################################################

-- =====================================================================
-- TUTORMATCH - Parte 8: DOS ROLES DE INGRESO Y ASCENSO A TUTOR POR EL ADMIN
--
-- Cambios:
--   1. Se elimina el rol ENCARGADO_ACADEMICO. Sus funciones (cargar notas y
--      validar las materias de los tutores) pasan al ADMINISTRADOR.
--      Quien tenia ese rol pasa a ser ADMINISTRADOR.
--   2. Ser tutor no es un ingreso aparte: el ADMINISTRADOR asciende a un
--      estudiante (3ro a 9no semestre) y lo degrada cuando corresponde.
--        sp_ascender_tutor  : crea o reactiva el perfil de tutor, le da el
--                             rol TUTOR y aprueba las materias elegidas
--                             (solo las que tienen nota >= 80).
--        sp_degradar_tutor  : quita el rol TUTOR, retira sus horarios y
--                             rechaza sus solicitudes pendientes. El perfil
--                             queda INACTIVO (su historial no se borra).
--   3. El estudiante ya no se registra solo como tutor.
-- =====================================================================
SET search_path = tutormatch, public;

-- ---------------------------------------------------------------------
-- 1. Nuevo estado del tutor: INACTIVO (degradado por el administrador)
-- ---------------------------------------------------------------------
ALTER TYPE estado_tutor ADD VALUE IF NOT EXISTS 'INACTIVO';

-- ---------------------------------------------------------------------
-- 2. ENCARGADO_ACADEMICO -> ADMINISTRADOR
-- ---------------------------------------------------------------------
INSERT INTO usuario_rol (id_usuario, id_rol)
SELECT ur.id_usuario, (SELECT id_rol FROM rol WHERE nombre = 'ADMINISTRADOR')
  FROM usuario_rol ur JOIN rol r ON r.id_rol = ur.id_rol
 WHERE r.nombre = 'ENCARGADO_ACADEMICO'
ON CONFLICT DO NOTHING;

DELETE FROM usuario_rol WHERE id_rol = (SELECT id_rol FROM rol WHERE nombre = 'ENCARGADO_ACADEMICO');
DELETE FROM rol WHERE nombre = 'ENCARGADO_ACADEMICO';

UPDATE rol SET descripcion = 'Personal UCB: aulas, usuarios, notas, ascenso de tutores y sanciones'
 WHERE nombre = 'ADMINISTRADOR';
UPDATE rol SET descripcion = 'Estudiante UCB ascendido a tutor por el administrador'
 WHERE nombre = 'TUTOR';

-- Cargar notas y validar materias ahora lo hace el administrador
CREATE OR REPLACE FUNCTION fn_exigir_encargado(p_id integer)
RETURNS void LANGUAGE sql STABLE AS $$ SELECT fn_exigir_rol(p_id, 'ADMINISTRADOR'); $$;

CREATE OR REPLACE PROCEDURE sp_registrar_personal(
    p_codigo varchar, p_nombres varchar, p_ap_paterno varchar, p_ap_materno varchar,
    p_correo varchar, p_telefono varchar, p_contrasena_hash varchar, p_cargo varchar,
    p_rol varchar DEFAULT 'ADMINISTRADOR', INOUT p_id integer DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    IF upper(p_rol) <> 'ADMINISTRADOR' THEN
        RAISE EXCEPTION 'El personal UCB solo puede tener el rol ADMINISTRADOR';
    END IF;
    INSERT INTO usuario (codigo_universitario, nombres, apellido_paterno, apellido_materno,
                         correo_institucional, telefono, contrasena_hash)
    VALUES (trim(p_codigo), trim(p_nombres), trim(p_ap_paterno), NULLIF(trim(p_ap_materno), ''),
            lower(trim(p_correo)), p_telefono, p_contrasena_hash)
    RETURNING id_usuario INTO p_id;

    INSERT INTO administrador (id_administrador, cargo) VALUES (p_id, p_cargo);
    INSERT INTO usuario_rol (id_usuario, id_rol) SELECT p_id, id_rol FROM rol WHERE nombre = 'ADMINISTRADOR';
END $$;

CREATE OR REPLACE FUNCTION fn_panel_administrador(p_id_admin integer)
RETURNS TABLE (tarea text, responsable text, cantidad bigint)
LANGUAGE plpgsql STABLE AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    RETURN QUERY
    SELECT 'Habilitaciones de tutores por validar', 'ADMINISTRADOR',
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

-- ---------------------------------------------------------------------
-- 3. Coherencia de roles: el rol TUTOR se puede quitar si el perfil de
--    tutor esta INACTIVO (degradado). El resto de la regla no cambia.
-- ---------------------------------------------------------------------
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
        IF v_rol = 'ADMINISTRADOR'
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
    OR (v_rol = 'TUTOR'      AND EXISTS (SELECT 1 FROM tutor WHERE id_tutor = v_id AND estado <> 'INACTIVO')) THEN
        RAISE EXCEPTION 'No se puede quitar el rol % mientras el usuario % conserve ese perfil activo', v_rol, v_id;
    END IF;
    RETURN OLD;
END $$;

-- ---------------------------------------------------------------------
-- 4. El estudiante ya no se registra solo como tutor
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_registrar_tutor(p_id_estudiante integer, p_biografia text DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'Solo el administrador puede ascender a un estudiante a tutor (sp_ascender_tutor)';
END $$;

-- El estado INACTIVO solo se pone y se quita con degradar / ascender
CREATE OR REPLACE PROCEDURE sp_revisar_tutor(p_id_admin integer, p_id_tutor integer, p_nuevo_estado estado_tutor)
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    IF p_nuevo_estado = 'INACTIVO' OR EXISTS (SELECT 1 FROM tutor WHERE id_tutor = p_id_tutor AND estado = 'INACTIVO') THEN
        RAISE EXCEPTION 'Para degradar o volver a ascender a un tutor use Degradar / Ascender a tutor';
    END IF;
    UPDATE tutor SET estado = p_nuevo_estado WHERE id_tutor = p_id_tutor;
    IF NOT FOUND THEN RAISE EXCEPTION 'Tutor % no existe', p_id_tutor; END IF;
    PERFORM fn_registrar_bitacora(p_id_admin, 'REVISAR_TUTOR', 'tutor', p_id_tutor::text, p_nuevo_estado::text);
END $$;

-- ---------------------------------------------------------------------
-- 5. ASCENDER: estudiante -> tutor (lo hace el administrador)
--    p_materias: materias que podra dictar (deben tener nota >= 80).
--    Si ya fue tutor y estaba INACTIVO, se reactiva con su historial.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_ascender_tutor(
    p_id_admin integer, p_id_estudiante integer, p_materias smallint[], p_biografia text DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE
    v_estado estado_tutor;
    v_mat    smallint;
    v_hist   integer;
    v_val    estado_validacion;
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    IF NOT EXISTS (SELECT 1 FROM estudiante WHERE id_estudiante = p_id_estudiante) THEN
        RAISE EXCEPTION 'El usuario % no es estudiante', p_id_estudiante;
    END IF;
    IF p_materias IS NULL OR cardinality(p_materias) = 0 THEN
        RAISE EXCEPTION 'Elija al menos una materia que el tutor podra dictar';
    END IF;

    SELECT estado INTO v_estado FROM tutor WHERE id_tutor = p_id_estudiante;
    IF v_estado IS NULL THEN
        -- tg_tutor_validar exige 3ro a 9no semestre y cuenta activa; tg_tutor_rol le da el rol TUTOR
        INSERT INTO tutor (id_tutor, biografia) VALUES (p_id_estudiante, p_biografia);
    ELSIF v_estado = 'INACTIVO' THEN
        IF NOT fn_semestre_valido_tutor(p_id_estudiante) THEN
            RAISE EXCEPTION 'Para ser tutor se requiere estar entre el semestre % y el %',
                fn_param('SEMESTRE_MIN_TUTOR')::int, fn_param('SEMESTRE_MAX_TUTOR')::int;
        END IF;
        UPDATE tutor SET estado = 'ACTIVO', biografia = COALESCE(p_biografia, biografia) WHERE id_tutor = p_id_estudiante;
        INSERT INTO usuario_rol (id_usuario, id_rol)
        SELECT p_id_estudiante, id_rol FROM rol WHERE nombre = 'TUTOR' ON CONFLICT DO NOTHING;
    ELSE
        RAISE EXCEPTION 'El estudiante % ya es tutor (estado %)', p_id_estudiante, v_estado;
    END IF;

    -- Materias: se registran y se aprueban (el administrador tiene acceso a las notas)
    FOREACH v_mat IN ARRAY p_materias LOOP
        SELECT estado_validacion INTO v_val FROM tutor_materia WHERE id_tutor = p_id_estudiante AND id_materia = v_mat;
        IF v_val IS NULL THEN
            CALL sp_solicitar_habilitacion(p_id_estudiante, v_mat);   -- exige nota >= 80
            CALL sp_validar_habilitacion(p_id_admin, p_id_estudiante, v_mat, true, 'Aprobada al ascender a tutor');
        ELSIF v_val = 'PENDIENTE' THEN
            CALL sp_validar_habilitacion(p_id_admin, p_id_estudiante, v_mat, true, 'Aprobada al ascender a tutor');
        END IF;   -- APROBADO: se mantiene; RECHAZADO: queda como estaba
    END LOOP;

    PERFORM fn_registrar_bitacora(p_id_admin, 'ASCENDER_TUTOR', 'tutor', p_id_estudiante::text,
                                  format('materias %s', p_materias));
END $$;

-- ---------------------------------------------------------------------
-- 6. DEGRADAR: tutor -> solo estudiante (lo hace el administrador)
--    No se borra nada: sus sesiones, valoraciones y horas quedan en el
--    historial (y en el Datawarehouse).
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_degradar_tutor(p_id_admin integer, p_id_tutor integer, p_motivo varchar)
LANGUAGE plpgsql AS $$
DECLARE
    v_estado     estado_tutor;
    v_sesiones   integer;
    v_rechazadas integer;
BEGIN
    PERFORM fn_exigir_admin(p_id_admin);
    IF p_motivo IS NULL OR length(trim(p_motivo)) < 5 THEN
        RAISE EXCEPTION 'Indique el motivo de la degradacion';
    END IF;
    SELECT estado INTO v_estado FROM tutor WHERE id_tutor = p_id_tutor FOR UPDATE;
    IF v_estado IS NULL THEN RAISE EXCEPTION 'El usuario % no es tutor', p_id_tutor; END IF;
    IF v_estado = 'INACTIVO' THEN RAISE EXCEPTION 'El tutor % ya fue degradado', p_id_tutor; END IF;

    SELECT count(*) INTO v_sesiones FROM sesion WHERE id_tutor = p_id_tutor AND estado = 'PROGRAMADA';
    IF v_sesiones > 0 THEN
        RAISE EXCEPTION 'El tutor tiene % sesion(es) programada(s): deben realizarse o cancelarse antes de degradarlo', v_sesiones;
    END IF;

    UPDATE solicitud_tutoria
       SET estado = 'RECHAZADA', fecha_respuesta = now(), motivo_rechazo = 'El tutor ya no presta tutorias'
     WHERE id_tutor = p_id_tutor AND estado IN ('PENDIENTE','CONTRAPROPUESTA');
    GET DIAGNOSTICS v_rechazadas = ROW_COUNT;

    UPDATE disponibilidad SET activo = false WHERE id_tutor = p_id_tutor AND activo;
    UPDATE tutor SET estado = 'INACTIVO' WHERE id_tutor = p_id_tutor;
    DELETE FROM usuario_rol WHERE id_usuario = p_id_tutor AND id_rol = (SELECT id_rol FROM rol WHERE nombre = 'TUTOR');

    PERFORM fn_registrar_bitacora(p_id_admin, 'DEGRADAR_TUTOR', 'tutor', p_id_tutor::text,
                                  left(format('%s (solicitudes rechazadas: %s)', p_motivo, v_rechazadas), 300));
END $$;


-- #####################################################################
-- 9. Supabase: hora de La Paz, pg_cron, cuentas de Auth y permisos
-- #####################################################################

-- =====================================================================
-- TUTORMATCH - Parte 9: la base en Supabase (Auth + pg_cron + seguridad)
-- Base de Datos II (SIS-221) - UCB "San Pablo", La Paz
--
-- Que cambia:
--   1. Hora de La Paz para toda la base (Supabase viene en UTC). Las
--      solicitudes, sesiones y plazos se guardan en hora local.
--   2. sp_tareas_programadas(): vence las solicitudes sin respuesta en 48 h
--      y cierra las sesiones olvidadas. En Supabase la ejecuta pg_cron cada
--      5 minutos (antes lo hacia el servidor Node con setInterval).
--   3. Los usuarios de ejemplo quedan solo como historial (nadie entra con
--      ellos). sp_crear_administrador crea la cuenta del administrador.
--   4. Seguridad: la web NUNCA lee las tablas directo. Todo pasa por la API
--      (Edge Function), que llama a los procedimientos sp_* y fn_*.
--
-- Se puede aplicar tambien en un PostgreSQL local: lo que solo existe en
-- Supabase (esquema auth, pg_cron, roles anon/authenticated) se salta.
-- =====================================================================
SET search_path = tutormatch, public;

-- ---------------------------------------------------------------------
-- 1. Zona horaria de la base: America/La_Paz (UTC-4)
-- ---------------------------------------------------------------------
DO $$
BEGIN
    EXECUTE format('ALTER DATABASE %I SET timezone TO %L', current_database(), 'America/La_Paz');
EXCEPTION WHEN others THEN
    RAISE NOTICE 'Sin permiso para cambiar la zona horaria de la base: la API usa America/La_Paz igual.';
END $$;

-- ---------------------------------------------------------------------
-- 2. Reglas que dependen del paso del tiempo
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_tareas_programadas()
LANGUAGE plpgsql
SET search_path = tutormatch, public
SET timezone = 'America/La_Paz'
AS $$
BEGIN
    CALL sp_expirar_solicitudes();        -- 48 h sin respuesta o fecha pasada -> EXPIRADA
    CALL sp_cerrar_sesiones_vencidas();   -- PROGRAMADA que termino hace mas de 24 h -> cerrada
END;
$$;
COMMENT ON PROCEDURE sp_tareas_programadas() IS
    'Lo ejecuta pg_cron cada 5 minutos (job tutormatch_tareas).';

-- pg_cron existe en Supabase; en un PostgreSQL local normalmente no
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'pg_cron') THEN
        BEGIN
            CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA pg_catalog;
            PERFORM cron.schedule('tutormatch_tareas', '*/5 * * * *', 'CALL tutormatch.sp_tareas_programadas()');
        EXCEPTION WHEN others THEN
            RAISE NOTICE 'pg_cron no se pudo activar (%): la API ejecuta las tareas como respaldo.', SQLERRM;
        END;
    ELSE
        RAISE NOTICE 'pg_cron no esta instalado: la API ejecuta las tareas cada 5 minutos.';
    END IF;
END $$;

-- ---------------------------------------------------------------------
-- 3. Cuentas: los usuarios de ejemplo son SOLO HISTORIAL
--    Nadie entra con ellos. Quedan sus sesiones, valoraciones, etc. para
--    el Datawarehouse y Power BI. Para que no choquen con los correos ni
--    los codigos reales del equipo, se les pone el prefijo "hist." / "H".
--    Las cuentas reales se crean en la pagina: "Crear cuenta de estudiante".
-- ---------------------------------------------------------------------
UPDATE usuario
   SET contrasena_hash      = 'sin-acceso',
       correo_institucional = 'hist.' || correo_institucional,
       codigo_universitario = 'H' || codigo_universitario
 WHERE contrasena_hash = 'hash';

-- Crea la cuenta de un ADMINISTRADOR (personal UCB). Los estudiantes se
-- registran solos en la pagina; el administrador NO, porque es otro tipo de
-- usuario (la base no deja que alguien sea estudiante y administrador a la
-- vez). Se ejecuta en el SQL Editor de Supabase:
--   CALL tutormatch.sp_crear_administrador(
--        'nombre.apellido@ucb.edu.bo', 'Nombres', 'Apellido', 'ADM-001', 'ClaveInicial1');
-- Despues de entrar la primera vez, cambia la contrasena con "Mi contrasena".
CREATE OR REPLACE PROCEDURE sp_crear_administrador(
    p_correo varchar, p_nombres varchar, p_apellido varchar, p_codigo varchar,
    p_contrasena varchar, p_cargo varchar DEFAULT 'Administrador de TutorMatch')
LANGUAGE plpgsql
SET search_path = tutormatch, public
AS $$
DECLARE
    v_correo varchar := lower(trim(p_correo));
    v_sal    text    := md5(random()::text || clock_timestamp()::text);
    v_id     integer;
BEGIN
    IF length(coalesce(p_contrasena, '')) < 6 THEN
        RAISE EXCEPTION 'La contrasena debe tener al menos 6 caracteres';
    END IF;
    -- En la tabla: hash SHA-256 con sal (lo usa el modo sin internet)
    CALL sp_registrar_personal(p_codigo, p_nombres, p_apellido, '', v_correo, NULL,
         'sha256$' || v_sal || '$' || encode(sha256(convert_to(v_sal || p_contrasena, 'UTF8')), 'hex'),
         p_cargo, 'ADMINISTRADOR', v_id);

    -- En Supabase: su cuenta de Auth (bcrypt), ya confirmada
    IF to_regclass('auth.users') IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = v_correo) THEN
            RAISE EXCEPTION 'Ese correo ya tiene una cuenta en Supabase Auth';
        END IF;
        EXECUTE $q$
          WITH nuevo AS (
            INSERT INTO auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                                    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                                    confirmation_token, recovery_token, email_change_token_new, email_change)
            VALUES ('00000000-0000-0000-0000-000000000000', gen_random_uuid(), 'authenticated', 'authenticated',
                    $1, extensions.crypt($2, extensions.gen_salt('bf', 10)), now(),
                    '{"provider":"email","providers":["email"]}'::jsonb,
                    jsonb_build_object('id_usuario', $3, 'nombre', $4), now(), now(), '', '', '', '')
            RETURNING id, email)
          INSERT INTO auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
          SELECT gen_random_uuid(), id, id::text,
                 jsonb_build_object('sub', id::text, 'email', email, 'email_verified', true, 'phone_verified', false),
                 'email', now(), now(), now()
            FROM nuevo $q$
        USING v_correo, p_contrasena, v_id, p_nombres || ' ' || p_apellido;
    END IF;
    RAISE NOTICE 'Administrador creado: % (id %). Ya puede entrar a la pagina.', v_correo, v_id;
END $$;

-- ---------------------------------------------------------------------
-- 4. Seguridad: nadie de afuera toca las tablas directamente
--    (anon y authenticated son los roles de la API REST de Supabase)
-- ---------------------------------------------------------------------
DO $$
DECLARE
    v_rol text;
BEGIN
    FOREACH v_rol IN ARRAY ARRAY['anon', 'authenticated'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_rol) THEN
            EXECUTE format('REVOKE ALL ON SCHEMA tutormatch, etl, bronce, plata, oro FROM %I', v_rol);
            EXECUTE format('REVOKE ALL ON ALL TABLES IN SCHEMA tutormatch, etl, bronce, plata, oro FROM %I', v_rol);
        END IF;
    END LOOP;
END $$;


COMMIT;

-- Listo. Revisa: Table Editor (esquema tutormatch) e Integrations -> Cron.
-- Despues: CALL tutormatch.sp_crear_administrador(...) y los estudiantes se registran en la pagina.

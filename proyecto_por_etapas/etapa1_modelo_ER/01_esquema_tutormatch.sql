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

DROP SCHEMA IF EXISTS tutormatch CASCADE;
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

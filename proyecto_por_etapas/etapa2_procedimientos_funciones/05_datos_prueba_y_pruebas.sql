-- =====================================================================
-- TUTORMATCH - Script 05: DATOS DE PRUEBA Y PRUEBAS DE REGLAS DE NEGOCIO
-- Ejecutar sobre la base recien creada (scripts 01, 02, 03 y 04) con un
-- usuario SUPERUSUARIO (usa session_replication_role para sembrar sesiones
-- en el pasado). Es solo para pruebas: al final se revierte todo.
-- Cada linea "OK" confirma que la regla funciona; si una regla falla, el
-- script se detiene con "PRUEBA FALLIDA".
-- =====================================================================
SET search_path = tutormatch, public;
SET client_min_messages = notice;

-- Auxiliar: ejecuta una sentencia que DEBE ser rechazada por la base de datos
CREATE OR REPLACE FUNCTION t_falla(p_desc text, p_sql text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_rechazada boolean := false;
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        v_rechazada := true;
        RAISE NOTICE 'OK  rechazado  [%] -> %', p_desc, SQLERRM;
    END;
    IF NOT v_rechazada THEN RAISE EXCEPTION 'PRUEBA FALLIDA: % NO fue rechazado', p_desc; END IF;
END $$;

-- Auxiliar: compara un valor obtenido con el esperado
CREATE OR REPLACE FUNCTION t_igual(p_desc text, p_real anyelement, p_esperado anyelement) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF p_real IS DISTINCT FROM p_esperado THEN
        RAISE EXCEPTION 'PRUEBA FALLIDA: % -> esperado %, obtenido %', p_desc, p_esperado, p_real;
    END IF;
    RAISE NOTICE 'OK  correcto   [%] = %', p_desc, p_real;
END $$;

DO $prueba$
DECLARE
    v_fac smallint; v_car smallint; v_sis221 smallint; v_mat101 smallint; v_taller smallint; v_per smallint;
    v_aula1 smallint; v_aula2 smallint; v_aula3 smallint;
    v_admin integer; v_enc integer;
    v_ana integer; v_bruno integer; v_carla integer; v_diego integer; v_eva integer; v_fer integer;
    v_gabo integer; v_hugo integer;
    v_d_lun integer; v_d_mar integer; v_d_mie integer; v_d_jue integer; v_d_vie integer;
    v_sol integer; v_sol2 integer; v_sol3 integer; v_sol4 integer; v_sol5 integer; v_rep integer;
    v_lunes timestamp; v_ses_ind integer; v_ses_contra integer; v_ses_gru integer; v_ses_cancel integer;
    v_ses_pasada integer; v_ses_abandonada integer;
    v_canc integer; v_pen integer; v_dia_pasado timestamp; v_dia_pasado2 timestamp;
    v_dia smallint; v_dummy integer;
BEGIN
    -- ------------------------------------------------------------------
    -- DATOS BASE: carrera, materias (con Taller de Grado I) y periodo de prueba
    -- ------------------------------------------------------------------
    CALL sp_crear_facultad('Ciencias Exactas e Ingenieria', v_fac);
    CALL sp_crear_carrera('Ingenieria de Sistemas', v_fac, v_car);
    CALL sp_crear_materia('SIS-221', 'Base de Datos II', true, false, v_sis221);
    CALL sp_crear_materia('MAT-101', 'Calculo I', true, false, v_mat101);
    CALL sp_crear_materia('SIS-901', 'Taller de Grado I', false, true, v_taller);
    CALL sp_asignar_materia_plan(v_car, v_sis221, 5::smallint);
    CALL sp_asignar_materia_plan(v_car, v_mat101, 1::smallint);
    CALL sp_asignar_materia_plan(v_car, v_taller, 9::smallint);
    CALL sp_crear_periodo(EXTRACT(YEAR FROM now())::smallint, 3::smallint,
                          current_date - 60, current_date + 60, v_per);

    -- Personal UCB: un administrador y un encargado academico [C2]
    CALL sp_registrar_personal('ADM901','Marta','Rios','Lopez','marta.rios@ucb.edu.bo','70000000','hash',
                               'Administradora de TutorMatch', 'ADMINISTRADOR', v_admin);
    CALL sp_registrar_personal('ENC901','Luis','Vargas',NULL,'luis.vargas@ucb.edu.bo','70000001','hash',
                               'Encargado de Registros Academicos', 'ENCARGADO_ACADEMICO', v_enc);

    -- Aulas y sus horarios libres (como si vinieran del PDF del Centro de Computo) [C9]
    CALL sp_crear_aula(v_admin, 'A-101', 'Bloque A', 1::smallint, 30::smallint, 'AULA', v_aula1);
    CALL sp_crear_aula(v_admin, 'A-102', 'Bloque A', 1::smallint, 30::smallint, 'AULA', v_aula2);
    CALL sp_crear_aula(v_admin, 'LAB-1', 'Bloque A', 2::smallint, 2::smallint, 'LABORATORIO', v_aula3);
    PERFORM t_igual('un solo bloque creado para 3 aulas', (SELECT count(*) FROM edificio)::int, 1);
    FOR v_dia IN 1..6 LOOP
        CALL sp_registrar_horario_libre(v_admin, v_aula1, v_per, v_dia::smallint, '08:00', '20:00', v_dummy);
        CALL sp_registrar_horario_libre(v_admin, v_aula2, v_per, v_dia::smallint, '08:00', '20:00', v_dummy);
        CALL sp_registrar_horario_libre(v_admin, v_aula3, v_per, v_dia::smallint, '08:00', '20:00', v_dummy);
    END LOOP;
    PERFORM t_falla('horario libre superpuesto en la misma aula', format(
        $$CALL sp_registrar_horario_libre(%s, %s::smallint, %s::smallint, 1::smallint, '19:00', '21:00')$$, v_admin, v_aula1, v_per));

    CALL sp_registrar_estudiante('E001','Ana','Quispe',NULL,'ana@ucb.edu.bo',NULL,'hash',v_car,6::smallint,v_ana);
    CALL sp_registrar_estudiante('E002','Bruno','Mamani','Rojas','bruno@ucb.edu.bo',NULL,'hash',v_car,5::smallint,v_bruno);
    CALL sp_registrar_estudiante('E003','Carla','Flores',NULL,'carla@ucb.edu.bo',NULL,'hash',v_car,2::smallint,v_carla);
    CALL sp_registrar_estudiante('E004','Diego','Choque',NULL,'diego@ucb.edu.bo',NULL,'hash',v_car,2::smallint,v_diego);
    CALL sp_registrar_estudiante('E005','Eva','Salas',NULL,'eva@ucb.edu.bo',NULL,'hash',v_car,2::smallint,v_eva);
    CALL sp_registrar_estudiante('E006','Fer','Poma',NULL,'fer@ucb.edu.bo',NULL,'hash',v_car,2::smallint,v_fer);
    CALL sp_registrar_estudiante('E007','Gabo','Mendoza',NULL,'gabo@ucb.edu.bo',NULL,'hash',v_car,9::smallint,v_gabo);
    CALL sp_registrar_estudiante('E008','Hugo','Ticona',NULL,'hugo@ucb.edu.bo',NULL,'hash',v_car,10::smallint,v_hugo);

    -- ------------------------------------------------------------------
    -- ROLES (tabla ROL + intermedia USUARIO_ROL) [C2]
    -- ------------------------------------------------------------------
    PERFORM t_igual('estudiante recibe rol ESTUDIANTE', (SELECT roles FROM v_usuario_roles WHERE id_usuario = v_ana), ARRAY['ESTUDIANTE']::varchar[]);
    PERFORM t_igual('administrador recibe rol ADMINISTRADOR', (SELECT roles FROM v_usuario_roles WHERE id_usuario = v_admin), ARRAY['ADMINISTRADOR']::varchar[]);
    PERFORM t_igual('encargado recibe rol ENCARGADO_ACADEMICO', (SELECT roles FROM v_usuario_roles WHERE id_usuario = v_enc), ARRAY['ENCARGADO_ACADEMICO']::varchar[]);
    PERFORM t_falla('personal UCB no puede ser tambien estudiante',
        format($$INSERT INTO estudiante VALUES (%s, %s, 3, 100)$$, v_admin, v_car));
    PERFORM t_falla('correo fuera del dominio @ucb.edu.bo',
        format($$CALL sp_registrar_estudiante('E099','X','Y',NULL,'x@gmail.com',NULL,'h',%s::smallint,3::smallint)$$, v_car));
    PERFORM t_falla('semestre 11', format($$CALL sp_registrar_estudiante('E098','X','Y',NULL,'x2@ucb.edu.bo',NULL,'h',%s::smallint,11::smallint)$$, v_car));
    PERFORM t_falla('rol TUTOR sin perfil de tutor', format($$CALL sp_asignar_rol(%s, %s, 'TUTOR')$$, v_admin, v_carla));
    PERFORM t_falla('rol ADMINISTRADOR a un estudiante', format($$CALL sp_asignar_rol(%s, %s, 'ADMINISTRADOR')$$, v_admin, v_carla));
    PERFORM t_falla('un estudiante no puede ejecutar acciones de administrador',
        format($$CALL sp_cambiar_estado_usuario(%s, %s, 'INACTIVO')$$, v_ana, v_bruno));

    -- ------------------------------------------------------------------
    -- TUTORES: limites de semestre [C3] y habilitacion por el encargado [C2]
    -- ------------------------------------------------------------------
    PERFORM t_falla('tutor de 2do semestre (minimo 3)', format($$CALL sp_registrar_tutor(%s)$$, v_carla));
    PERFORM t_falla('tutor de 10mo semestre (maximo 9)', format($$CALL sp_registrar_tutor(%s)$$, v_hugo));
    CALL sp_registrar_tutor(v_ana, 'Me encanta SQL');
    CALL sp_registrar_tutor(v_bruno);
    PERFORM t_igual('tutor recibe rol TUTOR automaticamente', (SELECT 'TUTOR' = ANY(roles) FROM v_usuario_roles WHERE id_usuario = v_ana), true);

    PERFORM t_falla('el ADMINISTRADOR no carga notas (solo el encargado)',
        format($$CALL sp_cargar_historial(%s, %s, %s::smallint, %s::smallint, 90)$$, v_admin, v_ana, v_sis221, v_per));
    CALL sp_cargar_historial(v_enc, v_ana,   v_sis221, v_per, 88, v_dummy);
    CALL sp_cargar_historial(v_enc, v_bruno, v_sis221, v_per, 75, v_dummy);
    PERFORM t_falla('habilitarse con nota 75 (< 80)',
        format($$CALL sp_solicitar_habilitacion(%s, %s::smallint)$$, v_bruno, v_sis221));
    CALL sp_solicitar_habilitacion(v_ana, v_sis221);
    PERFORM t_igual('habilitacion nace PENDIENTE', (SELECT estado_validacion::text FROM tutor_materia WHERE id_tutor = v_ana), 'PENDIENTE');
    PERFORM t_falla('el ADMINISTRADOR no valida tutores (solo el encargado)',
        format($$CALL sp_validar_habilitacion(%s, %s, %s::smallint, true)$$, v_admin, v_ana, v_sis221));
    CALL sp_validar_habilitacion(v_enc, v_ana, v_sis221, true, 'Nota verificada en kardex');
    PERFORM t_igual('habilitacion aprobada por el encargado', (SELECT estado_validacion::text FROM tutor_materia WHERE id_tutor = v_ana), 'APROBADO');

    -- ------------------------------------------------------------------
    -- HORARIOS LIBRES DEL TUTOR Y BUSQUEDA [C10]
    -- ------------------------------------------------------------------
    CALL sp_publicar_disponibilidad(v_ana, 1::smallint, '09:00', '12:00', v_d_lun);
    CALL sp_publicar_disponibilidad(v_ana, 2::smallint, '09:00', '12:00', v_d_mar);
    CALL sp_publicar_disponibilidad(v_ana, 3::smallint, '09:00', '12:00', v_d_mie);
    CALL sp_publicar_disponibilidad(v_ana, 4::smallint, '09:00', '12:00', v_d_jue);
    CALL sp_publicar_disponibilidad(v_ana, 5::smallint, '09:00', '12:00', v_d_vie);
    PERFORM t_falla('horarios del tutor superpuestos',
        format($$CALL sp_publicar_disponibilidad(%s, 1::smallint, '11:00', '13:00')$$, v_ana));
    PERFORM t_falla('horario fuera de 07:00-21:00',
        format($$CALL sp_publicar_disponibilidad(%s, 6::smallint, '06:00', '08:00')$$, v_ana));
    PERFORM t_falla('horario en domingo',
        format($$CALL sp_publicar_disponibilidad(%s, 7::smallint, '10:00', '12:00')$$, v_ana));
    PERFORM t_falla('un estudiante que no es tutor no publica horarios',
        format($$CALL sp_publicar_disponibilidad(%s, 1::smallint, '10:00', '12:00')$$, v_carla));
    PERFORM t_igual('Diego ve los 5 horarios libres de Ana', (SELECT count(*) FROM fn_buscar_tutores(v_diego, v_sis221) WHERE id_tutor = v_ana)::int, 5);
    PERFORM t_igual('Ana no se ve a si misma', (SELECT count(*) FROM fn_buscar_tutores(v_ana, v_sis221))::int, 0);
    PERFORM t_igual('Gabo (9no, Taller de Grado) no recibe sugerencias', (SELECT count(*) FROM fn_buscar_tutores(v_gabo, v_sis221))::int, 0);

    -- ------------------------------------------------------------------
    -- SOLICITUDES: el estudiante elige un horario del tutor
    -- ------------------------------------------------------------------
    v_lunes := date_trunc('week', now() + interval '8 days') + interval '10 hours';   -- lunes 10:00

    PERFORM t_falla('solicitarse tutoria a si mismo', format(
        $$CALL sp_crear_solicitud(%s, %s, %s::smallint, %L, 60::smallint, 'INDIVIDUAL', 'x')$$, v_ana, v_d_lun, v_sis221, v_lunes));
    PERFORM t_falla('Gabo en Taller de Grado no puede solicitar tutoria', format(
        $$CALL sp_crear_solicitud(%s, %s, %s::smallint, %L, 60::smallint, 'INDIVIDUAL', 'x')$$, v_gabo, v_d_lun, v_sis221, v_lunes));
    PERFORM t_falla('fecha fuera del horario elegido (lunes 12:00, el bloque termina 12:00)', format(
        $$CALL sp_crear_solicitud(%s, %s, %s::smallint, %L, 60::smallint, 'INDIVIDUAL', 'x')$$, v_diego, v_d_lun, v_sis221, v_lunes + interval '2 hours'));
    PERFORM t_falla('fecha de martes con horario de lunes', format(
        $$CALL sp_crear_solicitud(%s, %s, %s::smallint, %L, 60::smallint, 'INDIVIDUAL', 'x')$$, v_diego, v_d_lun, v_sis221, v_lunes + interval '1 day'));
    PERFORM t_falla('solicitud con mas de 30 dias de anticipacion', format(
        $$CALL sp_crear_solicitud(%s, %s, %s::smallint, %L, 60::smallint, 'INDIVIDUAL', 'x')$$, v_diego, v_d_lun, v_sis221, v_lunes + interval '35 days'));
    PERFORM t_falla('duracion de 45 minutos (no multiplo de 30)', format(
        $$CALL sp_crear_solicitud(%s, %s, %s::smallint, %L, 45::smallint, 'INDIVIDUAL', 'x')$$, v_diego, v_d_lun, v_sis221, v_lunes));

    CALL sp_crear_solicitud(v_diego, v_d_lun, v_sis221, v_lunes, 60::smallint, 'INDIVIDUAL', 'Consultas con JOIN', v_sol);
    CALL sp_crear_solicitud(v_diego, v_d_mar, v_sis221, v_lunes + interval '1 day', 60::smallint, 'INDIVIDUAL', 'Indices', v_sol2);
    CALL sp_crear_solicitud(v_diego, v_d_mie, v_sis221, v_lunes + interval '2 days', 60::smallint, 'INDIVIDUAL', 'Triggers', v_sol3);
    PERFORM t_falla('cuarta solicitud abierta (maximo 3)', format(
        $$CALL sp_crear_solicitud(%s, %s, %s::smallint, %L, 60::smallint, 'INDIVIDUAL', 'Vistas')$$, v_diego, v_d_jue, v_sis221, v_lunes + interval '3 days'));
    CALL sp_cancelar_solicitud(v_sol3, v_diego);
    PERFORM t_igual('solicitud cancelada', (SELECT estado::text FROM solicitud_tutoria WHERE id_solicitud = v_sol3), 'CANCELADA');
    PERFORM t_falla('una solicitud cancelada no puede reabrirse',
        format($$UPDATE solicitud_tutoria SET estado = 'PENDIENTE' WHERE id_solicitud = %s$$, v_sol3));

    -- rechazo y aceptacion
    CALL sp_responder_solicitud(v_sol2, v_ana, false, NULL, NULL, 'Tengo examen ese dia');
    PERFORM t_igual('solicitud rechazada', (SELECT estado::text FROM solicitud_tutoria WHERE id_solicitud = v_sol2), 'RECHAZADA');

    CALL sp_habilitar_aula(v_admin, v_aula2, false);
    PERFORM t_falla('aceptar en aula deshabilitada', format(
        $$CALL sp_responder_solicitud(%s, %s, true, %s::smallint)$$, v_sol, v_ana, v_aula2));
    CALL sp_habilitar_aula(v_admin, v_aula2, true);
    CALL sp_responder_solicitud(v_sol, v_ana, true, v_aula1);
    PERFORM t_igual('solicitud aceptada', (SELECT estado::text FROM solicitud_tutoria WHERE id_solicitud = v_sol), 'ACEPTADA');
    SELECT id_sesion INTO v_ses_ind FROM inscripcion_sesion WHERE id_solicitud = v_sol;
    PERFORM t_igual('aceptar crea sesion + inscripcion (cupo 1)', (SELECT cupo_maximo FROM sesion WHERE id_sesion = v_ses_ind)::int, 1);
    PERFORM t_falla('aceptar dos veces la misma solicitud',
        format($$CALL sp_responder_solicitud(%s, %s, true, %s::smallint)$$, v_sol, v_ana, v_aula1));

    -- ------------------------------------------------------------------
    -- CONTRAPROPUESTA: el tutor propone otro horario [C6]
    -- ------------------------------------------------------------------
    CALL sp_crear_solicitud(v_diego, v_d_jue, v_sis221, v_lunes + interval '3 days', 60::smallint, 'INDIVIDUAL', 'Vistas', v_sol4);
    CALL sp_proponer_otro_horario(v_sol4, v_ana, v_lunes + interval '4 days' + interval '5 hours');   -- viernes 15:00
    PERFORM t_igual('solicitud en CONTRAPROPUESTA', (SELECT estado::text FROM solicitud_tutoria WHERE id_solicitud = v_sol4), 'CONTRAPROPUESTA');
    CALL sp_responder_contrapropuesta(v_sol4, v_diego, true);
    PERFORM t_igual('el estudiante acepta el nuevo horario', (SELECT estado::text FROM solicitud_tutoria WHERE id_solicitud = v_sol4), 'ACEPTADA');
    SELECT id_sesion INTO v_ses_contra FROM inscripcion_sesion WHERE id_solicitud = v_sol4;
    PERFORM t_igual('la sesion se crea en el horario propuesto por el tutor',
        (SELECT fecha_hora_inicio FROM sesion WHERE id_sesion = v_ses_contra), v_lunes + interval '4 days' + interval '5 hours');
    PERFORM t_igual('el sistema asigno un aula libre (LAB-1, la mas pequena que alcanza)',
        (SELECT a.codigo::text FROM sesion s JOIN aula a ON a.id_aula = s.id_aula WHERE s.id_sesion = v_ses_contra), 'LAB-1');
    CALL sp_crear_solicitud(v_diego, v_d_jue, v_sis221, v_lunes + interval '3 days', 60::smallint, 'INDIVIDUAL', 'Repaso', v_sol5);
    PERFORM t_falla('contrapropuesta en el pasado', format(
        $$CALL sp_proponer_otro_horario(%s, %s, %L)$$, v_sol5, v_ana, (date_trunc('week', now()) - interval '7 days' + interval '10 hours')::timestamp));
    CALL sp_cancelar_solicitud(v_sol5, v_diego);

    -- ------------------------------------------------------------------
    -- SESIONES: aulas libres [C9], choques, cupos, carga horaria [C7]
    -- ------------------------------------------------------------------
    PERFORM t_falla('aula ocupada en ese horario (EXCLUDE)', format(
        $$CALL sp_crear_sesion_grupal(%s, %s::smallint, %s::smallint, %L, 60::smallint, 5::smallint, 'Choque')$$,
        v_ana, v_sis221, v_aula1, v_lunes + interval '30 minutes'));
    PERFORM t_falla('tutor con dos sesiones que se cruzan (EXCLUDE)', format(
        $$CALL sp_crear_sesion_grupal(%s, %s::smallint, %s::smallint, %L, 60::smallint, 5::smallint, 'Choque')$$,
        v_ana, v_sis221, v_aula2, v_lunes + interval '30 minutes'));
    PERFORM t_falla('sesion el domingo', format(
        $$CALL sp_crear_sesion_grupal(%s, %s::smallint, %s::smallint, %L, 60::smallint, 5::smallint, 'Domingo')$$,
        v_ana, v_sis221, v_aula1, v_lunes + interval '6 days'));
    PERFORM t_falla('aula fuera de su horario libre (miercoles 07:00, libre desde 08:00)', format(
        $$CALL sp_crear_sesion_grupal(%s, %s::smallint, %s::smallint, %L, 60::smallint, 5::smallint, 'Temprano')$$,
        v_ana, v_sis221, v_aula1, v_lunes + interval '2 days' - interval '3 hours'));
    PERFORM t_falla('grupal con cupo 1', format(
        $$CALL sp_crear_sesion_grupal(%s, %s::smallint, %s::smallint, %L, 60::smallint, 1::smallint, 'x')$$,
        v_ana, v_sis221, v_aula1, v_lunes + interval '2 days'));
    PERFORM t_falla('cupo mayor a la capacidad del aula (laboratorio de 2)', format(
        $$CALL sp_crear_sesion_grupal(%s, %s::smallint, %s::smallint, %L, 60::smallint, 5::smallint, 'x')$$,
        v_ana, v_sis221, v_aula3, v_lunes + interval '2 days'));

    CALL sp_crear_sesion_grupal(v_ana, v_sis221, v_aula2, v_lunes + interval '2 days', 60::smallint, 2::smallint, 'Repaso grupal', v_ses_gru);
    PERFORM t_igual('A-102 ya no aparece libre a esa hora', (SELECT count(*) FROM fn_aulas_libres(v_lunes + interval '2 days', 60::smallint) WHERE codigo = 'A-102')::int, 0);
    PERFORM t_igual('A-101 si aparece libre a esa hora', (SELECT count(*) FROM fn_aulas_libres(v_lunes + interval '2 days', 60::smallint) WHERE codigo = 'A-101')::int, 1);

    -- limite semanal: Ana ya tiene 3 h esa semana (lun, mie, vie); con limite 3 h no puede abrir otra
    UPDATE parametro SET valor = 3 WHERE clave = 'MAX_HORAS_SEMANA_TUTOR';
    PERFORM t_falla('tutor supera su limite de horas semanales', format(
        $$CALL sp_crear_sesion_grupal(%s, %s::smallint, NULL, %L, 60::smallint, 3::smallint, 'Extra')$$,
        v_ana, v_sis221, v_lunes + interval '3 days' + interval '4 hours'));
    UPDATE parametro SET valor = 10 WHERE clave = 'MAX_HORAS_SEMANA_TUTOR';

    PERFORM t_falla('Gabo en Taller de Grado no puede inscribirse', format($$CALL sp_inscribir_estudiante(%s, %s)$$, v_ses_gru, v_gabo));
    CALL sp_inscribir_estudiante(v_ses_gru, v_diego);
    PERFORM t_falla('inscribirse dos veces en la misma sesion', format($$CALL sp_inscribir_estudiante(%s, %s)$$, v_ses_gru, v_diego));
    PERFORM t_falla('el tutor se inscribe en su propia sesion', format($$CALL sp_inscribir_estudiante(%s, %s)$$, v_ses_gru, v_ana));
    CALL sp_inscribir_estudiante(v_ses_gru, v_eva);
    PERFORM t_falla('sesion con cupo lleno', format($$CALL sp_inscribir_estudiante(%s, %s)$$, v_ses_gru, v_fer));

    -- conflicto de intereses
    CALL sp_registrar_conflicto(v_admin, v_fer, v_ana, 'FAMILIAR', 'Hermanos');
    PERFORM t_falla('solicitud con conflicto de intereses', format(
        $$CALL sp_crear_solicitud(%s, %s, %s::smallint, %L, 60::smallint, 'INDIVIDUAL', 'x')$$, v_fer, v_d_lun, v_sis221, v_lunes));
    PERFORM t_igual('tutor con conflicto no aparece en la busqueda', (SELECT count(*) FROM fn_buscar_tutores(v_fer, v_sis221))::int, 0);

    -- ------------------------------------------------------------------
    -- CANCELACIONES Y PENALIZACIONES [C4]
    -- ------------------------------------------------------------------
    -- Eva cancela con 1 hora de anticipacion: CANCELACION_TARDIA (gravedad 2 = 10 puntos)
    INSERT INTO cancelacion (id_sesion, id_usuario, fecha_hora, motivo, justificacion)
    VALUES (v_ses_gru, v_eva, (v_lunes + interval '2 days') - interval '1 hour', 'Me enferme', 'MEDICA')
    RETURNING id_cancelacion INTO v_canc;
    PERFORM t_igual('cancelar con < 2 h genera penalizacion CANCELACION_TARDIA',
        (SELECT codigo::text FROM v_penalizacion_detalle WHERE id_estudiante = v_eva AND estado = 'VIGENTE'), 'CANCELACION_TARDIA');
    PERFORM t_igual('indice de Eva baja a 90', (SELECT indice_confiabilidad FROM estudiante WHERE id_estudiante = v_eva), 90.00);
    CALL sp_resolver_justificacion(v_admin, v_canc, true);
    PERFORM t_igual('justificacion aprobada: penalizacion ANULADA',
        (SELECT estado::text FROM penalizacion WHERE id_cancelacion = v_canc), 'ANULADA');
    PERFORM t_igual('justificacion aprobada devuelve los puntos', (SELECT indice_confiabilidad FROM estudiante WHERE id_estudiante = v_eva), 100.00);
    PERFORM t_igual('inscripcion de Eva quedo CANCELADO', (SELECT estado::text FROM inscripcion_sesion WHERE id_sesion = v_ses_gru AND id_estudiante = v_eva), 'CANCELADO');
    PERFORM t_falla('inscribirse con conflicto de intereses', format($$CALL sp_inscribir_estudiante(%s, %s)$$, v_ses_gru, v_fer));
    CALL sp_inscribir_estudiante(v_ses_gru, v_carla);

    -- el tutor cancela con dias de anticipacion: sin penalizacion, cascada
    CALL sp_crear_sesion_grupal(v_ana, v_sis221, v_aula2, v_lunes + interval '3 days' + interval '4 hours', 60::smallint, 3::smallint, 'Sesion a cancelar', v_ses_cancel);
    CALL sp_inscribir_estudiante(v_ses_cancel, v_eva);
    CALL sp_registrar_cancelacion(v_ses_cancel, v_ana, 'Imprevisto academico', 'NINGUNA', v_dummy);
    PERFORM t_igual('sesion cancelada por el tutor', (SELECT estado::text FROM sesion WHERE id_sesion = v_ses_cancel), 'CANCELADA');
    PERFORM t_igual('inscripciones pasan a CANCELADO', (SELECT estado::text FROM inscripcion_sesion WHERE id_sesion = v_ses_cancel), 'CANCELADO');
    PERFORM t_igual('cancelar con anticipacion no penaliza', (SELECT count(*) FROM penalizacion WHERE id_estudiante = v_ana)::int, 0);
    PERFORM t_falla('cancelar una sesion ya cancelada', format($$CALL sp_registrar_cancelacion(%s, %s, 'otra vez')$$, v_ses_cancel, v_ana));

    -- suspension automatica: Fer acumula 20 + 20 + 5 = 45 puntos -> indice 55 < 60
    CALL sp_aplicar_penalizacion(v_admin, v_fer, 'INASISTENCIA_ESTUDIANTE', NULL, 'Prueba 1', v_dummy);
    CALL sp_aplicar_penalizacion(v_admin, v_fer, 'INASISTENCIA_ESTUDIANTE', NULL, 'Prueba 2', v_pen);
    CALL sp_aplicar_penalizacion(v_admin, v_fer, 'LLEGADA_TARDE', NULL, 'Llego 20 min tarde', v_dummy);
    PERFORM t_igual('indice de Fer = 100 - 45', (SELECT indice_confiabilidad FROM estudiante WHERE id_estudiante = v_fer), 55.00);
    PERFORM t_igual('indice < 60 -> usuario SUSPENDIDO', (SELECT estado::text FROM usuario WHERE id_usuario = v_fer), 'SUSPENDIDO');
    PERFORM t_falla('usuario suspendido no puede inscribirse', format($$CALL sp_inscribir_estudiante(%s, %s)$$, v_ses_ind, v_fer));
    CALL sp_reactivar_usuario(v_admin, v_fer, 'Compromiso firmado');
    PERFORM t_igual('reactivado por el administrador', (SELECT estado::text FROM usuario WHERE id_usuario = v_fer), 'ACTIVO');
    CALL sp_aplicar_penalizacion(v_admin, v_fer, 'LLEGADA_TARDE', NULL, 'Reincide', v_dummy);
    PERFORM t_igual('si reincide estando bajo 60, se suspende otra vez', (SELECT estado::text FROM usuario WHERE id_usuario = v_fer), 'SUSPENDIDO');
    CALL sp_anular_penalizacion(v_admin, v_pen, 'Error de registro');
    PERFORM t_igual('anular una penalizacion devuelve sus 20 puntos', (SELECT indice_confiabilidad FROM estudiante WHERE id_estudiante = v_fer), 70.00);
    PERFORM t_falla('anular dos veces', format($$CALL sp_anular_penalizacion(%s, %s, 'x')$$, v_admin, v_pen));
    PERFORM t_falla('borrar una penalizacion', format($$DELETE FROM penalizacion WHERE id_penalizacion = %s$$, v_pen));

    -- ------------------------------------------------------------------
    -- SESION REALIZADA, ASISTENCIA Y VALORACION POR CRITERIOS [C5]
    -- (sesiones en el pasado: se siembran sin triggers solo para la prueba)
    -- ------------------------------------------------------------------
    v_dia_pasado := date_trunc('day', now()) - interval '1 day';
    IF EXTRACT(ISODOW FROM v_dia_pasado) = 7 THEN v_dia_pasado := v_dia_pasado - interval '1 day'; END IF;
    v_dia_pasado2 := v_dia_pasado - interval '1 day';
    IF EXTRACT(ISODOW FROM v_dia_pasado2) = 7 THEN v_dia_pasado2 := v_dia_pasado2 - interval '1 day'; END IF;
    v_dia_pasado  := v_dia_pasado  + interval '10 hours';
    v_dia_pasado2 := v_dia_pasado2 + interval '10 hours';

    SET LOCAL session_replication_role = replica;
    INSERT INTO sesion (id_tutor, id_materia, id_aula, fecha_hora_inicio, duracion_min, tipo, cupo_maximo, tema)
    VALUES (v_ana, v_sis221, v_aula1, v_dia_pasado, 120, 'GRUPAL', 4, 'Sesion pasada') RETURNING id_sesion INTO v_ses_pasada;
    INSERT INTO inscripcion_sesion (id_sesion, id_estudiante) VALUES (v_ses_pasada, v_diego), (v_ses_pasada, v_eva), (v_ses_pasada, v_carla);
    INSERT INTO sesion (id_tutor, id_materia, id_aula, fecha_hora_inicio, duracion_min, tipo, cupo_maximo, tema)
    VALUES (v_ana, v_sis221, v_aula2, v_dia_pasado2, 60, 'INDIVIDUAL', 1, 'Sesion abandonada') RETURNING id_sesion INTO v_ses_abandonada;
    INSERT INTO inscripcion_sesion (id_sesion, id_estudiante) VALUES (v_ses_abandonada, v_diego);
    SET LOCAL session_replication_role = origin;

    CALL sp_marcar_asistencia(v_ses_pasada, v_ana, v_diego, true);
    CALL sp_marcar_asistencia(v_ses_pasada, v_ana, v_eva, true);
    CALL sp_marcar_asistencia(v_ses_pasada, v_ana, v_carla, false);
    PERFORM t_igual('no asistir sin cancelar: INASISTENCIA_ESTUDIANTE (gravedad 4 = 20 pts)', (SELECT indice_confiabilidad FROM estudiante WHERE id_estudiante = v_carla), 80.00);
    PERFORM t_falla('valorar antes de que la sesion este REALIZADA', format($$CALL sp_valorar_sesion(%s, %s, 5::smallint, 5::smallint, 5::smallint)$$, v_ses_pasada, v_diego));
    CALL sp_finalizar_sesion(v_ses_pasada, v_ana);
    PERFORM t_igual('REALIZADA suma 2 horas al tutor', (SELECT total_horas_dictadas FROM tutor WHERE id_tutor = v_ana), 2.00);
    PERFORM t_falla('una sesion REALIZADA no cambia de estado', format($$UPDATE sesion SET estado = 'CANCELADA' WHERE id_sesion = %s$$, v_ses_pasada));
    PERFORM t_falla('valoracion de quien NO asistio', format($$CALL sp_valorar_sesion(%s, %s, 5::smallint, 5::smallint, 5::smallint)$$, v_ses_pasada, v_carla));
    PERFORM t_falla('criterio con nota 6', format($$CALL sp_valorar_sesion(%s, %s, 6::smallint, 5::smallint, 5::smallint)$$, v_ses_pasada, v_diego));
    CALL sp_valorar_sesion(v_ses_pasada, v_diego, 5::smallint, 5::smallint, 5::smallint, 'Excelente');
    CALL sp_valorar_sesion(v_ses_pasada, v_eva,   4::smallint, 4::smallint, 5::smallint);
    PERFORM t_igual('puntuacion = promedio de los 3 criterios (4,4,5)', (SELECT puntuacion FROM valoracion WHERE id_sesion = v_ses_pasada AND id_estudiante = v_eva), 4.33);
    PERFORM t_falla('valorar dos veces', format($$CALL sp_valorar_sesion(%s, %s, 3::smallint, 3::smallint, 3::smallint)$$, v_ses_pasada, v_diego));
    PERFORM t_igual('calificacion de Ana EN BASE DE DATOS II = 4.67',
        (SELECT calificacion_promedio FROM tutor_materia WHERE id_tutor = v_ana AND id_materia = v_sis221), 4.67);

    -- el tutor no se presento y nadie cerro la sesion: el proceso la marca NO_REALIZADA
    CALL sp_cerrar_sesiones_vencidas();
    PERFORM t_igual('sesion abandonada -> NO_REALIZADA', (SELECT estado::text FROM sesion WHERE id_sesion = v_ses_abandonada), 'NO_REALIZADA');
    PERFORM t_igual('tutor que no se presento: INASISTENCIA_TUTOR (gravedad 5 = 25 pts)', (SELECT indice_confiabilidad FROM estudiante WHERE id_estudiante = v_ana), 75.00);

    -- ------------------------------------------------------------------
    -- REPORTES, BORRADO FISICO Y BITACORA [C8]
    -- ------------------------------------------------------------------
    PERFORM t_falla('reportarse a si mismo', format($$CALL sp_crear_reporte(%s, %s, NULL, 'OTRO', 'x')$$, v_diego, v_diego));
    CALL sp_crear_reporte(v_diego, v_ana, v_ses_pasada, 'CONDUCTA', 'Trato inadecuado', v_rep);
    PERFORM t_falla('resolver reporte sin texto de resolucion', format($$CALL sp_resolver_reporte(%s, %s, 'RESUELTO')$$, v_admin, v_rep));
    CALL sp_resolver_reporte(v_admin, v_rep, 'RESUELTO', 'Se confirmo con testigos', true);
    PERFORM t_igual('reporte resuelto', (SELECT estado::text FROM reporte WHERE id_reporte = v_rep), 'RESUELTO');
    PERFORM t_igual('conducta confirmada: CONDUCTA_INAPROPIADA (gravedad 3 = 15 pts)', (SELECT indice_confiabilidad FROM estudiante WHERE id_estudiante = v_ana), 60.00);
    PERFORM t_falla('borrar un usuario', format($$DELETE FROM usuario WHERE id_usuario = %s$$, v_diego));
    PERFORM t_falla('borrar una sesion', format($$DELETE FROM sesion WHERE id_sesion = %s$$, v_ses_gru));
    PERFORM t_falla('modificar la bitacora', $$UPDATE bitacora_admin SET accion = 'X'$$);

    PERFORM t_igual('bitacora registra las acciones del personal',
        (SELECT count(*) > 20 FROM bitacora_admin), true);
    PERFORM t_igual('la nota cargada queda en bitacora a nombre del encargado',
        (SELECT count(*) FROM bitacora_admin WHERE accion = 'CARGAR_NOTA' AND id_administrador = v_enc)::int, 2);
    PERFORM t_igual('panel del administrador: 1 usuario suspendido',
        (SELECT cantidad FROM fn_panel_administrador(v_admin) WHERE tarea LIKE 'Usuarios suspendidos%')::int, 1);
    PERFORM t_falla('un estudiante no ve el panel del administrador', format($$SELECT * FROM fn_panel_administrador(%s)$$, v_diego));

    -- todas las vistas y consultas deben ejecutarse sin error
    PERFORM count(*) FROM v_tutores_habilitados;
    PERFORM count(*) FROM v_habilitaciones_pendientes;
    PERFORM count(*) FROM v_horarios_aulas_libres;
    PERFORM count(*) FROM v_disponibilidad_tutores;
    PERFORM count(*) FROM v_sesion_detalle;
    PERFORM count(*) FROM v_cancelacion_detalle;
    PERFORM count(*) FROM v_penalizacion_detalle;
    PERFORM count(*) FROM v_carga_semanal_tutor;
    PERFORM count(*) FROM v_creditos_tutor;
    PERFORM count(*) FROM v_reportes_abiertos;
    PERFORM count(*) FROM v_bitacora_admin;
    PERFORM count(*) FROM v_usuarios_en_riesgo;
    PERFORM count(*) FROM fn_agenda_usuario(v_ana, (now() - interval '30 days')::timestamp);
    PERFORM count(*) FROM fn_materias_pendientes(v_diego);
    CALL sp_expirar_solicitudes();
    RAISE NOTICE '=== TODAS LAS PRUEBAS PASARON ===';

    -- Deshace todos los datos de prueba (quitar la linea siguiente para conservarlos)
    RAISE EXCEPTION 'FIN: prueba completada, se revierten los datos de prueba' USING ERRCODE = 'P0001';
END
$prueba$;

DROP FUNCTION IF EXISTS t_falla(text, text);
DROP FUNCTION IF EXISTS t_igual(text, anyelement, anyelement);

-- =====================================================================
-- TUTORMATCH - Script 08: DEMOSTRACION DEL CONTROL DE CALIDAD (capa plata)
-- Ejecutar despues del 07. Al final DESHACE todo (ROLLBACK): no ensucia el DW.
--
-- El sistema transaccional no deja guardar datos malos (CHECK y triggers),
-- pero el DW tambien puede recibir datos de otras fuentes (por ejemplo, una
-- planilla o MongoDB). Por eso la capa plata valida todo otra vez.
-- Aqui se "meten" registros con errores directo en el bronce para ver
-- que plata los detecta, los descarta o los corrige, y deja el motivo.
-- =====================================================================
BEGIN;

-- 1) Correo que no es de la UCB
INSERT INTO bronce.usuario (id_usuario, codigo_universitario, nombres, apellido_paterno, apellido_materno,
                            correo_institucional, telefono, estado, fecha_registro, fecha_carga, fuente)
VALUES (9001, '99001', 'carlos', 'perez', NULL, 'carlos.perez@gmail.com', '71234567', 'ACTIVO', now(), now(), 'PLANILLA');
INSERT INTO bronce.estudiante (id_estudiante, id_carrera, semestre_actual, indice_confiabilidad, fecha_carga, fuente)
VALUES (9001, (SELECT min(id_carrera) FROM bronce.carrera), 3, 100, now(), 'PLANILLA');

-- 2) Semestre fuera de rango (1 a 10)
INSERT INTO bronce.usuario (id_usuario, codigo_universitario, nombres, apellido_paterno, apellido_materno,
                            correo_institucional, telefono, estado, fecha_registro, fecha_carga, fuente)
VALUES (9002, '99002', 'maria', 'lopez', NULL, 'maria.lopez@ucb.edu.bo', '72345678', 'ACTIVO', now(), now(), 'PLANILLA');
INSERT INTO bronce.estudiante (id_estudiante, id_carrera, semestre_actual, indice_confiabilidad, fecha_carga, fuente)
VALUES (9002, (SELECT min(id_carrera) FROM bronce.carrera), 12, 100, now(), 'PLANILLA');

-- 3) Telefono con letras (se corrige: queda vacio) y nombre mal escrito (se estandariza)
INSERT INTO bronce.usuario (id_usuario, codigo_universitario, nombres, apellido_paterno, apellido_materno,
                            correo_institucional, telefono, estado, fecha_registro, fecha_carga, fuente)
VALUES (9003, '99003', '  jUAN   carlos ', 'MAMANI', 'quispe', '  Juan.Mamani@UCB.edu.bo ', '754255P0', 'ACTIVO', now(), now(), 'PLANILLA');
INSERT INTO bronce.estudiante (id_estudiante, id_carrera, semestre_actual, indice_confiabilidad, fecha_carga, fuente)
VALUES (9003, (SELECT min(id_carrera) FROM bronce.carrera), 2, 100, now(), 'PLANILLA');

-- 4) Valoracion con un criterio fuera de 1 a 5
INSERT INTO bronce.valoracion (id_sesion, id_estudiante, dominio_tema, claridad, puntualidad, puntuacion,
                               comentario, fecha, fecha_carga, fuente)
SELECT id_sesion, 9003, 5, 7, 4, 5.33, 'dato de prueba', now(), now(), 'PLANILLA'
  FROM bronce.sesion WHERE estado = 'REALIZADA' ORDER BY id_sesion LIMIT 1;

-- Se vuelve a ejecutar solo la limpieza (plata) y el modelo (oro)
CALL plata.sp_cargar_plata(0);
CALL oro.sp_cargar_oro(0);

-- Que se rechazo o corrigio, y por que
SELECT tabla, id_registro, regla, valor, accion FROM plata.rechazo ORDER BY id_rechazo;

-- El estudiante 9003 si entro, pero limpio: nombre estandarizado, correo en
-- minusculas y sin el telefono invalido
SELECT id_estudiante, nombre_completo, correo, telefono FROM plata.estudiante WHERE id_estudiante >= 9001;

ROLLBACK;   -- el DW vuelve a quedar como estaba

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

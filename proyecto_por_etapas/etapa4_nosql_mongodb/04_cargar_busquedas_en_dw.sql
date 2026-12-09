-- =====================================================================
-- TUTORMATCH - Etapa 4: LLEVAR LAS BUSQUEDAS DE MONGODB AL DATAWAREHOUSE
-- 1) Exportar desde MongoDB (en la terminal, no en mongosh):
--      mongoexport --db=tutormatch --collection=busquedas --out=busquedas_export.json
-- 2) Ejecutar este script con psql desde la carpeta donde esta el archivo:
--      psql -d tutormatch -f 04_cargar_busquedas_en_dw.sql
--    (en pgAdmin: clic derecho en bronce.mongo_busqueda > Import/Export,
--     formato text, columna "documento")
-- Cada linea del archivo es un documento JSON: se guarda tal cual (jsonb)
-- en el bronce. La capa plata lee sus campos y los valida.
-- =====================================================================
TRUNCATE bronce.mongo_busqueda;

-- QUOTE y DELIMITER son caracteres que no aparecen en el JSON: asi cada linea entra completa
\copy bronce.mongo_busqueda (documento) FROM 'busquedas_export.json' WITH (FORMAT csv, QUOTE e'\x01', DELIMITER e'\x02')

CALL etl.sp_ejecutar_etl();

SELECT capa, tabla, filas FROM etl.v_ultima_carga WHERE tabla LIKE '%busqueda%';

-- Materias donde los estudiantes buscan y no encuentran tutor
SELECT * FROM oro.v_pbi_demanda_insatisfecha ORDER BY busquedas_sin_tutor DESC;

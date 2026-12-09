# TutorMatch – Etapa 3: Datawarehouse – Registro de cambios

## Orden de ejecución (todo en la misma base `tutormatch`)

| # | Script | Qué hace |
|---|---|---|
| 1 | `../etapa1_modelo_ER/01_esquema_tutormatch.sql` | Tablas del sistema |
| 2 | `../etapa2_procedimientos_funciones/02_funciones_triggers.sql` | Funciones y triggers |
| 3 | `../etapa2_procedimientos_funciones/03_procedimientos.sql` | Procedimientos |
| 4 | `../etapa2_procedimientos_funciones/04_vistas_y_consultas.sql` | Vistas y consultas |
| 5 | `../etapa1_modelo_ER/01b_datos_ejemplo_bloque_c.sql` | Periodo 2026-2, administradora, Bloque C (C9, C10, C11) |
| 6 | `06_datos_historicos.sql` | 4 semestres de uso (2025-1 a 2026-2) |
| 7 | `07_dw_medallon.sql` | Crea el DW (bronce, plata, oro) y hace la primera carga |
| 8 | `08_demo_control_calidad.sql` | (opcional) Muestra cómo plata detecta datos con errores. Al final deshace todo. |

Para volver a cargar el DW después de cambios en el sistema:

```sql
CALL etl.sp_ejecutar_etl();
SELECT * FROM etl.v_ultima_carga;
```

> El script `05` (100 pruebas) se sigue corriendo **aparte**, sobre una base vacía.
> Probado: los 8 scripts corren sin errores en PostgreSQL 16, y las 100 pruebas siguen pasando.

---

## Qué cambió respecto a la pre-defensa

| Código | Antes | Ahora |
|---|---|---|
| D1 | "Tutores mejor valorados": **un promedio por tutor** | `fact_valoracion` con los **3 criterios**; vista `v_pbi_calificacion_tutor_materia`: calificación **por tutor y por materia**, con su puesto dentro de cada materia (mínimo 3 valoraciones) |
| D2 | Gráficas con "datos de ejemplo" dibujados | Todo sale de la base: 11 vistas `oro.v_pbi_*` y datos históricos generados con las reglas del sistema |
| D3 | El bronce copiaba el modelo viejo (`id_admin_validador`, sin penalizaciones) | El bronce copia las 22 tablas del modelo corregido (sin pagos, con penalizaciones, criterios, horarios libres, contrapropuestas) |
| D4 | `plata_usuario` guardaba `codigo_seguridad` (contraseña) | La contraseña **nunca** sale del sistema: `etl.tabla_origen` la excluye |
| D5 | Todo en el esquema `dw`, pero el orquestador llamaba a `bronce.`, `plata.` y `oro.` | Esquemas separados: `etl`, `bronce`, `plata`, `oro` |
| D6 | `DIM_USUARIO` mezclaba estudiantes, tutores y administradores | `dim_estudiante` y `dim_tutor` por separado; los administradores no están en los hechos |
| D7 | "Sesiones por estado" salía de `DIM_TIPO_SESION` | Tipo (individual/grupal) y estado (realizada/cancelada…) son columnas del hecho |
| D8 | Una sola tabla de hechos (`FACT_SESION`) | **Constelación**: `fact_sesion`, `fact_valoracion`, `fact_solicitud`, `fact_penalizacion`, `fact_horario_libre` y `fact_busqueda`, que comparten dimensiones |
| D9 | Solo una fuente (PostgreSQL) | Segunda fuente: las **búsquedas de MongoDB** entran al bronce como JSON (`bronce.mongo_busqueda`, `jsonb`) y llegan a `fact_busqueda` |

---

## Capas

### Bronce: copia cruda y trazable
- Una tabla por cada tabla del sistema, con las mismas columnas más `fecha_carga` y `fuente`.
- Los `ENUM` se copian como texto, para que el DW no dependa de los tipos del sistema.
- No limpia ni valida.
- `bronce.sp_cargar_bronce()` recorre la lista de `etl.tabla_origen`.

### Plata: limpia, estandariza y valida
| Regla | Acción |
|---|---|
| Correo que no es `@ucb.edu.bo` | Descarta el registro |
| Semestre fuera de 1 a 10 | Descarta |
| Estudiante sin carrera | Descarta |
| Teléfono con letras (ej. `754255P0`) | Corrige: lo deja vacío |
| Nombres con espacios o mayúsculas mezcladas | Estandariza (`  jUAN   carlos` → `Juan Carlos`) |
| Correo con mayúsculas o espacios | Minúsculas y sin espacios |
| Criterio de valoración fuera de 1 a 5 | Descarta |
| Sesión con duración no válida o tutor no válido | Descarta |
| Registros repetidos | Se queda con el último cargado |

- Todo lo descartado o corregido queda en `plata.rechazo`, con la regla y el valor.
- Además, plata **calcula**:
  - el área de la materia (por la sigla),
  - inscritos, asistentes e inasistentes por sesión,
  - las horas de respuesta del tutor,
  - la anticipación de la solicitud,
  - el periodo de cada hecho,
  - los créditos del tutor,
  - si la persona penalizada era el tutor o el estudiante de esa sesión.

### Oro: modelo dimensional
- **Dimensiones:** `dim_fecha`, `dim_hora`, `dim_periodo`, `dim_estudiante`, `dim_tutor`, `dim_materia`, `dim_aula` y `dim_tipo_penalizacion`.
- **Hechos:**

| Hecho | Grano (una fila es…) | Medidas |
|---|---|---|
| `fact_sesion` | una sesión | horas programadas y dictadas, inscritos, asistentes, inasistentes, cancelaciones, % de cupo ocupado |
| `fact_valoracion` | una valoración de un estudiante | dominio del tema, claridad, puntualidad, puntuación, días que tardó en valorar |
| `fact_solicitud` | una solicitud | estado, si hubo contrapropuesta, horas de respuesta, anticipación, y aceptada/rechazada/expirada/cancelada como 1 o 0 |
| `fact_penalizacion` | una penalización | gravedad (1 a 5), puntos, puntos vigentes (0 si se anuló), rol (tutor o estudiante) |
| `fact_horario_libre` | un horario libre de un aula en un periodo | horas libres por semana y en todo el periodo |
| `fact_busqueda` | una búsqueda de tutores (viene de MongoDB) | resultados mostrados, sin resultado (1/0), terminó en solicitud (1/0) |

### Orquestador
- `etl.sp_ejecutar_etl()` llama a bronce, plata y oro en ese orden.
- Cada paso deja en `etl.log_carga` qué tabla cargó y cuántas filas.

---

## Vistas para Power BI

| Vista | Pregunta que responde |
|---|---|
| `v_pbi_calificacion_tutor_materia` | ¿Qué tutor es mejor **en cada materia** y en qué criterio flojea? |
| `v_pbi_horas_por_mes` | ¿Cuántas horas de tutoría se dictan por mes? ¿Suben antes de los exámenes? |
| `v_pbi_demanda_materia` | ¿Qué materias piden más? ¿Dónde faltan tutores (estudiantes por tutor)? |
| `v_pbi_sesiones_por_estado` | ¿Cuántas sesiones se realizan, se cancelan o no se dan? |
| `v_pbi_ocupacion_aulas` | ¿Qué parte de las horas libres del Centro de Cómputo se usa, por aula? |
| `v_pbi_penalizaciones` | ¿Qué faltas son más comunes? ¿Las cometen estudiantes o tutores? |
| `v_pbi_solicitudes` | ¿Cuántas solicitudes se aceptan? ¿Cuánto tarda el tutor en responder? ¿Cuántas usan contrapropuesta? |
| `v_pbi_carga_semanal_tutor` | ¿Algún tutor se acerca al límite de 10 horas por semana? |
| `v_pbi_demanda_dia_hora` | ¿Qué día y a qué hora se piden más tutorías? (mapa de calor) |
| `v_pbi_kpi_periodo` | Tarjetas resumen por semestre |
| `v_pbi_demanda_insatisfecha` | ¿En qué materias buscan y **no encuentran tutor**? ¿Cuántas búsquedas terminan en solicitud? (MongoDB + PostgreSQL) |

---

## Datos históricos (`06_datos_historicos.sql`)

- Los genera `generar_datos_historicos.py`, con semilla fija: siempre salen iguales.
- **Contenido:**
  - Facultad de Ingeniería, con 3 carreras y 15 materias. Taller de Grado I está en 9no semestre.
  - Aulas C9, C10 y C11 (Bloque C, del PDF) y A12 y A14 (Bloque A), con sus horarios libres en cada periodo.
  - 92 estudiantes, de los cuales 21 son tutores.
  - 603 sesiones, 573 solicitudes, 1.009 inscripciones, 679 valoraciones y 36 penalizaciones.
- **Se respetan las reglas:**
  - Cada sesión cae dentro de un horario libre del aula.
  - Cada solicitud cae dentro de un horario que publicó el tutor.
  - Ningún tutor pasa de 10 horas por semana.
  - Los semestres son válidos.
  - Hay que estar habilitado antes de dictar.
  - Bajo 60 puntos el usuario queda suspendido, y con promedio bajo el tutor pasa a revisión.
  - Hay más demanda antes de parciales y finales.
- **Los triggers se desactivan durante la carga**, porque son datos pasados y los triggers rechazan fechas anteriores a hoy. Las restricciones `CHECK`, `UNIQUE` y `EXCLUDE` siguen activas. Al final, el script corre **6 controles** que verifican las reglas, y todos dan 0. También se verificó que todas las claves foráneas son válidas.
- **El sistema sigue funcionando después de la carga.** Por ejemplo, la búsqueda de tutores muestra la calificación por materia y se pueden crear solicitudes nuevas.

## Pendiente
- El dashboard de Power BI se arma al final, sobre las vistas `oro.v_pbi_*`.
- Las búsquedas de MongoDB se cargan con `../etapa4_nosql_mongodb/04_cargar_busquedas_en_dw.sql`. Si no se cargan, el DW funciona igual y `fact_busqueda` queda vacía.

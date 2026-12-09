# TutorMatch – Etapa 4: NoSQL (MongoDB)

## Qué va en PostgreSQL y qué va en MongoDB

| PostgreSQL (relacional) | MongoDB (documentos) |
|---|---|
| Datos con **reglas estrictas** y **transacciones**: usuarios, roles, notas, tutores, aulas, solicitudes, sesiones, penalizaciones | Datos **flexibles**, con **muchas escrituras** y que se leen **completos de una vez** |
| Un error rompería una regla (cupo, semestre, choque de horario) | Si falta un dato, no se rompe ninguna regla del negocio |

Cada documento de MongoDB guarda los **ids de PostgreSQL** (`id_usuario`, `id_solicitud`, `id_sesion`), así se pueden cruzar las dos bases.

## Las 4 colecciones

| Colección | Qué guarda | Por qué en MongoDB | Documentos |
|---|---|---|---|
| `busquedas` | Cada vez que un estudiante busca tutores: materia, filtros, cuántos tutores vio, a quién eligió y si terminó en solicitud | Hay muchas escrituras (una por búsqueda) y no hay reglas. Mide la demanda que **nunca llega a PostgreSQL**: si no hay tutor, no hay solicitud | 1.031 |
| `mensajes` | El chat estudiante–tutor de cada solicitud, con los mensajes **embebidos** (texto, fecha, leído, adjunto) | La conversación se lee completa en una sola consulta. Cada mensaje puede traer o no un adjunto | 275 |
| `notificaciones` | Avisos al usuario: solicitud nueva, contrapropuesta, recordatorio, penalización… | Cada tipo trae **datos distintos** en `datos`. Se borran solas a los 2 años (índice TTL) | 1.740 |
| `materiales_sesion` | Material que el tutor comparte después de la sesión | Es **polimórfico**: un PDF tiene `archivo`, un enlace tiene `enlace` y una guía tiene `ejercicios` | 163 |

Las colecciones son flexibles pero están **controladas**:
- Cada una tiene un validador `$jsonSchema`: campos obligatorios, tipos y valores permitidos.
- En `materiales_sesion`, la regla `oneOf` exige los campos que corresponden a cada tipo de material.
- El script 01 prueba que MongoDB **rechaza** un PDF sin archivo.

## Archivos y orden de ejecución

| # | Archivo | Dónde se ejecuta |
|---|---|---|
| 1 | `01_colecciones_tutormatch.js` | mongosh: `load("01_colecciones_tutormatch.js")`. Crea las colecciones, validadores e índices |
| 2 | `02_datos_tutormatch.js` | mongosh: `load("02_datos_tutormatch.js")`. Inserta los documentos |
| 3 | `03_consultas_tutormatch.js` | mongosh: `load("03_consultas_tutormatch.js")`. 11 consultas y 4 operaciones de escritura |
| 4 | `04_cargar_busquedas_en_dw.sql` | Primero `mongoexport` y luego psql. Lleva las búsquedas al Datawarehouse |
| – | `RESULTADOS_CONSULTAS.md` | Lo que devuelve cada consulta, para comparar |
| – | `generar_mongodb.py` | Genera los archivos 01, 02 y 03 leyendo PostgreSQL (no hace falta volver a correrlo) |

Para usar `load()`, mongosh tiene que abrirse en esta carpeta. En MongoDB Compass se puede pegar el contenido en la pestaña de mongosh que trae abajo.

Exportar las búsquedas para el DW (en la terminal, no dentro de mongosh):

```bash
mongoexport --db=tutormatch --collection=busquedas --out=busquedas_export.json
```

```bash
psql -d tutormatch -f 04_cargar_busquedas_en_dw.sql
```

Ya va incluido un `busquedas_export.json` de ejemplo, con el mismo formato que produce `mongoexport`.

## Consultas (`03_consultas_tutormatch.js`)

| # | Consulta | Operadores |
|---|---|---|
| 1 | Conversación completa de una solicitud | `find` con proyección de campos embebidos |
| 2 | Notificaciones sin leer de un estudiante | `find` + `sort` + `limit` |
| 3 | **Demanda insatisfecha**: materias buscadas sin ningún tutor | `$match`, `$group`, `$addToSet`, `$size` |
| 4 | Conversión de búsqueda a solicitud por materia | `$group`, `$cond`, `$divide`, `$round` |
| 5 | Franja horaria que piden los estudiantes | `$exists`, `$group` |
| 6 | Materiales más descargados por materia | `$group`, `$sum`, `$addToSet` |
| 7 | Temas más trabajados | `$unwind` de etiquetas |
| 8 | Buscar material por tema | `$in` sobre un arreglo |
| 9 | Notificaciones por tipo y canal | `$unwind` + `$group` con clave compuesta |
| 10 | Tutores con más conversaciones | `$unwind` de participantes |
| 11 | Búsquedas del semestre actual por dispositivo | `$match` por fecha |
| 12 | Escrituras: nuevo mensaje, marcar leídas, sumar descarga, registrar búsqueda | `$push`, `$inc`, `$set`, `updateMany`, `insertOne` |

Lo que muestran los datos:
- Nadie da tutoría de **Investigación Operativa I**: 20 búsquedas y 16 estudiantes que no encontraron tutor. Le dice a la universidad qué tutores reclutar.
- **Introducción a la Programación** convierte apenas el **19 %** de sus búsquedas en solicitudes, contra un **58–67 %** en Cálculo y Física.

## Cómo se conecta con el resto

```
PostgreSQL (OLTP) ──ETL──► bronce ─► plata ─► oro ─► Power BI
MongoDB (busquedas) ─mongoexport─► bronce.mongo_busqueda (jsonb) ─► plata.busqueda ─► oro.fact_busqueda
```

- En el bronce, la búsqueda se guarda como el **documento JSON tal cual** (`jsonb`).
- La capa plata lee sus campos y los valida: el estudiante y la materia tienen que existir en PostgreSQL.
- La vista `oro.v_pbi_demanda_insatisfecha` junta las dos fuentes.

## Cómo se probó
- No se pudo instalar un servidor MongoDB en el entorno de trabajo. Por eso:
  - Las consultas se ejecutaron con **mongomock**, un simulador de MongoDB, sobre los mismos datos. Sus resultados están en `RESULTADOS_CONSULTAS.md`.
  - `$round` no existe en mongomock, así que se probó redondeando aparte. En MongoDB 4.2 o superior funciona directo.
  - Todos los documentos se validaron contra los `$jsonSchema`.
  - Los 3 scripts `.js` se revisaron con Node: la sintaxis es correcta y se ejecutan de principio a fin.
- La carga al DW (`04`) se probó en PostgreSQL 16. Las 1.031 búsquedas pasan por bronce, plata y oro.
- ⚠️ Conviene correr los 3 scripts una vez en su MongoDB (versión 5 o superior) antes del viernes para confirmar.

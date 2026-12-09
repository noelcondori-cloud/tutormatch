# Resultados de las consultas de MongoDB

Las consultas se ejecutaron con los datos de `02_datos_tutormatch.js`. Si se corren en MongoDB con los mismos datos, deben dar lo mismo (el orden de los empates puede cambiar).


## 1. Conversacion de una solicitud
Todo el chat de una solicitud en UNA sola lectura (los mensajes estan embebidos).

```json
[
 {
  "materia": {
   "sigla": "MAT-133",
   "nombre": "Algebra Lineal"
  },
  "participantes": [
   {
    "nombre": "Daniela Herrera"
   },
   {
    "nombre": "Javier Gutierrez"
   }
  ],
  "mensajes": [
   {
    "de": 1012,
    "texto": "Hola, necesito ayuda con preparacion del examen final."
   },
   {
    "de": 1028,
    "texto": "No puedo en ese horario, te propuse otro en el sistema."
   },
   {
    "de": 1012,
    "texto": "Esta bien, acepto el nuevo horario."
   },
   {
    "de": 1028,
    "texto": "Lleva calculadora.",
    "adjunto": {
     "nombre": "resumen_mat-133.pdf",
     "tipo": "application/pdf",
     "tamano_kb": 1024
    }
   },
   {
    "de": 1012,
    "texto": "Gracias, ahi nos vemos."
   },
   {
    "de": 1028,
    "texto": "Te mando un resumen por aqui."
   }
  ]
 }
]
```


## 2. Notificaciones sin leer de un estudiante
Bandeja de entrada: lo ultimo primero.

```json
[
 {
  "tipo": "VALORACION_PENDIENTE",
  "titulo": "Valora tu tutoria",
  "fecha": "2026-12-07T22:00:00Z"
 },
 {
  "tipo": "RECORDATORIO_SESION",
  "titulo": "Tu tutoria es manana",
  "fecha": "2026-12-06T19:00:00Z"
 }
]
```


## 3. Demanda insatisfecha: materias buscadas sin ningun tutor
Busquedas que devolvieron 0 tutores, por materia. PostgreSQL no registra esto: si no hay tutor, no hay solicitud. Le dice a la universidad que tutores reclutar.

```json
[
 {
  "busquedas_sin_resultado": 20,
  "materia": "Investigacion Operativa I",
  "estudiantes_afectados": 16
 },
 {
  "busquedas_sin_resultado": 17,
  "materia": "Introduccion a la Programacion",
  "estudiantes_afectados": 14
 },
 {
  "busquedas_sin_resultado": 13,
  "materia": "Base de Datos I",
  "estudiantes_afectados": 10
 },
 {
  "busquedas_sin_resultado": 8,
  "materia": "Calculo I",
  "estudiantes_afectados": 8
 },
 {
  "busquedas_sin_resultado": 7,
  "materia": "Algebra Lineal",
  "estudiantes_afectados": 7
 },
 {
  "busquedas_sin_resultado": 7,
  "materia": "Fisica II",
  "estudiantes_afectados": 6
 },
 {
  "busquedas_sin_resultado": 4,
  "materia": "Calculo II",
  "estudiantes_afectados": 4
 },
 {
  "busquedas_sin_resultado": 4,
  "materia": "Fisica I",
  "estudiantes_afectados": 4
 },
 {
  "busquedas_sin_resultado": 3,
  "materia": "Ecuaciones Diferenciales",
  "estudiantes_afectados": 3
 },
 {
  "busquedas_sin_resultado": 3,
  "materia": "Probabilidad y Estadistica",
  "estudiantes_afectados": 3
 },
 {
  "busquedas_sin_resultado": 2,
  "materia": "Resistencia de Materiales",
  "estudiantes_afectados": 2
 },
 {
  "busquedas_sin_resultado": 1,
  "materia": "Estructuras de Datos",
  "estudiantes_afectados": 1
 },
 {
  "busquedas_sin_resultado": 1,
  "materia": "Programacion Orientada a Objetos",
  "estudiantes_afectados": 1
 }
]
```


## 4. Conversion de busqueda a solicitud por materia
De cada 100 busquedas, cuantas terminan en una solicitud.

```json
[
 {
  "materia": "Algebra Lineal",
  "busquedas": 187,
  "con_solicitud": 110,
  "sigla": "MAT-133",
  "conversion_pct": 58.8
 },
 {
  "materia": "Calculo I",
  "busquedas": 158,
  "con_solicitud": 91,
  "sigla": "MAT-131",
  "conversion_pct": 57.6
 },
 {
  "materia": "Calculo II",
  "busquedas": 128,
  "con_solicitud": 74,
  "sigla": "MAT-132",
  "conversion_pct": 57.8
 },
 {
  "materia": "Fisica I",
  "busquedas": 123,
  "con_solicitud": 83,
  "sigla": "FIS-111",
  "conversion_pct": 67.5
 },
 {
  "materia": "Fisica II",
  "busquedas": 123,
  "con_solicitud": 81,
  "sigla": "FIS-112",
  "conversion_pct": 65.9
 },
 {
  "materia": "Ecuaciones Diferenciales",
  "busquedas": 79,
  "con_solicitud": 44,
  "sigla": "MAT-134",
  "conversion_pct": 55.7
 },
 {
  "materia": "Introduccion a la Programacion",
  "busquedas": 62,
  "con_solicitud": 12,
  "sigla": "SIS-111",
  "conversion_pct": 19.4
 },
 {
  "materia": "Probabilidad y Estadistica",
  "busquedas": 60,
  "con_solicitud": 36,
  "sigla": "MAT-251",
  "conversion_pct": 60.0
 },
 {
  "materia": "Estructuras de Datos",
  "busquedas": 27,
  "con_solicitud": 14,
  "sigla": "SIS-211",
  "conversion_pct": 51.9
 },
 {
  "materia": "Base de Datos I",
  "busquedas": 23,
  "con_solicitud": 9,
  "sigla": "SIS-220",
  "conversion_pct": 39.1
 },
 {
  "materia": "Base de Datos II",
  "busquedas": 23,
  "con_solicitud": 17,
  "sigla": "SIS-221",
  "conversion_pct": 73.9
 },
 {
  "materia": "Investigacion Operativa I",
  "busquedas": 20,
  "con_solicitud": 0,
  "sigla": "IND-231",
  "conversion_pct": 0.0
 },
 {
  "materia": "Programacion Orientada a Objetos",
  "busquedas": 16,
  "con_solicitud": 2,
  "sigla": "SIS-112",
  "conversion_pct": 12.5
 },
 {
  "materia": "Resistencia de Materiales",
  "busquedas": 2,
  "con_solicitud": 0,
  "sigla": "CIV-241",
  "conversion_pct": 0.0
 }
]
```


## 5. Que franja horaria piden los estudiantes
Filtros usados al buscar (solo busquedas que filtraron por franja).

```json
[
 {
  "busquedas": 196,
  "sin_resultado": 8,
  "_id": "MANANA"
 },
 {
  "busquedas": 172,
  "sin_resultado": 9,
  "_id": "TARDE"
 },
 {
  "busquedas": 101,
  "sin_resultado": 51,
  "_id": "NOCHE"
 }
]
```


## 6. Materiales mas descargados por materia
Que material comparten los tutores y cual se usa mas.

```json
[
 {
  "materiales": 31,
  "descargas": 160,
  "tipos": [
   "PDF",
   "ENLACE",
   "EJERCICIOS",
   "IMAGEN"
  ],
  "_id": "Algebra Lineal"
 },
 {
  "materiales": 26,
  "descargas": 121,
  "tipos": [
   "PDF",
   "ENLACE",
   "EJERCICIOS",
   "IMAGEN"
  ],
  "_id": "Fisica I"
 },
 {
  "materiales": 20,
  "descargas": 118,
  "tipos": [
   "PDF",
   "EJERCICIOS",
   "ENLACE",
   "IMAGEN"
  ],
  "_id": "Calculo I"
 },
 {
  "materiales": 21,
  "descargas": 81,
  "tipos": [
   "IMAGEN",
   "ENLACE",
   "PDF",
   "EJERCICIOS"
  ],
  "_id": "Calculo II"
 },
 {
  "materiales": 13,
  "descargas": 56,
  "tipos": [
   "ENLACE",
   "EJERCICIOS",
   "PDF",
   "IMAGEN"
  ],
  "_id": "Ecuaciones Diferenciales"
 },
 {
  "materiales": 17,
  "descargas": 47,
  "tipos": [
   "EJERCICIOS",
   "ENLACE",
   "PDF",
   "IMAGEN"
  ],
  "_id": "Fisica II"
 },
 {
  "materiales": 10,
  "descargas": 45,
  "tipos": [
   "PDF",
   "EJERCICIOS",
   "ENLACE"
  ],
  "_id": "Base de Datos II"
 },
 {
  "materiales": 14,
  "descargas": 42,
  "tipos": [
   "ENLACE",
   "PDF",
   "EJERCICIOS",
   "IMAGEN"
  ],
  "_id": "Probabilidad y Estadistica"
 }
]
```


## 7. Temas mas trabajados (etiquetas de los materiales)
$unwind separa el arreglo de etiquetas para contarlas.

```json
[
 {
  "materiales": 21,
  "_id": {
   "materia": "FIS-111",
   "tema": "leyes de newton"
  }
 },
 {
  "materiales": 19,
  "_id": {
   "materia": "FIS-111",
   "tema": "trabajo y energia"
  }
 },
 {
  "materiales": 19,
  "_id": {
   "materia": "MAT-133",
   "tema": "determinantes"
  }
 },
 {
  "materiales": 19,
  "_id": {
   "materia": "MAT-133",
   "tema": "matrices"
  }
 },
 {
  "materiales": 15,
  "_id": {
   "materia": "MAT-131",
   "tema": "limites"
  }
 },
 {
  "materiales": 14,
  "_id": {
   "materia": "MAT-133",
   "tema": "gauss-jordan"
  }
 },
 {
  "materiales": 13,
  "_id": {
   "materia": "FIS-112",
   "tema": "campo magnetico"
  }
 },
 {
  "materiales": 12,
  "_id": {
   "materia": "FIS-111",
   "tema": "cinematica"
  }
 },
 {
  "materiales": 12,
  "_id": {
   "materia": "MAT-132",
   "tema": "por partes"
  }
 },
 {
  "materiales": 11,
  "_id": {
   "materia": "FIS-112",
   "tema": "circuitos"
  }
 }
]
```


## 8. Buscar material por tema
Material de 'derivadas' o 'integrales' visible para todos.

```json
[
 {
  "tutor": "Pablo Arce",
  "tipo": "PDF",
  "titulo": "Integrales - Dudas de la ultima clase",
  "descargas": 20
 },
 {
  "tutor": "Daniela Navarro",
  "tipo": "PDF",
  "titulo": "Derivadas - Dudas de la ultima clase",
  "descargas": 7
 },
 {
  "tutor": "Camila Calle",
  "tipo": "EJERCICIOS",
  "titulo": "Series - Preparacion del examen final",
  "descargas": 6
 },
 {
  "tutor": "Camila Calle",
  "tipo": "IMAGEN",
  "titulo": "Sustitucion - Repaso para el parcial",
  "descargas": 3
 },
 {
  "tutor": "Sergio Herrera",
  "tipo": "PDF",
  "titulo": "Derivadas - Repaso para el parcial",
  "descargas": 3
 }
]
```


## 9. Notificaciones por tipo y canal
Cuantos avisos manda el sistema y por donde.

```json
[
 {
  "enviadas": 58,
  "sin_leer": 0,
  "_id": {
   "tipo": "CONTRAPROPUESTA",
   "canal": "APP"
  }
 },
 {
  "enviadas": 58,
  "sin_leer": 0,
  "_id": {
   "tipo": "CONTRAPROPUESTA",
   "canal": "CORREO"
  }
 },
 {
  "enviadas": 36,
  "sin_leer": 0,
  "_id": {
   "tipo": "PENALIZACION",
   "canal": "APP"
  }
 },
 {
  "enviadas": 36,
  "sin_leer": 0,
  "_id": {
   "tipo": "PENALIZACION",
   "canal": "CORREO"
  }
 },
 {
  "enviadas": 336,
  "sin_leer": 18,
  "_id": {
   "tipo": "RECORDATORIO_SESION",
   "canal": "APP"
  }
 },
 {
  "enviadas": 336,
  "sin_leer": 18,
  "_id": {
   "tipo": "RECORDATORIO_SESION",
   "canal": "PUSH"
  }
 },
 {
  "enviadas": 56,
  "sin_leer": 0,
  "_id": {
   "tipo": "SOLICITUD_EXPIRADA",
   "canal": "APP"
  }
 },
 {
  "enviadas": 573,
  "sin_leer": 3,
  "_id": {
   "tipo": "SOLICITUD_NUEVA",
   "canal": "APP"
  }
 },
 {
  "enviadas": 573,
  "sin_leer": 3,
  "_id": {
   "tipo": "SOLICITUD_NUEVA",
   "canal": "CORREO"
  }
 },
 {
  "enviadas": 400,
  "sin_leer": 1,
  "_id": {
   "tipo": "SOLICITUD_RESPONDIDA",
   "canal": "APP"
  }
 },
 {
  "enviadas": 281,
  "sin_leer": 3,
  "_id": {
   "tipo": "VALORACION_PENDIENTE",
   "canal": "APP"
  }
 }
]
```


## 10. Tutores con mas conversaciones y mensajes
$unwind de participantes para quedarse con el tutor de cada chat.

```json
[
 {
  "conversaciones": 32,
  "mensajes": 131,
  "_id": "Micaela Alvarez"
 },
 {
  "conversaciones": 32,
  "mensajes": 136,
  "_id": "Sergio Herrera"
 },
 {
  "conversaciones": 26,
  "mensajes": 107,
  "_id": "Camila Calle"
 },
 {
  "conversaciones": 21,
  "mensajes": 106,
  "_id": "Carla Rios"
 },
 {
  "conversaciones": 21,
  "mensajes": 88,
  "_id": "Rodrigo Choque"
 }
]
```


## 11. Busquedas del semestre actual por dispositivo
Uso del sistema desde el celular o la web en 2026-2.

```json
[
 {
  "busquedas": 235,
  "_id": "MOVIL",
  "estudiantes_distintos": 70
 },
 {
  "busquedas": 125,
  "_id": "WEB",
  "estudiantes_distintos": 56
 }
]
```

// =====================================================================
// TUTORMATCH - MongoDB - Script 01: COLECCIONES, VALIDACION E INDICES
// Ejecutar en mongosh:   load("01_colecciones_tutormatch.js")
//
// Que va en MongoDB (y no en PostgreSQL):
//   busquedas          -> registro de cada busqueda de tutores (muchas escrituras,
//                         sirve para medir la demanda que NO llega a solicitud)
//   mensajes           -> chat estudiante-tutor de cada solicitud (mensajes embebidos)
//   notificaciones     -> avisos al usuario; cada tipo trae datos distintos
//   materiales_sesion  -> material que el tutor comparte; cada tipo tiene otros campos
// Todos los documentos guardan los ids de PostgreSQL (id_usuario, id_solicitud,
// id_sesion) para poder cruzar la informacion.
// =====================================================================
db = db.getSiblingDB("tutormatch");

// ---- busquedas
db.busquedas.drop();
db.createCollection("busquedas", {
  validator: { $jsonSchema: {
  bsonType: "object",
  required: [
    "id_estudiante",
    "fecha",
    "materia",
    "total_resultados",
    "tutores_mostrados",
    "dispositivo"
  ],
  properties: {
    id_estudiante: {
      bsonType: "number",
      description: "id_usuario del estudiante en PostgreSQL"
    },
    fecha: {
      bsonType: "date"
    },
    materia: {
      bsonType: "object",
      required: [
        "sigla",
        "nombre"
      ],
      properties: {
        sigla: {
          bsonType: "string"
        },
        nombre: {
          bsonType: "string"
        }
      }
    },
    filtros: {
      bsonType: "object",
      properties: {
        dia_semana: {
          bsonType: "number",
          minimum: 1,
          maximum: 6
        },
        franja: {
          enum: [
            "MANANA",
            "TARDE",
            "NOCHE"
          ]
        }
      }
    },
    total_resultados: {
      bsonType: "number",
      minimum: 0
    },
    tutores_mostrados: {
      bsonType: "array",
      items: {
        bsonType: "number"
      }
    },
    tutor_elegido: {
      bsonType: [
        "number",
        "null"
      ]
    },
    id_solicitud: {
      bsonType: [
        "number",
        "null"
      ],
      description: "solicitud creada en PostgreSQL, si la hubo"
    },
    dispositivo: {
      enum: [
        "MOVIL",
        "WEB"
      ]
    }
  }
} },
  validationLevel: "strict",
  validationAction: "error"
});
db.busquedas.createIndex({fecha: -1});
db.busquedas.createIndex({"materia.sigla": 1, total_resultados: 1});
db.busquedas.createIndex({id_estudiante: 1, fecha: -1});

// ---- mensajes
db.mensajes.drop();
db.createCollection("mensajes", {
  validator: { $jsonSchema: {
  bsonType: "object",
  required: [
    "id_solicitud",
    "materia",
    "participantes",
    "mensajes",
    "total_mensajes",
    "creado",
    "ultimo_mensaje"
  ],
  properties: {
    id_solicitud: {
      bsonType: "number"
    },
    id_sesion: {
      bsonType: [
        "number",
        "null"
      ]
    },
    materia: {
      bsonType: "object",
      required: [
        "sigla",
        "nombre"
      ],
      properties: {
        sigla: {
          bsonType: "string"
        },
        nombre: {
          bsonType: "string"
        }
      }
    },
    participantes: {
      bsonType: "array",
      minItems: 2,
      maxItems: 2,
      items: {
        bsonType: "object",
        required: [
          "id_usuario",
          "nombre",
          "rol"
        ],
        properties: {
          id_usuario: {
            bsonType: "number"
          },
          nombre: {
            bsonType: "string"
          },
          rol: {
            enum: [
              "ESTUDIANTE",
              "TUTOR"
            ]
          }
        }
      }
    },
    estado_solicitud: {
      bsonType: "string"
    },
    mensajes: {
      bsonType: "array",
      minItems: 1,
      items: {
        bsonType: "object",
        required: [
          "de",
          "texto",
          "fecha",
          "leido"
        ],
        properties: {
          de: {
            bsonType: "number"
          },
          texto: {
            bsonType: "string"
          },
          fecha: {
            bsonType: "date"
          },
          leido: {
            bsonType: "bool"
          },
          adjunto: {
            bsonType: "object",
            required: [
              "nombre",
              "tipo"
            ]
          }
        }
      }
    },
    total_mensajes: {
      bsonType: "number",
      minimum: 1
    },
    creado: {
      bsonType: "date"
    },
    ultimo_mensaje: {
      bsonType: "date"
    }
  }
} },
  validationLevel: "strict",
  validationAction: "error"
});
db.mensajes.createIndex({id_solicitud: 1}, {unique: true});
db.mensajes.createIndex({"participantes.id_usuario": 1, ultimo_mensaje: -1});

// ---- notificaciones
db.notificaciones.drop();
db.createCollection("notificaciones", {
  validator: { $jsonSchema: {
  bsonType: "object",
  required: [
    "id_usuario",
    "tipo",
    "titulo",
    "mensaje",
    "canales",
    "fecha",
    "leida"
  ],
  properties: {
    id_usuario: {
      bsonType: "number"
    },
    tipo: {
      enum: [
        "SOLICITUD_NUEVA",
        "SOLICITUD_RESPONDIDA",
        "CONTRAPROPUESTA",
        "SOLICITUD_EXPIRADA",
        "RECORDATORIO_SESION",
        "VALORACION_PENDIENTE",
        "PENALIZACION"
      ]
    },
    titulo: {
      bsonType: "string"
    },
    mensaje: {
      bsonType: "string"
    },
    datos: {
      bsonType: "object",
      description: "cambia segun el tipo de notificacion"
    },
    canales: {
      bsonType: "array",
      minItems: 1,
      items: {
        enum: [
          "APP",
          "CORREO",
          "PUSH"
        ]
      }
    },
    fecha: {
      bsonType: "date"
    },
    leida: {
      bsonType: "bool"
    },
    expira_en: {
      bsonType: "date"
    }
  }
} },
  validationLevel: "strict",
  validationAction: "error"
});
db.notificaciones.createIndex({id_usuario: 1, leida: 1, fecha: -1});
db.notificaciones.createIndex({expira_en: 1}, {expireAfterSeconds: 0});

// ---- materiales_sesion
db.materiales_sesion.drop();
db.createCollection("materiales_sesion", {
  validator: { $jsonSchema: {
  bsonType: "object",
  required: [
    "id_sesion",
    "id_tutor",
    "materia",
    "tipo",
    "titulo",
    "etiquetas",
    "fecha",
    "descargas"
  ],
  properties: {
    id_sesion: {
      bsonType: "number"
    },
    id_tutor: {
      bsonType: "number"
    },
    materia: {
      bsonType: "object",
      required: [
        "sigla",
        "nombre"
      ],
      properties: {
        sigla: {
          bsonType: "string"
        },
        nombre: {
          bsonType: "string"
        }
      }
    },
    tipo: {
      enum: [
        "PDF",
        "ENLACE",
        "EJERCICIOS",
        "IMAGEN"
      ]
    },
    titulo: {
      bsonType: "string"
    },
    etiquetas: {
      bsonType: "array",
      items: {
        bsonType: "string"
      }
    },
    fecha: {
      bsonType: "date"
    },
    descargas: {
      bsonType: "number",
      minimum: 0
    },
    visible_para: {
      enum: [
        "INSCRITOS",
        "TODOS"
      ]
    }
  },
  oneOf: [
    {
      properties: {
        tipo: {
          enum: [
            "PDF",
            "IMAGEN"
          ]
        }
      },
      required: [
        "archivo"
      ]
    },
    {
      properties: {
        tipo: {
          enum: [
            "ENLACE"
          ]
        }
      },
      required: [
        "enlace"
      ]
    },
    {
      properties: {
        tipo: {
          enum: [
            "EJERCICIOS"
          ]
        }
      },
      required: [
        "ejercicios"
      ]
    }
  ]
} },
  validationLevel: "strict",
  validationAction: "error"
});
db.materiales_sesion.createIndex({id_sesion: 1});
db.materiales_sesion.createIndex({"materia.sigla": 1, descargas: -1});
db.materiales_sesion.createIndex({titulo: "text", etiquetas: "text"}, {default_language: "spanish"});

print('Colecciones creadas: ' + db.getCollectionNames().join(', '));

// ---- Prueba de la validacion: este documento DEBE ser rechazado (un PDF sin archivo)
try {
  db.materiales_sesion.insertOne({ id_sesion: 1, id_tutor: 1, materia: { sigla: "MAT-131", nombre: "Calculo I" },
    tipo: "PDF", titulo: "Sin archivo", etiquetas: [], fecha: new Date(), descargas: 0 });
  print("ERROR: se acepto un documento invalido");
} catch (e) {
  print("OK: MongoDB rechazo el documento invalido (" + (e.codeName || (e.code === 121 ? "DocumentValidationFailure" : e.code || e.message)) + ")");
}

// =====================================================================
// TUTORMATCH - MongoDB - Script 03: CONSULTAS Y AGREGACIONES
// Ejecutar en mongosh:   load("03_consultas_tutormatch.js")
// Cada consulta imprime su resultado. Ver RESULTADOS_CONSULTAS.md.
// =====================================================================
db = db.getSiblingDB("tutormatch");


// ---------------------------------------------------------------------
// 1. Conversacion de una solicitud
// Todo el chat de una solicitud en UNA sola lectura (los mensajes estan embebidos).
// ---------------------------------------------------------------------
print('\n=== 1. Conversacion de una solicitud ===');
printjson(db.mensajes.find({id_solicitud: 1009}, {materia: 1, "participantes.nombre": 1, "mensajes.de": 1, "mensajes.texto": 1, "mensajes.adjunto": 1, _id: 0}).toArray());

// ---------------------------------------------------------------------
// 2. Notificaciones sin leer de un estudiante
// Bandeja de entrada: lo ultimo primero.
// ---------------------------------------------------------------------
print('\n=== 2. Notificaciones sin leer de un estudiante ===');
printjson(db.notificaciones.find({id_usuario: 1073, leida: false}, {tipo: 1, titulo: 1, fecha: 1, _id: 0}).sort({fecha: -1}).limit(10).toArray());

// ---------------------------------------------------------------------
// 3. Demanda insatisfecha: materias buscadas sin ningun tutor
// Busquedas que devolvieron 0 tutores, por materia. PostgreSQL no registra esto: si no hay tutor, no hay solicitud. Le dice a la universidad que tutores reclutar.
// ---------------------------------------------------------------------
print('\n=== 3. Demanda insatisfecha: materias buscadas sin ningun tutor ===');
printjson(db.busquedas.aggregate([
  {
    $match: {
      total_resultados: 0
    }
  },
  {
    $group: {
      _id: "$materia.nombre",
      busquedas_sin_resultado: {
        $sum: 1
      },
      estudiantes: {
        $addToSet: "$id_estudiante"
      }
    }
  },
  {
    $project: {
      _id: 0,
      materia: "$_id",
      busquedas_sin_resultado: 1,
      estudiantes_afectados: {
        $size: "$estudiantes"
      }
    }
  },
  {
    $sort: {
      busquedas_sin_resultado: -1
    }
  }
]).toArray());

// ---------------------------------------------------------------------
// 4. Conversion de busqueda a solicitud por materia
// De cada 100 busquedas, cuantas terminan en una solicitud.
// ---------------------------------------------------------------------
print('\n=== 4. Conversion de busqueda a solicitud por materia ===');
printjson(db.busquedas.aggregate([
  {
    $group: {
      _id: "$materia.sigla",
      materia: {
        $first: "$materia.nombre"
      },
      busquedas: {
        $sum: 1
      },
      con_solicitud: {
        $sum: {
          $cond: [
            {
              $ne: [
                "$id_solicitud",
                null
              ]
            },
            1,
            0
          ]
        }
      }
    }
  },
  {
    $project: {
      _id: 0,
      sigla: "$_id",
      materia: 1,
      busquedas: 1,
      con_solicitud: 1,
      conversion_pct: {
        $round: [
          {
            $multiply: [
              {
                $divide: [
                  "$con_solicitud",
                  "$busquedas"
                ]
              },
              100
            ]
          },
          1
        ]
      }
    }
  },
  {
    $sort: {
      busquedas: -1
    }
  }
]).toArray());

// ---------------------------------------------------------------------
// 5. Que franja horaria piden los estudiantes
// Filtros usados al buscar (solo busquedas que filtraron por franja).
// ---------------------------------------------------------------------
print('\n=== 5. Que franja horaria piden los estudiantes ===');
printjson(db.busquedas.aggregate([
  {
    $match: {
      "filtros.franja": {
        $exists: true
      }
    }
  },
  {
    $group: {
      _id: "$filtros.franja",
      busquedas: {
        $sum: 1
      },
      sin_resultado: {
        $sum: {
          $cond: [
            {
              $eq: [
                "$total_resultados",
                0
              ]
            },
            1,
            0
          ]
        }
      }
    }
  },
  {
    $sort: {
      busquedas: -1
    }
  }
]).toArray());

// ---------------------------------------------------------------------
// 6. Materiales mas descargados por materia
// Que material comparten los tutores y cual se usa mas.
// ---------------------------------------------------------------------
print('\n=== 6. Materiales mas descargados por materia ===');
printjson(db.materiales_sesion.aggregate([
  {
    $group: {
      _id: "$materia.nombre",
      materiales: {
        $sum: 1
      },
      descargas: {
        $sum: "$descargas"
      },
      tipos: {
        $addToSet: "$tipo"
      }
    }
  },
  {
    $sort: {
      descargas: -1
    }
  },
  {
    $limit: 8
  }
]).toArray());

// ---------------------------------------------------------------------
// 7. Temas mas trabajados (etiquetas de los materiales)
// $unwind separa el arreglo de etiquetas para contarlas.
// ---------------------------------------------------------------------
print('\n=== 7. Temas mas trabajados (etiquetas de los materiales) ===');
printjson(db.materiales_sesion.aggregate([
  {
    $unwind: "$etiquetas"
  },
  {
    $group: {
      _id: {
        materia: "$materia.sigla",
        tema: "$etiquetas"
      },
      materiales: {
        $sum: 1
      }
    }
  },
  {
    $sort: {
      materiales: -1
    }
  },
  {
    $limit: 10
  }
]).toArray());

// ---------------------------------------------------------------------
// 8. Buscar material por tema
// Material de 'derivadas' o 'integrales' visible para todos.
// ---------------------------------------------------------------------
print('\n=== 8. Buscar material por tema ===');
printjson(db.materiales_sesion.find({etiquetas: {$in: ["derivadas", "integrales"]}, visible_para: "TODOS"}, {titulo: 1, tipo: 1, tutor: 1, descargas: 1, _id: 0}).sort({descargas: -1}).limit(5).toArray());

// ---------------------------------------------------------------------
// 9. Notificaciones por tipo y canal
// Cuantos avisos manda el sistema y por donde.
// ---------------------------------------------------------------------
print('\n=== 9. Notificaciones por tipo y canal ===');
printjson(db.notificaciones.aggregate([
  {
    $unwind: "$canales"
  },
  {
    $group: {
      _id: {
        tipo: "$tipo",
        canal: "$canales"
      },
      enviadas: {
        $sum: 1
      },
      sin_leer: {
        $sum: {
          $cond: [
            "$leida",
            0,
            1
          ]
        }
      }
    }
  },
  {
    $sort: {
      "_id.tipo": 1,
      "_id.canal": 1
    }
  }
]).toArray());

// ---------------------------------------------------------------------
// 10. Tutores con mas conversaciones y mensajes
// $unwind de participantes para quedarse con el tutor de cada chat.
// ---------------------------------------------------------------------
print('\n=== 10. Tutores con mas conversaciones y mensajes ===');
printjson(db.mensajes.aggregate([
  {
    $unwind: "$participantes"
  },
  {
    $match: {
      "participantes.rol": "TUTOR"
    }
  },
  {
    $group: {
      _id: "$participantes.nombre",
      conversaciones: {
        $sum: 1
      },
      mensajes: {
        $sum: "$total_mensajes"
      }
    }
  },
  {
    $sort: {
      conversaciones: -1
    }
  },
  {
    $limit: 5
  }
]).toArray());

// ---------------------------------------------------------------------
// 11. Busquedas del semestre actual por dispositivo
// Uso del sistema desde el celular o la web en 2026-2.
// ---------------------------------------------------------------------
print('\n=== 11. Busquedas del semestre actual por dispositivo ===');
printjson(db.busquedas.aggregate([
  {
    $match: {
      fecha: {
        $gte: ISODate("2026-07-27T04:00:00Z")
      }
    }
  },
  {
    $group: {
      _id: "$dispositivo",
      busquedas: {
        $sum: 1
      },
      estudiantes: {
        $addToSet: "$id_estudiante"
      }
    }
  },
  {
    $project: {
      busquedas: 1,
      estudiantes_distintos: {
        $size: "$estudiantes"
      }
    }
  },
  {
    $sort: {
      busquedas: -1
    }
  }
]).toArray());

// ---------------------------------------------------------------------
// 12. OPERACIONES DE ESCRITURA (lo que haria la aplicacion)
// ---------------------------------------------------------------------
// a) Enviar un mensaje nuevo en el chat de una solicitud: $push al arreglo
db.mensajes.updateOne(
  { id_solicitud: 1009 },
  { $push: { mensajes: { de: 1012, texto: "¿Podemos repasar tambien el ejercicio 4?", fecha: new Date(), leido: false } },
    $inc:  { total_mensajes: 1 },
    $set:  { ultimo_mensaje: new Date() } }
);

// b) El estudiante abre su bandeja: marcar todas sus notificaciones como leidas
db.notificaciones.updateMany({ id_usuario: 1073, leida: false }, { $set: { leida: true } });

// c) Alguien descarga un material: sumar 1 a las descargas
db.materiales_sesion.updateOne({ id_sesion: 1001 }, { $inc: { descargas: 1 } });

// d) Registrar una busqueda nueva (la app lo hace cada vez que el estudiante busca)
db.busquedas.insertOne({
  id_estudiante: 1073, fecha: new Date(), materia: { sigla: "CIV-241", nombre: "Resistencia de Materiales" },
  filtros: { franja: "TARDE" }, total_resultados: 0, tutores_mostrados: [],
  tutor_elegido: null, id_solicitud: null, dispositivo: "MOVIL"
});


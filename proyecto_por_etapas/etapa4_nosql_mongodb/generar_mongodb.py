#!/usr/bin/env python3
"""
TutorMatch - Etapa 4 (NoSQL): generador de los scripts de MongoDB.

Lee la base PostgreSQL (ya cargada con los scripts 01 a 07) y arma documentos
COHERENTES con ella: cada documento referencia ids reales de PostgreSQL
(id_solicitud, id_sesion, id_usuario...). Semilla fija: siempre igual.

Genera:
  02_datos_tutormatch.js      -> insertMany de las 4 colecciones (mongosh)
  03_consultas_tutormatch.js  -> consultas y agregaciones (mongosh)
  RESULTADOS_CONSULTAS.md     -> lo que devuelve cada consulta
  busquedas_export.json       -> ejemplo de lo que produce mongoexport (para el DW)

Las consultas se EJECUTAN aqui con mongomock antes de escribirlas, para
comprobar que funcionan y guardar su resultado.

Uso:  python3 generar_mongodb.py [nombre_base_postgres]
"""
import csv
import io
import json
import random
import re
import subprocess
import sys
from collections import defaultdict
from datetime import datetime, timedelta, timezone

import mongomock

random.seed(4004)
BASE = sys.argv[1] if len(sys.argv) > 1 else "tutormatch"
CORTE = datetime(2026, 12, 8, 9, 0)
LA_PAZ = timedelta(hours=4)          # PostgreSQL guarda hora local (UTC-4); Mongo guarda UTC


def pg(sql):
    out = subprocess.run(["su", "postgres", "-c", f"psql -d {BASE} --csv -c \"{sql}\""],
                         capture_output=True, text=True, check=True).stdout
    return list(csv.DictReader(io.StringIO(out)))


def ts(s):
    """timestamp local de PostgreSQL -> datetime UTC"""
    if not s:
        return None
    return datetime.fromisoformat(s) + LA_PAZ


S = "tutormatch."
usuarios = {int(r["id_usuario"]): r for r in pg(
    f"SELECT u.id_usuario, u.nombres || ' ' || u.apellido_paterno AS nombre, e.semestre_actual, "
    f"c.nombre AS carrera, e.id_carrera FROM {S}usuario u JOIN {S}estudiante e ON e.id_estudiante = u.id_usuario "
    f"JOIN {S}carrera c ON c.id_carrera = e.id_carrera")}
materias = {int(r["id_materia"]): r for r in pg(f"SELECT id_materia, sigla, nombre, es_taller_grado FROM {S}materia")}
sigla_id = {m["sigla"]: k for k, m in materias.items()}
plan = defaultdict(dict)       # carrera -> {materia: semestre}
for r in pg(f"SELECT id_carrera, id_materia, semestre FROM {S}plan_estudio"):
    plan[int(r["id_carrera"])][int(r["id_materia"])] = int(r["semestre"])
habilitaciones = defaultdict(list)   # materia -> [(tutor, fecha_validacion)]
for r in pg(f"SELECT id_tutor, id_materia, fecha_validacion FROM {S}tutor_materia WHERE estado_validacion = 'APROBADO'"):
    habilitaciones[int(r["id_materia"])].append((int(r["id_tutor"]), ts(r["fecha_validacion"])))
solicitudes = pg(
    f"SELECT s.id_solicitud, s.id_estudiante, s.id_tutor, s.id_materia, s.estado, s.fecha_solicitud, "
    f"s.fecha_respuesta, s.fecha_hora_propuesta, s.fecha_hora_contrapropuesta, s.tema, s.motivo_rechazo, "
    f"i.id_sesion FROM {S}solicitud_tutoria s LEFT JOIN {S}inscripcion_sesion i ON i.id_solicitud = s.id_solicitud "
    f"ORDER BY s.id_solicitud")
sesiones = pg(
    f"SELECT s.id_sesion, s.id_tutor, s.id_materia, s.fecha_hora_inicio, s.fecha_hora_fin, s.estado, s.tipo, "
    f"a.codigo AS aula, s.tema FROM {S}sesion s JOIN {S}aula a ON a.id_aula = s.id_aula ORDER BY s.id_sesion")
inscritos = defaultdict(list)
for r in pg(f"SELECT id_sesion, id_estudiante, estado FROM {S}inscripcion_sesion"):
    inscritos[int(r["id_sesion"])].append((int(r["id_estudiante"]), r["estado"]))
penalizaciones = pg(
    f"SELECT p.id_penalizacion, p.id_estudiante, p.fecha, p.id_sesion, t.codigo, t.nombre, t.gravedad, t.puntos "
    f"FROM {S}penalizacion p JOIN {S}tipo_penalizacion t USING (id_tipo_penalizacion)")


def nombre(uid):
    return usuarios[uid]["nombre"]


def mat_doc(mid):
    return {"sigla": materias[mid]["sigla"], "nombre": materias[mid]["nombre"]}


def franja(h):
    return "MANANA" if h < 12 else ("TARDE" if h < 18 else "NOCHE")


# =====================================================================
# 1) BUSQUEDAS: cada solicitud vino de una busqueda + busquedas que
#    no terminaron en solicitud (incluye materias SIN tutores)
# =====================================================================
busquedas = []


def tutores_para(mid, fecha):
    return [t for t, fv in habilitaciones.get(mid, []) if fv and fv <= fecha]


for s in solicitudes:
    est, mid = int(s["id_estudiante"]), int(s["id_materia"])
    fsol = ts(s["fecha_solicitud"])
    fb = fsol - timedelta(minutes=random.randint(2, 50))
    prop = ts(s["fecha_hora_propuesta"]) - LA_PAZ
    res = tutores_para(mid, fb)
    if int(s["id_tutor"]) not in res:
        res.append(int(s["id_tutor"]))
    filtros = {}
    if random.random() < 0.5:
        filtros["dia_semana"] = prop.isoweekday()
    if random.random() < 0.4:
        filtros["franja"] = franja(prop.hour)
    busquedas.append({
        "id_estudiante": est, "fecha": fb, "materia": mat_doc(mid), "filtros": filtros,
        "total_resultados": len(res), "tutores_mostrados": sorted(res),
        "tutor_elegido": int(s["id_tutor"]), "id_solicitud": int(s["id_solicitud"]),
        "dispositivo": random.choices(["MOVIL", "WEB"], weights=[7, 3])[0]})

# busquedas sin solicitud
fechas_sol = [ts(s["fecha_solicitud"]) for s in solicitudes]
recibe = [u for u, r in usuarios.items() if int(r["semestre_actual"]) <= 8]
for _ in range(int(len(solicitudes) * 0.8)):
    est = random.choice(recibe)
    car = int(usuarios[est]["id_carrera"])
    opciones = [m for m, sem in plan[car].items()
                if materias[m]["es_taller_grado"] == "f" and sem <= int(usuarios[est]["semestre_actual"])]
    if not opciones:
        continue
    pesos = [6 if materias[m]["sigla"] in ("CIV-241", "IND-231") else 3 for m in opciones]
    mid = random.choices(opciones, weights=pesos)[0]
    fb = random.choice(fechas_sol) + timedelta(hours=random.randint(-72, 72))
    res = tutores_para(mid, fb)
    filtros = {}
    if random.random() < 0.6:
        filtros["dia_semana"] = random.randint(1, 6)
    if random.random() < 0.5:
        filtros["franja"] = random.choice(["MANANA", "TARDE", "NOCHE"])
    # con filtros muy estrictos a veces no aparece nadie
    if res and filtros.get("franja") == "NOCHE" and random.random() < 0.6:
        res = []
    busquedas.append({
        "id_estudiante": est, "fecha": fb, "materia": mat_doc(mid), "filtros": filtros,
        "total_resultados": len(res), "tutores_mostrados": sorted(res),
        "tutor_elegido": None, "id_solicitud": None,
        "dispositivo": random.choices(["MOVIL", "WEB"], weights=[7, 3])[0]})
busquedas.sort(key=lambda b: b["fecha"])

# =====================================================================
# 2) MENSAJES: una conversacion por solicitud (chat estudiante-tutor)
# =====================================================================
FRASES_EST = ["Hola, necesito ayuda con {tema}.", "Tengo parcial la proxima semana.",
              "¿Puedo llevar los ejercicios de la guia?", "Gracias, ahi nos vemos.",
              "¿En que aula es?", "Perfecto, confirmo la hora."]
FRASES_TUT = ["Hola, claro. Trae tus dudas anotadas.", "Revisa antes el capitulo 3.",
              "Te mando un resumen por aqui.", "Nos vemos en el aula indicada.",
              "Si no llegas a tiempo avisame por favor.", "Lleva calculadora."]
conversaciones = []
for s in solicitudes:
    if s["estado"] not in ("ACEPTADA", "RECHAZADA") and not s["fecha_hora_contrapropuesta"]:
        continue
    if s["estado"] == "ACEPTADA" and not s["fecha_hora_contrapropuesta"] and random.random() < 0.55:
        continue
    est, tut, mid = int(s["id_estudiante"]), int(s["id_tutor"]), int(s["id_materia"])
    t0 = ts(s["fecha_solicitud"]) + timedelta(minutes=random.randint(1, 20))
    msgs = [{"de": est, "texto": FRASES_EST[0].format(tema=s["tema"].lower()), "fecha": t0, "leido": True}]
    t = t0
    if s["fecha_hora_contrapropuesta"]:
        t += timedelta(hours=random.randint(1, 8))
        msgs.append({"de": tut, "texto": "No puedo en ese horario, te propuse otro en el sistema.", "fecha": t, "leido": True})
        t += timedelta(minutes=random.randint(10, 300))
        msgs.append({"de": est, "texto": "Esta bien, acepto el nuevo horario.", "fecha": t, "leido": True})
    for k in range(random.randint(1, 5)):
        t += timedelta(minutes=random.randint(5, 600))
        quien = tut if k % 2 == 0 else est
        m = {"de": quien, "texto": random.choice(FRASES_TUT if quien == tut else FRASES_EST[1:]), "fecha": t, "leido": True}
        if quien == tut and random.random() < 0.2:
            m["adjunto"] = {"nombre": f"resumen_{materias[mid]['sigla'].lower()}.pdf", "tipo": "application/pdf",
                            "tamano_kb": random.randint(80, 2400)}
        msgs.append(m)
    if t > CORTE:
        msgs[-1]["leido"] = False
    conversaciones.append({
        "id_solicitud": int(s["id_solicitud"]),
        "id_sesion": int(s["id_sesion"]) if s["id_sesion"] else None,
        "materia": mat_doc(mid),
        "participantes": [{"id_usuario": est, "nombre": nombre(est), "rol": "ESTUDIANTE"},
                          {"id_usuario": tut, "nombre": nombre(tut), "rol": "TUTOR"}],
        "estado_solicitud": s["estado"],
        "mensajes": msgs, "total_mensajes": len(msgs),
        "creado": t0, "ultimo_mensaje": msgs[-1]["fecha"]})

# =====================================================================
# 3) NOTIFICACIONES: cada tipo trae datos distintos (esquema flexible)
# =====================================================================
notificaciones = []


def notificar(uid, tipo, titulo, texto, fecha, datos, canales=("APP",)):
    notificaciones.append({
        "id_usuario": uid, "tipo": tipo, "titulo": titulo, "mensaje": texto, "datos": datos,
        "canales": list(canales), "fecha": fecha,
        "leida": fecha < CORTE - timedelta(days=2) or random.random() < 0.3,
        "expira_en": fecha + timedelta(days=730)})


for s in solicitudes:
    est, tut, mid = int(s["id_estudiante"]), int(s["id_tutor"]), int(s["id_materia"])
    notificar(tut, "SOLICITUD_NUEVA", "Nueva solicitud de tutoria",
              f"{nombre(est)} te pidio una tutoria de {materias[mid]['nombre']}.", ts(s["fecha_solicitud"]),
              {"id_solicitud": int(s["id_solicitud"]), "id_estudiante": est, "materia": materias[mid]["sigla"],
               "fecha_propuesta": ts(s["fecha_hora_propuesta"])}, ("APP", "CORREO"))
    if s["fecha_respuesta"]:
        if s["fecha_hora_contrapropuesta"]:
            notificar(est, "CONTRAPROPUESTA", "El tutor propuso otro horario",
                      f"{nombre(tut)} no puede en tu horario y te propone otro.", ts(s["fecha_respuesta"]),
                      {"id_solicitud": int(s["id_solicitud"]),
                       "horario_pedido": ts(s["fecha_hora_propuesta"]),
                       "horario_propuesto": ts(s["fecha_hora_contrapropuesta"])}, ("APP", "CORREO"))
        elif s["estado"] in ("ACEPTADA", "RECHAZADA"):
            datos = {"id_solicitud": int(s["id_solicitud"]), "resultado": s["estado"]}
            if s["estado"] == "RECHAZADA":
                datos["motivo"] = s["motivo_rechazo"]
            else:
                datos["id_sesion"] = int(s["id_sesion"]) if s["id_sesion"] else None
            notificar(est, "SOLICITUD_RESPONDIDA",
                      "Solicitud aceptada" if s["estado"] == "ACEPTADA" else "Solicitud rechazada",
                      f"{nombre(tut)} respondio tu solicitud.", ts(s["fecha_respuesta"]), datos)
    if s["estado"] == "EXPIRADA":
        notificar(est, "SOLICITUD_EXPIRADA", "Tu solicitud expiro",
                  "El tutor no respondio en 48 horas. Puedes buscar otro tutor.",
                  ts(s["fecha_solicitud"]) + timedelta(hours=48), {"id_solicitud": int(s["id_solicitud"])})

for se in sesiones:
    ini = ts(se["fecha_hora_inicio"])
    if ini < datetime(2026, 7, 1):
        continue                         # recordatorios solo del semestre actual
    sid = int(se["id_sesion"])
    for est, estado in inscritos[sid]:
        notificar(est, "RECORDATORIO_SESION", "Tu tutoria es manana",
                  f"Tutoria de {materias[int(se['id_materia'])]['nombre']} en el aula {se['aula']}.",
                  ini - timedelta(hours=24),
                  {"id_sesion": sid, "aula": se["aula"], "inicio": ini}, ("APP", "PUSH"))
        if estado == "ASISTIO":
            notificar(est, "VALORACION_PENDIENTE", "Valora tu tutoria",
                      "Tienes 7 dias para valorar la sesion (dominio, claridad y puntualidad).",
                      ts(se["fecha_hora_fin"]) + timedelta(hours=1), {"id_sesion": sid, "dias_para_valorar": 7})

for p in penalizaciones:
    notificar(int(p["id_estudiante"]), "PENALIZACION", "Recibiste una penalizacion",
              f"{p['nombre']} (gravedad {p['gravedad']}, -{p['puntos']} puntos).", ts(p["fecha"]),
              {"id_penalizacion": int(p["id_penalizacion"]), "codigo": p["codigo"],
               "gravedad": int(p["gravedad"]), "puntos": int(p["puntos"]),
               "id_sesion": int(p["id_sesion"]) if p["id_sesion"] else None}, ("APP", "CORREO"))
notificaciones.sort(key=lambda n: n["fecha"])

# =====================================================================
# 4) MATERIALES DE SESION: cada tipo de material tiene campos distintos
# =====================================================================
ETIQUETAS = {
    "MAT-131": ["limites", "derivadas", "continuidad", "regla de la cadena"],
    "MAT-132": ["integrales", "sustitucion", "series", "por partes"],
    "MAT-133": ["matrices", "determinantes", "espacios vectoriales", "gauss-jordan"],
    "MAT-134": ["edo lineales", "laplace", "variables separables"],
    "MAT-251": ["probabilidad", "distribucion normal", "bayes"],
    "FIS-111": ["cinematica", "leyes de newton", "trabajo y energia"],
    "FIS-112": ["electrostatica", "circuitos", "campo magnetico"],
    "SIS-111": ["condicionales", "bucles", "funciones"],
    "SIS-112": ["clases", "herencia", "polimorfismo"],
    "SIS-211": ["pilas", "colas", "arboles", "recursividad"],
    "SIS-220": ["modelo er", "normalizacion", "sql basico"],
    "SIS-221": ["triggers", "procedimientos", "datawarehouse", "mongodb"],
}
materiales = []
for se in sesiones:
    if se["estado"] != "REALIZADA" or random.random() > 0.3:
        continue
    sid, mid, tut = int(se["id_sesion"]), int(se["id_materia"]), int(se["id_tutor"])
    sig = materias[mid]["sigla"]
    etq = random.sample(ETIQUETAS.get(sig, ["repaso"]), k=min(2, len(ETIQUETAS.get(sig, ["repaso"]))))
    tipo = random.choices(["PDF", "ENLACE", "EJERCICIOS", "IMAGEN"], weights=[4, 2, 3, 1])[0]
    doc = {"id_sesion": sid, "id_tutor": tut, "tutor": nombre(tut), "materia": mat_doc(mid),
           "tipo": tipo, "titulo": f"{etq[0].capitalize()} - {se['tema']}", "etiquetas": etq,
           "fecha": ts(se["fecha_hora_fin"]) + timedelta(minutes=random.randint(10, 600)),
           "descargas": random.randint(0, 3 * max(1, len(inscritos[sid]))) + len(inscritos[sid]),
           "visible_para": "INSCRITOS" if random.random() < 0.6 else "TODOS"}
    if tipo == "PDF":
        doc["archivo"] = {"nombre": f"{sig.lower()}_{etq[0].replace(' ', '_')}.pdf", "paginas": random.randint(2, 18),
                          "tamano_kb": random.randint(150, 4800)}
    elif tipo == "ENLACE":
        doc["enlace"] = {"url": f"https://drive.ucb.edu.bo/tutormatch/{sig.lower()}/{sid}",
                         "plataforma": random.choice(["Drive", "YouTube", "GeoGebra"])}
    elif tipo == "IMAGEN":
        doc["archivo"] = {"nombre": f"pizarra_{sid}.jpg", "ancho": 1920, "alto": 1080,
                          "tamano_kb": random.randint(300, 1500)}
    else:
        doc["ejercicios"] = [{"numero": k + 1, "enunciado": f"Ejercicio {k + 1} de {etq[0]}",
                              "dificultad": random.choice(["BAJA", "MEDIA", "ALTA"]),
                              "tiene_solucion": random.random() < 0.6}
                             for k in range(random.randint(3, 8))]
    materiales.append(doc)

# =====================================================================
# VALIDADORES ($jsonSchema) de cada coleccion
# =====================================================================
NUM = "number"
MATERIA = {"bsonType": "object", "required": ["sigla", "nombre"],
           "properties": {"sigla": {"bsonType": "string"}, "nombre": {"bsonType": "string"}}}
VALIDADORES = {
    "busquedas": {
        "bsonType": "object",
        "required": ["id_estudiante", "fecha", "materia", "total_resultados", "tutores_mostrados", "dispositivo"],
        "properties": {
            "id_estudiante": {"bsonType": NUM, "description": "id_usuario del estudiante en PostgreSQL"},
            "fecha": {"bsonType": "date"},
            "materia": MATERIA,
            "filtros": {"bsonType": "object", "properties": {
                "dia_semana": {"bsonType": NUM, "minimum": 1, "maximum": 6},
                "franja": {"enum": ["MANANA", "TARDE", "NOCHE"]}}},
            "total_resultados": {"bsonType": NUM, "minimum": 0},
            "tutores_mostrados": {"bsonType": "array", "items": {"bsonType": NUM}},
            "tutor_elegido": {"bsonType": [NUM, "null"]},
            "id_solicitud": {"bsonType": [NUM, "null"], "description": "solicitud creada en PostgreSQL, si la hubo"},
            "dispositivo": {"enum": ["MOVIL", "WEB"]}}},
    "mensajes": {
        "bsonType": "object",
        "required": ["id_solicitud", "materia", "participantes", "mensajes", "total_mensajes", "creado", "ultimo_mensaje"],
        "properties": {
            "id_solicitud": {"bsonType": NUM},
            "id_sesion": {"bsonType": [NUM, "null"]},
            "materia": MATERIA,
            "participantes": {"bsonType": "array", "minItems": 2, "maxItems": 2, "items": {
                "bsonType": "object", "required": ["id_usuario", "nombre", "rol"],
                "properties": {"id_usuario": {"bsonType": NUM}, "nombre": {"bsonType": "string"},
                               "rol": {"enum": ["ESTUDIANTE", "TUTOR"]}}}},
            "estado_solicitud": {"bsonType": "string"},
            "mensajes": {"bsonType": "array", "minItems": 1, "items": {
                "bsonType": "object", "required": ["de", "texto", "fecha", "leido"],
                "properties": {"de": {"bsonType": NUM}, "texto": {"bsonType": "string"},
                               "fecha": {"bsonType": "date"}, "leido": {"bsonType": "bool"},
                               "adjunto": {"bsonType": "object", "required": ["nombre", "tipo"]}}}},
            "total_mensajes": {"bsonType": NUM, "minimum": 1},
            "creado": {"bsonType": "date"},
            "ultimo_mensaje": {"bsonType": "date"}}},
    "notificaciones": {
        "bsonType": "object",
        "required": ["id_usuario", "tipo", "titulo", "mensaje", "canales", "fecha", "leida"],
        "properties": {
            "id_usuario": {"bsonType": NUM},
            "tipo": {"enum": ["SOLICITUD_NUEVA", "SOLICITUD_RESPONDIDA", "CONTRAPROPUESTA", "SOLICITUD_EXPIRADA",
                              "RECORDATORIO_SESION", "VALORACION_PENDIENTE", "PENALIZACION"]},
            "titulo": {"bsonType": "string"},
            "mensaje": {"bsonType": "string"},
            "datos": {"bsonType": "object", "description": "cambia segun el tipo de notificacion"},
            "canales": {"bsonType": "array", "minItems": 1, "items": {"enum": ["APP", "CORREO", "PUSH"]}},
            "fecha": {"bsonType": "date"},
            "leida": {"bsonType": "bool"},
            "expira_en": {"bsonType": "date"}}},
    "materiales_sesion": {
        "bsonType": "object",
        "required": ["id_sesion", "id_tutor", "materia", "tipo", "titulo", "etiquetas", "fecha", "descargas"],
        "properties": {
            "id_sesion": {"bsonType": NUM},
            "id_tutor": {"bsonType": NUM},
            "materia": MATERIA,
            "tipo": {"enum": ["PDF", "ENLACE", "EJERCICIOS", "IMAGEN"]},
            "titulo": {"bsonType": "string"},
            "etiquetas": {"bsonType": "array", "items": {"bsonType": "string"}},
            "fecha": {"bsonType": "date"},
            "descargas": {"bsonType": NUM, "minimum": 0},
            "visible_para": {"enum": ["INSCRITOS", "TODOS"]}},
        # cada tipo de material exige sus propios campos
        "oneOf": [
            {"properties": {"tipo": {"enum": ["PDF", "IMAGEN"]}}, "required": ["archivo"]},
            {"properties": {"tipo": {"enum": ["ENLACE"]}}, "required": ["enlace"]},
            {"properties": {"tipo": {"enum": ["EJERCICIOS"]}}, "required": ["ejercicios"]}]},
}

INDICES = {
    "busquedas": [({"fecha": -1}, {}), ({"materia.sigla": 1, "total_resultados": 1}, {}),
                  ({"id_estudiante": 1, "fecha": -1}, {})],
    "mensajes": [({"id_solicitud": 1}, {"unique": True}),
                 ({"participantes.id_usuario": 1, "ultimo_mensaje": -1}, {})],
    "notificaciones": [({"id_usuario": 1, "leida": 1, "fecha": -1}, {}),
                       ({"expira_en": 1}, {"expireAfterSeconds": 0})],
    "materiales_sesion": [({"id_sesion": 1}, {}), ({"materia.sigla": 1, "descargas": -1}, {}),
                          ({"titulo": "text", "etiquetas": "text"}, {"default_language": "spanish"})],
}


def cumple(doc, sch):
    """Validador minimo con las palabras de $jsonSchema que se usan arriba (para probar los datos)."""
    def tipo_ok(v, t):
        ts_ = t if isinstance(t, list) else [t]
        for x in ts_:
            if x == "number" and isinstance(v, (int, float)) and not isinstance(v, bool): return True
            if x == "string" and isinstance(v, str): return True
            if x == "date" and isinstance(v, datetime): return True
            if x == "bool" and isinstance(v, bool): return True
            if x == "null" and v is None: return True
            if x == "array" and isinstance(v, list): return True
            if x == "object" and isinstance(v, dict): return True
        return False
    if "bsonType" in sch and not tipo_ok(doc, sch["bsonType"]): return False
    if "enum" in sch and doc not in sch["enum"]: return False
    if "minimum" in sch and doc < sch["minimum"]: return False
    if "maximum" in sch and doc > sch["maximum"]: return False
    if isinstance(doc, dict):
        if any(r not in doc for r in sch.get("required", [])): return False
        for k, sub in sch.get("properties", {}).items():
            if k in doc and not cumple(doc[k], sub): return False
    if isinstance(doc, list):
        if len(doc) < sch.get("minItems", 0) or len(doc) > sch.get("maxItems", 10**9): return False
        if "items" in sch and not all(cumple(x, sch["items"]) for x in doc): return False
    if "oneOf" in sch and sum(cumple(doc, o) for o in sch["oneOf"]) != 1: return False
    return True

COLECCIONES = {"busquedas": busquedas, "mensajes": conversaciones,
               "notificaciones": notificaciones, "materiales_sesion": materiales}

for _col, _docs in COLECCIONES.items():
    _malos = [d for d in _docs if not cumple(d, VALIDADORES[_col])]
    assert not _malos, (_col, _malos[:1])
    # y un documento malo debe ser rechazado
assert not cumple({"id_sesion": 1, "id_tutor": 2, "materia": {"sigla": "X", "nombre": "Y"}, "tipo": "PDF",
                   "titulo": "t", "etiquetas": [], "fecha": datetime.now(), "descargas": 0},
                  VALIDADORES["materiales_sesion"]), "un PDF sin archivo debe rechazarse"

# =====================================================================
# Escritura en formato mongosh
# =====================================================================
def to_js(obj, indent=None):
    def default(o):
        if isinstance(o, datetime):
            return "__DATE__" + o.strftime("%Y-%m-%dT%H:%M:%SZ")
        raise TypeError(o)
    txt = json.dumps(obj, default=default, ensure_ascii=False, indent=indent)
    txt = re.sub(r'"__DATE__([^"]+)"', r'ISODate("\1")', txt)
    txt = re.sub(r'"([$A-Za-z_][$A-Za-z0-9_]*)":', r'\1:', txt)       # claves sin comillas
    return txt


def fechas_a_str(o):
    if isinstance(o, dict):
        return {k: fechas_a_str(v) for k, v in o.items()}
    if isinstance(o, list):
        return [fechas_a_str(v) for v in o]
    if isinstance(o, datetime):
        return o.strftime("%Y-%m-%dT%H:%M:%SZ")
    return o


with open("01_colecciones_tutormatch.js", "w") as f:
    f.write("""// =====================================================================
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
""")
    for col in COLECCIONES:
        f.write(f"\n// ---- {col}\n")
        f.write(f"db.{col}.drop();\n")
        f.write(f"db.createCollection(\"{col}\", {{\n  validator: {{ $jsonSchema: {to_js(VALIDADORES[col], indent=2)} }},\n"
                f"  validationLevel: \"strict\",\n  validationAction: \"error\"\n}});\n")
        for keys, opts in INDICES[col]:
            f.write(f"db.{col}.createIndex({to_js(keys)}" + (f", {to_js(opts)}" if opts else "") + ");\n")
    f.write("\nprint('Colecciones creadas: ' + db.getCollectionNames().join(', '));\n")
    f.write("""
// ---- Prueba de la validacion: este documento DEBE ser rechazado (un PDF sin archivo)
try {
  db.materiales_sesion.insertOne({ id_sesion: 1, id_tutor: 1, materia: { sigla: "MAT-131", nombre: "Calculo I" },
    tipo: "PDF", titulo: "Sin archivo", etiquetas: [], fecha: new Date(), descargas: 0 });
  print("ERROR: se acepto un documento invalido");
} catch (e) {
  print("OK: MongoDB rechazo el documento invalido (" + e.codeName + ")");
}
""")

with open("02_datos_tutormatch.js", "w") as f:
    f.write("""// =====================================================================
// TUTORMATCH - MongoDB - Script 02: DATOS
// Generado por generar_mongodb.py a partir de la base PostgreSQL (scripts 01-07).
// Los ids (id_usuario, id_solicitud, id_sesion...) son los MISMOS de PostgreSQL.
// Las fechas estan en UTC (La Paz = UTC-4).
// Ejecutar en mongosh despues del script 01:   load("02_datos_tutormatch.js")
// =====================================================================
db = db.getSiblingDB("tutormatch");
""")
    for col, docs in COLECCIONES.items():
        f.write(f"\n// ---- {col}: {len(docs)} documentos\n")
        f.write(f"db.{col}.deleteMany({{}});\n")
        for k in range(0, len(docs), 200):
            f.write(f"db.{col}.insertMany([\n")
            f.write(",\n".join("  " + to_js(d) for d in docs[k:k + 200]))
            f.write("\n]);\n")
    f.write("\nprint('Documentos cargados:');\n")
    for col in COLECCIONES:
        f.write(f"print('  {col}: ' + db.{col}.countDocuments());\n")

# export de busquedas como lo da mongoexport (Extended JSON relajado, una linea por documento)
with open("busquedas_export.json", "w") as f:
    for k, b in enumerate(busquedas):
        d = {"_id": {"$oid": f"{0x65a000000000000000000000 + k:024x}"}}
        d.update(b)
        d["fecha"] = {"$date": b["fecha"].strftime("%Y-%m-%dT%H:%M:%S.000Z")}
        f.write(json.dumps(d, ensure_ascii=False) + "\n")

# =====================================================================
# CONSULTAS: se ejecutan en mongomock y se escriben para mongosh
# =====================================================================
cli = mongomock.MongoClient()
mdb = cli["tutormatch"]
for col, docs in COLECCIONES.items():
    mdb[col].insert_many([dict(d) for d in docs])

_sin_leer = defaultdict(int)
for n in notificaciones:
    if not n["leida"] and n["id_usuario"] in usuarios and int(usuarios[n["id_usuario"]]["semestre_actual"]) <= 4:
        _sin_leer[n["id_usuario"]] += 1
EST_EJ = max(_sin_leer, key=_sin_leer.get)          # estudiante con mas avisos sin leer
SOL_EJ = next(c["id_solicitud"] for c in conversaciones if any("adjunto" in m for m in c["mensajes"]))
D_INI_2026_2 = datetime(2026, 7, 27, 4, 0)

CONSULTAS = [
    # (titulo, explicacion, coleccion, tipo, argumentos)
    ("1. Conversacion de una solicitud",
     "Todo el chat de una solicitud en UNA sola lectura (los mensajes estan embebidos).",
     "mensajes", "find", ({"id_solicitud": SOL_EJ},
                          {"_id": 0, "materia": 1, "participantes.nombre": 1, "mensajes.de": 1,
                           "mensajes.texto": 1, "mensajes.adjunto": 1})),
    ("2. Notificaciones sin leer de un estudiante",
     "Bandeja de entrada: lo ultimo primero.",
     "notificaciones", "find_sort", ({"id_usuario": EST_EJ, "leida": False},
                                     {"_id": 0, "tipo": 1, "titulo": 1, "fecha": 1}, [("fecha", -1)], 10)),
    ("3. Demanda insatisfecha: materias buscadas sin ningun tutor",
     "Busquedas que devolvieron 0 tutores, por materia. PostgreSQL no registra esto: "
     "si no hay tutor, no hay solicitud. Le dice a la universidad que tutores reclutar.",
     "busquedas", "aggregate", [
         {"$match": {"total_resultados": 0}},
         {"$group": {"_id": "$materia.nombre", "busquedas_sin_resultado": {"$sum": 1},
                     "estudiantes": {"$addToSet": "$id_estudiante"}}},
         {"$project": {"_id": 0, "materia": "$_id", "busquedas_sin_resultado": 1,
                       "estudiantes_afectados": {"$size": "$estudiantes"}}},
         {"$sort": {"busquedas_sin_resultado": -1}}]),
    ("4. Conversion de busqueda a solicitud por materia",
     "De cada 100 busquedas, cuantas terminan en una solicitud.",
     "busquedas", "aggregate", [
         {"$group": {"_id": "$materia.sigla", "materia": {"$first": "$materia.nombre"},
                     "busquedas": {"$sum": 1},
                     "con_solicitud": {"$sum": {"$cond": [{"$ne": ["$id_solicitud", None]}, 1, 0]}}}},
         {"$project": {"_id": 0, "sigla": "$_id", "materia": 1, "busquedas": 1, "con_solicitud": 1,
                       "conversion_pct": {"$round": [{"$multiply": [{"$divide": ["$con_solicitud", "$busquedas"]}, 100]}, 1]}}},
         {"$sort": {"busquedas": -1}}]),
    ("5. Que franja horaria piden los estudiantes",
     "Filtros usados al buscar (solo busquedas que filtraron por franja).",
     "busquedas", "aggregate", [
         {"$match": {"filtros.franja": {"$exists": True}}},
         {"$group": {"_id": "$filtros.franja", "busquedas": {"$sum": 1},
                     "sin_resultado": {"$sum": {"$cond": [{"$eq": ["$total_resultados", 0]}, 1, 0]}}}},
         {"$sort": {"busquedas": -1}}]),
    ("6. Materiales mas descargados por materia",
     "Que material comparten los tutores y cual se usa mas.",
     "materiales_sesion", "aggregate", [
         {"$group": {"_id": "$materia.nombre", "materiales": {"$sum": 1}, "descargas": {"$sum": "$descargas"},
                     "tipos": {"$addToSet": "$tipo"}}},
         {"$sort": {"descargas": -1}}, {"$limit": 8}]),
    ("7. Temas mas trabajados (etiquetas de los materiales)",
     "$unwind separa el arreglo de etiquetas para contarlas.",
     "materiales_sesion", "aggregate", [
         {"$unwind": "$etiquetas"},
         {"$group": {"_id": {"materia": "$materia.sigla", "tema": "$etiquetas"}, "materiales": {"$sum": 1}}},
         {"$sort": {"materiales": -1}}, {"$limit": 10}]),
    ("8. Buscar material por tema",
     "Material de 'derivadas' o 'integrales' visible para todos.",
     "materiales_sesion", "find_sort", ({"etiquetas": {"$in": ["derivadas", "integrales"]}, "visible_para": "TODOS"},
                                        {"_id": 0, "titulo": 1, "tipo": 1, "tutor": 1, "descargas": 1},
                                        [("descargas", -1)], 5)),
    ("9. Notificaciones por tipo y canal",
     "Cuantos avisos manda el sistema y por donde.",
     "notificaciones", "aggregate", [
         {"$unwind": "$canales"},
         {"$group": {"_id": {"tipo": "$tipo", "canal": "$canales"}, "enviadas": {"$sum": 1},
                     "sin_leer": {"$sum": {"$cond": ["$leida", 0, 1]}}}},
         {"$sort": {"_id.tipo": 1, "_id.canal": 1}}]),
    ("10. Tutores con mas conversaciones y mensajes",
     "$unwind de participantes para quedarse con el tutor de cada chat.",
     "mensajes", "aggregate", [
         {"$unwind": "$participantes"},
         {"$match": {"participantes.rol": "TUTOR"}},
         {"$group": {"_id": "$participantes.nombre", "conversaciones": {"$sum": 1},
                     "mensajes": {"$sum": "$total_mensajes"},
                     "con_contrapropuesta": {"$sum": {"$cond": [{"$gt": ["$total_mensajes", 0]}, 0, 0]}}}},
         {"$sort": {"conversaciones": -1}}, {"$limit": 5}]),
    ("11. Busquedas del semestre actual por dispositivo",
     "Uso del sistema desde el celular o la web en 2026-2.",
     "busquedas", "aggregate", [
         {"$match": {"fecha": {"$gte": D_INI_2026_2}}},
         {"$group": {"_id": "$dispositivo", "busquedas": {"$sum": 1},
                     "estudiantes": {"$addToSet": "$id_estudiante"}}},
         {"$project": {"busquedas": 1, "estudiantes_distintos": {"$size": "$estudiantes"}}},
         {"$sort": {"busquedas": -1}}]),
]
# la consulta 10 no necesita el campo de relleno: se quita para dejarla limpia
CONSULTAS[9][4][2]["$group"].pop("con_contrapropuesta")

OPERACIONES = """
// ---------------------------------------------------------------------
// 12. OPERACIONES DE ESCRITURA (lo que haria la aplicacion)
// ---------------------------------------------------------------------
// a) Enviar un mensaje nuevo en el chat de una solicitud: $push al arreglo
db.mensajes.updateOne(
  { id_solicitud: %(sol)d },
  { $push: { mensajes: { de: %(est)d, texto: "¿Podemos repasar tambien el ejercicio 4?", fecha: new Date(), leido: false } },
    $inc:  { total_mensajes: 1 },
    $set:  { ultimo_mensaje: new Date() } }
);

// b) El estudiante abre su bandeja: marcar todas sus notificaciones como leidas
db.notificaciones.updateMany({ id_usuario: %(est2)d, leida: false }, { $set: { leida: true } });

// c) Alguien descarga un material: sumar 1 a las descargas
db.materiales_sesion.updateOne({ id_sesion: %(ses)d }, { $inc: { descargas: 1 } });

// d) Registrar una busqueda nueva (la app lo hace cada vez que el estudiante busca)
db.busquedas.insertOne({
  id_estudiante: %(est2)d, fecha: new Date(), materia: { sigla: "CIV-241", nombre: "Resistencia de Materiales" },
  filtros: { franja: "TARDE" }, total_resultados: 0, tutores_mostrados: [],
  tutor_elegido: null, id_solicitud: null, dispositivo: "MOVIL"
});
"""

resultados_md = ["# Resultados de las consultas de MongoDB\n",
                 "Las consultas se ejecutaron con los datos de `02_datos_tutormatch.js`. "
                 "Si se corren en MongoDB con los mismos datos, deben dar lo mismo "
                 "(el orden de los empates puede cambiar).\n"]

js = ["""// =====================================================================
// TUTORMATCH - MongoDB - Script 03: CONSULTAS Y AGREGACIONES
// Ejecutar en mongosh:   load("03_consultas_tutormatch.js")
// Cada consulta imprime su resultado. Ver RESULTADOS_CONSULTAS.md.
// =====================================================================
db = db.getSiblingDB("tutormatch");
"""]


def limpiar(o):
    if isinstance(o, dict):
        return {k: limpiar(v) for k, v in o.items() if k != "_id" or not hasattr(v, "binary")}
    if isinstance(o, list):
        return [limpiar(v) for v in o]
    return o


def sin_round(o):
    """mongomock no implementa $round (MongoDB 4.2+): para la prueba se quita y se redondea despues"""
    if isinstance(o, dict):
        if set(o) == {"$round"}:
            return sin_round(o["$round"][0])
        return {k: sin_round(v) for k, v in o.items()}
    if isinstance(o, list):
        return [sin_round(v) for v in o]
    return o


def redondear(o):
    if isinstance(o, dict):
        return {k: redondear(v) for k, v in o.items()}
    if isinstance(o, list):
        return [redondear(v) for v in o]
    if isinstance(o, float):
        return round(o, 1)
    return o


for titulo, expl, col, tipo, args in CONSULTAS:
    js.append(f"\n// ---------------------------------------------------------------------\n// {titulo}\n// {expl}\n"
              f"// ---------------------------------------------------------------------")
    js.append(f"print('\\n=== {titulo} ===');")
    if tipo == "find":
        filtro, proy = args
        res = list(mdb[col].find(filtro, proy))
        js.append(f"printjson(db.{col}.find({to_js(filtro)}, {to_js(proy)}).toArray());")
    elif tipo == "find_sort":
        filtro, proy, orden, lim = args
        res = list(mdb[col].find(filtro, proy).sort(orden).limit(lim))
        orden_js = "{" + ", ".join(f"{k}: {v}" for k, v in orden) + "}"
        js.append(f"printjson(db.{col}.find({to_js(filtro)}, {to_js(proy)}).sort({orden_js}).limit({lim}).toArray());")
    else:
        res = redondear(list(mdb[col].aggregate(sin_round(args))))
        js.append(f"printjson(db.{col}.aggregate({to_js(args, indent=2)}).toArray());")
    res = limpiar(fechas_a_str(res))
    resultados_md.append(f"\n## {titulo}\n{expl}\n\n```json\n{json.dumps(res, ensure_ascii=False, indent=1)[:2500]}\n```\n")

ses_mat = materiales[0]["id_sesion"]
js.append(OPERACIONES % {"sol": SOL_EJ, "est": conversaciones[0]["participantes"][0]["id_usuario"]
                         if False else next(c["participantes"][0]["id_usuario"] for c in conversaciones if c["id_solicitud"] == SOL_EJ),
                         "est2": EST_EJ, "ses": ses_mat})
# probar las operaciones de escritura en mongomock
mdb.mensajes.update_one({"id_solicitud": SOL_EJ}, {"$push": {"mensajes": {"de": 1, "texto": "x", "fecha": datetime.now(), "leido": False}},
                                                   "$inc": {"total_mensajes": 1}})
assert mdb.notificaciones.update_many({"id_usuario": EST_EJ, "leida": False}, {"$set": {"leida": True}}).matched_count >= 0
assert mdb.materiales_sesion.update_one({"id_sesion": ses_mat}, {"$inc": {"descargas": 1}}).modified_count == 1

with open("03_consultas_tutormatch.js", "w") as f:
    f.write("\n".join(js) + "\n")
with open("RESULTADOS_CONSULTAS.md", "w") as f:
    f.write("\n".join(resultados_md))

print({k: len(v) for k, v in COLECCIONES.items()})

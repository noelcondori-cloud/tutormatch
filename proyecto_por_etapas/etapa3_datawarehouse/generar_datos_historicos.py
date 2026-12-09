#!/usr/bin/env python3
"""
TutorMatch - Generador del script 06_datos_historicos.sql
Simula 4 semestres de uso (2025-1, 2025-2, 2026-1 y 2026-2) respetando las
reglas del sistema: horarios libres de aulas, horas publicadas por el tutor,
semestres permitidos, 10 h/semana por tutor, penalizaciones, suspensiones,
tutores en revision, etc. Es determinista (semilla fija): siempre genera
el mismo archivo.

Uso:  python3 generar_datos_historicos.py > 06_datos_historicos.sql
"""
import random
import unicodedata
from datetime import date, datetime, timedelta

random.seed(2026)
CORTE = datetime(2026, 12, 8, 0, 0)          # "hoy": lo anterior ya ocurrio

# ---------------------------------------------------------------- periodos
def lunes_desde(d):
    return d + timedelta(days=(7 - d.weekday()) % 7)

PERIODOS = []          # idx 0 = 2026-2 (vigente) ... idx 9 = 2022-1
for g in range(2026, 2021, -1):
    for n in (2, 1):
        if n == 1:
            ini = lunes_desde(date(g, 2, 1)); fin = date(g, 6, 20)
        else:
            ini = lunes_desde(date(g, 7, 25)); fin = date(g, 12, 12)
        PERIODOS.append((g, n, ini, fin))
PERIODOS[0] = (2026, 2, date(2026, 7, 27), date(2026, 12, 12))   # ya existe (01b)
ACTIVOS = [3, 2, 1, 0]                                           # periodos con uso

# ---------------------------------------------------------------- catalogos
CARRERAS = ["Ingenieria de Sistemas", "Ingenieria Industrial", "Ingenieria Civil"]
SIS, IND, CIV = 0, 1, 2
# sigla, nombre, critica, taller, {carrera: semestre}, peso de demanda
MATERIAS = [
    ("MAT-131", "Calculo I",                       True,  False, {SIS: 1, IND: 1, CIV: 1}, 10),
    ("MAT-133", "Algebra Lineal",                  True,  False, {SIS: 1, IND: 1, CIV: 1}, 7),
    ("SIS-111", "Introduccion a la Programacion",  True,  False, {SIS: 1, IND: 2},         8),
    ("MAT-132", "Calculo II",                      True,  False, {SIS: 2, IND: 2, CIV: 2}, 8),
    ("FIS-111", "Fisica I",                        True,  False, {SIS: 2, IND: 2, CIV: 2}, 8),
    ("SIS-112", "Programacion Orientada a Objetos",False, False, {SIS: 2},                 5),
    ("MAT-134", "Ecuaciones Diferenciales",        True,  False, {SIS: 3, IND: 3, CIV: 3}, 6),
    ("FIS-112", "Fisica II",                       False, False, {SIS: 3, IND: 3, CIV: 3}, 4),
    ("SIS-211", "Estructuras de Datos",            True,  False, {SIS: 3},                 5),
    ("MAT-251", "Probabilidad y Estadistica",      False, False, {SIS: 4, IND: 4, CIV: 4}, 5),
    ("SIS-220", "Base de Datos I",                 False, False, {SIS: 4, IND: 5},         4),
    ("SIS-221", "Base de Datos II",                False, False, {SIS: 5},                 4),
    ("IND-231", "Investigacion Operativa I",       False, False, {IND: 5, SIS: 6},         3),
    ("CIV-241", "Resistencia de Materiales",       True,  False, {CIV: 5},                 4),
    ("TGR-901", "Taller de Grado I",               False, True,  {SIS: 9, IND: 9, CIV: 9}, 0),
]
MAT_IDX = {m[0]: i for i, m in enumerate(MATERIAS)}

# Aulas: las 3 del PDF (01b) + 2 del Bloque A. Horarios libres (dia, ini, fin).
AULAS = {
    "C9":  ("Bloque C", 2, 35, "AULA",         [(1, 9, 11), (3, 14, 16), (5, 10, 12)]),
    "C10": ("Bloque C", 2, 35, "AULA",         [(2, 7, 9), (4, 11, 13), (6, 9, 12)]),
    "C11": ("Bloque C", 2, 25, "AULA",         [(1, 15, 17), (3, 8, 10), (5, 16, 18)]),
    "A12": ("Bloque A", 1, 12, "SALA_ESTUDIO", [(2, 14, 17), (4, 14, 17), (6, 8, 11)]),
    "A14": ("Bloque A", 1, 30, "LABORATORIO",  [(1, 18, 20), (3, 18, 20), (5, 8, 10)]),
}
SLOTS = [(a, d, i, f) for a, v in AULAS.items() for (d, i, f) in v[4]]

NOMBRES = ["Ana", "Luis", "Carla", "Diego", "Valeria", "Jorge", "Camila", "Andres", "Lucia",
           "Mateo", "Sofia", "Rodrigo", "Daniela", "Sergio", "Paola", "Marco", "Fernanda",
           "Gabriel", "Natalia", "Ivan", "Mariana", "Pablo", "Adriana", "Bruno", "Gabriela",
           "Hugo", "Alejandra", "Ricardo", "Micaela", "Javier"]
APELLIDOS = ["Mamani", "Quispe", "Flores", "Rojas", "Vargas", "Gutierrez", "Choque", "Lopez",
             "Fernandez", "Torrez", "Condori", "Mendoza", "Rios", "Paredes", "Salazar",
             "Aguilar", "Castro", "Navarro", "Limachi", "Ticona", "Alvarez", "Herrera",
             "Morales", "Siles", "Arce", "Calle", "Pinto", "Zeballos"]

def ascii_(s):
    return unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode().lower()

def q(v):
    """valor SQL"""
    if v is None: return "NULL"
    if isinstance(v, bool): return "true" if v else "false"
    if isinstance(v, (int, float)): return str(v)
    if isinstance(v, datetime): return "'" + v.strftime("%Y-%m-%d %H:%M:%S") + "'"
    if isinstance(v, date): return "'" + v.isoformat() + "'"
    return "'" + str(v).replace("'", "''") + "'"

def per_sql(idx):
    g, n, _, _ = PERIODOS[idx]
    return f"(SELECT id_periodo FROM periodo_academico WHERE gestion={g} AND numero={n})"

ADM = "(SELECT id_usuario FROM usuario WHERE codigo_universitario='ADM001')"
ENC_ID = 5001

# ---------------------------------------------------------------- estudiantes
ESTUDIANTES = {}     # id -> dict
next_id = 1001
reparto = [(SIS, 46), (IND, 26), (CIV, 20)]
usados = set()
for car, n in reparto:
    for _ in range(n):
        while True:
            nom = random.choice(NOMBRES); ap = random.choice(APELLIDOS); am = random.choice(APELLIDOS)
            if (nom, ap, am) not in usados: break
        usados.add((nom, ap, am))
        sem = random.choices(range(1, 11), weights=[14, 13, 12, 11, 10, 9, 8, 8, 7, 4])[0]
        ESTUDIANTES[next_id] = dict(
            id=next_id, nom=nom, ap=ap, am=am, carrera=car, sem=sem,
            codigo=str(60000 + next_id), correo=f"{ascii_(nom)}.{ascii_(ap)}{next_id % 1000}@ucb.edu.bo",
            tel=f"7{random.randint(1000000, 9999999)}" if random.random() < 0.85 else None,
            registro=datetime.combine(PERIODOS[min(sem - 1, 9)][2], datetime.min.time()) - timedelta(days=random.randint(3, 20)),
            falta=0.30 if random.random() < 0.05 else 0.025,      # prob. de no asistir
            indice=100, estado="ACTIVO", tutor=False)
        next_id += 1

def sem_en(est, p):           # semestre que cursaba en el periodo p
    return est["sem"] - p

def plan_sem(mat_i, car):
    return MATERIAS[mat_i][4].get(car)

# ---------------------------------------------------------------- tutores
cands = [e for e in ESTUDIANTES.values() if 5 <= e["sem"] <= 9]
random.shuffle(cands)
TUTORES = {}
HISTORIAL = []          # (id_hist, est, mat_i, periodo_idx, nota, fecha)
TUTOR_MATERIA = []      # dicts
hid = 1001
for e in cands:
    if len(TUTORES) >= 17: break
    s, car = e["sem"], e["carrera"]
    posibles = []
    for i, m in enumerate(MATERIAS):
        k = plan_sem(i, car)
        if k is None or m[3]: continue
        p_first = min(3, s - 3, s - k - 1)
        if p_first < 0: continue
        posibles.append((i, k, p_first))
    if len(posibles) < 2: continue
    pesos = [MATERIAS[i][5] for i, _, _ in posibles]
    elegidas = {}
    while len(elegidas) < min(len(posibles), random.choice([2, 2, 3])):
        x = random.choices(posibles, weights=pesos)[0]
        elegidas[x[0]] = x
    calidad = random.choice([4.6, 4.4, 4.2, 4.0, 3.9, 3.7, 3.5])
    e["tutor"] = True
    TUTORES[e["id"]] = dict(id=e["id"], calidad=calidad, puntual=random.uniform(-0.3, 0.4),
                            falla=0.006, materias={}, alta=None, estado="ACTIVO", bloques=[])
    for i, k, p_first in elegidas.values():
        took = s - k
        g, n, ini, fin = PERIODOS[min(took, 9)]
        fecha_nota = datetime.combine(fin, datetime.min.time()) + timedelta(days=10, hours=10)
        HISTORIAL.append((hid, e["id"], i, min(took, 9), round(random.uniform(81, 98), 1), fecha_nota))
        fsol = datetime.combine(PERIODOS[p_first][2], datetime.min.time()) - timedelta(days=12, hours=-9)
        TUTOR_MATERIA.append(dict(tutor=e["id"], mat=i, hist=hid, estado="APROBADO",
                                  fsol=fsol, fval=fsol + timedelta(days=2, hours=3), p_first=p_first,
                                  obs="Nota verificada en kardex"))
        TUTORES[e["id"]]["materias"][i] = dict(p_first=p_first, calidad=calidad + random.uniform(-0.6, 0.4))
        alta = fsol + timedelta(days=2, hours=3)
        if TUTORES[e["id"]]["alta"] is None or alta < TUTORES[e["id"]]["alta"]:
            TUTORES[e["id"]]["alta"] = alta
        hid += 1

# perfiles especiales para que el analisis muestre casos reales
tlist = list(TUTORES.values())
tlist[3]["calidad"] = 2.6                       # termina EN_REVISION
for m in tlist[3]["materias"].values(): m["calidad"] = 2.6
tlist[5]["falla"] = 0.10                        # falta seguido -> suspendido

# Habilitaciones pendientes / rechazadas (diciembre 2026)
extra = [e for e in ESTUDIANTES.values() if 4 <= e["sem"] <= 8 and not e["tutor"]][:4]
for j, e in enumerate(extra):
    i = next(i for i, m in enumerate(MATERIAS) if plan_sem(i, e["carrera"]) and plan_sem(i, e["carrera"]) < e["sem"] and not m[3])
    took = e["sem"] - plan_sem(i, e["carrera"])
    fin = PERIODOS[min(took, 9)][3]
    HISTORIAL.append((hid, e["id"], i, min(took, 9), round(random.uniform(80, 92), 1),
                      datetime.combine(fin, datetime.min.time()) + timedelta(days=10, hours=11)))
    fsol = datetime(2026, 12, 2 + j, 10, 15)
    TUTOR_MATERIA.append(dict(tutor=e["id"], mat=i, hist=hid,
                              estado="RECHAZADO" if j == 3 else "PENDIENTE", fsol=fsol,
                              fval=fsol + timedelta(days=1) if j == 3 else None, p_first=None,
                              obs="Tiene un conflicto de interes como auxiliar de la materia" if j == 3 else None,
                              nuevo=True))
    hid += 1
# los de las habilitaciones pendientes deben ser tutores (registro de tutor)
for t in TUTOR_MATERIA:
    if t.get("nuevo") and t["tutor"] not in TUTORES:
        ESTUDIANTES[t["tutor"]]["tutor"] = True
        TUTORES[t["tutor"]] = dict(id=t["tutor"], calidad=4.0, puntual=0, falla=0, materias={},
                                   alta=t["fsol"] - timedelta(days=1), estado="ACTIVO", bloques=[])

# Notas de otros estudiantes (el encargado carga el kardex): algunas, para el bronce
for e in random.sample(list(ESTUDIANTES.values()), 40):
    for i, m in enumerate(MATERIAS):
        k = plan_sem(i, e["carrera"])
        if k and k < e["sem"] and not m[3] and random.random() < 0.3:
            took = e["sem"] - k
            if any(h[1] == e["id"] and h[2] == i for h in HISTORIAL): continue
            fin = PERIODOS[min(took, 9)][3]
            HISTORIAL.append((hid, e["id"], i, min(took, 9), round(random.uniform(51, 95), 1),
                              datetime.combine(fin, datetime.min.time()) + timedelta(days=10, hours=12)))
            hid += 1

# Disponibilidad: cada tutor publica 3 bloques (iguales a horarios libres de aulas)
DISP = []   # (id, tutor, dia, ini, fin, activo, slot)
did = 1001
for t in TUTORES.values():
    if not t["materias"]: continue
    slots = SLOTS[:]; random.shuffle(slots)
    for sl in slots:
        if len(t["bloques"]) >= 3: break
        a, d, i, f = sl
        if any(b[2] == d and not (f <= b[3] or i >= b[4]) for b in t["bloques"]): continue
        blk = (did, t["id"], d, i, f, True, sl)
        t["bloques"].append(blk); DISP.append(blk); did += 1

# Conflictos de interes
CONFLICTOS = []
for t in random.sample([t for t in TUTORES.values() if t["materias"]], 3):
    e = random.choice([x for x in ESTUDIANTES.values() if x["id"] != t["id"] and x["carrera"] == ESTUDIANTES[t["id"]]["carrera"]])
    CONFLICTOS.append((e["id"], t["id"], random.choice(["FAMILIAR", "PAREJA", "AUXILIAR_DOCENCIA"])))
CONF = {(a, b) for a, b, _ in CONFLICTOS}

# ---------------------------------------------------------------- simulacion
SESIONES, INSCR, SOLIC, CANCEL, PENAL, VALOR, REPORT, BITAC = [], [], [], [], [], [], [], []
sid, solid, cid, pid, rid = 1001, 1001, 1001, 1001, 1001
ocupado = {}                       # est -> list[(ini, fin)]
horas_semana = {}                  # (tutor, lunes) -> minutos
val_tutor = {}                     # tutor -> [puntuaciones]
TIPOS_PEN = {"LLEGADA_TARDE": 5, "CANCELACION_TARDIA": 10, "CONDUCTA_INAPROPIADA": 15,
             "INASISTENCIA_ESTUDIANTE": 20, "INASISTENCIA_TUTOR": 25}

def libre(est, ini, fin):
    return all(fin <= a or ini >= b for a, b in ocupado.get(est, []))

def penalizar(est, codigo, fecha, sesion=None, cancel=None, detalle=None, anular=None):
    global pid
    e = ESTUDIANTES[est]
    p = dict(id=pid, est=est, tipo=codigo, sesion=sesion, cancel=cancel, fecha=fecha,
             detalle=detalle, estado="VIGENTE", anul=None)
    if anular:
        p["estado"] = "ANULADA"; p["anul"] = anular
    else:
        e["indice"] -= TIPOS_PEN[codigo]
        if e["indice"] < 60 and e["estado"] == "ACTIVO":
            e["estado"] = "SUSPENDIDO"
    PENAL.append(p); pid += 1
    return p

def bitacora(admin, accion, tabla, idr, detalle, fecha):
    BITAC.append((admin, accion, tabla, str(idr), detalle, fecha))

def valorar(t, mat_i, est, fin_ses, ses):
    tm = TUTORES[t]["materias"][mat_i]
    def crit(base):
        return max(1, min(5, round(random.gauss(base, 0.65))))
    d = crit(tm["calidad"] + 0.15); c = crit(tm["calidad"]); pu = crit(tm["calidad"] + TUTORES[t]["puntual"])
    VALOR.append((ses, est, d, c, pu, fin_ses + timedelta(hours=random.randint(1, 140)),
                  random.choice([None, None, "Explico muy bien", "Resolvio todas mis dudas",
                                 "Podria traer mas ejercicios", "Llego un poco tarde", "Muy paciente"])))
    val_tutor.setdefault(t, []).append(round((d + c + pu) / 3, 2))
    v = val_tutor[t]
    if len(v) >= 5 and sum(v) / len(v) < 3.0 and TUTORES[t]["estado"] == "ACTIVO":
        TUTORES[t]["estado"] = "EN_REVISION"

def alumnos_elegibles(t, mat_i, p, ini, fin):
    res = []
    for e in ESTUDIANTES.values():
        if e["id"] == t or e["estado"] != "ACTIVO" or (e["id"], t) in CONF: continue
        k = plan_sem(mat_i, e["carrera"])
        s = sem_en(e, p)
        if k is None or s < 1 or s > 8: continue
        if s not in (k, k + 1): continue
        if ESTUDIANTES[e["id"]]["registro"] > ini - timedelta(days=2): continue
        if not libre(e["id"], ini, fin): continue
        res.append(e["id"])
    return res

BASE = {3: 0.38, 2: 0.48, 1: 0.58, 0: 0.66}
for p in ACTIVOS:
    g, n, pini, pfin = PERIODOS[p]
    semana = 0
    lunes = pini + timedelta(days=7)
    while lunes + timedelta(days=5) <= pfin:
        semana += 1
        # demanda: sube antes de parciales (sem 7-8) y finales (sem 14-17)
        factor = 1.0 + (0.45 if semana in (7, 8) else 0) + (0.6 if semana >= 14 else 0) - (0.35 if semana <= 2 else 0)
        for sl in SLOTS:
            a, d, hi, hf = sl
            dia = lunes + timedelta(days=d - 1)
            if dia > pfin: continue
            if random.random() > min(0.95, BASE[p] * factor): continue
            tutores = [b for b in DISP if b[6] == sl]
            random.shuffle(tutores)
            for blk in tutores:
                t = blk[1]; T = TUTORES[t]
                if T["estado"] != "ACTIVO" or ESTUDIANTES[t]["estado"] != "ACTIVO": continue
                if not (3 <= sem_en(ESTUDIANTES[t], p) <= 9): continue
                mats = [i for i, m in T["materias"].items() if m["p_first"] is not None and m["p_first"] >= p]
                if not mats: continue
                mat_i = random.choices(mats, weights=[MATERIAS[i][5] for i in mats])[0]
                dur = random.choice([x for x in (60, 90, 120) if x <= (hf - hi) * 60])
                ini = datetime.combine(dia, datetime.min.time()) + timedelta(hours=hi)
                fin = ini + timedelta(minutes=dur)
                if horas_semana.get((t, lunes), 0) + dur > 600: continue
                if not libre(t, ini, fin): continue
                grupal = random.random() < 0.3
                elig = alumnos_elegibles(t, mat_i, p, ini, fin)
                if not elig: continue
                if grupal:
                    cupo = random.randint(3, 6)
                    alumnos = random.sample(elig, min(len(elig), random.randint(2, cupo)))
                else:
                    cupo = 1; alumnos = [random.choice(elig)]
                futura = ini >= CORTE
                # ---- crear sesion
                ses = dict(id=sid, tutor=t, mat=mat_i, aula=a, ini=ini, dur=dur,
                           tipo="GRUPAL" if grupal else "INDIVIDUAL", cupo=cupo,
                           tema=random.choice(["Repaso para el parcial", "Ejercicios resueltos",
                                               "Dudas de la ultima clase", "Practica guiada",
                                               "Preparacion del examen final", "Resolucion de la guia"]),
                           estado="PROGRAMADA", creada=ini - timedelta(days=random.randint(2, 6), hours=random.randint(0, 8)))
                horas_semana[(t, lunes)] = horas_semana.get((t, lunes), 0) + dur
                ocupado.setdefault(t, []).append((ini, fin))
                SESIONES.append(ses); sid += 1
                insc = {}
                for al in alumnos:
                    ocupado.setdefault(al, []).append((ini, fin))
                    sol_id = None
                    if not grupal:
                        contra = random.random() < 0.12
                        fsol = ses["creada"] - timedelta(days=random.randint(1, 3), hours=random.randint(1, 10))
                        prop = ini + timedelta(days=7) if contra else ini
                        fres = fsol + timedelta(hours=random.randint(1, 30))
                        if fres > ses["creada"]: fres = ses["creada"]
                        SOLIC.append(dict(id=solid, est=al, tutor=t, mat=mat_i, disp=blk[0], prop=prop,
                                          contra=ini if contra else None, dur=dur, tipo="INDIVIDUAL",
                                          tema=ses["tema"], estado="ACEPTADA", fsol=fsol, fres=fres, motivo=None))
                        sol_id = solid; solid += 1
                    insc[al] = dict(sesion=ses["id"], est=al, sol=sol_id,
                                    fecha=ses["creada"] + timedelta(hours=random.randint(0, 20)) if grupal else ses["creada"],
                                    estado="INSCRITO")
                # solicitudes que no terminaron en sesion
                if not grupal and random.random() < 0.35:
                    otros = [x for x in elig if x not in alumnos]
                    if otros:
                        al = random.choice(otros)
                        est_s = random.choices(["RECHAZADA", "EXPIRADA", "CANCELADA"], weights=[3, 3, 4])[0]
                        if futura:
                            est_s = random.choice(["PENDIENTE", "CONTRAPROPUESTA", "PENDIENTE"])
                        fsol = ses["creada"] - timedelta(days=random.randint(1, 4))
                        if futura:
                            fsol = CORTE - timedelta(hours=random.randint(2, 40))
                        SOLIC.append(dict(id=solid, est=al, tutor=t, mat=mat_i, disp=blk[0], prop=ini,
                                          contra=ini + timedelta(days=7) if est_s == "CONTRAPROPUESTA" else None,
                                          dur=dur, tipo="INDIVIDUAL", tema="Dudas para el parcial", estado=est_s,
                                          fsol=fsol,
                                          fres=fsol + timedelta(hours=random.randint(2, 20)) if est_s in ("RECHAZADA", "CONTRAPROPUESTA") else None,
                                          motivo="El tutor ya tiene ese horario ocupado" if est_s == "RECHAZADA" else None))
                        solid += 1
                # ---- desenlace
                if not futura:
                    r = random.random()
                    if r < T["falla"]:
                        ses["estado"] = "NO_REALIZADA"
                        for i_ in insc.values(): i_["estado"] = "CANCELADO"
                        penalizar(t, "INASISTENCIA_TUTOR", fin + timedelta(minutes=15), sesion=ses["id"],
                                  detalle="El tutor no se presento")
                    elif r < T["falla"] + 0.08:
                        ses["estado"] = "CANCELADA"
                        quien = t if (grupal and random.random() < 0.5) else alumnos[0]
                        horas_antes = random.choices([30, 20, 12, 6, 3, 1.5, 1, 0.5], weights=[4, 4, 4, 3, 3, 1, 1, 1])[0]
                        fcan = ini - timedelta(hours=horas_antes)
                        just = "NINGUNA"; aprob = False
                        if horas_antes < 2 and random.random() < 0.35:
                            just = random.choice(["MEDICA", "FUERZA_MAYOR"]); aprob = random.random() < 0.6
                        CANCEL.append(dict(id=cid, sesion=ses["id"], usuario=quien, fecha=fcan,
                                           motivo=random.choice(["Tengo examen ese dia", "Problema de salud",
                                                                 "Cruce con una practica", "Viaje familiar"]),
                                           just=just, aprob=aprob))
                        for i_ in insc.values(): i_["estado"] = "CANCELADO"
                        if horas_antes < 2:
                            anul = None
                            if aprob:
                                anul = (fcan + timedelta(days=1, hours=2), f"Justificacion {just.lower()} aprobada")
                                bitacora("ADM", "APROBAR_JUSTIFICACION", "cancelacion", cid, just, anul[0])
                                bitacora("ADM", "ANULAR_PENALIZACION", "penalizacion", pid, anul[1], anul[0])
                            penalizar(quien, "CANCELACION_TARDIA", fcan, sesion=ses["id"], cancel=cid,
                                      detalle="Cancelo con menos de 2 horas", anular=anul)
                        cid += 1
                    else:
                        ses["estado"] = "REALIZADA"
                        if random.random() < 0.006:
                            pp = penalizar(t, "LLEGADA_TARDE", fin + timedelta(hours=3), sesion=ses["id"],
                                           detalle="Llego 20 minutos tarde (reporte del estudiante)")
                            bitacora("ADM", "APLICAR_PENALIZACION", "penalizacion", pp["id"], "LLEGADA_TARDE", pp["fecha"])
                        for al, i_ in insc.items():
                            if grupal and random.random() < 0.05:
                                i_["estado"] = "CANCELADO"
                                CANCEL.append(dict(id=cid, sesion=ses["id"], usuario=al, fecha=ini - timedelta(hours=10),
                                                   motivo="Ya no puedo asistir", just="NINGUNA", aprob=False))
                                cid += 1
                                continue
                            if random.random() < ESTUDIANTES[al]["falta"]:
                                i_["estado"] = "NO_ASISTIO"
                                penalizar(al, "INASISTENCIA_ESTUDIANTE", fin + timedelta(minutes=30),
                                          sesion=ses["id"], detalle="Inscrito que no asistio")
                            else:
                                i_["estado"] = "ASISTIO"
                                if random.random() < 0.8:
                                    valorar(t, mat_i, al, fin, ses["id"])
                        # reportes de conducta (pocos)
                        if random.random() < 0.006 and alumnos:
                            al = alumnos[0]
                            f_rep = fin + timedelta(hours=5)
                            estado = "RESUELTO" if random.random() < 0.6 else "DESCARTADO"
                            REPORT.append(dict(id=rid, den=al, dado=t, sesion=ses["id"], motivo="CONDUCTA",
                                               desc="El tutor fue irrespetuoso durante la sesion",
                                               estado=estado, fres=f_rep + timedelta(days=2),
                                               resol="Se confirmo con testigos" if estado == "RESUELTO" else "No se pudo comprobar",
                                               frep=f_rep))
                            bitacora("ADM", "RESOLVER_REPORTE", "reporte", rid, estado, f_rep + timedelta(days=2))
                            if estado == "RESUELTO":
                                pp = penalizar(t, "CONDUCTA_INAPROPIADA", f_rep + timedelta(days=2),
                                               sesion=ses["id"], detalle=f"Reporte {rid} confirmado")
                                bitacora("ADM", "APLICAR_PENALIZACION", "penalizacion", pp["id"],
                                         "CONDUCTA_INAPROPIADA", pp["fecha"])
                            rid += 1
                INSCR.extend(insc.values())
                break
        lunes += timedelta(days=7)

# solicitudes abiertas ahora (el tutor aun no responde o propuso otro horario)
abiertas = 0
for blk in DISP:
    t = blk[1]; T = TUTORES[t]
    if abiertas >= 5 or T["estado"] != "ACTIVO" or ESTUDIANTES[t]["estado"] != "ACTIVO": continue
    mats = [i for i, m in T["materias"].items() if m["p_first"] is not None]
    if not mats: continue
    dia = CORTE.date() + timedelta(days=(blk[2] - CORTE.isoweekday()) % 7)
    if dia <= CORTE.date() + timedelta(days=0) or dia > PERIODOS[0][3]: continue
    ini = datetime.combine(dia, datetime.min.time()) + timedelta(hours=blk[3])
    elig = alumnos_elegibles(t, mats[0], 0, ini, ini + timedelta(hours=1))
    if not elig: continue
    SOLIC.append(dict(id=solid, est=random.choice(elig), tutor=t, mat=mats[0], disp=blk[0], prop=ini,
                      contra=None,
                      dur=60, tipo="INDIVIDUAL", tema="Dudas para el examen final",
                      estado="PENDIENTE", fsol=CORTE - timedelta(hours=random.randint(3, 30)), fres=None, motivo=None))
    solid += 1; abiertas += 1

# reportes abiertos recientes
recientes = [s for s in SESIONES if s["estado"] == "REALIZADA" and s["ini"] > datetime(2026, 11, 20)]
for s in recientes[:3]:
    al = next((i["est"] for i in INSCR if i["sesion"] == s["id"]), None)
    if al is None: continue
    REPORT.append(dict(id=rid, den=al, dado=s["tutor"], sesion=s["id"],
                       motivo=random.choice(["CONTENIDO_INCORRECTO", "OTRO"]),
                       desc="El contenido explicado no coincide con el de la materia",
                       estado="ABIERTO", fres=None, resol=None,
                       frep=s["ini"] + timedelta(minutes=s["dur"], hours=6)))
    rid += 1

# ---------------------------------------------------------------- salida SQL
out = []
w = out.append

def insert(tabla, cols, filas, overriding=False, chunk=400):
    for k in range(0, len(filas), chunk):
        w(f"INSERT INTO {tabla} ({', '.join(cols)})" + (" OVERRIDING SYSTEM VALUE" if overriding else "") + " VALUES")
        w(",\n".join("    (" + ", ".join(f) + ")" for f in filas[k:k + chunk]) + ";")

w("""-- =====================================================================
-- TUTORMATCH - Script 06: DATOS HISTORICOS (4 semestres: 2025-1 a 2026-2)
-- Generado por generar_datos_historicos.py (semilla fija: siempre igual).
-- Ejecutar DESPUES de 01, 02, 03, 04 y 01b, sobre la base sin otras pruebas.
--
-- Por que se desactivan los triggers: son datos PASADOS (migracion). Los
-- triggers validan "desde ahora" (anticipacion, plazos, fecha actual) y
-- rechazarian fechas de 2025. El generador ya aplica las mismas reglas, y al
-- final del script hay CONTROLES que verifican que se cumplen (deben dar 0).
-- Las restricciones CHECK, UNIQUE y EXCLUDE siguen activas durante la carga.
-- =====================================================================
SET search_path = tutormatch, public;
BEGIN;
SET LOCAL session_replication_role = replica;
""")

# periodos
filas = []
for idx in range(1, 10):
    g, n, ini, fin = PERIODOS[idx]
    filas.append([q(g), q(n), q(ini), q(fin)])
w("-- Periodos anteriores (para notas e historial de uso)")
insert("periodo_academico", ["gestion", "numero", "fecha_inicio", "fecha_fin"], filas)

w("\n-- Estructura academica")
w("INSERT INTO facultad (nombre) VALUES ('Facultad de Ingenieria');")
w("INSERT INTO carrera (nombre, id_facultad) SELECT c, f.id_facultad FROM facultad f, (VALUES " +
  ", ".join(f"({q(c)})" for c in CARRERAS) + ") v(c) WHERE f.nombre = 'Facultad de Ingenieria';")
insert("materia", ["sigla", "nombre", "es_critica", "es_taller_grado"],
       [[q(m[0]), q(m[1]), q(m[2]), q(m[3])] for m in MATERIAS])
plan = []
for m in MATERIAS:
    for car, s in m[4].items():
        plan.append(f"({q(CARRERAS[car])}, {q(m[0])}, {s})")
w("INSERT INTO plan_estudio (id_carrera, id_materia, semestre)\nSELECT c.id_carrera, m.id_materia, v.s FROM (VALUES\n    " +
  ",\n    ".join(plan) + "\n) v(car, sig, s) JOIN carrera c ON c.nombre = v.car JOIN materia m ON m.sigla = v.sig;")

def mat_sql(i):
    return f"(SELECT id_materia FROM materia WHERE sigla={q(MATERIAS[i][0])})"

def car_sql(c):
    return f"(SELECT id_carrera FROM carrera WHERE nombre={q(CARRERAS[c])})"

def aula_sql(a):
    return f"(SELECT id_aula FROM aula WHERE codigo={q(a)})"

w("\n-- Bloque A (el Bloque C con C9, C10 y C11 ya lo creo el script 01b)")
w("INSERT INTO edificio (nombre) VALUES ('Bloque A');")
w("INSERT INTO aula (codigo, id_edificio, piso, capacidad, tipo) VALUES\n" + ",\n".join(
    f"    ({q(a)}, (SELECT id_edificio FROM edificio WHERE nombre={q(v[0])}), {v[1]}, {v[2]}, {q(v[3])})"
    for a, v in AULAS.items() if v[0] == "Bloque A") + ";")

w("\n-- Encargado academico (personal UCB con acceso a notas)")
w(f"""INSERT INTO usuario (id_usuario, codigo_universitario, nombres, apellido_paterno, apellido_materno,
                     correo_institucional, telefono, contrasena_hash, fecha_registro) OVERRIDING SYSTEM VALUE
VALUES ({ENC_ID}, 'ENC001', 'Jorge', 'Salinas', 'Vera', 'jorge.salinas@ucb.edu.bo', '70011223', 'hash', '2024-12-15 09:00');
INSERT INTO administrador (id_administrador, cargo, fecha_designacion) VALUES ({ENC_ID}, 'Encargado de Registros Academicos', '2024-12-15');
INSERT INTO usuario_rol (id_usuario, id_rol, fecha_asignacion)
SELECT {ENC_ID}, id_rol, '2024-12-15 09:05' FROM rol WHERE nombre = 'ENCARGADO_ACADEMICO';""")

# horarios libres por periodo (el 2026-2 del Bloque C ya esta)
filas = []
for p in ACTIVOS:
    g, n, ini, fin = PERIODOS[p]
    freg = datetime.combine(ini, datetime.min.time()) - timedelta(days=4, hours=-10)
    for a, (blq, piso, cap, tipo, hs) in AULAS.items():
        if p == 0 and blq == "Bloque C": continue
        for d, hi, hf in hs:
            filas.append([aula_sql(a), per_sql(p), str(d), q(f"{hi:02d}:00"), q(f"{hf:02d}:00"), ADM, q(freg)])
            bitacora("ADM", "REGISTRAR_HORARIO_LIBRE", "horario_aula_libre", "-", f"{a} dia {d} {hi:02d}:00-{hf:02d}:00", freg)
w("\n-- Horarios libres que el admin registro desde el PDF del Centro de Computo, en cada periodo")
insert("horario_aula_libre", ["id_aula", "id_periodo", "dia_semana", "hora_inicio", "hora_fin", "id_admin_registro", "fecha_registro"], filas)

# usuarios / estudiantes
w("\n-- Estudiantes")
filas = []
for e in ESTUDIANTES.values():
    filas.append([q(e["id"]), q(e["codigo"]), q(e["nom"]), q(e["ap"]), q(e["am"]), q(e["correo"]),
                  q(e["tel"]), q("hash"), q(e["estado"]), q(e["registro"])])
insert("usuario", ["id_usuario", "codigo_universitario", "nombres", "apellido_paterno", "apellido_materno",
                   "correo_institucional", "telefono", "contrasena_hash", "estado", "fecha_registro"], filas, True)
insert("estudiante", ["id_estudiante", "id_carrera", "semestre_actual"],
       [[q(e["id"]), car_sql(e["carrera"]), q(e["sem"])] for e in ESTUDIANTES.values()])
w("INSERT INTO usuario_rol (id_usuario, id_rol, fecha_asignacion)\nSELECT e.id_estudiante, r.id_rol, u.fecha_registro FROM estudiante e JOIN usuario u ON u.id_usuario = e.id_estudiante, rol r WHERE r.nombre = 'ESTUDIANTE';")

w("\n-- Notas cargadas por el encargado academico (kardex)")
filas = []
for h in HISTORIAL:
    filas.append([q(h[0]), q(h[1]), mat_sql(h[2]), per_sql(h[3]), q(h[4]), q(ENC_ID), q(h[5])])
    bitacora(ENC_ID, "CARGAR_NOTA", "historial_academico", h[0], f"{MATERIAS[h[2]][0]} nota {h[4]}", h[5])
insert("historial_academico", ["id_historial", "id_estudiante", "id_materia", "id_periodo", "nota_final",
                               "id_encargado_carga", "fecha_carga"], filas, True)

w("\n-- Tutores y materias que pueden dictar (validadas por el encargado)")
insert("tutor", ["id_tutor", "biografia", "fecha_alta", "estado"],
       [[q(t["id"]), q("Estudiante de " + CARRERAS[ESTUDIANTES[t["id"]]["carrera"]]), q(t["alta"].date()), q(t["estado"])]
        for t in TUTORES.values()])
w("INSERT INTO usuario_rol (id_usuario, id_rol, fecha_asignacion)\nSELECT t.id_tutor, r.id_rol, t.fecha_alta FROM tutor t, rol r WHERE r.nombre = 'TUTOR';")
filas = []
for tm in TUTOR_MATERIA:
    val = tm["estado"] != "PENDIENTE"
    filas.append([q(tm["tutor"]), mat_sql(tm["mat"]), q(tm["hist"]), q(tm["estado"]),
                  q(ENC_ID) if val else "NULL", q(tm["fval"]) if val else "NULL",
                  q(tm["obs"]), q(tm["fsol"])])
    if val:
        bitacora(ENC_ID, "APROBAR_TUTOR" if tm["estado"] == "APROBADO" else "RECHAZAR_TUTOR",
                 "tutor_materia", f"{tm['tutor']}-{MATERIAS[tm['mat']][0]}", tm["obs"], tm["fval"])
insert("tutor_materia", ["id_tutor", "id_materia", "id_historial", "estado_validacion", "id_encargado_validador",
                         "fecha_validacion", "observacion", "fecha_solicitud"], filas)

w("\n-- Horas libres que publico cada tutor")
insert("disponibilidad", ["id_disponibilidad", "id_tutor", "dia_semana", "hora_inicio", "hora_fin", "activo"],
       [[q(d[0]), q(d[1]), q(d[2]), q(f"{d[3]:02d}:00"), q(f"{d[4]:02d}:00"), q(d[5])] for d in DISP], True)

w("\n-- Conflictos de interes registrados por el admin")
insert("conflicto_interes", ["id_estudiante", "id_tutor", "tipo", "descripcion", "id_admin_registro", "fecha_registro"],
       [[q(a), q(b), q(c), q("Declarado por el estudiante"), ADM, q(datetime(2025, 2, 10, 11))] for a, b, c in CONFLICTOS])
for a, b, c in CONFLICTOS:
    bitacora("ADM", "REGISTRAR_CONFLICTO", "conflicto_interes", f"{a}-{b}", c, datetime(2025, 2, 10, 11))

w("\n-- Solicitudes")
insert("solicitud_tutoria", ["id_solicitud", "id_estudiante", "id_tutor", "id_materia", "id_disponibilidad",
                             "fecha_hora_propuesta", "fecha_hora_contrapropuesta", "duracion_min", "tipo", "tema",
                             "estado", "fecha_solicitud", "fecha_respuesta", "motivo_rechazo"],
       [[q(s["id"]), q(s["est"]), q(s["tutor"]), mat_sql(s["mat"]), q(s["disp"]), q(s["prop"]), q(s["contra"]),
         q(s["dur"]), q(s["tipo"]), q(s["tema"]), q(s["estado"]), q(s["fsol"]), q(s["fres"]), q(s["motivo"])]
        for s in SOLIC], True)

w("\n-- Sesiones")
insert("sesion", ["id_sesion", "id_tutor", "id_materia", "id_aula", "fecha_hora_inicio", "duracion_min", "tipo",
                  "cupo_maximo", "tema", "estado", "fecha_creacion"],
       [[q(s["id"]), q(s["tutor"]), mat_sql(s["mat"]), aula_sql(s["aula"]), q(s["ini"]), q(s["dur"]), q(s["tipo"]),
         q(s["cupo"]), q(s["tema"]), q(s["estado"]), q(s["creada"])] for s in SESIONES], True)

w("\n-- Inscripciones")
insert("inscripcion_sesion", ["id_sesion", "id_estudiante", "id_solicitud", "fecha_inscripcion", "estado"],
       [[q(i["sesion"]), q(i["est"]), q(i["sol"]), q(i["fecha"]), q(i["estado"])] for i in INSCR])

w("\n-- Cancelaciones")
insert("cancelacion", ["id_cancelacion", "id_sesion", "id_usuario", "fecha_hora", "motivo", "justificacion",
                       "justificacion_aprobada", "id_admin_aprobador"],
       [[q(c["id"]), q(c["sesion"]), q(c["usuario"]), q(c["fecha"]), q(c["motivo"]), q(c["just"]),
         q(c["aprob"]), ADM if c["aprob"] else "NULL"] for c in CANCEL], True)

w("\n-- Penalizaciones (historial)")
insert("penalizacion", ["id_penalizacion", "id_estudiante", "id_tipo_penalizacion", "id_sesion", "id_cancelacion",
                        "fecha", "detalle", "estado", "id_admin_anulacion", "fecha_anulacion", "motivo_anulacion"],
       [[q(p["id"]), q(p["est"]), f"(SELECT id_tipo_penalizacion FROM tipo_penalizacion WHERE codigo={q(p['tipo'])})",
         q(p["sesion"]), q(p["cancel"]), q(p["fecha"]), q(p["detalle"]), q(p["estado"]),
         ADM if p["anul"] else "NULL", q(p["anul"][0]) if p["anul"] else "NULL", q(p["anul"][1]) if p["anul"] else "NULL"]
        for p in PENAL], True)

w("\n-- Valoraciones (3 criterios)")
insert("valoracion", ["id_sesion", "id_estudiante", "dominio_tema", "claridad", "puntualidad", "fecha", "comentario"],
       [[q(v[0]), q(v[1]), q(v[2]), q(v[3]), q(v[4]), q(v[5]), q(v[6])] for v in VALOR])

w("\n-- Reportes")
insert("reporte", ["id_reporte", "id_denunciante", "id_denunciado", "id_sesion", "motivo", "descripcion", "estado",
                   "id_admin", "resolucion", "fecha_reporte", "fecha_resolucion"],
       [[q(r["id"]), q(r["den"]), q(r["dado"]), q(r["sesion"]), q(r["motivo"]), q(r["desc"]), q(r["estado"]),
         ADM if r["estado"] != "ABIERTO" else "NULL", q(r["resol"]), q(r["frep"]), q(r["fres"])] for r in REPORT], True)

w("\n-- Bitacora del personal")
BITAC.sort(key=lambda b: b[5])
insert("bitacora_admin", ["id_administrador", "accion", "tabla_afectada", "id_registro", "detalle", "fecha"],
       [[ADM if b[0] == "ADM" else q(b[0]), q(b[1]), q(b[2]), q(b[3]), q(b[4]), q(b[5])] for b in BITAC])

w("""
-- ---------------------------------------------------------------------
-- Datos acumulados: se calculan igual que lo hacen los triggers
-- ---------------------------------------------------------------------
UPDATE tutor_materia tm
   SET calificacion_promedio = x.prom, total_valoraciones = x.total
  FROM (SELECT s.id_tutor, s.id_materia, round(avg(v.puntuacion), 2) AS prom, count(*) AS total
          FROM valoracion v JOIN sesion s ON s.id_sesion = v.id_sesion
         GROUP BY s.id_tutor, s.id_materia) x
 WHERE tm.id_tutor = x.id_tutor AND tm.id_materia = x.id_materia;

UPDATE tutor t
   SET total_horas_dictadas = x.horas
  FROM (SELECT id_tutor, sum(duracion_min) / 60.0 AS horas FROM sesion
         WHERE estado = 'REALIZADA' GROUP BY id_tutor) x
 WHERE t.id_tutor = x.id_tutor;

UPDATE estudiante e
   SET indice_confiabilidad = greatest(0, 100 - COALESCE((
         SELECT sum(tp.puntos) FROM penalizacion p
           JOIN tipo_penalizacion tp ON tp.id_tipo_penalizacion = p.id_tipo_penalizacion
          WHERE p.id_estudiante = e.id_estudiante AND p.estado = 'VIGENTE'), 0));

-- Las identidades continuan despues de los ids cargados
""")
for t, c in [("usuario", "id_usuario"), ("historial_academico", "id_historial"),
             ("disponibilidad", "id_disponibilidad"), ("solicitud_tutoria", "id_solicitud"),
             ("sesion", "id_sesion"), ("cancelacion", "id_cancelacion"),
             ("penalizacion", "id_penalizacion"), ("reporte", "id_reporte")]:
    w(f"SELECT setval(pg_get_serial_sequence('tutormatch.{t}', '{c}'), (SELECT max({c}) FROM {t}));")

w("""
COMMIT;

-- ---------------------------------------------------------------------
-- CONTROLES: las reglas del sistema se cumplen en los datos cargados.
-- Todas las columnas deben dar 0.
-- ---------------------------------------------------------------------
SELECT
  (SELECT count(*) FROM sesion s
     WHERE NOT EXISTS (SELECT 1 FROM horario_aula_libre h JOIN periodo_academico p ON p.id_periodo = h.id_periodo
                        WHERE h.id_aula = s.id_aula AND s.fecha_hora_inicio::date BETWEEN p.fecha_inicio AND p.fecha_fin
                          AND h.dia_semana = EXTRACT(ISODOW FROM s.fecha_hora_inicio)
                          AND s.fecha_hora_inicio::time >= h.hora_inicio AND s.fecha_hora_fin::time <= h.hora_fin))
      AS sesion_fuera_de_horario_libre,
  (SELECT count(*) FROM (SELECT id_tutor, date_trunc('week', fecha_hora_inicio) FROM sesion
                          WHERE estado <> 'CANCELADA'
                          GROUP BY 1, 2 HAVING sum(duracion_min) > 600) x)        AS tutor_mas_de_10h_semana,
  (SELECT count(*) FROM solicitud_tutoria s JOIN disponibilidad d ON d.id_disponibilidad = s.id_disponibilidad
     WHERE d.id_tutor <> s.id_tutor
        OR EXTRACT(ISODOW FROM s.fecha_hora_propuesta) <> d.dia_semana
        OR s.fecha_hora_propuesta::time < d.hora_inicio
        OR (s.fecha_hora_propuesta + make_interval(mins => s.duracion_min))::time > d.hora_fin)
      AS solicitud_fuera_del_horario_del_tutor,
  (SELECT count(*) FROM tutor t JOIN estudiante e ON e.id_estudiante = t.id_tutor
     WHERE e.semestre_actual NOT BETWEEN 3 AND 9)                                   AS tutor_fuera_de_semestre,
  (SELECT count(*) FROM sesion s JOIN tutor_materia tm USING (id_tutor, id_materia)
     WHERE tm.estado_validacion <> 'APROBADO' OR s.fecha_hora_inicio < tm.fecha_validacion) AS sesion_sin_habilitacion,
  (SELECT count(*) FROM estudiante e JOIN usuario u ON u.id_usuario = e.id_estudiante
     WHERE (e.indice_confiabilidad < 60) <> (u.estado = 'SUSPENDIDO'))             AS indice_y_estado_no_coinciden;

SELECT 'sesiones' AS dato, count(*) FROM sesion
UNION ALL SELECT 'solicitudes', count(*) FROM solicitud_tutoria
UNION ALL SELECT 'inscripciones', count(*) FROM inscripcion_sesion
UNION ALL SELECT 'valoraciones', count(*) FROM valoracion
UNION ALL SELECT 'penalizaciones', count(*) FROM penalizacion
UNION ALL SELECT 'estudiantes', count(*) FROM estudiante
UNION ALL SELECT 'tutores', count(*) FROM tutor;
""")
print("\n".join(out))

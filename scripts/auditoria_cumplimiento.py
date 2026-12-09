#!/usr/bin/env python3
"""
Auditoría automatizada de cumplimiento (EP3 - IE5 / IE6).

Revisa el repositorio contra un catálogo de políticas basadas en estándares del
sector (CIS Kubernetes Benchmark, NSA/CISA Kubernetes Hardening Guide, OWASP
ASVS / Top 10, CIS Docker Benchmark e ISO/IEC 27001 Anexo A) y genera:

  - reporte-cumplimiento.md   (legible, se publica en el resumen del pipeline)
  - reporte-cumplimiento.json (auditable, se guarda como artefacto)

Cada política tiene severidad:
  BLOQUEANTE -> si falla, el script termina con código 1 y el pipeline se DETIENE
  ADVERTENCIA -> se informa, pero no detiene el pipeline

Uso: python3 scripts/auditoria_cumplimiento.py [--repo owner/nombre] [--salida dir]
Requiere: PyYAML. Con --repo y la variable GH_TOKEN también audita las reglas de GitHub.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path

import yaml

RAIZ = Path(__file__).resolve().parent.parent
BLOQUEANTE = "BLOQUEANTE"
ADVERTENCIA = "ADVERTENCIA"

# Checks que deben ser obligatorios para fusionar en main (ruleset de GitHub)
CHECKS_OBLIGATORIOS = [
    "Run Tests",
    "Snyk Security Scan",
    "SonarCloud Analysis",
    "Auditoría de Cumplimiento",
    "Build Jar",
    "Docker Image (build, test, push)",
]


@dataclass
class Resultado:
    id: str
    politica: str
    norma: str
    severidad: str
    cumple: bool
    detalle: list[str] = field(default_factory=list)


RESULTADOS: list[Resultado] = []


def politica(id_: str, nombre: str, norma: str, severidad: str = BLOQUEANTE):
    """Decorador: registra una política. La función devuelve la lista de hallazgos (vacía = cumple)."""
    def envolver(fn):
        def ejecutar(*args):
            try:
                hallazgos = fn(*args)
            except Exception as e:  # una política que no se puede evaluar se considera incumplida
                hallazgos = [f"No se pudo evaluar: {e}"]
            RESULTADOS.append(Resultado(id_, nombre, norma, severidad, not hallazgos, hallazgos))
        ejecutar.__name__ = fn.__name__
        return ejecutar
    return envolver


# ----------------------------------------------------------------------------
# Lectura de manifiestos de Kubernetes
# ----------------------------------------------------------------------------
def manifiestos() -> list[tuple[str, dict]]:
    docs = []
    for ruta in sorted((RAIZ / "k8s").rglob("*.yaml")):
        if "config" in ruta.parts or ruta.name == "kustomization.yaml":
            continue
        for doc in yaml.safe_load_all(ruta.read_text(encoding="utf-8")):
            if isinstance(doc, dict) and doc.get("kind"):
                docs.append((str(ruta.relative_to(RAIZ)), doc))
    return docs


def cargas(docs):
    """Devuelve (archivo, nombre, pod_spec) de cada Deployment/StatefulSet/DaemonSet."""
    for archivo, d in docs:
        if d["kind"] in ("Deployment", "StatefulSet", "DaemonSet"):
            yield archivo, d["metadata"]["name"], d["spec"]["template"]["spec"]


def contenedores(spec):
    return spec.get("initContainers", []) + spec.get("containers", [])


# ----------------------------------------------------------------------------
# Políticas de Kubernetes
# ----------------------------------------------------------------------------
@politica("K8S-01", "Todo contenedor declara requests y limits de CPU y memoria",
          "CIS Kubernetes 5.7 · NSA/CISA Hardening (limitar recursos)")
def k8s_recursos(docs):
    malos = []
    for archivo, nombre, spec in cargas(docs):
        for c in contenedores(spec):
            r = c.get("resources", {})
            for tipo in ("requests", "limits"):
                for rec in ("cpu", "memory"):
                    if rec not in r.get(tipo, {}):
                        malos.append(f"{archivo}: {nombre}/{c['name']} sin {tipo}.{rec}")
    return malos


@politica("K8S-02", "Contenedores sin root, sin escalamiento de privilegios y sin capabilities",
          "CIS Kubernetes 5.2 · Pod Security Standards 'restricted'")
def k8s_no_root(docs):
    malos = []
    for archivo, nombre, spec in cargas(docs):
        pod_sc = spec.get("securityContext", {})
        for c in contenedores(spec):
            sc = c.get("securityContext", {})
            if not (sc.get("runAsNonRoot") or pod_sc.get("runAsNonRoot")):
                malos.append(f"{archivo}: {nombre}/{c['name']} sin runAsNonRoot")
            if sc.get("allowPrivilegeEscalation") is not False:
                malos.append(f"{archivo}: {nombre}/{c['name']} sin allowPrivilegeEscalation: false")
            if "ALL" not in sc.get("capabilities", {}).get("drop", []):
                malos.append(f"{archivo}: {nombre}/{c['name']} no elimina capabilities (drop: [ALL])")
            if sc.get("privileged"):
                malos.append(f"{archivo}: {nombre}/{c['name']} es privileged")
            if not (sc.get("seccompProfile") or pod_sc.get("seccompProfile")):
                malos.append(f"{archivo}: {nombre}/{c['name']} sin seccompProfile")
    return malos


@politica("K8S-03", "Sistema de archivos raíz de solo lectura",
          "NSA/CISA Hardening · CIS Docker 5.12")
def k8s_solo_lectura(docs):
    return [f"{a}: {n}/{c['name']} sin readOnlyRootFilesystem: true"
            for a, n, spec in cargas(docs) for c in contenedores(spec)
            if c.get("securityContext", {}).get("readOnlyRootFilesystem") is not True]


@politica("K8S-04", "Imágenes con versión fija (prohibido :latest o sin etiqueta)",
          "CIS Kubernetes 5.5 · trazabilidad de versiones")
def k8s_imagenes(docs):
    malos = []
    for archivo, nombre, spec in cargas(docs):
        for c in contenedores(spec):
            img = c["image"]
            # "msinventario" sin etiqueta se permite solo para la app: Kustomize la reemplaza por sha-<commit>
            if img == "msinventario":
                continue
            if ":" not in img.split("/")[-1] or img.endswith(":latest"):
                malos.append(f"{archivo}: {nombre}/{c['name']} usa '{img}'")
    return malos


@politica("K8S-05", "La aplicación tiene probes de liveness y readiness",
          "Buenas prácticas de disponibilidad (SRE)")
def k8s_probes(docs):
    malos = []
    for archivo, nombre, spec in cargas(docs):
        if nombre != "msinventario":
            continue
        for c in spec["containers"]:
            for p in ("livenessProbe", "readinessProbe"):
                if p not in c:
                    malos.append(f"{archivo}: {nombre}/{c['name']} sin {p}")
    return malos


@politica("K8S-06", "Los namespaces aplican Pod Security Admission 'restricted'",
          "Pod Security Standards · CIS Kubernetes 5.2")
def k8s_psa(docs):
    return [f"{a}: namespace {d['metadata']['name']} sin pod-security.kubernetes.io/enforce=restricted"
            for a, d in docs if d["kind"] == "Namespace"
            and d["metadata"].get("labels", {}).get("pod-security.kubernetes.io/enforce") != "restricted"]


@politica("K8S-07", "La app no monta el token de la API de Kubernetes",
          "CIS Kubernetes 5.1.6 · mínimo privilegio")
def k8s_token(docs):
    return [f"{a}: {n} monta el token de la API"
            for a, n, spec in cargas(docs)
            if n == "msinventario" and spec.get("automountServiceAccountToken") is not False]


@politica("K8S-08", "Alta disponibilidad: ≥2 réplicas, HPA y PodDisruptionBudget",
          "ISO 27001 A.8.14 (redundancia)")
def k8s_disponibilidad(docs):
    malos = []
    tipos = {d["kind"] for _, d in docs}
    dep = next((d for _, d in docs if d["kind"] == "Deployment" and d["metadata"]["name"] == "msinventario"), None)
    if not dep or dep["spec"].get("replicas", 1) < 2:
        malos.append("El Deployment msinventario tiene menos de 2 réplicas")
    for t in ("HorizontalPodAutoscaler", "PodDisruptionBudget"):
        if t not in tipos:
            malos.append(f"Falta un {t}")
    return malos


@politica("K8S-09", "Permisos RBAC de solo lectura para el monitoreo (sin '*', sin escritura)",
          "CIS Kubernetes 5.1.3 · mínimo privilegio")
def k8s_rbac(docs):
    malos = []
    escritura = {"create", "update", "patch", "delete", "deletecollection", "*"}
    for archivo, d in docs:
        if d["kind"] in ("ClusterRole", "Role"):
            for regla in d.get("rules", []):
                if "*" in regla.get("resources", []) or "*" in regla.get("apiGroups", []):
                    malos.append(f"{archivo}: {d['metadata']['name']} usa comodín '*'")
                if escritura & set(regla.get("verbs", [])):
                    malos.append(f"{archivo}: {d['metadata']['name']} tiene permisos de escritura")
    return malos


# ----------------------------------------------------------------------------
# Políticas de la malla de servicios (Istio)
# ----------------------------------------------------------------------------
@politica("MESH-01", "Cifrado mTLS obligatorio (STRICT) entre servicios",
          "NIST SP 800-207 Zero Trust · ISO 27001 A.8.24 (criptografía)")
def mesh_mtls(docs):
    ok = any(d["kind"] == "PeerAuthentication" and d["metadata"].get("namespace") in ("inventario", None)
             and d["spec"].get("mtls", {}).get("mode") == "STRICT" for _, d in docs)
    return [] if ok else ["No existe un PeerAuthentication con mtls.mode: STRICT para el namespace inventario"]


@politica("MESH-02", "Autorización explícita: solo orígenes permitidos acceden al microservicio",
          "NIST SP 800-207 · OWASP ASVS V4 (control de acceso)")
def mesh_authz(docs):
    pols = [d for _, d in docs if d["kind"] == "AuthorizationPolicy"]
    if not pols:
        return ["No existe ninguna AuthorizationPolicy"]
    malos = []
    for p in pols:
        for regla in p["spec"].get("rules", []):
            if not regla.get("from"):
                malos.append(f"AuthorizationPolicy {p['metadata']['name']} tiene una regla sin 'from' (permite a cualquiera)")
    return malos


# ----------------------------------------------------------------------------
# Políticas de la aplicación y del contenedor
# ----------------------------------------------------------------------------
def propiedades() -> dict[str, str]:
    props = {}
    for linea in (RAIZ / "src/main/resources/application.properties").read_text(encoding="utf-8").splitlines():
        linea = linea.strip()
        if linea and not linea.startswith("#") and "=" in linea:
            k, v = linea.split("=", 1)
            props[k.strip()] = v.strip()
    return props


@politica("APP-01", "Actuator no expone endpoints sensibles (env, heapdump, shutdown, ...)",
          "OWASP Top 10 A05 (configuración insegura)")
def app_actuator(_):
    expuestos = {e.strip() for e in propiedades().get("management.endpoints.web.exposure.include", "health").split(",")}
    prohibidos = {"*", "env", "heapdump", "threaddump", "shutdown", "configprops", "beans", "loggers", "mappings"}
    return [f"Endpoint expuesto: {e}" for e in sorted(expuestos & prohibidos)]


@politica("APP-02", "Los endpoints de simulación de fallas están desactivados por defecto",
          "OWASP ASVS V14 (configuración segura por defecto)")
def app_simulacion(_):
    valor = propiedades().get("inventario.simulacion.habilitada", "false")
    return [] if re.fullmatch(r"(\$\{[A-Z_]+:false\}|false)", valor) else [f"inventario.simulacion.habilitada={valor}"]


@politica("APP-03", "Sin secretos ni credenciales escritas en la configuración",
          "OWASP Top 10 A02 · CWE-798 (credenciales en el código)")
def app_secretos(_):
    # palabra clave (no como parte de otra, ej. automountServiceAccountToken) seguida de un valor literal
    patron = re.compile(r"(?<![a-z])(password|passwd|secret|token|api[_-]?key)\s*[=:]\s*['\"]?"
                        r"(?!\$\{|true\b|false\b)[^\s'\"]{4,}", re.I)
    malos = []
    for ruta in list((RAIZ / "src/main/resources").rglob("*")) + list((RAIZ / "k8s").rglob("*.yaml")) + [RAIZ / "docker-compose.yml"]:
        if ruta.is_file():
            for i, linea in enumerate(ruta.read_text(encoding="utf-8", errors="ignore").splitlines(), 1):
                if patron.search(linea) and "secretKeyRef" not in linea:
                    malos.append(f"{ruta.relative_to(RAIZ)}:{i}")
    return malos


@politica("DOC-01", "La imagen final corre con un usuario no root y base con versión fija",
          "CIS Docker 4.1 · CIS Docker 5.27")
def docker_usuario(_):
    lineas = [l.strip() for l in (RAIZ / "Dockerfile").read_text(encoding="utf-8").splitlines()]
    etapas = [i for i, l in enumerate(lineas) if l.upper().startswith("FROM ")]
    final = lineas[etapas[-1]:]
    malos = []
    usuarios = [l.split()[1] for l in final if l.upper().startswith("USER ")]
    if not usuarios or usuarios[-1] in ("root", "0"):
        malos.append("La última etapa del Dockerfile no define USER no root")
    # Nombres de etapas internas ("FROM x AS nombre"): "FROM nombre" no es una imagen externa
    internas = {lineas[i].split()[3].lower() for i in etapas if len(lineas[i].split()) >= 4 and lineas[i].split()[2].upper() == "AS"}
    for i in etapas:
        imagen = lineas[i].split()[1]
        if imagen.lower() in internas:
            continue
        if ":" not in imagen or imagen.endswith(":latest"):
            malos.append(f"Imagen base sin versión fija: {imagen}")
    return malos


# ----------------------------------------------------------------------------
# Políticas del proceso (pipeline y repositorio)
# ----------------------------------------------------------------------------
def workflow() -> dict:
    return yaml.safe_load((RAIZ / ".github/workflows/ci-cd.yml").read_text(encoding="utf-8"))


@politica("CICD-01", "El pipeline declara permisos mínimos (contents: read por defecto)",
          "OpenSSF Scorecard 'Token-Permissions' · mínimo privilegio")
def cicd_permisos(_):
    return [] if workflow().get("permissions") == {"contents": "read"} else ["Falta 'permissions: contents: read' a nivel del workflow"]


@politica("CICD-02", "Ningún despliegue ocurre sin pasar pruebas, seguridad, calidad y cumplimiento",
          "ISO 27001 A.8.32 (gestión de cambios) · A.8.29 (pruebas de seguridad)")
def cicd_gates(_):
    jobs = workflow()["jobs"]

    def ancestros(job, vistos=None):
        vistos = vistos or set()
        needs = jobs[job].get("needs", [])
        for n in [needs] if isinstance(needs, str) else needs:
            if n not in vistos:
                vistos.add(n)
                ancestros(n, vistos)
        return vistos

    requeridos = {"test", "snyk-scan", "sonar-analysis", "cumplimiento"}
    malos = []
    for job in jobs:
        if job.startswith("deploy") or job == "docker-image":
            faltan = requeridos - ancestros(job)
            if faltan:
                malos.append(f"{job} no depende de: {', '.join(sorted(faltan))}")
    return malos


@politica("CICD-03", "Cobertura mínima de pruebas ≥ 70 % exigida por el build",
          "ISO 25010 (mantenibilidad) · política de calidad del equipo")
def cicd_cobertura(_):
    m = re.search(r"<cobertura\.minima>([\d.]+)</cobertura\.minima>", (RAIZ / "pom.xml").read_text(encoding="utf-8"))
    if not m:
        return ["pom.xml no define cobertura.minima"]
    return [] if float(m.group(1)) >= 0.70 else [f"cobertura.minima = {m.group(1)} (< 0.70)"]


@politica("CICD-04", "Las acciones de terceros están fijadas por SHA de commit",
          "OpenSSF Scorecard 'Pinned-Dependencies' · cadena de suministro", ADVERTENCIA)
def cicd_pin(_):
    oficiales = ("actions/", "github/")
    texto = (RAIZ / ".github/workflows/ci-cd.yml").read_text(encoding="utf-8")
    usos = re.findall(r"uses:\s*([\w.-]+/[\w.-]+)@([\w.-]+)", texto)
    return sorted({f"{a}@{v}" for a, v in usos if not a.startswith(oficiales) and not re.fullmatch(r"[0-9a-f]{40}", v)})


@politica("REPO-01", "Dependabot revisa dependencias de Maven, Docker y GitHub Actions",
          "OWASP Top 10 A06 (componentes vulnerables)")
def repo_dependabot(_):
    ruta = RAIZ / ".github/dependabot.yml"
    if not ruta.exists():
        return ["No existe .github/dependabot.yml"]
    ecos = {u["package-ecosystem"] for u in yaml.safe_load(ruta.read_text(encoding="utf-8")).get("updates", [])}
    return [f"Dependabot no revisa {e}" for e in ("maven", "docker", "github-actions") if e not in ecos]


@politica("REPO-02", "Responsables de revisión definidos (CODEOWNERS) y plantilla de PR",
          "ISO 27001 A.5.3 (segregación de funciones)", ADVERTENCIA)
def repo_codeowners(_):
    return [f"Falta {r}" for r in (".github/CODEOWNERS", ".github/pull_request_template.md") if not (RAIZ / r).exists()]


def api_github(ruta: str):
    req = urllib.request.Request(f"https://api.github.com{ruta}",
                                 headers={"Accept": "application/vnd.github+json",
                                          "Authorization": f"Bearer {os.environ['GH_TOKEN']}"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.load(r)


@politica("REPO-03", "Rama main protegida: PR con aprobación, sin force push ni borrado y checks obligatorios",
          "ISO 27001 A.8.32 (gestión de cambios) · A.5.3 (segregación de funciones)")
def repo_branch_protection(repo):
    if not repo or not os.environ.get("GH_TOKEN"):
        return ["No se pudo consultar GitHub (falta --repo o GH_TOKEN)"]
    reglas = api_github(f"/repos/{repo}/rules/branches/main")
    tipos = {r["type"]: r.get("parameters", {}) for r in reglas}
    malos = []
    if tipos.get("pull_request", {}).get("required_approving_review_count", 0) < 1:
        malos.append("main no exige Pull Request con al menos 1 aprobación")
    for t, texto in (("non_fast_forward", "force push"), ("deletion", "borrado de la rama")):
        if t not in tipos:
            malos.append(f"main permite {texto}")
    checks = {c["context"] for c in tipos.get("required_status_checks", {}).get("required_status_checks", [])}
    for c in CHECKS_OBLIGATORIOS:
        if c not in checks:
            malos.append(f"El check '{c}' no es obligatorio para fusionar")
    return malos


# ----------------------------------------------------------------------------
# Reporte
# ----------------------------------------------------------------------------
def commit_actual() -> str:
    try:
        return subprocess.run(["git", "rev-parse", "HEAD"], cwd=RAIZ, capture_output=True, text=True, check=True).stdout.strip()
    except Exception:
        return os.environ.get("GITHUB_SHA", "desconocido")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY"))
    ap.add_argument("--salida", default=".")
    args = ap.parse_args()

    docs = manifiestos()
    for fn in (k8s_recursos, k8s_no_root, k8s_solo_lectura, k8s_imagenes, k8s_probes, k8s_psa, k8s_token,
               k8s_disponibilidad, k8s_rbac, mesh_mtls, mesh_authz):
        fn(docs)
    for fn in (app_actuator, app_simulacion, app_secretos, docker_usuario, cicd_permisos, cicd_gates,
               cicd_cobertura, cicd_pin, repo_dependabot, repo_codeowners):
        fn(None)
    repo_branch_protection(args.repo)

    bloqueos = [r for r in RESULTADOS if not r.cumple and r.severidad == BLOQUEANTE]
    advertencias = [r for r in RESULTADOS if not r.cumple and r.severidad == ADVERTENCIA]
    cumplen = sum(r.cumple for r in RESULTADOS)
    pct = 100 * cumplen / len(RESULTADOS)
    estado = "RECHAZADO" if bloqueos else "APROBADO"
    fecha = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    commit = commit_actual()

    salida = Path(args.salida)
    salida.mkdir(parents=True, exist_ok=True)
    (salida / "reporte-cumplimiento.json").write_text(json.dumps({
        "fecha": fecha, "commit": commit, "estado": estado, "porcentaje_cumplimiento": round(pct, 1),
        "politicas": [r.__dict__ for r in RESULTADOS]}, ensure_ascii=False, indent=2), encoding="utf-8")

    md = [f"### Auditoría de cumplimiento: **{estado}**",
          f"Commit `{commit[:7]}` · {fecha} · **{cumplen}/{len(RESULTADOS)} políticas cumplidas ({pct:.0f} %)** · "
          f"{len(bloqueos)} bloqueo(s) · {len(advertencias)} advertencia(s)", "",
          "| ID | Política | Norma / referencia | Severidad | Resultado |", "|---|---|---|---|---|"]
    for r in RESULTADOS:
        icono = "✅" if r.cumple else ("❌" if r.severidad == BLOQUEANTE else "⚠️")
        md.append(f"| {r.id} | {r.politica} | {r.norma} | {r.severidad} | {icono} |")
    incumplidas = [r for r in RESULTADOS if not r.cumple]
    if incumplidas:
        md += ["", "#### Hallazgos"]
        for r in incumplidas:
            md.append(f"- **{r.id}** ({r.severidad}): " + "; ".join(r.detalle[:10]))
    texto = "\n".join(md) + "\n"
    (salida / "reporte-cumplimiento.md").write_text(texto, encoding="utf-8")
    print(texto)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
            f.write(texto)

    for r in bloqueos:
        print(f"::error title=Cumplimiento {r.id}::{r.politica}: {'; '.join(r.detalle[:5])}")
    for r in advertencias:
        print(f"::warning title=Cumplimiento {r.id}::{r.politica}: {'; '.join(r.detalle[:5])}")
    return 1 if bloqueos else 0


if __name__ == "__main__":
    sys.exit(main())

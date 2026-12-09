# EP3 · Parte 2 – Cumplimiento, bloqueos y toma de decisiones

> Responsable: **Francisca Alarcón** · Indicadores: **IE4** (documentación de la integración y decisiones técnicas), **IE5** (políticas de cumplimiento), **IE6** (el pipeline se detiene ante fallas críticas)

## IE5 – Políticas de cumplimiento automatizadas

Las políticas se aplican en cuatro capas. Ninguna depende de una revisión manual: todas corren solas en cada commit o PR.

| Capa | Herramienta | Qué exige | Dónde |
|---|---|---|---|
| **Repositorio (GitHub)** | Ruleset `proteger-main` | PR obligatorio con 1 aprobación, sin force push ni borrado, checks obligatorios en verde, conversaciones resueltas | `scripts/configurar-proteccion-main.sh` |
| | CODEOWNERS + plantilla de PR | Revisión de la otra integrante; checklist de cumplimiento en cada PR | `.github/CODEOWNERS`, `.github/pull_request_template.md` |
| | Dependabot | Actualizaciones semanales de Maven, Docker y Actions | `.github/dependabot.yml` |
| **Código** | SonarCloud (Quality Gate) | Bugs, vulnerabilidades, code smells, duplicación, cobertura del código nuevo | Job *SonarCloud Analysis* |
| | JaCoCo | Cobertura de líneas ≥ 70 % | `pom.xml` (`cobertura.minima`) |
| | Snyk Open Source + Snyk Code | Sin vulnerabilidades altas/críticas en dependencias ni en el código | Job *Snyk Security Scan* |
| | **Gitleaks** | Sin secretos en el código ni en todo el historial de git | Job *Auditoría de Cumplimiento* |
| **Contenedor** | **Hadolint** | Buenas prácticas del Dockerfile (CIS Docker) | Job *Auditoría de Cumplimiento*, `.hadolint.yaml` |
| | Snyk Container | Imagen sin vulnerabilidades altas/críticas | Job *Docker Image* |
| **Plataforma** | **Script de auditoría propio** | 22 políticas sobre Kubernetes, Istio, la app, el pipeline y GitHub (tabla abajo) | `scripts/auditoria_cumplimiento.py` |
| | **Istio (mTLS STRICT + AuthorizationPolicy)** | Todo el tráfico cifrado y solo orígenes autorizados | `k8s/istio/` |
| | Pod Security Admission | Los namespaces rechazan pods inseguros | `k8s/namespace.yaml` |
| | Verificación en el clúster | Comprueba que mTLS y autorización funcionan de verdad; Kiali muestra el tráfico | `scripts/verificar-malla.sh` |

### Catálogo de políticas del script de auditoría

Cada política está asociada a una norma o estándar del sector. Las **BLOQUEANTES** detienen el pipeline.

| ID | Política | Norma / referencia | Severidad |
|---|---|---|---|
| K8S-01 | Requests y limits de CPU y memoria en todo contenedor | CIS Kubernetes 5.7 · NSA/CISA | Bloqueante |
| K8S-02 | Sin root, sin escalamiento de privilegios, `drop: [ALL]`, seccomp | CIS Kubernetes 5.2 · Pod Security Standards | Bloqueante |
| K8S-03 | Sistema de archivos raíz de solo lectura | NSA/CISA · CIS Docker 5.12 | Bloqueante |
| K8S-04 | Imágenes con versión fija (sin `:latest`) | CIS Kubernetes 5.5 | Bloqueante |
| K8S-05 | Probes de liveness y readiness | Prácticas SRE | Bloqueante |
| K8S-06 | Namespaces con Pod Security `restricted` | Pod Security Standards | Bloqueante |
| K8S-07 | La app no monta el token de la API | CIS Kubernetes 5.1.6 | Bloqueante |
| K8S-08 | ≥2 réplicas, HPA y PodDisruptionBudget | ISO 27001 A.8.14 | Bloqueante |
| K8S-09 | RBAC del monitoreo de solo lectura, sin comodines | CIS Kubernetes 5.1.3 | Bloqueante |
| MESH-01 | mTLS STRICT en el namespace de la app | NIST SP 800-207 (Zero Trust) · ISO 27001 A.8.24 | Bloqueante |
| MESH-02 | AuthorizationPolicy: solo orígenes explícitos | NIST SP 800-207 · OWASP ASVS V4 | Bloqueante |
| APP-01 | Actuator no expone `env`, `heapdump`, `shutdown`… | OWASP Top 10 A05 | Bloqueante |
| APP-02 | Simulación de fallas desactivada por defecto | OWASP ASVS V14 | Bloqueante |
| APP-03 | Sin credenciales escritas en la configuración | OWASP Top 10 A02 · CWE-798 | Bloqueante |
| DOC-01 | Imagen final con usuario no root y base con versión fija | CIS Docker 4.1 / 5.27 | Bloqueante |
| CICD-01 | Permisos mínimos del `GITHUB_TOKEN` | OpenSSF Scorecard | Bloqueante |
| CICD-02 | Ningún despliegue sin pruebas, seguridad, calidad y cumplimiento (`needs`) | ISO 27001 A.8.32 / A.8.29 | Bloqueante |
| CICD-03 | Cobertura mínima ≥ 70 % configurada | ISO/IEC 25010 | Bloqueante |
| CICD-04 | Acciones de terceros fijadas por SHA | OpenSSF Scorecard | Advertencia |
| REPO-01 | Dependabot para Maven, Docker y Actions | OWASP Top 10 A06 | Bloqueante |
| REPO-02 | CODEOWNERS y plantilla de PR | ISO 27001 A.5.3 | Advertencia |
| REPO-03 | `main` protegida con PR, aprobación y checks obligatorios (lee el ruleset por la API) | ISO 27001 A.8.32 / A.5.3 | Bloqueante |

El reporte (`reporte-cumplimiento.md` y `.json`, con commit, fecha y resultado de cada política) se publica en el resumen de cada ejecución y se guarda **90 días** como artefacto `reporte-cumplimiento`: es la evidencia de auditoría.

### Istio y Kiali (clase 3.2.2)

Se usa Istio en **modo ambient** en lugar de sidecars. El sidecar clásico (`istio-injection=enabled`) necesita un contenedor `istio-init` con permisos `NET_ADMIN`, que el perfil Pod Security `restricted` de nuestros namespaces rechaza. En modo ambient el cifrado lo hace `ztunnel` (un proxy por nodo) y los pods siguen cumpliendo `restricted`.

`scripts/instalar-istio.sh` instala Istio con `istioctl` (perfil ambient, recursos mínimos), agrega los namespaces `inventario` y `monitoreo` a la malla, aplica las políticas de `k8s/istio/`, instala Kiali y ejecuta `istioctl analyze`.

`scripts/verificar-malla.sh` comprueba en el clúster que las políticas **funcionan**, no solo que existen:

| Prueba | Resultado esperado |
|---|---|
| Pod fuera de la malla llama al servicio en texto plano | **Rechazado** (mTLS STRICT) |
| Pod en la malla, pero de un namespace no autorizado | **Rechazado** (AuthorizationPolicy) |
| Pod del namespace `inventario` | HTTP 200 |
| Kiali | El grafo muestra el tráfico del microservicio |

Para ver Kiali: `kubectl -n istio-system port-forward svc/kiali 20001:20001` → http://localhost:20001/kiali

## IE6 – El pipeline se detiene ante fallas críticas

```mermaid
flowchart LR
    subgraph Controles["Controles en paralelo"]
        T["Run Tests<br/>JUnit + JaCoCo ≥70 %"]
        S["Snyk<br/>SCA + SAST"]
        C["Auditoría de Cumplimiento<br/>Gitleaks · Hadolint · 22 políticas"]
        V["Validar Monitoreo"]
    end
    T --> Q["SonarCloud<br/>Quality Gate"]
    S --> Q
    Q --> B["Build Jar"]
    C --> B
    V --> B
    B --> D["Docker Image<br/>Snyk Container"]
    D --> ST["Staging"] --> K["Kubernetes<br/>+ verificación mTLS/authz<br/>+ verificación observabilidad"] --> N["Nube"]
    T & S & C & Q & D -. "falla crítica" .-> X((PIPELINE<br/>DETENIDO))
```

Todos los despliegues dependen (`needs`) de las pruebas, Snyk, SonarCloud y la auditoría. Si cualquiera falla, GitHub marca los siguientes jobs como *skipped*: **no se construye la imagen, no se publica y no se despliega.** La política CICD-02 de la auditoría verifica que esta cadena de dependencias no se rompa.

| Falla crítica | Control que la detecta | Efecto |
|---|---|---|
| Secreto (clave, token) en el código o el historial | Gitleaks | Pipeline detenido antes del build |
| Dependencia con vulnerabilidad alta/crítica | Snyk Open Source | Detenido antes del build |
| Vulnerabilidad en el código propio | Snyk Code | Detenido antes del build |
| Prueba fallida | JUnit (`mvnw verify`) | Detenido antes del build |
| Cobertura < 70 % | JaCoCo `check` | Detenido antes del build |
| Quality Gate de SonarCloud en rojo | SonarCloud | Detenido antes del build |
| Dockerfile inseguro, manifiesto inseguro, mTLS desactivado, Actuator expuesto | Auditoría de cumplimiento / Hadolint | Detenido antes del build |
| Imagen con vulnerabilidades altas/críticas | Snyk Container | La imagen **no se publica** |
| Una prueba falla dentro del contenedor | Etapa `test` del Dockerfile | La imagen no se construye ni se publica |
| La app no arranca o falla una prueba de aceptación | Health check / `smoke-test.sh` | No se despliega a producción (kind ni nube) |
| mTLS o autorización no funcionan en el clúster | `verificar-malla.sh` | El job de despliegue falla |
| Monitoreo no recibe métricas o logs | `verificar-observabilidad.sh` | El job de despliegue falla |
| PR sin aprobación o con checks en rojo | Ruleset de `main` | GitHub **no permite fusionar** |

### Cómo demostrarlo

Workflow **Actions → Demostración de bloqueos → Run workflow** (`.github/workflows/demostracion-bloqueos.yml`). Inyecta cada falla en una copia temporal dentro del runner (nunca en el repositorio) y ejecuta el mismo control del pipeline. Cada job queda en verde solo si el control detectó la falla:

| Escenario | Falla inyectada | Control |
|---|---|---|
| `secreto` | Clave de AWS en `application.properties` | Gitleaks |
| `dependencia-vulnerable` | Tomcat 11.0.24 (vulnerabilidades críticas) | Snyk |
| `prueba-fallida` | Prueba que falla | JUnit |
| `cobertura-baja` | 120 métodos sin pruebas | JaCoCo |
| `contenedor-root` | Dockerfile sin `USER` | Auditoría DOC-01 |
| `politica-k8s` | Sin límites de recursos y con escalamiento de privilegios | Auditoría K8S-01/02 |
| `sin-mtls` | PeerAuthentication en PERMISSIVE | Auditoría MESH-01 |
| `endpoint-sensible` | `exposure.include=*` | Auditoría APP-01 |

Para una demostración con el pipeline completo: crear una rama, agregar una prueba que falle, abrir un PR y mostrar que *Run Tests* queda en rojo, *Build Jar* / *Docker Image* quedan *skipped* y el botón *Merge* está bloqueado.

## IE4 – Cómo se integran las herramientas y qué decisiones permiten tomar

### Integración en el pipeline

| Etapa | Herramienta | Resultado que produce | Dónde se ve |
|---|---|---|---|
| Cada PR / push | JUnit + JaCoCo | Pruebas y % de cobertura | Resumen de la ejecución, artefacto `jacoco-report`, dashboard Grafana |
| | Snyk, Gitleaks, Hadolint, auditoría | Hallazgos de seguridad y cumplimiento | Pestaña **Security**, artefactos `snyk-report` y `reporte-cumplimiento` |
| | SonarCloud | Quality Gate, deuda técnica | Comentario en el PR, sonarcloud.io |
| | promtool, kubeconform | Configuración de monitoreo válida | Job *Validar Monitoreo* |
| Build | Docker + Snyk Container | Imagen etiquetada con el commit | GHCR, resumen |
| Despliegue | kubectl + Istio + Kiali | App en el clúster con mTLS | Kiali, resumen con `rollout history` |
| | Prometheus, Loki, Grafana | Métricas, logs y alertas | Dashboard *msinventario* |
| Post-despliegue | Pushgateway | Tiempo de despliegue, cobertura, quality gates | Dashboard, sección *Pipeline CI/CD* |
| Infraestructura | CloudWatch + SNS | CPU/RAM/disco del nodo; correo si CPU > 50 % | Dashboard de CloudWatch |

### Decisiones técnicas que habilita

| Señal | Dónde se ve | Decisión |
|---|---|---|
| Cobertura bajando entre despliegues | Grafana: *Historial* | Exigir pruebas en los próximos PR antes de agregar funciones |
| Tiempo de despliegue creciendo | Grafana: *Tiempo de despliegue* | Revisar el arranque de la app, las probes o el tamaño de la imagen |
| Tasa de errores 5xx > 5 % después de un despliegue (anotación) | Grafana + alerta `TasaErrores5xxAlta` | Hacer *rollback*: `kubectl rollout undo` (el historial indica qué commit) |
| Latencia p95 > 1 s | Grafana + alerta `LatenciaP95Alta` | Revisar logs por `requestId`; escalar o optimizar |
| CPU > 80 % sostenida | Grafana, alerta `CPUAlta`, CloudWatch | Ajustar el HPA o los límites de CPU |
| Heap > 85 % / reinicios | Alertas `MemoriaHeapAlta`, `ReiniciosFrecuentes` | Subir el límite de memoria o investigar una fuga |
| Vulnerabilidad alta en una dependencia | Snyk / Dependabot | Actualizar antes de fusionar; el PR queda bloqueado |
| Política de cumplimiento incumplida | Reporte de auditoría | Corregir el manifiesto o pedir una excepción documentada |
| Tráfico inesperado entre servicios | Kiali | Ajustar la AuthorizationPolicy |

## Evidencias

**Ruleset `proteger-main`:** PR obligatorio, checks de estado obligatorios, sin force push ni borrado, lista de excepciones vacía.

![Ruleset proteger-main](evidencia/ruleset-main.png)

**La auditoría detuvo el pipeline** (ejecución [47021922034, intento 1](https://github.com/FranAlarcon24/msinventario/actions/runs/47021922034/attempts/1)): *Auditoría de Cumplimiento* falló y Build, Docker y los tres despliegues no se ejecutaron.

![Auditoría detuvo el pipeline](evidencia/auditoria-detuvo-pipeline.png)

**Demostración de bloqueos** ([ejecución 47017593236](https://github.com/FranAlarcon24/msinventario/actions/runs/47017593236)): los 8 escenarios de falla fueron detectados por su control.

![Demostración de bloqueos](evidencia/demo-bloqueos.png)

**Pipeline completo en verde** ([ejecución 47142597683](https://github.com/FranAlarcon24/msinventario/actions/runs/47142597683)): controles de seguridad y calidad antes del despliegue en la nube.

![Pipeline en verde](evidencia/pipeline-verde.png)

**Kiali:** grafo del namespace `inventario` con mTLS (candado) entre los servicios.

![Kiali con mTLS](evidencia/kiali-mtls.png)

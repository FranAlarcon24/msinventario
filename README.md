# msinventario

**Asignatura:** DOY0101 – Ingeniería DevOps · **Evaluación Final Transversal** (incluye las Evaluaciones Parciales 1, 2 y 3)
**Integrantes:** Francisca Alarcón · Jaime Barrales

Microservicio REST de inventario de productos (Java 17 + Spring Boot 4) con un pipeline CI/CD en GitHub Actions que incorpora observabilidad, métricas de calidad y políticas de cumplimiento automatizadas.

## Examen Final Transversal: gobernanza del repositorio

| Tema | Responsable | Indicadores | Documento |
|---|---|---|---|
| Estrategia de ramas (Git Flow simplificado), propósito de cada rama, comandos y trazabilidad | Francisca Alarcón | IE1 · IE2 · IE3 | [docs/ESTRATEGIA-RAMAS.md](docs/ESTRATEGIA-RAMAS.md) |
| Convenciones de commits, ramas y Pull Requests; flujo ágil y DoD | Francisca Alarcón | IE5 | [CONTRIBUTING.md](CONTRIBUTING.md) |
| Aprobación manual para desplegar en `production` y `nube`; rulesets de `main` y `develop` | Francisca Alarcón | IE13 | [CONTRIBUTING.md § Gobernanza](CONTRIBUTING.md#5-gobernanza-automatizada) |
| Pruebas dentro del contenedor, Docker Hub, trigger en `develop`, pruebas de aceptación | Jaime Barrales | IE6 · IE7 · IE9 · IE13 | Secciones del pipeline más abajo |

Ramas: `main` (producción) · `develop` (integración, despliega en staging) · `feature/*` · `hotfix/*`. Versiones en [Tags](https://github.com/FranAlarcon24/msinventario/tags).

## Entrega EP3

| Parte | Responsable | Indicadores | Documento |
|---|---|---|---|
| **1. Observabilidad y despliegue orquestado** | Jaime Barrales | IE1 · IE2 · IE3 | [docs/EP3-observabilidad.md](docs/EP3-observabilidad.md) |
| **2. Cumplimiento, bloqueos y decisiones técnicas** | Francisca Alarcón | IE4 · IE5 · IE6 | [docs/EP3-cumplimiento.md](docs/EP3-cumplimiento.md) |

| Requisito de la pauta | Implementación |
|---|---|
| IE1 – Monitoreo y logging | Prometheus (métricas HTTP, JVM, negocio y alertas), Loki + Alloy (logs JSON con `requestId`), Grafana, **Amazon CloudWatch** (CPU, RAM, disco, logs y alarmas SNS) |
| IE2 – Despliegue orquestado en la nube | Kubernetes: kind en cada pipeline y **k3s en AWS EC2** (`infra/aws/`), con monitoreo, Istio y verificación automática |
| IE3 – Dashboard con métricas CI/CD | Grafana *msinventario*: tiempo de despliegue, cobertura, CPU/memoria, errores, logs, quality gates, commit desplegado |
| IE4 – Documentación y decisiones | `docs/` + tabla "señal → decisión" |
| IE5 – Políticas de cumplimiento | Ruleset de `main`, SonarCloud, Snyk, Gitleaks, Hadolint, auditoría propia de 22 políticas, Istio mTLS STRICT + AuthorizationPolicy |
| IE6 – El pipeline se detiene | `needs` + quality gates; workflow **Demostración de bloqueos** con 8 fallas críticas |

### Pipeline

```mermaid
flowchart LR
    SN[Snyk] --> SQ[SonarCloud]
    T[Run Tests + JaCoCo] --> SQ
    C[Auditoría de Cumplimiento] --> B[Build Jar]
    V[Validar Monitoreo] --> B
    SQ --> B --> D[Docker Image + Snyk Container] --> S[Staging<br/>Docker Compose]
    S --> K[Kubernetes kind<br/>+ Prometheus/Grafana/Loki<br/>+ Istio/Kiali]
    K --> N[Nube: k3s en AWS<br/>+ CloudWatch]
    K -. métricas del pipeline .-> G[(Grafana)]
```

---

---

## Pruebas automatizadas y calidad

### Qué se prueba

| Tipo | Clase | Herramientas | Qué verifica |
|---|---|---|---|
| Unitaria | `ProductoServiceTest` | JUnit, Mockito | Lógica del servicio con el repositorio simulado (mock): listar, obtener, crear y eliminar, incluidos los productos inexistentes |
| Unitaria | `ProductoRepositoryTest` | JUnit, AssertJ | Repositorio en memoria: ids correlativos, búsqueda, eliminación y vaciado |
| Contrato HTTP | `ProductoControllerTest` | MockMvc, Mockito | Códigos de respuesta (200, 201, 204, 400, 404), JSON devuelto y que un producto inválido no llegue al servicio |
| Integración | `ProductoIntegracionTest` | `@SpringBootTest`, MockMvc | Ciclo de vida completo de un producto con la aplicación real levantada |

**Casos críticos cubiertos:** producto inexistente (404), datos inválidos (nombre vacío, stock negativo, precio no positivo → 400) y que un producto inválido nunca se guarde.

### Política de calidad: cobertura con JaCoCo

JaCoCo (`jacoco-maven-plugin` 0.8.13) está configurado en el `pom.xml` con tres ejecuciones:

| Ejecución | Fase | Qué hace |
|---|---|---|
| `prepare-agent` | antes de las pruebas | Activa el agente que registra qué líneas se ejecutan |
| `report` | `test` | Genera el reporte en `target/site/jacoco/` (HTML, XML y CSV) |
| `check` | `verify` | **Bloquea el build si la cobertura de líneas es menor a 70 %** (`cobertura.minima`) |

La clase `Msinventario2Application` se excluye porque solo arranca Spring y no tiene lógica.

### Cómo se ejecutan

```bash
./mvnw clean test      # pruebas + reporte (Windows: mvnw clean test)
open target/site/jacoco/index.html   # Windows: start target\site\jacoco\index.html
./mvnw clean verify    # lo mismo que el pipeline: pruebas + cobertura mínima
```

### En el pipeline

El job **Run Tests** ejecuta `./mvnw clean verify`. Si falla una prueba o la cobertura baja de 70 %, el job falla y el resto del pipeline no se ejecuta. Cada ejecución publica:
- el resultado de cada prueba en el resumen de la ejecución,
- una tabla con el porcentaje de cobertura,
- los artefactos `test-reports` y `jacoco-report`, descargables desde la pestaña Actions.

---

## Seguridad en el pipeline: alertas y bloqueos

### Herramientas

| Herramienta | Tipo de análisis | Qué revisa | Dónde |
|---|---|---|---|
| **Dependabot** | SCA | Versiones nuevas y vulnerabilidades en dependencias de Maven, la imagen base de Docker y las GitHub Actions | `.github/dependabot.yml` (revisión semanal, abre PR) |
| **Snyk Open Source** | SCA | Vulnerabilidades conocidas en las librerías del `pom.xml` | Job *Snyk Security Scan* |
| **Snyk Code** | SAST | Problemas de seguridad en el código propio | Job *Snyk Security Scan* |
| **Snyk Container** | Contenedores | Vulnerabilidades en la imagen Docker final | Job *Docker Image*, antes de publicar |
| **SonarCloud** | Calidad / SAST | Bugs, *code smells*, duplicación y cobertura (usa el reporte de JaCoCo) | Job *SonarCloud Analysis* |
| **Dependency Review** | SCA en PR | Dependencias nuevas que agrega un Pull Request | Job *Dependency Review* (solo PR) |

### Bloqueos

```mermaid
flowchart LR
    SN["Snyk Security Scan"] --> SC["SonarCloud Analysis"]
    T["Run Tests"] --> SC
    SC --> B["Build Jar"]
    B --> D["Docker Image<br/>Snyk Container"]
    D --> P["Publicar en GHCR"]
    SN -. "vulnerabilidad high/critical" .-> X((Bloqueo))
    SC -. "Quality Gate falla" .-> X
    D -. "imagen vulnerable" .-> X
```

- **Snyk** usa `--severity-threshold=high`: una vulnerabilidad alta o crítica hace fallar el job. Los reportes se guardan igual (`snyk-report`) para poder revisarlos.
- **Build Jar** depende de las pruebas, Snyk y SonarCloud (`needs`): si cualquiera falla, la aplicación no se empaqueta ni se construye la imagen.
- **SonarCloud** espera el resultado del *Quality Gate* (`sonar.qualitygate.wait=true`). Si no está configurado `SONAR_TOKEN`, el job se omite con una advertencia.
- **Snyk Container** bloquea la publicación de una imagen con vulnerabilidades altas o críticas.
- **Dependency Review** impide fusionar un PR que agregue dependencias vulnerables.

### Alertas

- Hallazgos de Snyk publicados en **Security → Code scanning** del repositorio.
- **Dependabot alerts** y PR automáticos de actualización cada lunes.
- **`snyk monitor`** en `main`: Snyk avisa por correo si aparece una vulnerabilidad nueva, aunque no haya commits.
- Correo de GitHub cuando falla una ejecución del pipeline.

### Vulnerabilidades corregidas

| Componente | Problema detectado por Snyk | Corrección en el `pom.xml` |
|---|---|---|
| Tomcat embebido 11.0.24 | Vulnerabilidades críticas (CVSS 9.3–9.9) | `tomcat.version` 11.0.27 |
| Jackson 3.1.5 | Denegación de servicio (High) | `jackson-bom.version` 3.1.8 |

### Configuración necesaria

La configura la dueña del repositorio:
- Secreto `SNYK_TOKEN` en *Settings → Secrets and variables → Actions* y también en *Dependabot*.
- **Snyk Code** activado en la cuenta de Snyk.
- *Settings → Code security*: Dependency graph, Dependabot alerts y Dependabot security updates.
- (Opcional) Secreto `SONAR_TOKEN` y proyecto importado en SonarCloud con *Automatic Analysis* desactivado.

---

## Orquestación con Kubernetes

Los manifiestos están en [`k8s/`](k8s) y se aplican con Kustomize.

| Recurso | Archivo | Para qué sirve |
|---|---|---|
| `Namespace` | `namespace.yaml` | Aísla la aplicación; Pod Security Admission en modo `restricted` |
| `ConfigMap` | `configmap.yaml` | Configuración fuera de la imagen: probes de Actuator y memoria de la JVM |
| `Deployment` | `deployment.yaml` | 2 réplicas, actualización sin caída (`maxUnavailable: 0`), límites y probes |
| `Service` | `service.yaml` | Punto de acceso único que reparte el tráfico entre las réplicas |
| `HorizontalPodAutoscaler` | `hpa.yaml` | Escala entre 2 y 6 réplicas cuando la CPU supera el 70 % |
| `PodDisruptionBudget` | `pdb.yaml` | Mantiene al menos 1 réplica disponible durante mantenciones |

### Parámetros de escalabilidad y estabilidad

| Parámetro | Valor | Motivo |
|---|---|---|
| Réplicas | 2 (HPA: 2–6) | Alta disponibilidad y escalado según carga |
| `requests` | 250m CPU · 384Mi | Recursos reservados para que el scheduler ubique el pod |
| `limits` | 1 CPU · 512Mi | Evita que un pod consuma recursos de los demás |
| `MaxRAMPercentage` | 75 % | La JVM respeta el límite de memoria del contenedor |
| `startupProbe` | `/actuator/health/liveness` | Da tiempo a que Spring Boot arranque |
| `livenessProbe` | `/actuator/health/liveness` | Reinicia el contenedor si se cuelga |
| `readinessProbe` | `/actuator/health/readiness` | Solo envía tráfico a pods listos |

### Seguridad de los pods

Usuario no root (UID 10001), sistema de archivos de solo lectura (con `/tmp` como volumen temporal), sin escalamiento de privilegios, sin *capabilities* de Linux, perfil seccomp `RuntimeDefault` y sin token de la API de Kubernetes montado.

### Despliegue automático (job *Deploy Kubernetes (kind)*)

En cada push a `main`, después de publicar la imagen:
1. Crea un clúster Kubernetes local con **kind** dentro del runner de GitHub Actions.
2. Descarga la imagen recién publicada (`ghcr.io/<dueño>/msinventario:sha-<commit>`) y la carga en el clúster.
3. Instala `metrics-server` para que funcione el HPA.
4. Fija la imagen exacta en `kustomization.yaml`, anota el Deployment con el commit y la ejecución (`kubernetes.io/change-cause`) y aplica los manifiestos.
5. Espera el *rollout*, ejecuta las pruebas de aceptación a través del Service y escala a 3 réplicas para comprobar la escalabilidad.
6. Publica el estado del clúster y el historial de despliegues en el resumen, y guarda el manifiesto aplicado como artefacto (`manifiesto-k8s`).

### Ejecución local (opcional)

Requiere [kind](https://kind.sigs.k8s.io/) y `kubectl`:

```bash
kind create cluster --name inventario
docker build -t msinventario:local .
kind load docker-image msinventario:local --name inventario
kubectl apply -k k8s
kubectl -n inventario rollout status deployment/msinventario
kubectl -n inventario port-forward svc/msinventario 8081:80
curl http://localhost:8081/actuator/health
```

---

## Declaración de uso de Inteligencia Artificial

Según las indicaciones de la evaluación, declaramos:

| Herramienta | Uso | Validación del equipo |
|---|---|---|
| Claude Code (Anthropic) | Apoyo para generar borradores de configuración (manifiestos, pipeline, scripts), documentación técnica y diagramas | Revisamos, ejecutamos y ajustamos cada archivo; las pruebas y el pipeline validan el resultado |

No se usó IA para las conclusiones, las justificaciones técnicas ni las reflexiones individuales.
Referencia: https://bibliotecas.duoc.cl/ia

## Conclusiones del equipo

> Redactadas por el equipo, sin apoyo de IA.

Como equipo, logramos que nuestra app de inventario se desplegara sola cada vez que aprobábamos un cambio, con pruebas y revisión de seguridad antes de llegar a producción. Al principio pensábamos que lo más difícil sería escribir el código, pero lo que más tiempo nos tomó fue coordinarnos: varias veces trabajamos sobre la misma rama y tuvimos conflictos. Eso nos obligó a acordar reglas claras de ramas y revisiones, que al final se volvieron parte del proyecto. También vimos que tener métricas visibles cambió cómo tomábamos decisiones: dejamos de adivinar por qué algo estaba lento y empezamos a mirar los datos. Si tuviéramos que hacerlo de nuevo, configuraríamos el monitoreo desde el primer día y no al final.

## Reflexión individual – Jaime Barrales

> Redactada por el integrante, sin apoyo de IA. Aprendizaje y contribución (Parte 1: observabilidad).

_Pendiente._

## Reflexión individual – Francisca Alarcón

> Redactada por la integrante, sin apoyo de IA. Aprendizaje y contribución (Parte 2: cumplimiento).

_Pendiente._

# EP3 · Parte 1 – Observabilidad y despliegue orquestado

> Responsable: **Jaime Barrales** · Indicadores: **IE1** (monitoreo y logging), **IE2** (despliegue orquestado con observabilidad automatizada), **IE3** (dashboard con métricas clave en CI/CD)

## Arquitectura

```mermaid
flowchart LR
    subgraph CI["GitHub Actions (pipeline CI/CD)"]
        T["Run Tests<br/>JaCoCo"] --> B["Build + Docker<br/>(commit en la imagen)"]
        B --> K["Deploy Kubernetes<br/>desplegar-k8s.sh"]
        K --> V["verificar-observabilidad.sh"]
        V --> M["publicar-metricas-cicd.sh"]
    end
    subgraph NS1["namespace inventario"]
        P1["pod msinventario"]
        P2["pod msinventario"]
    end
    subgraph NS2["namespace monitoreo"]
        PR["Prometheus<br/>+ reglas de alerta"]
        PG["Pushgateway"]
        A["Alloy"]
        LK["Loki"]
        G["Grafana<br/>dashboard msinventario"]
    end
    K --> NS1
    K --> NS2
    P1 & P2 -- "/actuator/prometheus" --> PR
    P1 & P2 -- "logs JSON (stdout)" --> A --> LK
    M -- "cobertura, tiempo de despliegue" --> PG --> PR
    PR --> G
    LK --> G
```

## IE1 – Herramientas de monitoreo y logging

| Herramienta | Qué hace | Archivo |
|---|---|---|
| **Micrometer + Actuator** | La app expone métricas en `/actuator/prometheus`: peticiones HTTP por código/URI/latencia (histograma), CPU, memoria JVM, GC, hilos y métricas de negocio | `pom.xml`, `application.properties`, `observabilidad/InventarioMetricas.java` |
| **Logs estructurados (JSON ECS)** | Cada línea de log es JSON con nivel, logger y `requestId` | `LOGGING_STRUCTURED_FORMAT_CONSOLE=ecs` (Dockerfile, ConfigMap) |
| **X-Request-Id** | Cada petición recibe un id (o reutiliza el de nginx) que aparece en todos sus logs y en la respuesta | `observabilidad/RequestIdFilter.java`, `nginx/nginx.conf` |
| **Prometheus** | Descubre los pods automáticamente (`kubernetes_sd`) y guarda las métricas cada 15 s | `k8s/monitoreo/prometheus.yaml`, `config/prometheus.yml` |
| **Reglas de alerta** | Detectan anomalías: pod caído, sin réplicas, >5 % de errores 5xx, latencia p95 > 1 s, heap > 85 %, CPU > 80 %, reinicios, cobertura < 70 % | `config/alertas.yml` |
| **Grafana Alloy + Loki** | Alloy lee los logs de los pods vía API de Kubernetes, extrae `level` y `requestId`, y los guarda en Loki | `alloy.yaml`, `loki.yaml`, `config/config.alloy` |
| **Grafana** | Visualiza métricas y logs; datasources y dashboard se cargan desde el repo | `grafana.yaml`, `config/grafana-*.yaml` |
| **Amazon CloudWatch + SNS** | Métricas del nodo EC2 (CPU, RAM, disco), logs de los contenedores, dashboard y alarmas por correo | `infra/aws/k3s-cloudwatch.yaml` |

**Métricas de negocio propias** (`/actuator/prometheus`):

| Métrica | Significado |
|---|---|
| `inventario_productos_creados_total` / `_eliminados_total` | Operaciones exitosas |
| `inventario_productos_no_encontrados_total` | Búsquedas de productos inexistentes (404) |
| `inventario_productos`, `inventario_stock_unidades` | Estado actual del inventario |
| `inventario_build_info{commit, version}` | Qué commit corre en cada pod (trazabilidad) |

**Simulación de anomalías** (solo con `SIMULACION_HABILITADA=true`, activo en el entorno simulado):
`GET /api/simulacion/error` responde 500 y `GET /api/simulacion/lento?ms=1500` responde lento. Sirven para demostrar que suben los paneles de errores/latencia y se disparan las alertas.

## IE2 – Despliegue orquestado con observabilidad automatizada

El job **Deploy Kubernetes (kind) + Observabilidad** se ejecuta en cada push a `main` (o manualmente con *Run workflow*):

1. Crea el clúster, carga la imagen exacta del commit.
2. `scripts/desplegar-k8s.sh`: aplica `k8s/monitoreo` (Prometheus, Grafana, Loki, Alloy, Pushgateway) y la app, anota el Deployment con commit/run, **mide el tiempo de despliegue**.
3. Pruebas de aceptación (`scripts/smoke-test.sh`, ver abajo) y escalado a 3 réplicas (Prometheus detecta los pods nuevos solo).
4. `scripts/verificar-observabilidad.sh`: genera tráfico (OK, 400, 404, 500) y **comprueba automáticamente** que Prometheus lee todos los pods, que hay métricas de uso/errores/recursos/negocio, que el commit desplegado es el correcto, que las alertas están cargadas, que Loki recibe logs (incluidos ERROR y el `requestId`) y que el dashboard existe. **Si algo falla, el pipeline falla.**
5. `scripts/publicar-metricas-cicd.sh`: envía cobertura, tiempo de despliegue, duración del pipeline y resultado de cada quality gate al Pushgateway.
6. Toma una captura del dashboard con Chrome headless y sube todo como artefacto **`evidencia-observabilidad`**.

El job **Deploy Nube** hace lo mismo en el clúster real de AWS (k3s, secreto `KUBECONFIG_B64`), solo desde `main` y solo si pasaron las pruebas de aceptación en staging y en Kubernetes. Después de desplegar vuelve a ejecutar las pruebas de aceptación contra producción.

Antes de construir, el job **Validar Monitoreo** revisa con `promtool` la configuración y las alertas, con `kubeconform` todos los manifiestos y que el dashboard tenga los paneles obligatorios.

### Configurar el clúster en la nube (una vez)

Se usa **k3s en una instancia EC2** de AWS Academy (Kubernetes certificado y liviano; EKS no está disponible o es costoso en Academy). Todo está en la plantilla **`infra/aws/k3s-cloudwatch.yaml`**, que además configura **Amazon CloudWatch**:

| Recurso | Para qué |
|---|---|
| EC2 Amazon Linux 2023 (`t3.large`, disco cifrado, IMDSv2, sin SSH) | Nodo de Kubernetes (k3s). Acceso por Session Manager |
| CloudWatch Agent | Envía `mem_used_percent`, `disk_used_percent` y los **logs de los contenedores** de la app a CloudWatch Logs (`/msinventario/contenedores`) |
| Dashboard `msinventario-infra` | CPU, RAM, disco, estado de alarmas, errores por minuto y tabla de logs ERROR/WARN |
| Alarmas `msinventario-CPU-50` y `msinventario-RAM-85` | CPU > 50 % (5 min) y RAM > 85 % |
| Tema SNS `SNS-Alertas-msinventario` | Envía las alarmas por correo |
| Filtro de métricas `LogsError` | Convierte los logs de nivel ERROR en una métrica |

Pasos:

1. AWS Academy → *Start Lab* → consola → **CloudFormation → Create stack → Upload a template file** → `infra/aws/k3s-cloudwatch.yaml`. Indicar el correo y crear. Confirmar la suscripción en el correo que llega de SNS.
2. Esperar ~5 minutos. En *Outputs* copiar el comando **ObtenerKubeconfig**, ejecutarlo en **EC2 → Conectar → Session Manager** y copiar la salida.
3. En GitHub: *Settings → Secrets and variables → Actions*: secreto **`KUBECONFIG_B64`** (la salida anterior) y, opcional, **`GRAFANA_ADMIN_PASSWORD`**.
4. Hacer pública la imagen: *GitHub → Packages → msinventario → Package settings → Change visibility → Public* (el clúster la descarga desde GHCR sin credenciales).
5. Ejecutar el pipeline (push a `main` o *Run workflow*). El job **Deploy Nube** despliega y verifica todo.

> En AWS Academy la sesión dura 4 horas y la instancia se detiene al terminar el laboratorio; al reiniciarla cambia la IP pública, por lo que hay que regenerar `KUBECONFIG_B64`. Para no consumir créditos: eliminar el stack al terminar.

Así el monitoreo queda en dos niveles: **CloudWatch** observa la infraestructura (nodo EC2: CPU, RAM, disco, logs) y **Prometheus/Grafana/Loki** observan la aplicación dentro de Kubernetes (peticiones, errores, latencia, JVM, negocio, CI/CD).

### Ver Grafana y Prometheus

```bash
kubectl -n monitoreo port-forward svc/grafana 3000:3000      # http://localhost:3000  (dashboard de inicio)
kubectl -n monitoreo port-forward svc/prometheus 9090:9090   # http://localhost:9090/alerts
```

Grafana **no se publica en internet**: se abre con `kubectl port-forward`, que pasa por la conexión cifrada (TLS) y autenticada de la API de Kubernetes. Así no queda un panel expuesto sin HTTPS (SonarCloud lo marca como vulnerabilidad).

## Flujo del pipeline: ramas, pruebas en contenedor, Docker Hub y aceptación

```mermaid
flowchart LR
    PR["Pull Request"] --> V["Pruebas · Snyk · SonarCloud<br/>Auditoría · Validar Monitoreo"]
    DEV["push a develop"] --> V
    MAIN["push a main"] --> V
    V --> B["Build Jar"]
    B --> T["Docker: etapa test<br/>(mvn verify en el contenedor)"]
    T --> I["Imagen final + Snyk Container<br/>+ health check"]
    I -- "no PR" --> P["Publicar en GHCR y Docker Hub"]
    P --> S["Staging (Docker Compose)<br/>pruebas de aceptación"]
    S -- "solo main" --> K["Kubernetes (kind)<br/>pruebas de aceptación"]
    K -- "solo main" --> N["Producción en la nube (AWS k3s)<br/>pruebas de aceptación"]
```

| Evento | Qué corre | ¿Publica imagen? | ¿Despliega? |
|---|---|---|---|
| Pull Request a `main` | Todas las validaciones + imagen (sin publicar) | No | No |
| **push a `develop`** | Todas las validaciones + imagen | Sí (GHCR y Docker Hub, etiqueta `develop` y `sha-…`) | Solo **staging** |
| push a `main` | Todo | Sí (además etiqueta `latest`) | Staging → Kubernetes → **nube** |

Los environments `production` y `nube` de GitHub solo aceptan despliegues desde `main` (configurado con `scripts/configurar-proteccion-main.sh`).

### Pruebas unitarias dentro del contenedor

El `Dockerfile` tiene 3 etapas:

| Etapa | Qué hace |
|---|---|
| `dependencias` | Descarga las librerías de Maven (queda en caché) |
| `test` | Ejecuta `mvn verify`: las 30 pruebas unitarias y de integración + cobertura JaCoCo ≥ 70 % + empaqueta el `.jar` |
| final | Imagen mínima con JRE Alpine y usuario no root; copia el `.jar` **desde la etapa `test`** |

Como el `.jar` solo existe si las pruebas pasaron, **si una prueba falla la imagen no se puede construir**, incluso con un `docker build .` local. En el pipeline, el job *Docker Image* primero construye solo esa etapa (`docker build --target test`), publica el resultado en el resumen y guarda los reportes como artefacto `test-reports-contenedor`; luego la imagen final reutiliza la caché, sin repetir las pruebas.

```bash
docker build --target test -t msinventario:pruebas .   # solo pruebas
docker build -t msinventario:local .                    # pruebas + imagen
```

### Publicación en Docker Hub

Después de que la imagen pasa Snyk Container y el health check, el job *Docker Image* la publica en **GHCR** (`ghcr.io/franalarcon24/msinventario`) y en **Docker Hub** (`docker.io/<usuario>/msinventario`) con las mismas etiquetas (`sha-<commit>`, rama y `latest` en `main`). No se publica en Pull Requests.

Configuración (una vez):
1. Docker Hub → *Account Settings → Personal access tokens → Generate new token*, permiso **Read & Write**.
2. GitHub → *Settings → Secrets and variables → Actions*: `DOCKERHUB_USERNAME` (usuario de Docker Hub) y `DOCKERHUB_TOKEN` (el token).

Si faltan los secretos, el paso se omite con una advertencia.

### Pruebas de aceptación

`scripts/smoke-test.sh` valida el servicio **ya desplegado** (no el código) desde el punto de vista del usuario de la API:

| Criterio | Petición | Esperado |
|---|---|---|
| A1 Disponibilidad | `GET /actuator/health` | `UP` |
| A2 Crear | `POST /api/productos` | 201 y un `id` |
| A3 Buscar | `GET /api/productos/{id}` | 200 con los mismos datos |
| A4 Listar | `GET /api/productos` | 200 e incluye el producto |
| A5 No encontrado | `GET /api/productos/999999` | 404 |
| A6 Validación | `POST` con nombre vacío, stock y precio inválidos | 400 |
| A7 Eliminar | `DELETE /api/productos/{id}` | 204 y luego 404 |

Se ejecutan en **staging**, en **Kubernetes** (antes de producción) y en la **nube** después de desplegar. *Deploy Nube* depende (`needs`) de `deploy-staging` y `deploy-k8s`: si una prueba de aceptación falla, producción no se toca. El resultado queda como tabla en el resumen de cada ejecución.

#### Hallazgo de las pruebas de aceptación: datos en memoria por réplica

La primera ejecución de las pruebas de aceptación en staging **falló en A3**: el producto se creó (201), pero al buscarlo la respuesta fue 404. La causa es que el microservicio guarda los productos **en memoria** (`ConcurrentHashMap` en `ProductoRepository`) y hay varias réplicas detrás del balanceador. El producto se creó en una réplica y la búsqueda llegó a otra. Las pruebas anteriores solo creaban y listaban, por eso no lo detectaban.

| Opción | Evaluación |
|---|---|
| **Afinidad de sesión** (elegida) | nginx `ip_hash` y Service `sessionAffinity: ClientIP`: cada cliente va siempre a la misma réplica. Cambio pequeño y sin tocar el código |
| Base de datos compartida (PostgreSQL + JPA) | Solución definitiva: todas las réplicas ven los mismos datos. Requiere cambios en Java, Compose, Kubernetes y pruebas |
| Una sola réplica | Se descartó: pierde la alta disponibilidad y esconde el problema |

**Limitación conocida:** con afinidad de sesión, un mismo cliente siempre ve datos consistentes, pero dos clientes distintos pueden ver inventarios distintos. Además, si se cae un pod se pierden sus datos. Para un uso real, el siguiente paso es la base de datos compartida.

## IE3 – Dashboard "msinventario – Observabilidad y CI/CD"

Archivo: `k8s/monitoreo/config/dashboards/msinventario.json` (versionado, validado en el pipeline y cargado automáticamente).

| Sección | Paneles | Fuente |
|---|---|---|
| **Pipeline CI/CD** | Cobertura de pruebas, **tiempo de despliegue**, duración total del pipeline, último despliegue, resultado de cada quality gate, historial, versión/commit por pod | Pushgateway (enviado por el pipeline) + `inventario_build_info` |
| **Disponibilidad** | Réplicas activas, % de disponibilidad, % de peticiones exitosas (SLI), alertas activas | Prometheus (`up`, `ALERTS`) |
| **Tráfico, errores y latencia** | Peticiones/s por código, tasa de errores 4xx/5xx, latencia p50/p95/p99, total de errores 5xx/4xx, logs ERROR/WARN | Prometheus + Loki |
| **Uso de recursos** | **CPU** por pod, **memoria** heap/no-heap, hilos, pausas de GC | Prometheus (Micrometer) |
| **Negocio** | Productos, stock, operaciones por segundo | Métricas propias |
| **Logs** | Errores y advertencias; búsqueda por `requestId` | Loki |

Además, cada despliegue aparece como **anotación** (línea vertical) en los gráficos, para relacionar un cambio con su efecto.

## Cómo probarlo localmente

```bash
./mvnw clean verify                                   # incluye ObservabilidadIntegracionTest
LOGGING_STRUCTURED_FORMAT_CONSOLE=ecs ./mvnw spring-boot:run
curl -s localhost:8080/actuator/prometheus | grep inventario_
curl -s localhost:8080/actuator/info
```

Con kind y kubectl:

```bash
kind create cluster --name inventario
docker build -t msinventario:local . && kind load docker-image msinventario:local --name inventario
IMAGE=msinventario TAG=local bash scripts/desplegar-k8s.sh
bash scripts/verificar-observabilidad.sh
```

## Evidencias

Capturas tomadas el 2026-12-03 en el clúster k3s de AWS, después de enviar tráfico de prueba con errores simulados (`/api/simulacion/error` y `/api/simulacion/lento`).

**Grafana – Pipeline CI/CD y disponibilidad:** cobertura, tiempo y duración del despliegue, quality gates, versión desplegada por pod, réplicas y disponibilidad.

![Grafana pipeline y disponibilidad](evidencia/grafana-pipeline.png)

**Grafana – Tráfico, errores y latencia:** peticiones por código HTTP, tasa de errores 4xx/5xx, latencia p50/p95/p99 y conteo de logs ERROR/WARN.

![Grafana errores](evidencia/grafana-errores.png)

**Grafana – Uso de recursos:** CPU y memoria (heap y no-heap) por pod.

![Grafana recursos](evidencia/grafana-recursos.png)

**Grafana – Logs (Loki):** logs JSON del microservicio con nivel, servicio, versión y `requestId`.

![Grafana logs](evidencia/grafana-logs.png)

**AWS CloudWatch – dashboard `msinventario-infra`:** CPU, RAM y disco de la instancia con los umbrales de alarma, estado de las alarmas, logs de nivel ERROR por minuto y tabla de errores y advertencias.

![CloudWatch](evidencia/cloudwatch-dashboard.png)

#!/usr/bin/env bash
# =============================================================================
# Verifica AUTOMÁTICAMENTE que la observabilidad funciona después de desplegar.
# Si algo falla, el script termina con error y el pipeline se detiene.
#
#   1. Genera tráfico real (OK, 404, 400 y 500 simulados) contra el Service
#   2. Prometheus: todos los pods son "up", hay métricas HTTP/JVM/negocio,
#      las reglas de alerta están cargadas y el commit desplegado es el correcto
#   3. Loki: llegaron los logs JSON de los pods, incluidos los de nivel ERROR
#   4. Grafana: está sano y el dashboard "msinventario" está cargado
#
# Deja la evidencia en evidencia-observabilidad/ (JSON de cada consulta).
# Uso: GIT_SHA=<commit> bash scripts/verificar-observabilidad.sh
# =============================================================================
set -euo pipefail

GIT_SHA="${GIT_SHA:-}"
EVIDENCIA=evidencia-observabilidad
RESUMEN="${GITHUB_STEP_SUMMARY:-/dev/stdout}"
mkdir -p "$EVIDENCIA"
FALLAS=0
RESULTADOS=()

ok()    { echo "   OK  $1"; RESULTADOS+=("| $1 | ✅ |"); }
falla() { echo "   ERR $1"; RESULTADOS+=("| $1 | ❌ |"); FALLAS=$((FALLAS + 1)); }

# Port-forward a cada servicio (se cierran al terminar)
PIDS=()
trap 'kill "${PIDS[@]}" 2>/dev/null || true' EXIT
pf() { kubectl -n "$1" port-forward "svc/$2" "$3:$4" > /dev/null 2>&1 & PIDS+=($!); }
pf inventario msinventario 18081 80
pf monitoreo prometheus 19090 9090
pf monitoreo loki 13100 3100
pf monitoreo grafana 13000 3000
sleep 5

esperar() {  # esperar <descripción> <segundos> <comando...>
  local desc=$1 max=$2; shift 2
  for _ in $(seq 1 "$max"); do "$@" > /dev/null 2>&1 && return 0; sleep 1; done
  echo "   (tiempo agotado esperando: $desc)"; return 1
}
promql() {  # devuelve el primer valor del resultado de una consulta PromQL
  curl -fsG http://localhost:19090/api/v1/query --data-urlencode "query=$1" \
    | jq -r '.data.result[0].value[1] // "0"'
}
mayor_que() { awk -v a="$(promql "$1")" -v b="$2" 'BEGIN { exit !(a > b) }'; }

echo "==> 1. Generando tráfico de prueba"
esperar "API" 60 curl -fs http://localhost:18081/actuator/health
for i in $(seq 1 30); do
  curl -s -o /dev/null http://localhost:18081/api/productos
  curl -s -o /dev/null -X POST http://localhost:18081/api/productos -H 'Content-Type: application/json' \
       -H "X-Request-Id: verificacion-$i" -d "{\"nombre\":\"Producto $i\",\"stock\":$i,\"precio\":1990}"
  curl -s -o /dev/null http://localhost:18081/api/productos/99999                       # 404
done
for i in $(seq 1 5); do
  curl -s -o /dev/null -X POST http://localhost:18081/api/productos -H 'Content-Type: application/json' -d '{"nombre":""}'  # 400
  curl -s -o /dev/null http://localhost:18081/api/simulacion/error                     # 500 simulado
done
curl -s -o /dev/null "http://localhost:18081/api/simulacion/lento?ms=1200"
echo "   Tráfico enviado: 30 GET, 30 POST, 30 404, 5 400, 5 500"

echo "==> 2. Prometheus"
REPLICAS=$(kubectl -n inventario get deploy msinventario -o jsonpath='{.status.readyReplicas}')
if esperar "pods up" 120 mayor_que "count(up{job=\"msinventario\"} == 1)" "$((REPLICAS - 1))"; then
  ok "Prometheus descubre y lee los ${REPLICAS} pods del microservicio"
else
  falla "Prometheus no lee todos los pods (esperados: ${REPLICAS})"
fi
if esperar "métricas HTTP" 90 mayor_que 'sum(http_server_requests_seconds_count{job="msinventario", status="201"})' 0; then
  ok "Métricas de uso: peticiones HTTP por código y latencia"
else falla "No hay métricas HTTP"; fi
if esperar "errores 5xx" 60 mayor_que 'sum(http_server_requests_seconds_count{job="msinventario", status=~"5.."})' 0; then
  ok "Métricas de errores: se registraron los 5xx simulados"
else falla "No se registran errores 5xx"; fi

# Segunda ola de tráfico: Prometheus calcula increase()/rate() a partir de
# incrementos entre lecturas. La primera ola llegó antes de que existieran las
# series, así que se repite ahora que Prometheus ya las está leyendo; así los
# paneles de errores y de tasa muestran valores reales.
echo "   Segunda ola de tráfico (para que se vean los incrementos en Grafana)"
for i in $(seq 1 20); do
  curl -s -o /dev/null http://localhost:18081/api/productos
  curl -s -o /dev/null -X POST http://localhost:18081/api/productos -H 'Content-Type: application/json' \
       -d "{\"nombre\":\"Producto ola2-$i\",\"stock\":$i,\"precio\":2990}"
  curl -s -o /dev/null http://localhost:18081/api/productos/99999
  [ $((i % 4)) -eq 0 ] && curl -s -o /dev/null http://localhost:18081/api/simulacion/error
  sleep 1
done
if esperar "incremento 5xx" 90 mayor_que 'sum(increase(http_server_requests_seconds_count{job="msinventario", status=~"5.."}[5m]))' 0; then
  ok "Prometheus calcula el incremento de errores 5xx (panel 'Errores 5xx')"
else falla "Prometheus no ve el incremento de errores 5xx"; fi
if mayor_que 'sum(jvm_memory_used_bytes{job="msinventario"})' 0 && mayor_que 'count(process_cpu_usage{job="msinventario"})' 0; then
  ok "Métricas de recursos: CPU y memoria de la JVM"
else falla "No hay métricas de CPU/memoria"; fi
if mayor_que 'sum(inventario_productos_creados_total{job="msinventario"})' 0; then
  ok "Métricas de negocio: productos creados"
else falla "No hay métricas de negocio"; fi
if [ -n "$GIT_SHA" ]; then
  if mayor_que "count(inventario_build_info{job=\"msinventario\", commit=\"${GIT_SHA}\"})" 0; then
    ok "Trazabilidad: los pods ejecutan el commit ${GIT_SHA:0:7}"
  else falla "Los pods no reportan el commit ${GIT_SHA:0:7}"; fi
fi
GRUPOS=$(curl -fs http://localhost:19090/api/v1/rules | jq '.data.groups | length')
if [ "${GRUPOS:-0}" -ge 4 ]; then ok "Reglas de alerta cargadas (${GRUPOS} grupos)"; else falla "Reglas de alerta no cargadas"; fi
curl -fs http://localhost:19090/api/v1/targets > "$EVIDENCIA/prometheus-targets.json"
curl -fs http://localhost:19090/api/v1/rules > "$EVIDENCIA/prometheus-reglas.json"
curl -fs http://localhost:19090/api/v1/alerts > "$EVIDENCIA/prometheus-alertas.json"
curl -fsG http://localhost:19090/api/v1/query --data-urlencode 'query=sum by (status) (http_server_requests_seconds_count{job="msinventario"})' > "$EVIDENCIA/prometheus-peticiones-por-codigo.json"

echo "==> 3. Loki (logs)"
loki_cuenta() {
  curl -fsG http://localhost:13100/loki/api/v1/query --data-urlencode "query=sum(count_over_time($1[15m]))" \
    | jq -r '.data.result[0].value[1] // "0"'
}
loki_hay() { [ "$(loki_cuenta "$1")" != "0" ]; }
if esperar "logs" 120 loki_hay '{namespace="inventario"}'; then
  ok "Logs: Loki recibe los logs de los pods ($(loki_cuenta '{namespace="inventario"}') líneas)"
else falla "Loki no recibe logs"; fi
if esperar "logs ERROR" 60 loki_hay '{namespace="inventario", level="ERROR"}'; then
  ok "Logs de errores: nivel ERROR identificado ($(loki_cuenta '{namespace="inventario", level="ERROR"}') líneas)"
else falla "No se identifican logs de nivel ERROR"; fi
if loki_hay '{namespace="inventario"} |= "verificacion-1"'; then
  ok "Trazabilidad de peticiones: el requestId aparece en los logs"
else falla "El requestId no aparece en los logs"; fi
curl -fsG http://localhost:13100/loki/api/v1/query_range --data-urlencode 'query={namespace="inventario", level=~"ERROR|WARN"}' \
  --data-urlencode limit=50 > "$EVIDENCIA/loki-errores.json" || true

echo "==> 4. Grafana"
if esperar "grafana" 60 curl -fs http://localhost:13000/api/health; then ok "Grafana disponible"; else falla "Grafana no responde"; fi
if curl -fs http://localhost:13000/api/dashboards/uid/msinventario > "$EVIDENCIA/grafana-dashboard.json"; then
  PANELES=$(jq '[.dashboard.panels[] | select(.type != "row")] | length' "$EVIDENCIA/grafana-dashboard.json")
  ok "Dashboard 'msinventario' cargado (${PANELES} paneles)"
else falla "Dashboard no cargado en Grafana"; fi

{
  echo "### Verificación de observabilidad"
  echo "| Comprobación | Resultado |"
  echo "|---|---|"
  printf '%s\n' "${RESULTADOS[@]}"
} >> "$RESUMEN"

if [ "$FALLAS" -gt 0 ]; then
  echo "::error title=Observabilidad::${FALLAS} comprobación(es) de monitoreo fallaron"
  exit 1
fi
echo "Observabilidad verificada"

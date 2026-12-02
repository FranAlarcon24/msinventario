#!/usr/bin/env bash
# =============================================================================
# Envía las métricas del pipeline CI/CD al Pushgateway del clúster para que
# Prometheus las guarde y Grafana las muestre junto a las métricas de la app.
#
# Variables: COBERTURA, TIEMPO_DESPLIEGUE, PIPELINE_INICIO (epoch), GIT_SHA,
#            IMAGE, TAG, ENTORNO, QUALITY_GATES ("pruebas=success seguridad=success ...")
# =============================================================================
set -euo pipefail

ENTORNO="${ENTORNO:-kind}"
AHORA=$(date +%s)
DURACION=$(( AHORA - ${PIPELINE_INICIO:-$AHORA} ))
COMMIT="${GIT_SHA:-local}"

kubectl -n monitoreo port-forward svc/pushgateway 19091:9091 > /dev/null 2>&1 &
PF=$!
trap 'kill $PF 2>/dev/null || true' EXIT
for _ in $(seq 1 30); do curl -fs http://localhost:19091/-/ready > /dev/null && break; sleep 1; done

{
  echo "# HELP cicd_cobertura_pruebas_porcentaje Cobertura de líneas (JaCoCo) del commit desplegado"
  echo "# TYPE cicd_cobertura_pruebas_porcentaje gauge"
  echo "cicd_cobertura_pruebas_porcentaje{commit=\"${COMMIT:0:7}\"} ${COBERTURA:-0}"
  echo "# HELP cicd_tiempo_despliegue_segundos Tiempo desde kubectl apply hasta rollout completo"
  echo "# TYPE cicd_tiempo_despliegue_segundos gauge"
  echo "cicd_tiempo_despliegue_segundos{commit=\"${COMMIT:0:7}\"} ${TIEMPO_DESPLIEGUE:-0}"
  echo "# HELP cicd_duracion_pipeline_segundos Tiempo desde el inicio del workflow hasta el fin del despliegue"
  echo "# TYPE cicd_duracion_pipeline_segundos gauge"
  echo "cicd_duracion_pipeline_segundos{commit=\"${COMMIT:0:7}\"} ${DURACION}"
  echo "# HELP cicd_ultimo_despliegue_timestamp_segundos Fecha del último despliegue (epoch)"
  echo "# TYPE cicd_ultimo_despliegue_timestamp_segundos gauge"
  echo "cicd_ultimo_despliegue_timestamp_segundos{commit=\"${COMMIT:0:7}\"} ${AHORA}"
  echo "# HELP cicd_despliegue_info Imagen y commit del último despliegue"
  echo "# TYPE cicd_despliegue_info gauge"
  echo "cicd_despliegue_info{commit=\"${COMMIT}\",imagen=\"${IMAGE:-}:${TAG:-}\"} 1"
  echo "# HELP cicd_quality_gate Resultado de cada control del pipeline (1 = aprobado, 0 = fallido)"
  echo "# TYPE cicd_quality_gate gauge"
  for g in ${QUALITY_GATES:-}; do
    nombre="${g%%=*}"; resultado="${g#*=}"
    [ "$resultado" = "success" ] && v=1 || v=0
    echo "cicd_quality_gate{gate=\"${nombre}\",commit=\"${COMMIT:0:7}\"} ${v}"
  done
} > metricas-cicd.txt

cat metricas-cicd.txt
# PUT reemplaza el grupo completo: el Pushgateway guarda solo el último despliegue;
# el historial queda en Prometheus.
curl -fsS -X PUT --data-binary @metricas-cicd.txt \
  "http://localhost:19091/metrics/job/cicd/pipeline/msinventario/entorno/${ENTORNO}"
echo "Métricas del pipeline enviadas al Pushgateway"
{
  echo "### Métricas del pipeline enviadas a Prometheus"
  echo "| Métrica | Valor |"
  echo "|---|---|"
  echo "| Cobertura de pruebas | ${COBERTURA:-?} % |"
  echo "| Tiempo de despliegue | ${TIEMPO_DESPLIEGUE:-?} s |"
  echo "| Duración del pipeline | ${DURACION} s |"
  echo "| Commit | \`${COMMIT}\` |"
} >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"

#!/usr/bin/env bash
# =============================================================================
# PRUEBAS DE ACEPTACIÓN del microservicio desplegado (IE13)
#
# Validan, contra el servicio REAL ya desplegado (no contra el código), que el
# comportamiento cumple lo que el usuario espera de la API de inventario:
#
#   A1  El servicio está disponible           GET  /actuator/health      -> UP
#   A2  Se puede crear un producto            POST /api/productos        -> 201 + id
#   A3  Se puede buscar el producto creado    GET  /api/productos/{id}   -> 200 + mismos datos
#   A4  El producto aparece en el listado     GET  /api/productos        -> 200 + incluye el id
#   A5  Un producto inexistente da 404        GET  /api/productos/999999 -> 404
#   A6  Datos inválidos se rechazan           POST /api/productos        -> 400
#   A7  Se puede eliminar el producto         DELETE /api/productos/{id} -> 204, luego 404
#
# Si un solo criterio falla, el script termina con error y el pipeline NO
# continúa: "Deploy Nube" (producción) depende de que pasen en staging y en
# Kubernetes.
#
# Uso: bash scripts/smoke-test.sh http://localhost:8080
# =============================================================================
set -euo pipefail

URL="${1:-http://localhost:8080}"
RESUMEN="${GITHUB_STEP_SUMMARY:-/dev/null}"
RESP="$(mktemp)"
trap 'rm -f "$RESP"' EXIT
FILAS=()

aprobar() { echo "   ✅ $1: $2"; FILAS+=("| $1 | $2 | ✅ |"); }
fallar() {
  echo "   ❌ $1: $2"
  FILAS+=("| $1 | $2 | ❌ |")
  { echo "### Pruebas de aceptación: RECHAZADAS ($URL)"; echo "| Criterio | Resultado | OK |"; echo "|---|---|---|"; printf '%s\n' "${FILAS[@]}"; } >> "$RESUMEN"
  echo "::error title=Prueba de aceptación::$1 - $2"
  exit 1
}
pedir() {  # pedir <método> <ruta> [json] -> imprime el código HTTP; el cuerpo queda en $RESP
  if [ -n "${3:-}" ]; then
    curl -s -o "$RESP" -w '%{http_code}' -X "$1" "$URL$2" -H 'Content-Type: application/json' -d "$3"
  else
    curl -s -o "$RESP" -w '%{http_code}' -X "$1" "$URL$2"
  fi
}

echo "Pruebas de aceptación contra $URL"

echo "A1) Servicio disponible"
for i in $(seq 1 30); do
  curl -fs "$URL/actuator/health" | grep -q '"status":"UP"' && break
  [ "$i" -eq 30 ] && fallar "A1 Disponibilidad" "el servicio no respondió UP en 60 s"
  sleep 2
done
aprobar "A1 Disponibilidad" "health = UP"

echo "A2) Crear producto"
NOMBRE="Aceptacion-$(date +%s)"
CODE=$(pedir POST /api/productos "{\"nombre\":\"$NOMBRE\",\"stock\":5,\"precio\":990}")
[ "$CODE" = "201" ] || fallar "A2 Crear" "se esperaba 201 y llegó $CODE"
ID=$(sed -n 's/.*"id":\([0-9][0-9]*\).*/\1/p' "$RESP")
[ -n "$ID" ] || fallar "A2 Crear" "la respuesta no trae id: $(cat "$RESP")"
aprobar "A2 Crear" "201 Created, id=$ID"

echo "A3) Buscar el producto creado"
CODE=$(pedir GET "/api/productos/$ID")
[ "$CODE" = "200" ] || fallar "A3 Buscar" "se esperaba 200 y llegó $CODE"
grep -q "\"nombre\":\"$NOMBRE\"" "$RESP" || fallar "A3 Buscar" "los datos no coinciden: $(cat "$RESP")"
aprobar "A3 Buscar" "200 OK con los mismos datos"

echo "A4) El producto aparece en el listado"
CODE=$(pedir GET /api/productos)
[ "$CODE" = "200" ] || fallar "A4 Listar" "se esperaba 200 y llegó $CODE"
grep -q "\"id\":$ID[,}]" "$RESP" || fallar "A4 Listar" "el producto $ID no aparece en el listado"
aprobar "A4 Listar" "200 OK e incluye el id $ID"

echo "A5) Producto inexistente"
CODE=$(pedir GET /api/productos/999999)
[ "$CODE" = "404" ] || fallar "A5 No encontrado" "se esperaba 404 y llegó $CODE"
aprobar "A5 No encontrado" "404 Not Found"

echo "A6) Datos inválidos"
CODE=$(pedir POST /api/productos '{"nombre":"","stock":-1,"precio":0}')
[ "$CODE" = "400" ] || fallar "A6 Validación" "se esperaba 400 y llegó $CODE"
aprobar "A6 Validación" "400 Bad Request (nombre vacío, stock y precio inválidos)"

echo "A7) Eliminar el producto"
CODE=$(pedir DELETE "/api/productos/$ID")
[ "$CODE" = "204" ] || fallar "A7 Eliminar" "se esperaba 204 y llegó $CODE"
CODE=$(pedir GET "/api/productos/$ID")
[ "$CODE" = "404" ] || fallar "A7 Eliminar" "después de eliminar se esperaba 404 y llegó $CODE"
aprobar "A7 Eliminar" "204 No Content y luego 404"

{
  echo "### Pruebas de aceptación: APROBADAS ($URL)"
  echo "| Criterio | Resultado | OK |"
  echo "|---|---|---|"
  printf '%s\n' "${FILAS[@]}"
} >> "$RESUMEN"
echo "Pruebas de aceptación OK (7/7)"

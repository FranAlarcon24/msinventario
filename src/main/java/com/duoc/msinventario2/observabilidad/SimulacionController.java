package com.duoc.msinventario2.observabilidad;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

import java.util.Map;

/**
 * Endpoints para simular anomalías (errores 500 y lentitud) y comprobar que el
 * monitoreo las detecta: aumentan la tasa de errores y la latencia en Grafana y
 * disparan las alertas de Prometheus.
 *
 * Solo existe si inventario.simulacion.habilitada=true (variable SIMULACION_HABILITADA).
 * Está desactivado por defecto.
 */
@RestController
@RequestMapping("/api/simulacion")
@ConditionalOnProperty(name = "inventario.simulacion.habilitada", havingValue = "true")
public class SimulacionController {

    private static final Logger log = LoggerFactory.getLogger(SimulacionController.class);
    private static final long MAXIMO_MS = 5_000;

    @GetMapping("/error")
    public Map<String, String> error() {
        log.error("Falla simulada: se responde 500 para probar el monitoreo");
        throw new ResponseStatusException(HttpStatus.INTERNAL_SERVER_ERROR, "Falla simulada");
    }

    @GetMapping("/lento")
    public Map<String, Object> lento(@RequestParam(defaultValue = "1500") long ms) throws InterruptedException {
        long espera = Math.max(0, Math.min(ms, MAXIMO_MS));
        log.warn("Respuesta lenta simulada: {} ms", espera);
        Thread.sleep(espera);
        return Map.of("esperaMs", espera);
    }
}

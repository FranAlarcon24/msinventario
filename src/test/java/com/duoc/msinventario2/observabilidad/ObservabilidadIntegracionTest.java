package com.duoc.msinventario2.observabilidad;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import org.springframework.web.context.WebApplicationContext;

import static org.hamcrest.Matchers.containsString;
import static org.hamcrest.Matchers.matchesPattern;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * Verifica que la aplicación real expone lo que necesita el monitoreo:
 * métricas Prometheus, probes de salud, info de versión y el X-Request-Id.
 */
@SpringBootTest(properties = {
        "inventario.simulacion.habilitada=true",
        // En las pruebas Spring Boot no exporta métricas por defecto; aquí se necesita /actuator/prometheus
        "management.defaults.metrics.export.enabled=true",
        "management.prometheus.metrics.export.enabled=true"
})
@DisplayName("Observabilidad - endpoints de monitoreo")
class ObservabilidadIntegracionTest {

    @Autowired
    private WebApplicationContext contexto;

    @Autowired
    private RequestIdFilter requestIdFilter;

    private MockMvc mvc;

    @BeforeEach
    void configurar() {
        mvc = MockMvcBuilders.webAppContextSetup(contexto).addFilters(requestIdFilter).build();
    }

    @Test
    @DisplayName("/actuator/prometheus expone métricas HTTP, JVM y de negocio")
    void metricasPrometheus() throws Exception {
        mvc.perform(post("/api/productos")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"nombre\":\"Aceite\",\"stock\":3,\"precio\":9990}"))
                .andExpect(status().isCreated());
        mvc.perform(get("/api/productos/999")).andExpect(status().isNotFound());

        mvc.perform(get("/actuator/prometheus"))
                .andExpect(status().isOk())
                .andExpect(content().string(containsString("jvm_memory_used_bytes")))
                .andExpect(content().string(containsString("process_cpu_usage")))
                .andExpect(content().string(containsString("inventario_productos_creados_total")))
                .andExpect(content().string(containsString("inventario_productos_no_encontrados_total")))
                .andExpect(content().string(containsString("inventario_build_info")))
                .andExpect(content().string(containsString("application=\"msinventario\"")));
    }

    @Test
    @DisplayName("Probes de liveness y readiness responden UP")
    void probes() throws Exception {
        mvc.perform(get("/actuator/health/liveness")).andExpect(jsonPath("$.status").value("UP"));
        mvc.perform(get("/actuator/health/readiness")).andExpect(jsonPath("$.status").value("UP"));
    }

    @Test
    @DisplayName("/actuator/info muestra la versión y el commit")
    void info() throws Exception {
        mvc.perform(get("/actuator/info"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.app.nombre").value("msinventario"))
                .andExpect(jsonPath("$.app.commit").exists());
    }

    @Test
    @DisplayName("Endpoints sensibles de Actuator no están expuestos")
    void endpointsSensiblesNoExpuestos() throws Exception {
        mvc.perform(get("/actuator/env")).andExpect(status().isNotFound());
        mvc.perform(get("/actuator/heapdump")).andExpect(status().isNotFound());
    }

    @Test
    @DisplayName("Genera un X-Request-Id cuando el cliente no lo envía")
    void generaRequestId() throws Exception {
        mvc.perform(get("/api/productos"))
                .andExpect(header().string(RequestIdFilter.CABECERA, matchesPattern("[0-9a-f-]{36}")));
    }

    @Test
    @DisplayName("Reutiliza un X-Request-Id válido y descarta uno malicioso")
    void reutilizaRequestId() throws Exception {
        mvc.perform(get("/api/productos").header(RequestIdFilter.CABECERA, "abc-123"))
                .andExpect(header().string(RequestIdFilter.CABECERA, "abc-123"));
        mvc.perform(get("/api/productos").header(RequestIdFilter.CABECERA, "x\ninyectado"))
                .andExpect(header().string(RequestIdFilter.CABECERA, matchesPattern("[0-9a-f-]{36}")));
    }

    @Test
    @DisplayName("Simulación: /api/simulacion/error responde 500 y /lento respeta el máximo")
    void simulacion() throws Exception {
        mvc.perform(get("/api/simulacion/error")).andExpect(status().isInternalServerError());
        mvc.perform(get("/api/simulacion/lento").param("ms", "10"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.esperaMs").value(10));
    }
}

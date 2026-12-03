package com.duoc.msinventario2.observabilidad;

import com.duoc.msinventario2.repository.ProductoRepository;
import io.micrometer.core.instrument.Counter;
import io.micrometer.core.instrument.Gauge;
import io.micrometer.core.instrument.MeterRegistry;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Métricas de negocio del inventario, expuestas en /actuator/prometheus.
 *
 * <ul>
 *   <li>inventario_productos_creados_total / eliminados_total: operaciones exitosas</li>
 *   <li>inventario_productos_no_encontrados_total: búsquedas fallidas (404)</li>
 *   <li>inventario_productos: cantidad actual de productos registrados</li>
 *   <li>inventario_stock_unidades: suma del stock de todos los productos</li>
 *   <li>inventario_build_info{version, commit}: qué versión del código está corriendo (trazabilidad)</li>
 * </ul>
 */
@Component
public class InventarioMetricas {

    private final Counter creados;
    private final Counter eliminados;
    private final Counter noEncontrados;

    public InventarioMetricas(MeterRegistry registry,
                              ProductoRepository repository,
                              @Value("${APP_VERSION:local}") String version,
                              @Value("${GIT_COMMIT:local}") String commit) {
        this.creados = Counter.builder("inventario.productos.creados")
                .description("Productos creados correctamente")
                .register(registry);
        this.eliminados = Counter.builder("inventario.productos.eliminados")
                .description("Productos eliminados correctamente")
                .register(registry);
        this.noEncontrados = Counter.builder("inventario.productos.no_encontrados")
                .description("Consultas o eliminaciones de productos inexistentes")
                .register(registry);

        Gauge.builder("inventario.productos", repository, r -> r.findAll().size())
                .description("Cantidad de productos registrados")
                .register(registry);
        Gauge.builder("inventario.stock.unidades", repository,
                        r -> r.findAll().stream().mapToInt(p -> p.getStock()).sum())
                .description("Unidades totales en stock")
                .register(registry);
        Gauge.builder("inventario.build.info", () -> 1)
                .description("Versión y commit desplegados")
                .tag("version", version)
                .tag("commit", commit)
                .register(registry);
    }

    public void productoCreado() {
        creados.increment();
    }

    public void productoEliminado() {
        eliminados.increment();
    }

    public void productoNoEncontrado() {
        noEncontrados.increment();
    }
}

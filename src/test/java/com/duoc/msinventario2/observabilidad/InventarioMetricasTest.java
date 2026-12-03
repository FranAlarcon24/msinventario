package com.duoc.msinventario2.observabilidad;

import com.duoc.msinventario2.model.Producto;
import com.duoc.msinventario2.repository.ProductoRepository;
import io.micrometer.core.instrument.simple.SimpleMeterRegistry;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import static org.assertj.core.api.Assertions.assertThat;

@DisplayName("InventarioMetricas - métricas de negocio")
class InventarioMetricasTest {

    private SimpleMeterRegistry registry;
    private ProductoRepository repository;
    private InventarioMetricas metricas;

    @BeforeEach
    void configurar() {
        registry = new SimpleMeterRegistry();
        repository = new ProductoRepository();
        metricas = new InventarioMetricas(registry, repository, "1.2.3", "abc1234");
    }

    @Test
    @DisplayName("Los contadores aumentan con cada operación")
    void contadores() {
        metricas.productoCreado();
        metricas.productoCreado();
        metricas.productoEliminado();
        metricas.productoNoEncontrado();

        assertThat(registry.get("inventario.productos.creados").counter().count()).isEqualTo(2);
        assertThat(registry.get("inventario.productos.eliminados").counter().count()).isEqualTo(1);
        assertThat(registry.get("inventario.productos.no_encontrados").counter().count()).isEqualTo(1);
    }

    @Test
    @DisplayName("Los gauges reflejan la cantidad de productos y el stock total")
    void gauges() {
        Producto a = new Producto();
        a.setNombre("Filtro");
        a.setStock(10);
        a.setPrecio(1000);
        Producto b = new Producto();
        b.setNombre("Bujía");
        b.setStock(5);
        b.setPrecio(500);
        repository.save(a);
        repository.save(b);

        assertThat(registry.get("inventario.productos").gauge().value()).isEqualTo(2);
        assertThat(registry.get("inventario.stock.unidades").gauge().value()).isEqualTo(15);
    }

    @Test
    @DisplayName("build_info expone la versión y el commit desplegados")
    void buildInfo() {
        assertThat(registry.get("inventario.build.info")
                .tag("version", "1.2.3")
                .tag("commit", "abc1234")
                .gauge().value()).isEqualTo(1);
    }
}

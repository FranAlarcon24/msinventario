package com.duoc.msinventario2.service;

import com.duoc.msinventario2.exception.ProductoNoEncontradoException;
import com.duoc.msinventario2.model.Producto;
import com.duoc.msinventario2.observabilidad.InventarioMetricas;
import com.duoc.msinventario2.repository.ProductoRepository;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.util.List;

@Service
public class ProductoService {

    private static final Logger log = LoggerFactory.getLogger(ProductoService.class);

    private final ProductoRepository repository;
    private final InventarioMetricas metricas;

    public ProductoService(ProductoRepository repository, InventarioMetricas metricas) {
        this.repository = repository;
        this.metricas = metricas;
    }

    public List<Producto> listar() {
        return repository.findAll();
    }

    public Producto obtener(Long id) {
        return repository.findById(id)
                .orElseThrow(() -> noEncontrado(id));
    }

    public Producto crear(Producto producto) {
        Producto guardado = repository.save(producto);
        metricas.productoCreado();
        log.info("Producto creado id={} stock={}", guardado.getId(), guardado.getStock());
        return guardado;
    }

    public void eliminar(Long id) {
        if (!repository.deleteById(id)) {
            throw noEncontrado(id);
        }
        metricas.productoEliminado();
        log.info("Producto eliminado id={}", id);
    }

    private ProductoNoEncontradoException noEncontrado(Long id) {
        metricas.productoNoEncontrado();
        log.warn("Producto no encontrado id={}", id);
        return new ProductoNoEncontradoException(id);
    }
}

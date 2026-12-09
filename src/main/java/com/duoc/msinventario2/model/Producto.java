package com.duoc.msinventario2.model;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;

public class Producto {

    private Long id;

    @NotBlank
    private String nombre;

    // Integer (no int): si el JSON no trae "stock" queda null y @NotNull lo
    // rechaza con 400, en vez de guardarlo en 0 sin que nadie lo informara.
    @NotNull
    @Min(0)
    private Integer stock;

    @Positive
    private double precio;

    public Long getId() { return id; }
    public void setId(Long id) { this.id = id; }
    public String getNombre() { return nombre; }
    public void setNombre(String nombre) { this.nombre = nombre; }
    public Integer getStock() { return stock; }
    public void setStock(Integer stock) { this.stock = stock; }
    public double getPrecio() { return precio; }
    public void setPrecio(double precio) { this.precio = precio; }
}
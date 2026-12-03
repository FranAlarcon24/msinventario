package com.duoc.msinventario2.observabilidad;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.slf4j.MDC;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.util.UUID;
import java.util.regex.Pattern;

/**
 * Trazabilidad de peticiones: cada request recibe un identificador (cabecera X-Request-Id).
 * Si el cliente o el balanceador ya envía uno válido se reutiliza; si no, se genera.
 * El id se agrega al MDC, por lo que aparece en todos los logs de esa petición
 * (campo "requestId" en los logs JSON) y se devuelve en la respuesta.
 */
@Component
@Order(Ordered.HIGHEST_PRECEDENCE)
public class RequestIdFilter extends OncePerRequestFilter {

    public static final String CABECERA = "X-Request-Id";
    public static final String CLAVE_MDC = "requestId";
    // Solo se aceptan ids simples para evitar inyección de contenido en los logs
    private static final Pattern ID_VALIDO = Pattern.compile("[A-Za-z0-9._-]{1,64}");

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response,
                                    FilterChain chain) throws ServletException, IOException {
        String id = request.getHeader(CABECERA);
        if (id == null || !ID_VALIDO.matcher(id).matches()) {
            id = UUID.randomUUID().toString();
        }
        MDC.put(CLAVE_MDC, id);
        response.setHeader(CABECERA, id);
        try {
            chain.doFilter(request, response);
        } finally {
            MDC.remove(CLAVE_MDC);
        }
    }
}

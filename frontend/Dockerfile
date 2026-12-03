# Imagen del front: Nginx con las páginas (templates/) y los estáticos (static/).
# Se construye desde la raíz del proyecto:
#   docker build -t noreste-front:1.1 -f frontend/Dockerfile .
FROM nginx:1.28-alpine

COPY frontend/nginx.conf /etc/nginx/conf.d/default.conf
COPY templates/ /usr/share/nginx/html/
COPY static/ /usr/share/nginx/html/static/

# Nginx no entiende Jinja: {{ url_for('static', filename='X') }} pasa a ser /static/X
RUN sed -i -E "s#\{\{ *url_for\('static', *filename='([^']*)'[^}]*\}\}#/static/\1#g" \
    /usr/share/nginx/html/*.html

EXPOSE 80

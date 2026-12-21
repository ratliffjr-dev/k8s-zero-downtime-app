# Unprivileged nginx: runs as a non-root user and listens on 8080
FROM nginxinc/nginx-unprivileged:1.27-alpine

# The official entrypoint fills ${BACKEND_URL} into the template at startup,
# so the same image works in Docker Compose and Kubernetes.
ENV BACKEND_URL=http://backend:5000 \
    NGINX_ENVSUBST_FILTER=BACKEND_URL
COPY nginx.conf.template /etc/nginx/templates/default.conf.template
COPY html/ /usr/share/nginx/html/

EXPOSE 8080

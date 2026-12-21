# Unprivileged nginx: runs as a non-root user and listens on 8080
FROM nginxinc/nginx-unprivileged:1.27-alpine

# Apply the latest Alpine security patches at build time. The pinned base image can lag
# behind them (the pipeline Trivy scan once blocked a release over 3 fixable CRITICAL CVEs).
USER root
# hadolint ignore=DL3017
RUN apk upgrade --no-cache
USER 101

# The official entrypoint fills ${BACKEND_URL} into the template at startup,
# so the same image works in Docker Compose and Kubernetes.
ENV BACKEND_URL=http://backend:5000 \
    NGINX_ENVSUBST_FILTER=BACKEND_URL
COPY nginx.conf.template /etc/nginx/templates/default.conf.template
COPY html/ /usr/share/nginx/html/

EXPOSE 8080

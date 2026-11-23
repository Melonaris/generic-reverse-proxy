# Official nginx image, plus three small changes:
# - drop the image's default site (it would answer for unknown hosts)
# - clean previously rendered configs before templates are rendered again
# - reload periodically so renewed certificates are picked up
ARG NGINX_VERSION
FROM nginx:${NGINX_VERSION}-alpine

RUN rm -f /etc/nginx/conf.d/default.conf

COPY --chmod=755 entrypoint/18-clean-rendered.sh /docker-entrypoint.d/18-clean-rendered.sh
COPY --chmod=755 entrypoint/40-periodic-reload.sh /docker-entrypoint.d/40-periodic-reload.sh

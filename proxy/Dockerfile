# Official nginx image, plus two small changes:
# - drop the image's default site (it would answer for unknown hosts)
# - clean previously rendered configs before templates are rendered again
ARG NGINX_VERSION
FROM nginx:${NGINX_VERSION}-alpine

RUN rm -f /etc/nginx/conf.d/default.conf

COPY --chmod=755 entrypoint/18-clean-rendered.sh /docker-entrypoint.d/18-clean-rendered.sh

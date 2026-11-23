#!/bin/sh
# Runs before the image's 20-envsubst-on-templates.sh.
# Removes configs rendered earlier, so a deleted template does not leave a
# stale file behind in conf.d/ or snippets/.
set -e
rm -f /etc/nginx/conf.d/*.conf /etc/nginx/snippets/*.conf

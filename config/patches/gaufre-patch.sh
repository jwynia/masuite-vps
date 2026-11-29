#!/bin/sh
# Point the apps-grid ("gaufre") at this suite instead of the French
# government's service list, which upstream bakes into the frontend bundles at
# build time (see docs/gaufre.md). Runs at container start, so a fresh image is
# re-patched on every update. Prints a warning instead of failing if upstream
# changes the strings, so the app still starts.
#
# Usage: gaufre-patch.sh drive|projects
set -u

warn() { echo "gaufre-patch: WARNING: $*" >&2; }

case "${1:-}" in
  drive)
    # Drive (Next.js): swap the services-list URL for ours; keep the widget script.
    ROOT=/usr/share/nginx/html
    URL="${GAUFRE_SERVICES_URL:-}"
    [ -n "$URL" ] || { warn "GAUFRE_SERVICES_URL not set; skipping"; exit 0; }
    FILES=$(grep -rlE 'lasuite\.numerique\.gouv\.fr/api/services|operateurs\.suite\.anct\.gouv\.fr/api/v1\.0/lagaufre/services' "$ROOT" 2>/dev/null)
    if [ -z "$FILES" ]; then
      if grep -rqF "$URL" "$ROOT" 2>/dev/null; then
        echo "gaufre-patch: Drive already patched"
      else
        warn "no Drive services URL found; upstream bundle changed?"
      fi
      exit 0
    fi
    for f in $FILES; do
      sed -i -E \
        -e "s#https://lasuite\.numerique\.gouv\.fr/api/services#${URL}#g" \
        -e "s#https://operateurs\.suite\.anct\.gouv\.fr/api/v1\.0/lagaufre/services/\?operator=[0-9a-f-]+#${URL}#g" \
        "$f"
      rm -f "$f.gz" "$f.br"   # don't let stale precompressed copies be served
    done
    echo "gaufre-patch: Drive services list -> ${URL} ($(echo "$FILES" | wc -l) files)"
    ;;
  projects)
    # Projects uses the v1 widget, whose service list is built into the remote
    # script itself and can't be redirected. Hide the button and stop loading it.
    ROOT=/app/public
    JS=$(grep -lE 'integration\.lasuite\.numerique\.gouv\.fr/api/v1/gaufre\.js' "$ROOT"/static/js/main.*.js 2>/dev/null | grep -v '\.map$')
    if [ -n "$JS" ]; then
      for f in $JS; do
        sed -i 's#https://integration\.lasuite\.numerique\.gouv\.fr/api/v1/gaufre\.js#data:text/javascript,#g' "$f"
        rm -f "$f.gz" "$f.br"
      done
    else
      warn "no Projects gaufre script URL found; upstream bundle changed?"
    fi
    # The page is rendered from views/index.ejs (public/index.html is unused
    # in production, but patch both in case that changes).
    for html in /app/views/index.ejs "$ROOT/index.html"; do
      [ -f "$html" ] || continue
      grep -q 'masuite-hide-gaufre' "$html" && continue
      sed -i 's#</head>#<style id="masuite-hide-gaufre">.js-lasuite-gaufre-btn{display:none!important}</style></head>#' "$html"
    done
    echo "gaufre-patch: Projects apps-grid button hidden"
    ;;
  *)
    warn "usage: $0 drive|projects"
    ;;
esac
exit 0

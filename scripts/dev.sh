#!/usr/bin/env sh
set -a; [ -f .env ] && . ./.env; set +a
exec pnpm exec ng serve --port "${PORT:-4200}"
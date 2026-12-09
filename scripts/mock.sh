#!/usr/bin/env sh
set -a; [ -f .env ] && . ./.env; set +a
[ -f mock/db.json ] || cp mock/db.seed.json mock/db.json
exec pnpm exec json-server mock/db.json --port "${MOCK_PORT:-3000}"
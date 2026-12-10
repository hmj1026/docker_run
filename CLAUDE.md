# CLAUDE.md

Docker dev environment (nginx + PHP-FPM + MySQL) hosting several sibling PHP projects (Yii 1.1, Laravel) mounted from host paths set in `.env`. Commands: `make help`. Setup and troubleshooting: `README.md`, `docs/`. PHP 8.4 parallel testing: `docs/TEST_GUIDE.md`.

## Guardrails

- Run `make check` after changing `docker-compose.yml`, `Makefile`, `nginx/`, `php/`, `mysql/`, or `scripts/` (`make hooks` runs it on pre-commit).
- A new merchant directory under the web root needs an explicit mount in `docker-compose.yml`; `make check` fails if nginx and the PHP services disagree or a child mounts before its parent.
- Hosted project DB configs must use host `mysql`, not `localhost`. Those configs live in the sibling repos, so nothing here checks it.
- Hosted Yii code must stay PHP 5.6-compatible: no scalar type hints, return types, or `??`.
- Changing `PHP_VERSION` in `.env` needs a rebuild: `docker compose up -d --build`.

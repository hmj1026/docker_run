# CLAUDE.md

Docker dev environment (nginx + PHP-FPM + MySQL) hosting several sibling PHP projects (Yii 1.1, Laravel) mounted from host paths set in `.env`. Commands: `make help`. Setup and troubleshooting: `README.md`, `docs/`. PHP 8.4 parallel testing: `docs/TEST_GUIDE.md`.

## Guardrails

`make check` enforces the rules below. CI runs it on every pull request; `make hooks` (once per clone) also runs it before each commit. Each check is a function in `scripts/check-config.sh`, and its failure message names the fix.

| Rule | Enforced by |
|------|-------------|
| Project and merchant mounts go in `docker-compose.web-root.yml`, never on a single service. | `check_web_mounts` |
| Every setting must be read by something. PHP limits live in `php/php<NN>/php.ini`, not `.env`. | `check_settings_used`, `check_compose` |
| Run scripts as `bash scripts/<name>.sh`; file modes are not tracked on this host. | `check_script_invocation` |
| Pin the version of everything a Dockerfile downloads. | `check_pinned_downloads`, `check_php_cve` |
| This repo is public: real project names go in `.env`, examples use `myproject`. | `check_private_names` |
| A check that cannot run fails in CI; it never reports PASS. | `need_tools` and the completed-check count |
| Hosted project DB configs use host `mysql`, not `localhost`. | Nothing: those configs live in the sibling repos |
| Hosted Yii code stays PHP 5.6-compatible: no scalar type hints, return types, or `??`. | Nothing: that code lives in the sibling repos |

When the operator corrects you, fix the mistake and add its rule here with a check. If the rule was already listed with nothing enforcing it, add the enforcement in the same change. Remove a row once its mistake can no longer happen.

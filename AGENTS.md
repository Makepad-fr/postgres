# Repository Conventions

## Deploy Layout

- This repository owns the shared PostgreSQL stack.
- Application repositories own their app-specific network topology.
- Use app-scoped network secret names in this shared repo, for example `DEPLOY_CATWLK_DB_NETWORK` and `DEPLOY_LE_PETIT_COIN_DB_NETWORK`.
- Canary and production overrides live under `envs/<environment>/compose.yml`.
- Database env files live under `envs/<environment>/.env.db`.

## Placement

- Deploy only through standalone Compose on db-server-1. Swarm placement rules are historical fixtures.

## Documentation

- Keep `README.md`, bootstrap SQL, validation scripts, and workflow instructions aligned with bootstrap instructions and deployment steps.

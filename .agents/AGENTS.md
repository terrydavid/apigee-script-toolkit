# Apigee Script Toolkit — Agent Guidelines

## Project Overview
Unified Apigee X / Edge CLI and operational script toolkit (`bin/apigee`, `lib/`, `setup/`, `tools/`, `tests/`), symlinked at `~/apigee` and `~/bin2` on `PATH`.

- **Canonical Repo:** `~/gitrepos/apigee-script-toolkit` (`github.com/terrydavid/apigee-script-toolkit`, **public** repository).

## Safety & Development Rules
1. **Public Repository Boundary:** This repo is **public** on GitHub. Never commit internal organization/client hostnames, GCP project IDs, tokens, PDFs, or internal profile scripts here (keep organization-specific scripts in a private repository).
2. **Dual JSON Engine Compatibility:** All shell commands and tests must pass under both `jq` and `python3` engines via `bash tests/run.sh`.
3. **Command Token Hygiene:** Never pass access tokens in query strings (`?access_token=...`); pass via headers or stdin.
4. See `docs/BACKLOG.md` for imported CLI session context and pending tasks.

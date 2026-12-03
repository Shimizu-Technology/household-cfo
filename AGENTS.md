# Household CFO — Agent Instructions

## Rules

- **No real financial or personal data (PUBLIC repo):** Never put real financial or personal data in tests, fixtures, seeds, screenshots, docs, commit messages, or PR descriptions. Do not copy real card numbers or card tails, account numbers, transfer references, merchants, balances, income, debts, employer details, or family or provider names. Use obviously fictional equivalents that keep the same format, and inspect diffs before committing.
- **Merge authority:** The lead (or the named merge owner) merges ready PRs under Leon's standing preference unless he says hold. Workers never merge.
- **Database safety:** Local Postgres is shared across Shimizu Rails apps. Quote env values (`env DATABASE_URL='...' <cmd>`) rather than sourcing unquoted env files. Before any `db:*`, seed, or import command, print the database and server that exact command will target, using the same `RAILS_ENV` and database variables as the command. The check reads the configuration without connecting (so it also works before `db:create`) and prints no credentials:
  ```bash
  cd api && RAILS_ENV=development bin/rails runner 'c = ActiveRecord::Base.connection_db_config.configuration_hash; puts [c[:database], c[:host].presence || ENV["PGHOST"].presence || "local socket", c[:port] || ENV["PGPORT"]].compact.join(" ")'
  # then the command, with the same RAILS_ENV and database variables
  ```
  Confirm the name is `household_cfo_api_development` or `household_cfo_api_test` (per `api/config/database.yml`), or a guarded local-stack name `household_cfo_ls_<name>_test` (`api/lib/local_stack.rb` enforces it), and that the server is this machine: empty, a `/` socket path, `localhost`, `127.0.0.1` or `::1`. If any variable ending in `DATABASE_URL` (for example `PRIMARY_DATABASE_URL`, whose `hostaddr` can point elsewhere while the host reads `localhost`), `PGSERVICE`, `PGHOSTADDR` or a non-local `PGHOST` is set, stop: never run setup or destructive commands against a hosted database. Check every database the task touches: in development, Rails' `db:create`, `db:drop` and `db:reset` also act on the test database, so run the check with `RAILS_ENV=test` too. Never run `db:drop`, `db:reset`, or `db:schema:load` without that check.

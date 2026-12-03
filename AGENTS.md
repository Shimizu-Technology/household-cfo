# Household CFO — Agent Instructions

## Rules

- **No real financial or personal data (PUBLIC repo):** Never put real financial or personal data in tests, fixtures, seeds, screenshots, docs, commit messages, or PR descriptions. Do not copy real card numbers or card tails, account numbers, transfer references, merchants, balances, income, debts, employer details, or family or provider names. Use obviously fictional equivalents that keep the same format, and inspect diffs before committing.
- **Merge authority:** The lead (or the named merge owner) merges ready PRs under Leon's standing preference unless he says hold. Workers never merge.
- **Database safety:** Local Postgres is shared across Shimizu Rails apps. Quote env values (`env DATABASE_URL='...' <cmd>`) rather than sourcing unquoted env files. Before any `db:*`, seed, or import command, print and confirm the connected database is `household_cfo_api_development` (or `household_cfo_api_test` for test runs, per `api/config/database.yml`):
  ```bash
  cd api && bin/rails runner 'puts ActiveRecord::Base.connection.current_database'
  ```
  Never run `db:drop`, `db:reset`, or `db:schema:load` without confirming the connected database first.

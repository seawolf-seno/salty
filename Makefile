DATABASE_URL ?= postgres://localhost/salty_dev
export DATABASE_URL

.PHONY: db-up migrate seed test reset psql

# Start the local dev database (podman quadlet, see README).
db-up:
	systemctl --user start salty-db

migrate:
	scripts/migrate.sh

# Load the six fictional sample students and their classes.
seed:
	psql "$(DATABASE_URL)" -qX -v ON_ERROR_STOP=1 -f fixtures/01_people_classes.sql -f fixtures/02_mastery_body.sql

# Runs against a throwaway database; never touches salty_dev.
test:
	scripts/test.sh

# Drop and rebuild salty_dev from migrations + fixtures (fictional data only).
reset:
	psql postgres://localhost/postgres -qX -c "drop database if exists salty_dev with (force)" -c "create database salty_dev"
	$(MAKE) migrate seed

psql:
	psql "$(DATABASE_URL)"

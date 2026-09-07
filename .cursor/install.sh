#!/usr/bin/env bash
#
# Cloud Agent install script for Monica.
#
# Idempotent repository bootstrap: installs PHP/Composer if the base image does
# not provide them, refreshes PHP and Node dependencies, builds front-end
# assets, prepares a SQLite database, and runs Monica's setup. Demo data is
# seeded only when the database has no users yet, so re-running is safe.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

DB_FILE="$ROOT/database/database.sqlite"

install_php() {
  if command -v php >/dev/null 2>&1 && command -v composer >/dev/null 2>&1; then
    return
  fi

  echo "==> Installing PHP 8.3 and Composer"
  sudo apt-get update -y
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    php8.3-cli php8.3-common php8.3-intl php8.3-zip php8.3-bcmath php8.3-gd \
    php8.3-gmp php8.3-sqlite3 php8.3-mysql php8.3-pgsql php8.3-soap \
    php8.3-curl php8.3-mbstring php8.3-xml php8.3-apcu php8.3-redis unzip

  if ! command -v composer >/dev/null 2>&1; then
    curl -fsSL https://getcomposer.org/installer -o /tmp/composer-setup.php
    sudo php /tmp/composer-setup.php --install-dir=/usr/local/bin --filename=composer
    rm -f /tmp/composer-setup.php
  fi
}

prepare_env() {
  if [ ! -f "$ROOT/.env" ]; then
    echo "==> Creating .env from .env.example (SQLite dev configuration)"
    cp "$ROOT/.env.example" "$ROOT/.env"
    sed -i "s%^DB_CONNECTION=.*%DB_CONNECTION=sqlite%" "$ROOT/.env"
    if grep -q "^# DB_DATABASE=" "$ROOT/.env"; then
      sed -i "s%^# DB_DATABASE=.*%DB_DATABASE=$DB_FILE%" "$ROOT/.env"
    elif grep -q "^DB_DATABASE=" "$ROOT/.env"; then
      sed -i "s%^DB_DATABASE=.*%DB_DATABASE=$DB_FILE%" "$ROOT/.env"
    else
      echo "DB_DATABASE=$DB_FILE" >>"$ROOT/.env"
    fi
    sed -i "s%^DB_TEST_DRIVER=.*%DB_TEST_DRIVER=sqlite%" "$ROOT/.env"
    echo "APP_TRUSTED_PROXIES=*" >>"$ROOT/.env"
  fi

  mkdir -p "$ROOT/database"
  touch "$DB_FILE"

  if ! grep -q "^APP_KEY=base64:" "$ROOT/.env"; then
    echo "==> Generating application key"
    php artisan key:generate --no-interaction
  fi
}

seed_demo_data() {
  # Only seed demo data on a fresh database (no users yet) so the script stays idempotent.
  local user_count
  user_count="$(php -r 'require "vendor/autoload.php"; $app=require "bootstrap/app.php"; $app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap(); echo App\Models\User::count();' 2>/dev/null | tr -dc '0-9' || true)"
  if [ -z "$user_count" ] || [ "$user_count" = "0" ]; then
    echo "==> Seeding demo data (admin@admin.com / admin123, blank@blank.com / blank123)"
    php artisan monica:dummy --force
  else
    echo "==> Demo data already present ($user_count users); skipping seed"
  fi
}

install_php

echo "==> Installing PHP dependencies (composer)"
composer install --no-progress --no-interaction --prefer-dist --optimize-autoloader

echo "==> Installing Node dependencies (yarn)"
yarn install --immutable

echo "==> Building front-end assets"
yarn run build

prepare_env

echo "==> Running Monica setup (migrations, storage link, search index)"
php artisan monica:setup --force

seed_demo_data

echo "==> Install complete"

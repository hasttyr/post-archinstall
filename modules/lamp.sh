# LAMP module: Apache + PHP (mod_php), MariaDB, PostgreSQL and DBeaver, ready for local work.
# Sourced by install.sh; entry point is module_lamp.
# @order 100
# @menu LAMP + PostgreSQL + DBeaver
# @optin

_LAMP_PHP_EXTS=(bcmath iconv intl mysqli pdo_mysql pgsql pdo_pgsql zip)

# State queries (test seams).
_lamp_mariadb_ready() { $SUDO test -d "$ROOT/var/lib/mysql/mysql"; }
_lamp_pg_ready() { $SUDO test -f "$ROOT/var/lib/postgres/data/PG_VERSION"; }
_lamp_mariadb_has_user() { [[ -n "$($SUDO mariadb -Nse "SELECT 1 FROM mysql.user WHERE user='$1'" 2> /dev/null)" ]]; }
_lamp_pg_has_role() { [[ -n "$($SUDO -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='$1'" 2> /dev/null)" ]]; }
_lamp_ask_pass() { whiptail --title "Bases de datos" --passwordbox "$1" 10 60 3>&1 1>&2 2>&3; }

# _lamp_httpd_conf <content>: prefork MPM + mod_php + mod_rewrite, .htaccess allowed in /srv/http.
_lamp_httpd_conf() {
  local out
  out=$(sed -E \
    -e 's|^(LoadModule mpm_event_module)|#\1|' \
    -e 's|^#(LoadModule mpm_prefork_module)|\1|' \
    -e 's|^#(LoadModule rewrite_module)|\1|' \
    -e '/^<Directory "\/srv\/http">/,/^<\/Directory>/ s|AllowOverride None|AllowOverride All|' <<< "$1")
  grep -qxF 'LoadModule php_module modules/libphp.so' <<< "$out" ||
    out+=$'\n''LoadModule php_module modules/libphp.so'$'\n''AddHandler php-script .php'
  grep -qxF 'Include conf/extra/php_module.conf' <<< "$out" || out+=$'\n''Include conf/extra/php_module.conf'
  printf '%s' "$out"
}

_lamp_apache() {
  local f="$ROOT/etc/httpd/conf/httpd.conf" cur e exts=()
  cur=$(_current "$f" sudo) || return 1
  [[ -n "$cur" ]] && { write_file "$f" "$(_lamp_httpd_conf "$cur")" sudo || return 1; }
  # Only extensions that exist, so php never warns at startup.
  for e in "${_LAMP_PHP_EXTS[@]}"; do
    [[ "$DRY_RUN" == 1 || -e "$ROOT/usr/lib/php/modules/$e.so" ]] && exts+=("extension=$e")
  done
  write_file "$ROOT/etc/php/conf.d/arch-postinstall.ini" "$(printf '%s\n' "${exts[@]}")" sudo || return 1
  run $SUDO chown "${USER:-$(id -un)}:http" "$ROOT/srv/http"
  enable_service httpd.service
  # A running httpd keeps its old config: reload picks up the changes above.
  # shellcheck disable=SC2086 # $SUDO is "" or "sudo": must split
  [[ "$DRY_RUN" == 1 ]] || soft_run $SUDO systemctl reload-or-restart httpd.service
}

# _lamp_subvolume <dir>: on btrfs, own subvolume so snapper rollbacks never revert the data.
# Runs before the packages: a directory they already created stays a plain one.
_lamp_subvolume() {
  [[ "$FS" == btrfs ]] || return 0
  if [[ -e "$1" ]]; then
    _is_subvolume "$1" ||
      note "$1 ya existe como directorio normal: sus datos quedan dentro de los snapshots"
  else
    run $SUDO btrfs subvolume create "$1"
  fi
}

# _lamp_prep <dir> <owner>: on btrfs, before init: no copy-on-write (Arch wiki), owner and 0700.
_lamp_prep() {
  [[ "$FS" == btrfs ]] || return 0
  run $SUDO chattr +C "$1" && run $SUDO chown "$2:$2" "$1" && run $SUDO chmod 700 "$1"
}

_lamp_databases() {
  if ! _lamp_mariadb_ready; then
    _lamp_prep "$ROOT/var/lib/mysql" mysql || return 1
    run $SUDO mariadb-install-db --user=mysql --basedir=/usr --datadir=/var/lib/mysql > /dev/null || return 1
  fi
  enable_service mariadb.service
  if ! _lamp_pg_ready; then
    _lamp_prep "$ROOT/var/lib/postgres" postgres || return 1
    run $SUDO -u postgres initdb -D /var/lib/postgres/data --locale=C.UTF-8 --encoding=UTF8 \
      --auth-local=peer --auth-host=scram-sha-256 > /dev/null || return 1
  fi
  enable_service postgresql.service
}

# _lamp_users: a MariaDB user and a PostgreSQL superuser named like you, same password (for DBeaver/apps).
_lamp_users() {
  local u=${USER:-$(id -un)} need_my=0 need_pg=0 p1 p2 my pg
  [[ "$DRY_RUN" == 1 ]] && { log "dry-run: se pediría la contraseña de $u para MariaDB y PostgreSQL"; return 0; }
  _lamp_mariadb_has_user "$u" || need_my=1
  _lamp_pg_has_role "$u" || need_pg=1
  ((need_my || need_pg)) || return 0
  p1=$(_lamp_ask_pass "Contraseña para el usuario $u en MariaDB y PostgreSQL:") || p1=""
  p2=$(_lamp_ask_pass "Repite la contraseña:") || p2=""
  if [[ -z "$p1" || "$p1" != "$p2" ]]; then
    warn "Contraseña vacía o distinta: no se crean los usuarios de las bases de datos"
    note "Crea tu usuario a mano: sudo mariadb / sudo -u postgres createuser -sP $u"
    return 0
  fi
  my=${p1//\\/\\\\}; my=${my//\'/\'\'}
  pg=${p1//\'/\'\'}
  # SQL goes through stdin so the password never shows up in ps or the log.
  if ((need_my)); then
    run $SUDO mariadb <<< "CREATE USER '$u'@'localhost' IDENTIFIED BY '$my';
GRANT ALL PRIVILEGES ON *.* TO '$u'@'localhost' WITH GRANT OPTION;" || return 1
  fi
  if ((need_pg)); then
    run $SUDO -u postgres psql -q -v ON_ERROR_STOP=1 <<< "CREATE ROLE \"$u\" LOGIN SUPERUSER PASSWORD '$pg';
CREATE DATABASE \"$u\" OWNER \"$u\";" || return 1
  fi
}

module_lamp() {
  log "Configurando LAMP (Apache, PHP, MariaDB, PostgreSQL, DBeaver)..."
  _lamp_subvolume "$ROOT/var/lib/mysql" || return 1
  _lamp_subvolume "$ROOT/var/lib/postgres" || return 1
  pkg_install apache php php-apache php-pgsql composer mariadb postgresql dbeaver || return 1
  _lamp_apache || return 1
  _lamp_databases || return 1
  _lamp_users || return 1
  note "LAMP: tus archivos van en /srv/http (http://localhost); MariaDB en :3306 y PostgreSQL en :5432 con tu usuario"
  return 0
}

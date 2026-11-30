# shellcheck disable=SC1091
source lib/detect.sh
source modules/lamp.sh

_lamp_setup() {
  DRY_RUN=0; PACMAN_INSTALLED_CMD="printf ''"; SUDO=sudo NOTES=() FS=ext4 USER=me
  ROOT=$(mktemp -d); CALLS="$ROOT/calls"
  mkdir -p "$ROOT/etc/httpd/conf" "$ROOT/etc/php/conf.d" "$ROOT/usr/lib/php/modules" "$ROOT/srv/http"
  printf '%s\n' 'LoadModule mpm_event_module modules/mod_mpm_event.so' \
    '#LoadModule mpm_prefork_module modules/mod_mpm_prefork.so' \
    '#LoadModule rewrite_module modules/mod_rewrite.so' \
    '<Directory "/srv/http">' '    AllowOverride None' '</Directory>' \
    '<Directory />' '    AllowOverride None' '</Directory>' > "$ROOT/etc/httpd/conf/httpd.conf"
  touch "$ROOT/usr/lib/php/modules/"{mysqli,pdo_mysql,pgsql,pdo_pgsql}.so
  pkg_install() { :; }
  systemctl() { return 1; }
  sudo() {
    case $1 in
      test | cat | tee | cp) "$@" ;;
      *) echo "sudo $* <<< $(cat 2> /dev/null < /dev/stdin)" >> "$CALLS" ;;
    esac
  }
  _lamp_mariadb_ready() { return 1; }
  _lamp_pg_ready() { return 1; }
  _lamp_mariadb_has_user() { return 1; }
  _lamp_pg_has_role() { return 1; }
  _lamp_ask_pass() { echo "it's\\x"; }
  _is_subvolume() { return 1; }
}

test_lamp_httpd_conf() {
  _lamp_setup; module_lamp 2> /dev/null < /dev/null
  c=$(cat "$ROOT/etc/httpd/conf/httpd.conf")
  assert_contains "$c" '#LoadModule mpm_event_module'
  assert_contains "$c" $'\nLoadModule mpm_prefork_module'
  assert_contains "$c" $'\nLoadModule rewrite_module'
  assert_contains "$c" 'LoadModule php_module modules/libphp.so'
  assert_contains "$c" 'Include conf/extra/php_module.conf'
  # Only the /srv/http block opens up .htaccess.
  assert_eq "1" "$(grep -c 'AllowOverride All' <<< "$c")"
}
test_lamp_httpd_conf_idempotent() {
  c=$(printf 'LoadModule mpm_event_module x\n')
  once=$(_lamp_httpd_conf "$c"); twice=$(_lamp_httpd_conf "$once")
  assert_eq "$once" "$twice"
}
test_lamp_php_exts_only_present() {
  _lamp_setup; module_lamp 2> /dev/null < /dev/null
  ini=$(cat "$ROOT/etc/php/conf.d/arch-postinstall.ini")
  assert_contains "$ini" "extension=pdo_pgsql"
  assert_not_contains "$ini" "extension=zip"
}
test_lamp_initializes_and_creates_users() {
  _lamp_setup; module_lamp 2> /dev/null < /dev/null
  c=$(cat "$CALLS")
  assert_contains "$c" "mariadb-install-db --user=mysql"
  assert_contains "$c" "-u postgres initdb -D /var/lib/postgres/data"
  assert_contains "$c" "systemctl enable --now mariadb.service"
  assert_contains "$c" "systemctl enable --now postgresql.service"
  # Quotes doubled for both, backslash doubled only for MariaDB.
  assert_contains "$c" "IDENTIFIED BY 'it''s\\\\x'"
  assert_contains "$c" "PASSWORD 'it''s\\x'"
  assert_not_contains "$c" "chattr"
}
test_lamp_btrfs_subvolumes_and_nocow() {
  _lamp_setup; FS=btrfs; module_lamp 2> /dev/null < /dev/null
  c=$(cat "$CALLS")
  assert_contains "$c" "btrfs subvolume create $ROOT/var/lib/mysql"
  assert_contains "$c" "btrfs subvolume create $ROOT/var/lib/postgres"
  assert_contains "$c" "chattr +C $ROOT/var/lib/mysql"
  assert_contains "$c" "chown postgres:postgres $ROOT/var/lib/postgres"
  assert_contains "$c" "chmod 700 $ROOT/var/lib/mysql"
  # Subvolumes come before the packages could create plain directories.
  [[ $(grep -n 'subvolume create' <<< "$c" | head -1 | cut -d: -f1) -lt $(grep -n 'mariadb-install-db' <<< "$c" | cut -d: -f1) ]] || fail order
}
test_lamp_btrfs_existing_dir_notes() {
  _lamp_setup; FS=btrfs; mkdir -p "$ROOT/var/lib/mysql" "$ROOT/var/lib/postgres"
  _is_subvolume() { [[ $1 == */postgres ]]; }
  module_lamp 2> /dev/null < /dev/null
  assert_not_contains "$(cat "$CALLS")" "subvolume create"
  assert_contains "${NOTES[*]}" "$ROOT/var/lib/mysql ya existe como directorio normal"
  assert_not_contains "${NOTES[*]}" "postgres ya existe"
}
test_lamp_rerun_skips_init_and_users() {
  _lamp_setup
  _lamp_mariadb_ready() { return 0; }; _lamp_pg_ready() { return 0; }
  _lamp_mariadb_has_user() { return 0; }; _lamp_pg_has_role() { return 0; }
  _lamp_ask_pass() { fail "asked for a password"; }
  module_lamp 2> /dev/null < /dev/null
  assert_not_contains "$(cat "$CALLS")" "initdb"
  assert_not_contains "$(cat "$CALLS")" "CREATE"
}
test_lamp_password_mismatch_skips_users() {
  _lamp_setup; _lamp_ask_pass() { echo x >> "$ROOT/n"; echo "p$(wc -l < "$ROOT/n")"; }
  module_lamp 2> /dev/null < /dev/null
  assert_not_contains "$(cat "$CALLS")" "CREATE"
  assert_contains "${NOTES[*]}" "createuser"
}
test_lamp_not_in_defaults() {
  source install.sh; detect_laptop() { echo 1; }; detect_fs() { echo btrfs; }; detect_gpu() { echo amd; }
  defaults_from_detection
  assert_not_contains " $MODULES " " lamp "
}

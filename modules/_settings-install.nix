# Non-destructive installer for the composed settings file (underscore prefix:
# not loaded as a module). `spine-settings-install <rendered.json> <config-dir>`
# installs <config-dir>/settings.json as a REAL file. It touches only that file,
# its user-edit backups and the recorded-hash file.
{ pkgs }:
pkgs.writeShellApplication {
  name = "spine-settings-install";
  runtimeInputs = [ pkgs.jq pkgs.coreutils ];
  text = ''
    src=$1
    dir=$2

    # reject unreadable or invalid input before touching anything
    jq -e . "$src" > /dev/null

    mkdir -p "$dir"
    target=$dir/settings.json
    hashfile=$dir/.spine-settings.sha256

    new=$(mktemp "$dir/.settings.XXXXXX")
    trap 'rm -f "$new"' EXIT
    jq -S . "$src" > "$new"
    newsum=$(sha256sum "$new" | cut -d' ' -f1)

    if [ -L "$target" ]; then
      # never write through a symlink (e.g. into the store)
      rm -f "$target"
    elif [ -e "$target" ]; then
      cursum=$(sha256sum "$target" | cut -d' ' -f1)
      if [ "$cursum" = "$newsum" ]; then
        printf '%s\n' "$newsum" > "$hashfile"
        exit 0
      fi
      recorded=
      if [ -e "$hashfile" ]; then recorded=$(cat "$hashfile"); fi
      if [ "$recorded" != "$cursum" ]; then
        stamp=$(date +%Y%m%dT%H%M%S).$$
        backup=$target.user-edit-$stamp
        n=0
        while [ -e "$backup" ]; do
          n=$((n + 1))
          backup=$target.user-edit-$stamp.$n
        done
        cp -p "$target" "$backup"
      fi
    fi

    chmod 644 "$new"
    mv -f "$new" "$target"
    printf '%s\n' "$newsum" > "$hashfile"
  '';
}

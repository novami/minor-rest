#!/bin/bash
# Použití: Scripts/clicks.sh <Debug MinorREST.app> [scéna…]   ovládá aplikaci myší a klávesami a vypíše, co selhalo
# Sestavení musí mít vlastní identifikátor, aby nesahalo na předvolby nainstalované aplikace:
#   xcodebuild -scheme MinorREST build CODE_SIGN_IDENTITY=- APP_BUNDLE_IDENTIFIER=test.clicks.rest
# Tajemství zůstávají jen v paměti a smazané soubory jdou do složky scény, Klíčenky ani Koše se zkouška nedotkne.
# Projekty a snímky zůstanou v $CLICKS_DIR, jinak v nové dočasné složce.
set -e
app=$1; shift
scenes=${*:-tree auth levels consent tables tabs}
dir=${CLICKS_DIR:-$(mktemp -d)}
id=$(defaults read "$(cd "$app" && pwd)/Contents/Info" CFBundleIdentifier)
case $id in test.*) defaults delete "$id" > /dev/null 2>&1 || true ;; *) echo "The app needs an identifier that starts with test., this one is $id"; exit 1 ;; esac
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$dir/server"
rm -f "$dir/server/ports"
python3 "$here/clicks-server.py" "$dir/server" & server=$!
trap 'kill $server 2> /dev/null' EXIT
for _ in $(seq 100); do [ -s "$dir/server/ports" ] && break; sleep 0.1; done
read -r http other tls < "$dir/server/ports"

request() { # <soubor> <id> <název> <pořadí> <metoda> <adresa> [další řádky]
	printf 'id: 01JCX7AAAAAAAAAAAAAAAAAA%s\nname: %s\nseq: %s\nmethod: %s\nurl: %s\nauth:\n  type: inherit\nbody:\n  type: none\n%b' "$2" "$3" "$4" "$5" "$6" "$7" > "$1"
}

project() {
	# Každá scéna má svoje ID: na dvě složky se stejným se aplikace ptá.
	local p=$1/project project=01JCX6BBBBBBBBBBBBBBBBBBB$2
	mkdir -p "$p/users" "$p/orders" "$p/environments"
	printf 'formatVersion: 1\nid: %s\nname: Shop\nauth:\n  type: none\nignoreResponsesInGit: false\n' "$project" > "$p/minorrest.yaml"
	printf 'name: Users\nseq: 1\nauth:\n  type: inherit\n' > "$p/users/_folder.yaml"
	printf 'name: Orders\nseq: 2\nauth:\n  type: inherit\n' > "$p/orders/_folder.yaml"
	printf 'id: 01JCX8AAAAAAAAAAAAAAAAAAAA\nname: Dev\nvars:\n  - name: base\n    value: http://127.0.0.1:%s\n    enabled: true\n' "$http" > "$p/environments/dev.yaml"
	request "$p/users/zeta.req.yaml" 01 Zeta 1 GET '"{{base}}/echo"'
	request "$p/users/alfa.req.yaml" 02 Alfa 2 POST '"{{base}}/echo"'
	request "$p/users/mid.req.yaml" 03 Mid 3 GET '"{{base}}/echo"'
	request "$p/orders/list.req.yaml" 04 List 1 GET '"{{base}}/echo"'
	request "$p/login.req.yaml" 05 Login 3 GET '"{{base}}/echo"'
	request "$p/secure.req.yaml" 06 Secure 4 GET "https://127.0.0.1:$tls/echo" 'settings:\n  verifyTls: false\n'
	printf 'id: 01JCX7AAAAAAAAAAAAAAAAAA07\nname: Away\nseq: 5\nmethod: POST\nurl: "{{base}}/away"\nauth:\n  type: inherit\nbody:\n  type: json\n  raw: "{}"\n' > "$p/away.req.yaml"
	printf 'projects:\n  - %s\nactiveProject: %s\nactiveEnvironment:\n  %s: 01JCX8AAAAAAAAAAAAAAAAAAAA\n' "$p" "$project" "$project" > "$1/app/workspace.yaml"
}

pids=()
for scene in $scenes; do
	rm -rf "${dir:?}/$scene"
	mkdir -p "$dir/$scene/home" "$dir/$scene/app" "$dir/$scene/trash"
	project "$dir/$scene" "${#pids[@]}"
	# Tak dlouho žádná netrvá, zaseknutá se ukončí.
	env CFFIXED_USER_HOME="$dir/$scene/home" perl -e 'alarm 60; exec @ARGV' "$app/Contents/MacOS/MinorREST" \
		--workspace-dir "$dir/$scene/app" --debug-no-keychain --debug-trash "$dir/$scene/trash" --clicks "$scene" \
		--clicks-dir "$dir/$scene" --clicks-ports "$http $other $tls" \
		-ApplePersistenceIgnoreState YES -AppleLanguages '(en)' > "$dir/$scene/log.txt" 2>&1 &
	pids+=($!)
	sleep 1  # okno zakryté hned po startu by se vůbec nevykreslilo
done
for pid in "${pids[@]}"; do wait "$pid" || true; done
for scene in $scenes; do
	grep -E "^FAIL|^clicks:" "$dir/$scene/log.txt" || echo "clicks: $scene did not finish, see $dir/$scene/log.txt"
done
echo "$dir"

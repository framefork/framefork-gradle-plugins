#!/usr/bin/env bash
#
# Writes <file>.asc next to every jar, POM and module file below a directory: sign.sh DIRECTORY
#
# Environment: SIGNING_SECRET_KEY (ASCII armored), SIGNING_PASSPHRASE, SIGNING_KEY_FINGERPRINT (40 upper-case hex digits, public).
# The key lives in a temporary GNUPGHOME that is deleted at the end. Both secrets reach gpg through a pipe from a shell builtin, so they are never an
# argument, which every process could read, and never a file.

set -euo pipefail

directory="$1"
# A variable that the caller has exported would stay exported with its new value, and every program started here would get the secrets.
unset secret_key passphrase
secret_key="${SIGNING_SECRET_KEY-}" passphrase="${SIGNING_PASSPHRASE-}" fingerprint="${SIGNING_KEY_FINGERPRINT-}"
unset SIGNING_SECRET_KEY SIGNING_PASSPHRASE
fail() { echo "::error::$*" >&2; exit 1; }

[[ -d "$directory" ]] || fail 'the directory to sign does not exist'
[[ "$fingerprint" =~ ^[0-9A-F]{40}$ ]] || fail 'SIGNING_KEY_FINGERPRINT has to be the full fingerprint, 40 upper-case hex digits'
[[ "$secret_key" == *'-----BEGIN PGP PRIVATE KEY BLOCK-----'* ]] || fail 'SIGNING_SECRET_KEY is empty or not an ASCII armored private key'
[[ -n "$passphrase" ]] || fail 'SIGNING_PASSPHRASE is empty'

# gpg would follow a link and write outside of the directory.
other="$(find "$directory" ! -type f ! -type d -print -quit)"
[[ -z "$other" ]] || fail "neither a regular file nor a directory: $(printf '%q' "$other")"

# The names come from the build. Anything unusual could start a workflow command in the log, so it is refused before a name is printed.
files=()
while IFS= read -r -d '' file; do
    [[ "${file#"$directory"}" =~ ^[A-Za-z0-9._+/-]+$ ]] || fail "unexpected characters in a file name: $(printf '%q' "$file")"
    files+=("$file")
done < <(find "$directory" -type f \( -name '*.jar' -o -name '*.pom' -o -name '*.module' \) -print0 | sort -z)
((${#files[@]} > 0)) || fail 'there is nothing to sign in the directory'

GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
trap 'gpgconf --kill gpg-agent || true; rm -rf "$GNUPGHOME"' EXIT

printf '%s\n' "$secret_key" | gpg --batch --quiet --import || fail 'gpg cannot import SIGNING_SECRET_KEY'
keys="$(gpg --batch --list-secret-keys --with-colons)"
[[ "$keys" == *"fpr:::::::::${fingerprint}:"* ]] || fail "SIGNING_SECRET_KEY is not the key ${fingerprint}"

for file in "${files[@]}"; do
    rm -f -- "${file}.asc"
    gpg --batch --no-tty --quiet --pinentry-mode loopback --passphrase-fd 3 --local-user "${fingerprint}!" --digest-algo SHA512 --armor \
        --output "${file}.asc" --detach-sign -- "$file" 3< <(printf '%s\n' "$passphrase") || fail 'gpg cannot sign. Is the passphrase right?'
    # VALIDSIG <fingerprint> <date> <time> <expiry> <version> <reserved> <key algorithm> <hash algorithm: 10 is SHA-512> <class> <primary key>
    result="$(gpg --batch --quiet --status-fd 1 --verify -- "${file}.asc" "$file" 2> /dev/null)" || fail "the new signature of ${file} is not valid"
    [[ "$result" =~ VALIDSIG\ ${fingerprint}\ [^\ ]+\ [0-9]+\ [0-9]+\ [0-9]+\ [0-9]+\ [0-9]+\ 10\  ]] || fail "the new signature of ${file} is not made by ${fingerprint} with SHA-512"
done
echo "signed ${#files[@]} files with ${fingerprint}"

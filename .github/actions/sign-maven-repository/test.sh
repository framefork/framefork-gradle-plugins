#!/usr/bin/env bash
#
# Tests sign.sh with throwaway keys, the plugins of this repository and the multi-module fixture:
# ./gradlew publish -Pversion=1.2.3 && ./gradlew -p .github/actions/test-fixtures/multi-module publish -Pversion=1.2.3 && .github/actions/sign-maven-repository/test.sh

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=../staged-plugins-test.sh
source "${here}/../staged-plugins-test.sh"

# The $(...) is meant literally, it must not run.
# shellcheck disable=SC2016
passphrase='a throwaway $(touch pwned) "passphrase"'

# Never the key ring of the developer who runs this.
mkdir -m 700 "${work_root}/gnupg"
export GNUPGHOME="${work_root}/gnupg"

# A gpg that writes down its arguments and its environment, and otherwise is the real one. With FAKE_VERIFY, verifying only does what that says.
real_gpg="$(command -v gpg)"
mkdir "${work_root}/bin"
cat > "${work_root}/bin/gpg" <<EOF
#!/usr/bin/env bash
{ printf '%s\n' "\$@"; env; } >> "\$GPG_RECORD"
if [[ -n "\${FAKE_VERIFY-}" && " \$* " == *' --verify '* ]]; then eval "\$FAKE_VERIFY"; exit; fi
exec '${real_gpg}' "\$@"
EOF
chmod +x "${work_root}/bin/gpg"

# make_key NAME : writes NAME.asc and NAME.fingerprint, made in a GNUPGHOME of its own
make_key() {
    local home="${work_root}/home-$1"
    mkdir -m 700 "$home"
    GNUPGHOME="$home" gpg --batch --quiet --pinentry-mode loopback --passphrase "$passphrase" --quick-generate-key "$1 <$1@example.com>" ed25519 sign never 2> /dev/null
    GNUPGHOME="$home" gpg --batch --pinentry-mode loopback --passphrase "$passphrase" --armor --export-secret-keys > "${work_root}/$1.asc"
    GNUPGHOME="$home" gpg --batch --list-keys --with-colons | awk -F: '/^fpr/ { print $10; exit }' > "${work_root}/$1.fingerprint"
    GNUPGHOME="$home" gpgconf --kill gpg-agent
}

run_sign() { # run_sign KEY PASSPHRASE FINGERPRINT
    status=0
    mkdir "${case_dir}/tmp"
    (
        cd "$case_dir"
        # The first two are exported variables with names that sign.sh uses itself.
        env secret_key=x passphrase=x PATH="${work_root}/bin:${PATH}" GPG_RECORD="${case_dir}/record" TMPDIR="${case_dir}/tmp" \
            SIGNING_SECRET_KEY="$1" SIGNING_PASSPHRASE="$2" SIGNING_KEY_FINGERPRINT="$3" "${here}/sign.sh" "${case_dir}/staged"
    ) > "${case_dir}/output" 2>&1 || status=$?
    show_output
    touch "${case_dir}/record"
    check 'gpg never gets the passphrase as an argument or in its environment' equals "$(grep -cF -- "${2:-no passphrase}" "${case_dir}/record" || true)" 0
    check 'gpg never gets the key as an argument or in its environment' equals "$(grep -c 'PRIVATE KEY' "${case_dir}/record" || true)" 0
    check 'the passphrase is not in the log' output_lacks "$passphrase"
    check 'the key is not in the log' output_lacks 'PRIVATE KEY'
    check 'nothing is left in the temporary directory' equals "$(find "${case_dir}/tmp" -mindepth 1)" ''
}

refuses() { # refuses MESSAGE KEY PASSPHRASE FINGERPRINT
    run_sign "$2" "$3" "$4"
    check 'fails' failed
    check "says: $1" output_contains "$1"
    check 'has signed nothing' equals "$(find "${case_dir}/staged" -name '*.asc' -type f)" ''
}

make_key right
make_key other
key="$(< "${work_root}/right.asc")" fingerprint="$(< "${work_root}/right.fingerprint")"

setup_case 'the plugins as they are'
run_sign "$key" "$passphrase" "$fingerprint"
check 'succeeds' succeeded
real="$(find "${case_dir}/staged" -name '*.jar' -o -name '*.pom' -o -name '*.module' | wc -l)"
check 'says how many files it signed' output_contains "signed ${real} files"
check 'every jar, POM and module file has a signature, nothing else has one' equals \
    "$(find "${case_dir}/staged" \( -name '*.jar' -o -name '*.pom' -o -name '*.module' \) -printf '%p.asc\n' | sort)" "$(find "${case_dir}/staged" -name '*.asc' | sort)"
check 'the signatures use SHA-512' equals "$(find "${case_dir}/staged" -name '*.asc' -exec gpg --batch --list-packets {} \; 2> /dev/null | grep -c 'digest algo 10')" "$real"
check 'the recording gpg was used' grep -qx -- '--detach-sign' "${case_dir}/record"
check 'the passphrase was not executed' test ! -e "${case_dir}/pwned"

setup_fixture_case 'the multi-module fixture as it is'
run_sign "$key" "$passphrase" "$fingerprint"
check 'succeeds' succeeded
check 'says that it signed 16 files' output_contains 'signed 16 files'
check 'every jar, POM and module file of every module and the marker has a signature, nothing else has one' equals \
    "$(find "${case_dir}/staged" \( -name '*.jar' -o -name '*.pom' -o -name '*.module' \) -printf '%p.asc\n' | sort)" "$(find "${case_dir}/staged" -name '*.asc' | sort)"
check 'the signatures use SHA-512' equals "$(find "${case_dir}/staged" -name '*.asc' -exec gpg --batch --list-packets {} \; 2> /dev/null | grep -c 'digest algo 10')" 16

setup_case 'a wrong passphrase'
refuses 'gpg cannot sign' "$key" 'not-the-right-one' "$fingerprint"

setup_case 'an empty passphrase'
refuses 'SIGNING_PASSPHRASE is empty' "$key" '' "$fingerprint"

setup_case 'the fingerprint of another key'
refuses 'SIGNING_SECRET_KEY is not the key' "$key" "$passphrase" "$(< "${work_root}/other.fingerprint")"

setup_case 'only the short id of the key'
refuses 'has to be the full fingerprint' "$key" "$passphrase" "${fingerprint: -16}"

setup_case 'a key that is not armored'
refuses 'not an ASCII armored private key' "$(gpg --batch --dearmor < "${work_root}/right.asc" | base64 -w 0)" "$passphrase" "$fingerprint"

setup_case 'a damaged key'
refuses 'gpg cannot import' "$(sed '5,$d' "${work_root}/right.asc")" "$passphrase" "$fingerprint"

setup_case 'a file name with a line break and a workflow command'
cp "${case_dir}/staged/${main_pom}" "${case_dir}/staged/"$'x\n::warning::injected.pom'
refuses 'unexpected characters in a file name' "$key" "$passphrase" "$fingerprint"
check 'the only workflow command is the error' equals "$(workflow_commands)" error

# refuses_result MESSAGE : with the FAKE_VERIFY of the caller
refuses_result() {
    run_sign "$key" "$passphrase" "$fingerprint"
    check 'fails' failed
    check "says: $1" output_contains "$1"
}

valid="[GNUPG:] VALIDSIG ${fingerprint} 2026-01-01 1767225600 0 4 0 22 10 00 ${fingerprint}"
setup_case 'a signature that gpg does not accept'
FAKE_VERIFY="echo '${valid}'; exit 1" refuses_result 'is not valid'

setup_case 'a signature of another key'
FAKE_VERIFY="echo '${valid//"$fingerprint"/"$(< "${work_root}/other.fingerprint")"}'" refuses_result 'is not made by'

setup_case 'a signature with SHA-1'
FAKE_VERIFY="echo '${valid/ 22 10 / 22 2 }'" refuses_result 'is not made by'

setup_case 'a signature that is a link to a file outside'
echo 'do not touch' > "${case_dir}/outside"
ln -s "${case_dir}/outside" "${case_dir}/staged/${main_pom}.asc"
refuses 'neither a regular file nor a directory' "$key" "$passphrase" "$fingerprint"
check 'the file outside is unchanged' equals "$(< "${case_dir}/outside")" 'do not touch'

setup_case 'a signature that is a second name of a file outside'
echo 'do not touch' > "${case_dir}/outside"
ln "${case_dir}/outside" "${case_dir}/staged/${main_pom}.asc"
run_sign "$key" "$passphrase" "$fingerprint"
check 'succeeds' succeeded
check 'the file outside is unchanged' equals "$(< "${case_dir}/outside")" 'do not touch'

setup_case 'a named pipe'
mkfifo "${case_dir}/staged/pipe.jar"
refuses 'neither a regular file nor a directory' "$key" "$passphrase" "$fingerprint"

setup_case 'an empty directory'
rm -r "${case_dir}/staged" && mkdir "${case_dir}/staged"
refuses 'there is nothing to sign' "$key" "$passphrase" "$fingerprint"

finish

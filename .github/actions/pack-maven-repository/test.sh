#!/usr/bin/env bash
#
# Tests pack.py with the plugins of this repository and with the multi-module fixture:
# ./gradlew publish -Pversion=1.2.3 && ./gradlew -p .github/actions/test-fixtures/multi-module publish -Pversion=1.2.3 && .github/actions/pack-maven-repository/test.sh
# pack.py does not verify signatures, so these are imitated.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=../staged-plugins-test.sh
source "${here}/../staged-plugins-test.sh"

sign_all() { # sign_all [ARMOR]
    local armor="${1-PGP SIGNATURE}"
    find "${case_dir}/staged" \( -name '*.jar' -o -name '*.pom' -o -name '*.module' \) -print0 |
        while IFS= read -r -d '' file; do echo "-----BEGIN ${armor}-----" > "${file}.asc"; done
}

run_pack() { # run_pack [SIGNED] [VERSION]
    status=0
    echo 'an old zip' > "${case_dir}/maven-repository.zip"
    timeout 20 python3 -I "${here}/pack.py" "${case_dir}/staged" "${2-$version}" "${case_dir}/maven-repository.zip" "${1-true}" > "${case_dir}/output" 2>&1 || status=$?
    show_output
}

refuses() { # refuses MESSAGE [SIGNED] [VERSION]
    run_pack "${@:2}"
    check 'fails' failed
    check "says: $1" output_contains "$1"
    check 'writes no zip' test ! -e "${case_dir}/maven-repository.zip"
}

names() { python3 -c 'import sys, zipfile; print("\n".join(zipfile.ZipFile(sys.argv[1]).namelist()))' "${case_dir}/maven-repository.zip"; }
hash_of_zip() { sha256sum < "${case_dir}/maven-repository.zip"; }

setup_case 'the plugins as they are'
sign_all
run_pack
check 'succeeds' succeeded
# 9 files, each with .md5, .sha1 and .asc: the jar, its sources and javadoc, the module file, its POM and one POM for each of the 4 plugin ids.
check 'the zip has 36 files' equals "$(names | wc -l)" 36
for suffix in asc md5 sha1; do check "9 of them are .${suffix}" equals "$(names | grep -c "\.${suffix}$")" 9; done
check 'the others are the jars, POMs and the module file' equals "$(names | grep -cE '\.(jar|pom|module)$')" 9
unzip -q "${case_dir}/maven-repository.zip" -d "${case_dir}/unpacked"
check 'every file is unchanged' equals "$(cd "${case_dir}/unpacked" && find . -type f -exec cmp {} "${case_dir}/staged/{}" \; 2>&1)" ''
check 'nothing is compressed' equals "$(python3 -c 'import sys, zipfile; print({e.compress_type for e in zipfile.ZipFile(sys.argv[1]).infolist()})' "${case_dir}/maven-repository.zip")" '{0}'
first="$(hash_of_zip)"
find "${case_dir}/staged" -exec touch -d '2001-02-03' {} +
rm "${case_dir}/maven-repository.zip"
run_pack
check 'packing again, with other dates, gives the same zip' equals "$(hash_of_zip)" "$first"

setup_fixture_case 'the multi-module fixture as it is'
sign_all
run_pack
check 'succeeds' succeeded
# 16 files, each with .md5, .sha1 and .asc: of each of the 3 modules the jar, its sources and javadoc, the module file and the POM, and the POM of the marker.
check 'the zip has 64 files' equals "$(names | wc -l)" 64
check 'the POMs are those of the 3 modules and of the marker' equals "$(names | grep '\.pom$' | sed 's#.*/##')" \
    "$(printf '%s\n' "acorn-core-${version}.pom" "acorn-extras-${version}.pom" "acorn-gradle-plugin-${version}.pom" "org.framefork.acorn.gradle.plugin-${version}.pom")"
unzip -q "${case_dir}/maven-repository.zip" -d "${case_dir}/unpacked"
check 'every file is unchanged' equals "$(cd "${case_dir}/unpacked" && find . -type f -exec cmp {} "${case_dir}/staged/{}" \; 2>&1)" ''

setup_fixture_case 'the multi-module fixture without signatures'
run_pack false
check 'succeeds' succeeded
check 'the zip has 48 files' equals "$(names | wc -l)" 48

setup_fixture_case 'the multi-module fixture with a missing signature of the marker'
sign_all
rm "${case_dir}/staged/org/framefork/acorn/org.framefork.acorn.gradle.plugin/${version}/org.framefork.acorn.gradle.plugin-${version}.pom.asc"
refuses 'org.framefork.acorn.gradle.plugin-'"${version}"'.pom.asc is missing or not a signature'

setup_fixture_case 'the multi-module fixture with a module of another version'
sign_all
mv "${case_dir}/staged/org/framefork/acorn-extras/${version}" "${case_dir}/staged/org/framefork/acorn-extras/9.9.9"
refuses 'in the Maven layout'

setup_case 'a link at the path of the unfinished zip'
echo 'do not touch' > "${case_dir}/outside"
ln -s "${case_dir}/outside" "${case_dir}/maven-repository.zip.part"
run_pack false
check 'succeeds' succeeded
check 'the file outside is unchanged' equals "$(< "${case_dir}/outside")" 'do not touch'

setup_case 'without signatures'
run_pack false
check 'succeeds' succeeded
check 'the zip has 27 files' equals "$(names | wc -l)" 27

setup_case 'a missing signature'
sign_all
rm "${case_dir}/staged/${artifact}.module.asc"
refuses '.module.asc is missing or not a signature'

setup_case 'an empty signature'
sign_all
: > "${case_dir}/staged/${artifact}.module.asc"
refuses '.module.asc is missing or not a signature'

setup_case 'signatures as JReleaser wrote them'
sign_all 'PGP MESSAGE'
run_pack jreleaser
check 'succeeds' succeeded
check 'the zip has 36 files' equals "$(names | wc -l)" 36

setup_case 'signatures as JReleaser wrote them, without jreleaser'
sign_all 'PGP MESSAGE'
refuses '.asc is missing or not a signature'

setup_case 'signatures of both kinds, with jreleaser'
sign_all
echo '-----BEGIN PGP MESSAGE-----' > "${case_dir}/staged/${artifact}.module.asc"
run_pack jreleaser
check 'succeeds' succeeded

setup_case 'a missing signature, with jreleaser'
sign_all 'PGP MESSAGE'
rm "${case_dir}/staged/${artifact}.module.asc"
refuses '.module.asc is missing or not a signature' jreleaser

setup_case 'a public key instead of a signature, with jreleaser'
sign_all 'PGP MESSAGE'
echo '-----BEGIN PGP PUBLIC KEY BLOCK-----' > "${case_dir}/staged/${artifact}.module.asc"
refuses '.module.asc is missing or not a signature' jreleaser

setup_case 'signatures where none are expected'
sign_all
refuses 'does not belong into the zip' false

for suffix in md5 sha1; do
    setup_case "a missing ${suffix}"
    sign_all
    rm "${case_dir}/staged/${artifact}.jar.${suffix}"
    refuses ".jar.${suffix} is missing"

    setup_case "a wrong ${suffix}"
    sign_all
    cp "${case_dir}/staged/${main_pom}.${suffix}" "${case_dir}/staged/${artifact}.jar.${suffix}"
    refuses ".jar.${suffix} does not match its file"
done

setup_case 'a checksum without its file'
sign_all
echo x > "${case_dir}/staged/${artifact}-other.jar.md5"
refuses '-other.jar.md5: does not belong into the zip'

setup_case 'a checksum of a signature'
sign_all
echo x > "${case_dir}/staged/${main_pom}.asc.md5"
refuses '.pom.asc.md5: does not belong into the zip'

setup_case 'another kind of file'
sign_all
echo x > "${case_dir}/staged/$(dirname "$main_pom")/notes.txt"
refuses 'notes.txt: does not belong into the zip'

setup_case 'a link'
sign_all
ln -s /etc/hostname "${case_dir}/staged/link.jar"
refuses "'link.jar': a link"

setup_case 'a file name with a line break and a workflow command'
sign_all
cp "${case_dir}/staged/${main_pom}" "${case_dir}/staged/"$'x\n::warning::injected.pom'
refuses 'unexpected characters'
check 'the only workflow command is the error' equals "$(workflow_commands)" error

setup_case 'another version'
sign_all
refuses "not a file of version '9.9.9'" true 9.9.9

setup_case 'a directory of another version'
sign_all
mv "${case_dir}/staged/$(dirname "$main_pom")" "${case_dir}/staged/$(dirname "$main_pom")-other"
refuses 'in the Maven layout'

setup_case 'a jar that is not in a version directory'
cp "${case_dir}/staged/${artifact}.jar" "${case_dir}/staged/"
refuses 'in the Maven layout' false

setup_case 'a jar and a module file without their POM'
sign_all
rm "${case_dir}/staged/${main_pom}"*
refuses "there is no $(basename "$main_pom") next to it"

for tag in groupId artifactId version; do
    setup_case "a POM with another ${tag} than its path"
    sed -i "0,/<${tag}>.*/s//<${tag}>other<\/${tag}>/" "${case_dir}/staged/${main_pom}"
    refuses 'does not fit the coordinates in the POM' false
done

setup_case 'a POM that is not XML'
echo x > "${case_dir}/staged/${main_pom}"
refuses 'not readable as XML' false

for encoding in foo-bar shift_jis; do
    setup_case "a POM in the encoding ${encoding}"
    sed -i "1s/UTF-8/${encoding}/" "${case_dir}/staged/${main_pom}"
    refuses 'not readable as XML' false
done

# Changes a file and its checksums, so that nothing but the change itself can be wrong.
edit() { # edit FILE SED-EXPRESSION
    sed -i "$2" "${case_dir}/staged/$1"
    write_checksums "${case_dir}/staged/$1"
}

add_to_pom() { # add_to_pom XML
    edit "$main_pom" "s#</project>#$1</project>#"
}

for other in 1 1.2.3.4.5 1.0.0-RC1 0.8.0.Final 0.8.0-M1 1.0.0-rc.1 1.0.0-rc v0.8.0 0.08.0 0.8.0-SNAPSHOT 0.8.0+x '0.8.0 ' ''; do
    setup_case "version '${other}'"
    refuses 'Allowed are 1.2, 1.2.3 and 1.2.3.4, optionally with -alpha-1, -beta-1, -milestone-1 or -rc-1' false "$other"
done

for other in 1.2 1.2.3.4 10.0.1 0.8.0-alpha-1 0.8.0-beta-2 0.8.0-milestone-3 0.8.0-rc-10 0.8.0-rc1; do
    setup_case "version ${other}, with the right files"
    rm -r "${case_dir}/staged"
    pom="${case_dir}/staged/org/framefork/acorn/${other}/acorn-${other}.pom"
    mkdir -p "$(dirname "$pom")"
    echo "<project xmlns='http://maven.apache.org/POM/4.0.0'><groupId>org.framefork</groupId><artifactId>acorn</artifactId><version>${other}</version><packaging>pom</packaging></project>" > "$pom"
    write_checksums "$pom"
    run_pack false "$other"
    check 'succeeds' succeeded
done

setup_case 'a POM with a DOCTYPE'
edit "$main_pom" 's#^<project#<!DOCTYPE project [<!ENTITY e "x">]>\n&#'
refuses 'a POM has a DOCTYPE' false

for tag in repositories pluginRepositories relocation; do
    setup_case "a POM with ${tag} in a profile"
    add_to_pom "<profiles><profile><${tag}/></profile></profiles>"
    refuses "has <${tag}>" false
done

for tag in groupId artifactId version; do
    setup_case "a POM with a second ${tag}"
    add_to_pom "<${tag}>other</${tag}>"
    refuses "has more than one <${tag}>" false
done

setup_case 'a POM with an element of another namespace'
add_to_pom '<x:groupId xmlns:x="u">org.example</x:groupId>'
refuses 'not a <project> with all elements in the namespace of Maven' false

setup_case 'a POM with another root element'
edit "$main_pom" 's#<project#<html#; s#</project>#</html>#'
refuses 'not a <project> with all elements in the namespace of Maven' false

for suffix in pom module; do
    setup_case "a ${suffix} file of more than 1 MiB"
    head -c 1048576 /dev/zero | tr '\0' ' ' >> "${case_dir}/staged/${artifact}.${suffix}"
    write_checksums "${case_dir}/staged/${artifact}.${suffix}"
    refuses 'the limit is 1048576' false
done

setup_case 'an empty jar'
: > "${case_dir}/staged/${artifact}-javadoc.jar"
write_checksums "${case_dir}/staged/${artifact}-javadoc.jar"
refuses '-javadoc.jar: is empty' false

setup_case 'a POM without its jar'
rm "${case_dir}/staged/${artifact}.jar"* "${case_dir}/staged/${artifact}.module"*
edit "$main_pom" '/published-with-gradle-metadata/d'
refuses "there is no $(basename "$artifact").jar next to it" false

setup_case 'a missing module file'
rm "${case_dir}/staged/${artifact}.module"*
refuses "there is no $(basename "$artifact").module next to it, although the POM announces it" false

setup_case 'a jar that differs from the module file'
echo x >> "${case_dir}/staged/${artifact}.jar"
write_checksums "${case_dir}/staged/${artifact}.jar"
refuses "names the file '$(basename "$artifact").jar', which is missing or has another hash" false

setup_case 'no sources, although the module file names them'
rm "${case_dir}/staged/${artifact}-sources.jar"*
refuses "names the file '$(basename "$artifact")-sources.jar'" false

for content in x '{}' '{"variants": ["x"]}'; do
    setup_case "the module file ${content}"
    echo "$content" > "${case_dir}/staged/${artifact}.module"
    write_checksums "${case_dir}/staged/${artifact}.module"
    refuses 'not readable as Gradle module metadata' false
done

setup_case 'an artifact that starts with a digit'
mkdir -p "${case_dir}/staged/org/framefork/2x/${version}"
cp "${case_dir}/staged/${artifact}.jar" "${case_dir}/staged/org/framefork/2x/${version}/2x-${version}.jar"
refuses 'no part may start with a digit' false

setup_case 'a name that starts with a dot'
echo x > "${case_dir}/staged/.hidden.jar"
refuses "'.hidden.jar': a link, unexpected characters" false

setup_case 'a path of more than 400 characters'
long="${case_dir}/staged/$(printf 'a%.0s' {1..200})"
mkdir -p "${long}/$(basename "$long")"
echo x > "${long}/$(basename "$long")/x.jar"
refuses 'more than 400' false

setup_case 'too many files'
for number in {1..340}; do
    cp "${case_dir}/staged/${artifact}-javadoc.jar" "${case_dir}/staged/${artifact}-${number}.jar"
    for algorithm in md5 sha1; do cp "${case_dir}/staged/${artifact}-javadoc.jar.${algorithm}" "${case_dir}/staged/${artifact}-${number}.jar.${algorithm}"; done
done
refuses 'the zip would have 1047 files, the limit is 1023' false

setup_case 'a zip of more than 100 MiB'
head -c 104857600 /dev/zero > "${case_dir}/staged/${artifact}-large.jar"
write_checksums "${case_dir}/staged/${artifact}-large.jar"
refuses 'the limit is 104857600' false

setup_case 'no file at all'
rm -r "${case_dir}/staged" && mkdir "${case_dir}/staged"
refuses 'there is no POM of version'

setup_case 'a wrong value of signed'
refuses 'signed has to be true, false or jreleaser' maybe

setup_case 'a named pipe'
sign_all
mkfifo "${case_dir}/staged/pipe"
refuses 'pipe: neither a regular file nor a directory'

setup_case 'a file with the name of another artifact'
sign_all
cp "${case_dir}/staged/${artifact}.jar" "${case_dir}/staged/$(dirname "$main_pom")/other-${version}.jar"
refuses 'in the Maven layout'

finish

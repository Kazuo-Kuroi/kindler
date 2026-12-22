#!/bin/sh
# End-to-end tests: generate, build and run the fixtures.
# Run from the Kindler directory: sh tests/test_build.sh
# Set LUA to test another interpreter. Backends that are missing are skipped.

LUA=${LUA:-lua}
KINDLER=$(pwd)
WORK=$KINDLER/tests/tmp/build.$$
export HOME="$WORK/home" KINDLER_COLORS=0
mkdir -p "$HOME"
trap 'rm -rf "$WORK"' EXIT
fails=0 count=0

check() {   # name, got, want
    count=$((count + 1))
    if [ "$2" != "$3" ]; then
        fails=$((fails + 1))
        printf 'FAIL %s\n  got:  %s\n  want: %s\n' "$1" "$2" "$3"
    fi
}
kindler() { "$LUA" "$KINDLER/kindler.lua" "$@" </dev/null; }
build() {   # tool, generate options...
    tool=$1; shift
    kindler generate --target="$tool" "$@" >log 2>&1 && "$tool" >>log 2>&1 || { cat log; return 1; }
}
# Expect a failure mentioning a diagnostic code
rejects() { # name, code, project text
    mkdir -p "$WORK/bad"; cd "$WORK/bad" || exit 1
    printf '%s\n' "$3" >bad.kindler; echo 'int main(void){return 0;}' >a.c
    out=$(kindler generate --target=make 2>&1); status=$?
    case "$status:$out" in 1:*"$2"*) got=$2 ;; *) got="$status:$out" ;; esac
    check "$1" "$got" "$2"
}

kindler bootstrap --auto >"$WORK/log" 2>&1 || { cat "$WORK/log"; exit 1; }

case $(uname -s) in
    Linux) os=linux modern='|modern' ;;
    FreeBSD) os=bsd modern='|modern' ;;
    *BSD) os=bsd modern= ;;
    *) os=other modern= ;;
esac

for tool in make gmake ninja; do
    command -v $tool >/dev/null 2>&1 || { echo "skip: no $tool"; continue; }

    cp -r "$KINDLER/tests/fixtures/multi" "$WORK/multi-$tool"; cd "$WORK/multi-$tool" || exit 1
    build $tool
    check "$tool: defaults" "$(./app)" "plugin+glue|$os 1.2.0 hello world|8|fancy$modern"
    build $tool -Dfancy=off -Dbackend=fast "-Dgreeting=it's \$5 #1"
    $tool clean >/dev/null 2>&1; $tool >log 2>&1 || cat log
    check "$tool: options, quoting" "$(./app)" "plugin+glue|$os 1.2.0 it's \$5 #1|16$modern"

    if [ $tool = ninja ]; then DESTDIR=$WORK/st-$tool PREFIX=/opt/x ninja install >log 2>&1
    else $tool install DESTDIR="$WORK/st-$tool" PREFIX=/opt/x >log 2>&1; fi
    check "$tool: install" "$(cd "$WORK/st-$tool" && find . -type f | sort | tr '\n' ' ')" \
        "./opt/x/bin/app ./opt/x/include/multi.h ./opt/x/lib/libcore.a ./opt/x/lib/libplugin.so "
    rm -f ./*.so   # the installed program must not lean on the build tree
    check "$tool: installed program runs" "$("$WORK/st-$tool/opt/x/bin/app" | cut -d'|' -f1)" "plugin+glue"

    # A changed header rebuilds where the backend tracks headers
    if [ $tool != make ]; then
        $tool >log 2>&1; sleep 1; touch src/core.h
        $tool >log 2>&1
        check "$tool: header dependency" "$(grep -c 'core\.o' log | sed 's/^[1-9].*/yes/')" yes
    fi

    # The original single-target form, with a source in a subdirectory
    mkdir -p "$WORK/single-$tool/src"; cd "$WORK/single-$tool" || exit 1
    cat >one.kindler <<'K'
project { name = "one"; lang = "c99"; }
dependencies { requires = ["m"]; prefer = "static"; }
build { sources = ["src/one.c"]; }
config-header { output = "config.h"; platform = "auto"; check-headers = ["stdio.h", "no/such.h"]; }
install { prefix = "/usr/local"; }
K
    cat >src/one.c <<'C'
#include "../config.h"
#include <math.h>
#include <stdio.h>
int main(int c, char **v) {
    (void)v;
#if defined(HAVE_STDIO_H) && !defined(HAVE_NO_SUCH_H)
    printf("%g\n", sqrt(c * 9.0));
#endif
    return 0;
}
C
    build $tool
    check "$tool: single target" "$(./one)" 3

    for kind in cmake meson; do
        cp -r "$KINDLER/tests/fixtures/$kind" "$WORK/$kind-$tool"; cd "$WORK/$kind-$tool" || exit 1
        kindler import --from=$kind >log 2>&1 || cat log
        [ $kind = cmake ] && { T=CALC_TRACE=ON R=CALC_ROUND B=CALC_BANNER; } || { T=trace=enabled R=round B=banner; }
        build $tool
        check "$tool: imported $kind" "$(./calc)" "calc ready 2.1.0 3 2 $os"
        rm -rf kindler-obj calc ./*.a
        build $tool -D$T -D$R=down "-D$B=hi there"
        check "$tool: imported $kind, options" "$(./calc)" "trace:add hi there 2.1.0 3 1 $os"
    done
done

rejects "unknown option" E122 'project { name = "x"; lang = "c99"; } build { sources = ["a.c"]; when "option.no" { } }'
rejects "unknown fact" E123 'project { name = "x"; lang = "c99"; } build { sources = ["a.c"]; when "oss == linux" { } }'
rejects "error in a branch not taken" E122 'project { name = "x"; lang = "c99"; } build { sources = ["a.c"]; } when "os == aix" { when "option.no" { } }'
rejects "bad choice in condition" E121 'project { name = "x"; lang = "c99"; } options { b { choices = ["p", "q"]; } } build { sources = ["a.c"]; when "option.b == r" { } }'
rejects "link cycle" E118 'project { name = "x"; lang = "c99"; } target a { type = "static"; sources = ["a.c"]; links = ["b"]; } target b { type = "static"; sources = ["a.c"]; links = ["a"]; }'
rejects "unknown link" E117 'project { name = "x"; lang = "c99"; } target a { sources = ["a.c"]; links = ["zz"]; }'
rejects "C++ source in C target" E119 'project { name = "x"; lang = "c99"; } build { sources = ["a.cpp"]; }'
rejects "no build section" E106 'project { name = "x"; lang = "c99"; }'

echo "build: $count checks, $fails failed"
[ $fails -eq 0 ]

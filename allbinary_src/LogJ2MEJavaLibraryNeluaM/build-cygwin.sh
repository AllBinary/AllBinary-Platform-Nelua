#!/usr/bin/env bash

# Own converter and runtime (2026-12): the Nelua files now come from the Nelua converter's own XSL (converter/nelua),
# not from the Goose output translated as said below, and the runtime class files in worknelua J2SEForNeluaLibraryNeluaM are
# Nelua source (the Goose route that first made them is retired: planned_language_build/nelua/retired_goose_route).
# Checks, builds and runs the Nelua files the Nelua converter generated. The Nelua files were once the Goose converter's output
# translated to Nelua, so a project is one program like Goose: the hand written runtime, the Nelua sources of the
# dependencies (META-INF/nelua/src of their jars) and this project are copied to one tree and NeluaProgramGenerator writes
# jprogram.nelua (class ids, hoisted globals, a forward declaration of every function, the runtime, every file, method
# dispatchers, field accessors, and a main that runs the static initializer of every class; classes of dependencies Maven
# does not add are reported). nelua -c -P warnnarrow type checks it and writes the C code (an undeclared symbol, a type
# error, too many arguments or an implicit narrowing fails the project; every function is checked, also the ones nothing
# calls; too few arguments are reported by the generator), then nelua -b builds it with the MinGW gcc and the
# program runs every static initializer (Nelua integration s1 12-15: a Java throwable an initializer leaves is reported and
# counted and the run goes on; a nelua/gcc error, a crash, a nonzero exit, an exit inside an initializer or a timeout fails
# the project: the run must end with this build's key line and "Nelua static initializers run: N (K left an exception)").
# This project's sources are written to <output>/src.
# Arguments: source_dir output_dir object_dir dependency_dir runtime_dir compiler "flags" artifactId fail_on_error
# The compiler is nelua-lua.exe (run as nelua-lua.exe -lnelua nelua.lua); NELUA_EXE in the environment overrides it and
# NELUA_GCC_DIR the folder of gcc (Nelua finds its C compiler through CC=gcc on the PATH).

set -uo pipefail

export PATH="/usr/local/bin:/usr/bin:/bin:$PATH"
export LC_ALL=C

source_dir="$(cygpath -u "$1")"
output_dir="$(cygpath -u "$2")"
object_dir="$(cygpath -u "$3")"
dependency_dir="$(cygpath -u "$4")"
runtime_dir="$(cygpath -u "$5")"
compiler="$(cygpath -u "${NELUA_EXE:-$6}")"
read -r -a compiler_flags <<< "$7"
artifact="$8"
fail_on_error="${9:-true}"
generator="G:/mnt/bc/mydev/work/allbinary_src/JavaAsXmlToLanguageLibraryM/src/main/java/org/allbinary/converter/nelua/NeluaProgramGenerator.java"
gcc_dir="$(cygpath -u "${NELUA_GCC_DIR:-C:/AIOGnuCOBOL/mingw64/bin}")"
# Nelua's C compiler: without CC Nelua looks at MSYSTEM (a Git Bash or MSYS2 shell) and fails
export PATH="$gcc_dir:$PATH"
export CC=gcc
unset MSYSTEM

if [ ! -d "$source_dir" ]; then
    echo "No Nelua sources: $source_dir"
    exit 0
fi

rm -rf "$output_dir" "$object_dir"
tree="$object_dir/tree"
mkdir -p "$output_dir/src" "$output_dir/modules/$artifact" "$tree"
cp -R "$source_dir/." "$output_dir/src/"
# The sources again under modules/<artifactId>: all dependency jars are unpacked into one folder, so a class two modules
# have (a platform variant and its No*/Null*/None* stub) is only told apart there
cp -R "$source_dir/." "$output_dir/modules/$artifact/"
cp -R "$runtime_dir/." "$tree/"
if [ -d "$dependency_dir/src" ]; then
    cp -R "$dependency_dir/src/." "$tree/"
fi
# A file more dependency modules have: the one of a module that is not a No*/Null*/None* stub, else the one with more
# functions (a superset satisfies code written against the smaller one), as for Goose
if [ -d "$dependency_dir/modules" ]; then
    perl -e '
        use strict;
        my ($modules, $target) = @ARGV;
        my %candidates;
        opendir(my $dir, $modules) or exit 0;
        my @names = sort grep { !/^\./ && -d "$modules/$_" } readdir($dir);
        closedir($dir);
        for my $module (@names) {
            my @stack = ("");
            while (@stack) {
                my $relative = shift @stack;
                my $path = $relative eq "" ? "$modules/$module" : "$modules/$module/$relative";
                if (-d $path) {
                    opendir(my $sub, $path) or next;
                    push @stack, map { $relative eq "" ? $_ : "$relative/$_" } grep { !/^\./ } readdir($sub);
                    closedir($sub);
                } elsif ($relative =~ /.nelua$/) {
                    push @{$candidates{$relative}}, $module;
                }
            }
        }
        sub stub { return $_[0] =~ /^(No|Null|None)[A-Z]/ ? 1 : 0; }
        sub members {
            my ($file) = @_;
            open(my $in, "<", $file) or return 0;
            my $count = 0;
            while (my $line = <$in>) { $count++ if $line =~ /^function /; }
            close($in);
            return $count;
        }
        for my $relative (sort keys %candidates) {
            my @list = @{$candidates{$relative}};
            next if @list < 2;
            my $best = $list[0];
            for my $module (@list[1..$#list]) {
                my ($a, $b) = (stub($best), stub($module));
                if ($a != $b) {
                    $best = $module if $a;
                } elsif (members("$modules/$module/$relative") > members("$modules/$best/$relative")) {
                    $best = $module;
                }
            }
            print "Nelua duplicate file $relative: using $best (of @list)\n";
            system("cp", "$modules/$best/$relative", "$target/$relative");
        }
    ' "$dependency_dir/modules" "$tree"
fi
cp -R "$source_dir/." "$tree/"
echo "Nelua files: $(find "$source_dir" -type f -name '*.nelua' | wc -l)"

# A deep project folder plus a deep package can pass the Windows 260 character path limit, so the program is made in a
# short temporary copy of the tree
short_tree="$(mktemp -d /tmp/neluaXXXXXX)"
trap 'rm -rf "$short_tree"' EXIT
cp -R "$tree/." "$short_tree/"
cd "$short_tree" || exit 1
# Nelua integration s1 (12-15): the generator's exit status is checked (a failed or missing program fails the module), and
# it prints "Nelua static initializers to run: N" and a random per-generation key line, which the run must end with
# Nelua integration s1 (newt2, Wave s1 precedent): -own names the module's own sources, so a program of more than 15000
# functions is pruned (own functions, main and what they reach) and, above 15000 kept functions, split into the run program
# and check parts (NeluaProgramGenerator PRUNE_ABOVE / SPLIT_ABOVE: nelua needs about 80 KB a function)
generated="$(java -Xmx2g "$generator" . jprogram.nelua -clinits "-own=$(cygpath -m "$source_dir")" 2>&1)"
generator_status=$?
generated="$(echo "$generated" | tr -d '\r')"
if [ "$generator_status" != "0" ] || [ ! -f jprogram.nelua ]; then
    echo "$generated" | tail -60
    echo "Nelua generator failed: exit $generator_status"
    echo "Nelua build failed: $artifact" >&2
    exit 1
fi
echo "$generated" | grep -v -E 'same name interface|^Nelua static initializers key: '
to_run="$(echo "$generated" | grep -E '^Nelua static initializers to run: [0-9]+$' | grep -o -E '[0-9]+$')"
key_line="$(echo "$generated" | grep -E '^Nelua static initializers key: [0-9a-f]+$')"
# The classes the program has, so an optional dependency adder adds only classes no file defines
grep -h -o -E "^-- j(class|interface) [A-Za-z0-9_]+" -r --include='*.nelua' . | grep -o -E '[A-Za-z0-9_]+$' | sort -u > "$object_dir/defined.txt"
cp jprogram.nelua "$object_dir/"
cache_dir="$(cygpath -w "$short_tree/cache")"

# nelua -c -P warnnarrow: parse and type check of the whole program (every function, also the ones nothing calls) and
# the C code, no C compiler. Any error fails the project, and so does an implicit narrowing (a float64 assigned to an
# int64: Nelua converts it with a run time check, so the pragma warnnarrow reports it).
output="$(timeout 3600 "$compiler" -lnelua nelua.lua "${compiler_flags[@]}" -P warnnarrow -c -o jprogram.c jprogram.nelua < /dev/null 2>&1)"
status=$?
problems="$(echo "$output" | grep -E ': (error|syntax error):|implicit narrow casting')"
echo "$output" | grep -A4 -E ': (error|syntax error):|implicit narrow casting' | head -200
errors="$(echo "$problems" | grep -c -E 'error:|implicit narrow casting')"
if [ "$status" != "0" ] && [ "$errors" = "0" ]; then
    echo "$output" | tail -20
    errors=1
fi
# A class no file of the program defines (an optional dependency of a dependency or a Java library class the runtime
# does not have), a member the program does not have (stubbed), a function defined twice or a call with too few arguments: the project fails, so the
# dependency is added or the converter is fixed
stubbed="$(echo "$generated" | grep -c -E '^Nelua (missing class|unresolved|duplicate function|arity):')"
errors=$((errors + stubbed))
# Nelua integration s1 (newt2): a split program's check parts (jpart_1..P.nelua: every own and generated function, the other
# functions they call declared <cimport, nodecl>) each pass nelua -c -P warnnarrow, or the project fails
parts="$(echo "$generated" | grep -o -E '^Nelua check parts: [0-9]+' | grep -o -E '[0-9]+$')"
if [ -n "$parts" ]; then
    found="$(ls jpart_*.nelua 2>/dev/null | grep -c -E '^jpart_[0-9]+\.nelua$')"
    if [ "$found" != "$parts" ]; then
        echo "Nelua the generator announced $parts check parts but wrote $found"
        errors=$((errors + 1))
    fi
    part=1
    while [ "$part" -le "$parts" ]; do
        part_output="$(timeout 3600 "$compiler" -lnelua nelua.lua "${compiler_flags[@]}" -P warnnarrow -c -o "jpart_$part.c" "jpart_$part.nelua" < /dev/null 2>&1)"
        part_status=$?
        part_errors="$(echo "$part_output" | grep -c -E ': (error|syntax error):|implicit narrow casting')"
        echo "Nelua check part $part/$parts: exit $part_status, $part_errors errors (nelua -c)"
        if [ "$part_status" != "0" ] || [ "$part_errors" != "0" ]; then
            echo "$part_output" | grep -A4 -E ': (error|syntax error):|implicit narrow casting' | head -60
            [ "$part_errors" = "0" ] && echo "$part_output" | tail -20
            echo "Nelua build failed: check part $part exit $part_status"
            errors=$((errors + 1))
        fi
        part=$((part + 1))
    done
fi
run_status=0
if [ "$status" = "0" ] && [ "$errors" = "0" ]; then
    # The program built with nelua -b (the C code compiled by gcc, a distinctive executable name in the temporary tree)
    # and run: it sets up the runtime and runs the static initializer of every class
    exe="allbinary_nelua_${artifact}_clinits"
    build="$(timeout 3600 "$compiler" -lnelua nelua.lua "${compiler_flags[@]}" --cache-dir "$cache_dir" -b -o "$exe.exe" jprogram.nelua < /dev/null 2>&1)"
    run_status=$?
    if [ "$run_status" = "0" ] && [ -f "$exe.exe" ]; then
        # Nelua integration s1: only a Java throwable an initializer leaves is reported ("Nelua static initializer X left
        # exception E") and counted, and the run goes on; a crash, an abort, System.exit (jr_exit is the C exit) or a
        # timeout ends the program before its last two lines, so the module fails. The last two non-empty lines must be
        # exactly this build's key line and "Nelua static initializers run: N (K left an exception)" with the N the
        # generator printed and K the number of reports.
        run_timeout="${NELUA_RUN_TIMEOUT:-120}"
        run_output="$(timeout "$run_timeout" "./$exe.exe" < /dev/null 2>&1)"
        run_status=$?
        run_output="$(echo "$run_output" | tr -d '\r')"
        reports="$(echo "$run_output" | grep -E '^Nelua static initializer [A-Za-z0-9_]+ left exception ')"
        echo "$reports" | grep -v '^$'
        report_count="$(echo "$reports" | grep -c -v '^$')"
        last_line="$(echo "$run_output" | grep -v -E '^[[:space:]]*$' | tail -1)"
        before_last="$(echo "$run_output" | grep -v -E '^[[:space:]]*$' | tail -2 | head -1)"
        run_problem=""
        if [ "$run_status" != "0" ]; then
            run_problem="Nelua run failed: exit $run_status$([ "$run_status" = "124" ] && echo " (timeout $run_timeout s)")"
        elif [ -z "$to_run" ] || [ -z "$key_line" ]; then
            run_problem="Nelua generator printed no 'Nelua static initializers to run: N' or key line"
        elif [ "$last_line" != "Nelua static initializers run: $to_run ($report_count left an exception)" ]; then
            run_problem="Nelua the last run line is not 'Nelua static initializers run: $to_run ($report_count left an exception)'"
        elif [ "$before_last" != "$key_line" ]; then
            run_problem="Nelua the line before the count line is not this build's key line"
        fi
        if [ -n "$run_problem" ]; then
            echo "$run_output" | grep -v -E '^Nelua static initializer [A-Za-z0-9_]+ left exception |^Nelua static initializers key: ' | tail -20
            echo "$run_problem"
            run_status=1
        else
            echo "$last_line"
        fi
    else
        echo "$build" | grep -E -i 'error' | tail -20
        echo "Nelua build failed: exit $run_status"
        [ "$run_status" = "0" ] && run_status=1
    fi
fi
if [ "$status" = "0" ] && [ "$errors" = "0" ] && [ "$run_status" = "0" ]; then
    echo "Nelua compiled: $artifact"
    exit 0
fi
echo "Nelua errors: $errors (nelua check exit $status, build and run exit $run_status)"
echo "Nelua build failed: $artifact" >&2
if [ "$fail_on_error" = "true" ]; then
    exit 1
fi
exit 0

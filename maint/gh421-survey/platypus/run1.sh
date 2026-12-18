#!/bin/bash
# run1.sh <srcdir> <distname> <outfile>
d=$1; name=$2; out=$(readlink -f "$3")
S=${GH421_SURVEY:-$PWD}
mods=$(cd "$d/lib" 2>/dev/null && find . -name '*.pm' | sed 's|^\./||; s|\.pm$||; s|/|::|g' | sort)
[ -z "$mods" ] && { echo "NOLIB	$name" ; exit 0; }
cd "$d"
SURVEY_OUT=$out SURVEY_DIST=$name timeout 300 perl -I$S/harness -I$S/local/lib/perl5 -Ilib -MSurveyRecorder $S/harness/load.pl $mods 2>&1 | grep -E '^(OK|FAIL|STUBBED)' | sed "s|^|$name	|"

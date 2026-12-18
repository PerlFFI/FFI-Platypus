#!/bin/sh
# usage: run_static.sh DIST LIBDIR PERL-CODE
S=${GH421_AFFIX:-$PWD}
export PATH=$PATH
DIST=$1; LIBDIR=$2; shift 2
mkdir -p $S/out
AFFIX_SURVEY_MODE=static AFFIX_SURVEY_DIST=$DIST AFFIX_SURVEY_OUT=$S/out/static-$DIST.tsv \
  perl -I$S -I$S/local/lib/perl5/x86_64-linux -I$S/local/lib/perl5 -I$LIBDIR -MAlienStubs -MAffixSurvey -e "$@"

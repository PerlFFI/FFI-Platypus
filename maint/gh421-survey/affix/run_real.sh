#!/bin/sh
# usage: run_real.sh DIST DISTDIR LIBDIR -- prove args...
# Runs the dist's tests with real native libs; every Affix binding is wrapped in a counting sub.
S=${GH421_AFFIX:-$PWD}
export PATH=$PATH
DIST=$1; DISTDIR=$2; LIBDIR=$3; shift 3
mkdir -p $S/out
export AFFIX_SURVEY_MODE=real AFFIX_SURVEY_DIST=$DIST AFFIX_SURVEY_OUT=$S/out/real-bind-$DIST.tsv AFFIX_SURVEY_COUNTS=$S/out/real-counts-$DIST.tsv
export AFFIX_SURVEY_LIBMAP=libsdl3=/usr/lib/x86_64-linux-gnu/libSDL3.so.0,physfs=/usr/lib/x86_64-linux-gnu/libphysfs.so.1
export PERL5LIB=$S:$LIBDIR:$S/local/lib/perl5/x86_64-linux:$S/local/lib/perl5
export PERL5OPT="-MAlienStubs -MAffixSurvey"
export SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy
cd $DISTDIR && prove "$@"

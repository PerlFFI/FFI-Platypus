#!/bin/sh
# usage: run_real_script.sh DIST LIBDIR SECONDS SCRIPT  (runs a consumer example in counting mode, bounded)
S=${GH421_AFFIX:-$PWD}
export PATH=$PATH
DIST=$1; LIBDIR=$2; SECS=$3; SCRIPT=$4
export AFFIX_SURVEY_MODE=real AFFIX_SURVEY_DIST=$DIST AFFIX_SURVEY_OUT=$S/out/real-bind-$DIST.tsv AFFIX_SURVEY_COUNTS=$S/out/real-counts-$DIST.tsv
export AFFIX_SURVEY_LIBMAP=libsdl3=/usr/lib/x86_64-linux-gnu/libSDL3.so.0,physfs=/usr/lib/x86_64-linux-gnu/libphysfs.so.1
export AFFIX_SURVEY_SECONDS=$SECS
export SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy SDL_RENDER_DRIVER=software
cd $(dirname $SCRIPT) && timeout -s KILL $((SECS+10)) perl -I$S -I$LIBDIR -I$S/local/lib/perl5/x86_64-linux -I$S/local/lib/perl5 -MAlienStubs -MAffixSurvey $(basename $SCRIPT)

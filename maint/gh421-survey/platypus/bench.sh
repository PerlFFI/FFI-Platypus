#!/bin/bash
# Interleaved A/B: same build, fast path on (A) vs FFI_PLATYPUS_NO_FAST=1 (B).
S=${GH421_SURVEY:-$PWD}
P=${GH421_PROTO:-$PWD/../proto}
Z=$S/src/ZMQ-FFI-1.19/ZMQ-FFI-1.19/lib
C=$S/src/CurlEasy-git/lib
INC="-I$P/blib/lib -I$P/blib/arch -I$S/local/lib/perl5 -I$Z -I$C"
out=$S/bench.tsv; : > $out
for round in $(seq 1 10); do
  for mode in fast nofast; do
    nf=""; [ $mode = nofast ] && nf=1
    for w in "zmq_pushpull.pl 300000" "zmq_reqrep.pl 100000" "curl_get.pl http://127.0.0.1:18421/small.txt 3000" "curl_get.pl file://$S/www/small.txt 20000" "sin_micro.pl 10000000" "zmq_errno_micro.pl 10000000"; do
      set -- $w
      line=$(FFI_PLATYPUS_NO_FAST=$nf taskset -c 4,5 perl $INC $S/workloads/$w 2>&1 | tail -1)
      printf "%s\t%s\t%s\t%s\n" "$round" "$mode" "$1" "$line" >> $out
    done
  done
done
